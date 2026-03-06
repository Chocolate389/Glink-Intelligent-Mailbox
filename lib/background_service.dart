import 'dart:async';
import 'dart:convert';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'badge_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

/// ========== 后台服务：维持 WebSocket 连接并发送通知 ==========

const _kApiBase = 'https://iot.glink-zk.com';
// v2 渠道：强制系统重建渠道，确保 showBadge 生效
const _kChannelId = 'gsb_alerts_v2';
const _kFgChannelId = 'gsb_foreground_v2';
const _kSummaryNotifId = 999;

// ---- 对外暴露的初始化入口 ----

Future<void> initializeBackgroundService() async {
  final service = FlutterBackgroundService();

  // 前台服务常驻通知渠道
  // showBadge: false —— 防止常驻的前台服务通知被计入角标数
  // （Samsung One UI / Huawei 等把所有活跃通知算入角标，常驻通知永不消失会导致角标永远 ≥ 1）
  const fgChannel = AndroidNotificationChannel(
    _kFgChannelId,
    '信箱监控服务',
    description: '保持后台实时监控运行',
    importance: Importance.low,
    showBadge: false,
  );

  // 事件提醒渠道（showBadge 默认 true，确保角标显示）
  const alertChannel = AndroidNotificationChannel(
    _kChannelId,
    '信箱提醒',
    description: '智能信访箱实时事件提醒',
    importance: Importance.high,
    sound: RawResourceAndroidNotificationSound('notification'),
    enableVibration: true,
    playSound: true,
    showBadge: true,
  );

  final notifPlugin = FlutterLocalNotificationsPlugin();
  final androidPlugin =
      notifPlugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
  await androidPlugin?.createNotificationChannel(fgChannel);
  await androidPlugin?.createNotificationChannel(alertChannel);

  await service.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: onStart,
      autoStart: false, // 登录后手动启动
      isForegroundMode: true,
      foregroundServiceNotificationId: 888,
      initialNotificationTitle: '智能信访箱',
      initialNotificationContent: '正在监控信箱状态...',
      notificationChannelId: _kFgChannelId,
      foregroundServiceTypes: [AndroidForegroundType.dataSync],
    ),
    iosConfiguration: IosConfiguration(
      autoStart: false,
      onForeground: onStart,
      onBackground: onIosBackground,
    ),
  );
}

@pragma('vm:entry-point')
Future<bool> onIosBackground(ServiceInstance service) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  return true;
}

// ---- 后台服务主逻辑 ----

@pragma('vm:entry-point')
void onStart(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();

  final notifPlugin = FlutterLocalNotificationsPlugin();
  await notifPlugin.initialize(const InitializationSettings(
    android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    iOS: DarwinInitializationSettings(),
  ));

  int notifId = 100; // 从 100 开始，避免和前台通知 ID 冲突

  // 从 SharedPreferences 读取持久化的角标计数
  final prefs = await SharedPreferences.getInstance();
  int badgeCount = prefs.getInt('badge_count') ?? 0;

  // 遥测缓存（用于变化检测）——从 SharedPreferences 恢复，防止服务被 MIUI 杀死后丢失状态
  Map<String, Map<String, dynamic>> prevTelemetry = {};
  try {
    final raw = prefs.getString('prev_telemetry');
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      decoded.forEach((deviceId, data) {
        if (data is Map<String, dynamic>) prevTelemetry[deviceId] = data;
      });
      print('[BG] prevTelemetry 恢复：${prevTelemetry.keys.length} 个设备');
    }
  } catch (_) {}

  // 投递去重防抖：记录每个设备上次触发投递通知的时间，10秒内同一设备只计一次
  final Map<String, DateTime> lastDeliveryFiredAt = {};

  bool isDeliveryDebounced(String deviceId) {
    final last = lastDeliveryFiredAt[deviceId];
    if (last == null) return false;
    return DateTime.now().difference(last).inSeconds < 10;
  }

  void markDeliveryFired(String deviceId) {
    lastDeliveryFiredAt[deviceId] = DateTime.now();
  }

  // pendingIn1At/pendingMailIncAt 已移除 —— 投递判定仅依赖 mailNum 增加

  // 已完成初始化的设备集合：每个设备首次收到数据时只建立基准而不触发
  // 避免订阅/重连值时 ThingsBoard 发送当前快照导致假触发
  final Set<String> initializedDevices = {};

  // 去重：每个设备上次处理的遥测时间戳（避免重复订阅/重连导致同一帧多次触发）
  final Map<String, int> lastTelemetryTs = {};

  // 信箱位置缓存（由主界面写入 SharedPreferences）
  String? _locationsRaw;
  final Map<String, String> _mailboxLocations = {};

  void _refreshMailboxLocationsIfNeeded() {
    final raw = prefs.getString('mailbox_locations') ?? '';
    if (raw == _locationsRaw) return;
    _locationsRaw = raw;
    _mailboxLocations.clear();
    if (raw.isEmpty) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      map.forEach((k, v) => _mailboxLocations[k] = v.toString());
    } catch (_) {}
  }

  // WebSocket 相关
  WebSocketChannel? wsChannel;
  bool wsConnecting = false;
  Set<String> subscribedIds = {};
  Map<int, String> cmdIdToDeviceId = {};
  int nextCmdId = 1;
  List<String> deviceIds = [];

  // token 管理
  String token = '';
  DateTime tokenTime = DateTime.now();

  // ---- 工具方法 ----

  Future<String?> login() async {
    final prefs = await SharedPreferences.getInstance();
    final username = prefs.getString('auth_username') ?? '';
    final password = prefs.getString('auth_password') ?? '';
    if (username.isEmpty || password.isEmpty) return null;
    try {
      final resp = await http
          .post(Uri.parse('$_kApiBase/api/auth/login'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'username': username, 'password': password}))
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200) {
        final t = jsonDecode(resp.body)['token'];
        if (t != null && t.toString().isNotEmpty) {
          token = t;
          tokenTime = DateTime.now();
          print('[BG] Token 获取成功');
          return token;
        }
      }
    } catch (e) {
      print('[BG] 登录失败: $e');
    }
    return null;
  }

  Future<bool> refreshTokenIfNeeded() async {
    if (DateTime.now().difference(tokenTime).inDays >= 7) {
      final t = await login();
      return t != null;
    }
    return true;
  }

  Map<String, String> authHeaders() => {
        'X-Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      };

  Future<List<String>> fetchDeviceIds() async {
    try {
      final resp = await http
          .post(Uri.parse('$_kApiBase/api/yt/device?page=1&pageSize=100'),
              headers: authHeaders())
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        final rawList = (data['items'] ?? data['data']) as List?;
        if (rawList != null) {
          return rawList.map((e) {
            if (e['tbDeviceId'] is String &&
                (e['tbDeviceId'] as String).isNotEmpty) {
              return e['tbDeviceId'] as String;
            } else if (e['id'] is String) {
              return e['id'] as String;
            } else if (e['id'] is Map) {
              return (e['id']['id'] ?? '') as String;
            }
            return '';
          }).where((id) => id.isNotEmpty).toList();
        }
      }
    } catch (e) {
      print('[BG] 获取设备列表失败: $e');
    }
    return [];
  }

  // 获取设备友好名称（包含位置备注）
  String getDeviceLabel(String deviceId) {
    _refreshMailboxLocationsIfNeeded();
    // 优先从遥测数据中获取 IMEI 后4位
    String suffix = deviceId.length >= 4
        ? deviceId.substring(deviceId.length - 4)
        : deviceId;
    final tele = prevTelemetry[deviceId];
    if (tele != null) {
      for (final key in ['imeiLast4', 'imeilast4', 'IMEILast4', 'IMEILAST4']) {
        if (tele.containsKey(key) && tele[key] != null) {
          suffix = tele[key].toString().padLeft(4, '0');
          break;
        }
      }
    }
    final base = '信箱${suffix}#';
    final loc = _mailboxLocations[deviceId]?.trim() ?? '';
    if (loc.isEmpty) return base;
    return '$base $loc';
  }

  String buildEventText(String deviceId, String event) {
    final label = getDeviceLabel(deviceId);
    return '$label：$event';
  }

  // 发送系统通知
  Future<void> fireNotification(String title, String body, String deviceId) async {
    notifId++;
    badgeCount++;
    // 持久化角标计数
    prefs.setInt('badge_count', badgeCount);

    // BadgeFlutterPlugin 已通过 GeneratedPluginRegistrant 注册到后台引擎，
    // 可以在后台 isolate 直接调用 ShortcutBadger，无需依赖主引擎活跃。
    try {
      await BadgeHelper.updateBadgeCount(badgeCount);
      print('[BG] BadgeHelper 直接设置角标: $badgeCount');
    } catch (e) {
      print('[BG] BadgeHelper 设置失败（fallback 到 notification.number）: $e');
    }

    final androidDetails = AndroidNotificationDetails(
      _kChannelId,
      '信箱提醒',
      channelDescription: '智能信访箱实时事件提醒',
      importance: Importance.high,
      priority: Priority.high,
      sound: const RawResourceAndroidNotificationSound('notification'),
      playSound: true,
      enableVibration: true,
      icon: '@mipmap/ic_launcher',
      channelShowBadge: true,
      // 通知分组：确保 Samsung/Huawei/Vivo 正确计算角标数
      groupKey: 'com.glink.mailbox.delivery',
      // number: 1：小米用 ShortcutBadger 设定角标值，其他品牌用活跃通知数作为角标
      number: 1,
    );

    // 分组摘要通知：部分厂商只识别 summary 通知来计算角标
    final summaryAndroidDetails = AndroidNotificationDetails(
      _kChannelId,
      '信箱提醒',
      channelDescription: '智能信访箱实时事件提醒',
      importance: Importance.high,
      priority: Priority.high,
      playSound: false,
      enableVibration: false,
      icon: '@mipmap/ic_launcher',
      channelShowBadge: true,
      groupKey: 'com.glink.mailbox.delivery',
      setAsGroupSummary: true,
      number: badgeCount,
    );

    final iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      badgeNumber: badgeCount,
    );

    final details = NotificationDetails(
        android: androidDetails, iOS: iosDetails);

    print('[BG] 发送通知 #$notifId: $title | badgeCount=$badgeCount | device=$deviceId');
    await notifPlugin.show(notifId, title, body, details);
    await notifPlugin.show(
      _kSummaryNotifId,
      '信箱提醒',
      '您有 $badgeCount 条新投递',
      NotificationDetails(android: summaryAndroidDetails),
    );
    print('[BG] 通知已发送 #$notifId');

    // 同步主 isolate 更新角标计数（主引擎存活时双重保障）
    service.invoke('updateBadge', {'count': badgeCount});

    // 通知前台 UI（含 deviceId，用于更新主页信箱未读计数）
    service.invoke('notification', {'title': title, 'body': body, 'badge': badgeCount, 'deviceId': deviceId});
  }

  // 变化检测（是否触发）
  // 要求 oldVal != null：首帧快照已由 initializedDevices 机制跳过，此处不会再收到 null
  bool isTrigger(Map<String, dynamic> prev, Map<String, dynamic> flat,
      List<String> keys, String triggerVal) {
    for (final k in keys) {
      if (!flat.containsKey(k)) continue;
      final newVal = flat[k]?.toString();
      final oldVal = prev[k]?.toString();
      if (newVal == triggerVal && oldVal != null && oldVal != triggerVal) {
        return true;
      }
    }
    return false;
  }

  bool checkTrigger(Map<String, dynamic> prev, Map<String, dynamic> flat,
      List<String> keys, String triggerVal, String title, String body, String deviceId) {
    if (isTrigger(prev, flat, keys, triggerVal)) {
      fireNotification(title, body, deviceId);
      return true;
    }
    return false;
  }

  bool isMailNumIncrease(Map<String, dynamic> prev, Map<String, dynamic> flat) {
    const keys = ['mailNum', 'mailnum', 'MAILNUM', 'mailCount', 'mail_count'];
    for (final k in keys) {
      if (!flat.containsKey(k)) continue;
      final newNum = int.tryParse(flat[k]?.toString() ?? '');
      final oldNum = int.tryParse(prev[k]?.toString() ?? '');
      if (newNum != null && oldNum != null && newNum > oldNum) {
        return true;
      }
    }
    return false;
  }

  void handleWsMessage(dynamic message) {
    try {
      final data = message is String ? jsonDecode(message) : message;
      if (data is! Map) return;

      if (data.containsKey('subscriptionId')) {
        final subId = data['subscriptionId'];
        final deviceId = cmdIdToDeviceId[subId];
        if (deviceId == null) return;

        final Map<String, dynamic> flat = {};
        int? maxTs;
        if (data['data'] is Map) {
          (data['data'] as Map).forEach((key, valueList) {
            if (valueList is List && valueList.isNotEmpty) {
              final last = valueList.last;
              if (last is List && last.length >= 2) {
                flat[key.toString()] = last[1];
                if (last[0] is int) {
                  final t = last[0] as int;
                  maxTs = (maxTs == null || t > maxTs!) ? t : maxTs;
                }
              }
            }
          });
        }

        if (flat.isEmpty) {
          print('[BG] flat为空，跳过 device=$deviceId');
          return;
        }

        print('[BG] 收到遥测: device=$deviceId, flat=$flat, maxTs=$maxTs');

        final lastTs = lastTelemetryTs[deviceId];
        if (maxTs != null && lastTs != null && maxTs! <= lastTs) {
          print('[BG] 时间戳去重跳过: device=$deviceId, maxTs=$maxTs, lastTs=$lastTs');
          return;
        }
        if (maxTs != null) lastTelemetryTs[deviceId] = maxTs!;

        final prev = prevTelemetry[deviceId] ?? {};

        // 首次收到该设备数据：建立基准，不触发任何通知
        // （ThingsBoard 订阅后最先发送当前所有字段快照，防止将季忘的旧状态误判为新事件）
        if (!initializedDevices.contains(deviceId)) {
          initializedDevices.add(deviceId);
          prevTelemetry[deviceId] = {...prev, ...flat};
          prefs.setString('prev_telemetry', jsonEncode(prevTelemetry));
          if (maxTs != null) lastTelemetryTs[deviceId] = maxTs!;
          print('[BG] 设备首帧初始化(不触发): device=$deviceId, mailNum=${flat['mailNum'] ?? flat['mailnum'] ?? 'N/A'}');
          service.invoke('telemetry', {
            'deviceId': deviceId,
            'data': flat,
            'ts': maxTs,
          });
          return;
        }

        // ===== 唯一触发条件：mailNum 增加 → 角标+1 =====
        final mailNumKeys = ['mailNum', 'mailnum', 'MAILNUM', 'mailCount', 'mail_count'];
        String? prevMailNum, newMailNum;
        for (final k in mailNumKeys) {
          if (flat.containsKey(k)) { newMailNum = flat[k]?.toString(); prevMailNum = prev[k]?.toString(); break; }
        }
        print('[BG] 变化检测: device=$deviceId, prevMailNum=$prevMailNum, newMailNum=$newMailNum');
        if (isMailNumIncrease(prev, flat)) {
          print('[BG] ★ mailNum增加，触发投递通知! device=$deviceId, $prevMailNum → $newMailNum, badgeCount将变为${badgeCount + 1}');
          fireNotification(buildEventText(deviceId, '信件投递'), '', deviceId);
        }

        prevTelemetry[deviceId] = {...prev, ...flat};
        // 持久化遥测状态，防止 MIUI 杀死服务后丢失上一次数据
        prefs.setString('prev_telemetry', jsonEncode(prevTelemetry));

        // 通知前台 UI 有数据更新
        service.invoke('telemetry', {
          'deviceId': deviceId,
          'data': flat,
          'ts': maxTs,
        });
      }
    } catch (e) {
      print('[BG] 处理WS消息失败: $e');
    }
  }

  // ---- WebSocket 连接管理 ----

  late void Function() connectWs;
  late void Function() sendSubscriptions;
  late Future<void> Function() retryWs;
  late void Function() reconnectWs;

  sendSubscriptions = () {
    if (wsChannel == null || deviceIds.isEmpty) return;
    final idsToSub = deviceIds
        .where((id) => id.isNotEmpty && !subscribedIds.contains(id))
        .toList();
    if (idsToSub.isEmpty) return;

    final tsSubCmds = <Map<String, dynamic>>[];
    for (final id in idsToSub) {
      final cmdId = nextCmdId++;
      cmdIdToDeviceId[cmdId] = id;
      tsSubCmds.add({
        'entityType': 'DEVICE',
        'entityId': id,
        'scope': 'LATEST_TELEMETRY',
        'cmdId': cmdId,
      });
    }

    final cmd = {'tsSubCmds': tsSubCmds, 'historyCmds': [], 'attrSubCmds': []};
    try {
      wsChannel!.sink.add(jsonEncode(cmd));
      subscribedIds.addAll(idsToSub);
      print('[BG] WS subscribed ${idsToSub.length} devices');
    } catch (e) {
      print('[BG] 发送订阅失败: $e');
    }
  };

  retryWs = () async {
    final ok = await refreshTokenIfNeeded();
    if (!ok) {
      print('[BG] Token 刷新失败, 60秒后重试');
      Future.delayed(const Duration(seconds: 60), retryWs);
      return;
    }
    Future.delayed(const Duration(seconds: 3), connectWs);
  };

  reconnectWs = () {
    wsChannel?.sink.close();
    wsChannel = null;
    wsConnecting = false;
    subscribedIds.clear();
    cmdIdToDeviceId.clear();
    nextCmdId = 1;
    // 重连后重新初始化所有设备基准，防止旧状态误判为新事件
    initializedDevices.clear();
    connectWs();
  };

  connectWs = () {
    if (wsConnecting || wsChannel != null || token.isEmpty) return;
    wsConnecting = true;
    // 清除初始化集合，新连接的第一帧建立基准而不触发
    initializedDevices.clear();
    final url = 'wss://iot.glink-zk.com/api/ws/plugins/telemetry?token=$token';
    try {
      wsChannel = WebSocketChannel.connect(Uri.parse(url));
      wsConnecting = false;
      subscribedIds.clear();
      cmdIdToDeviceId.clear();
      nextCmdId = 1;
      sendSubscriptions();
      wsChannel!.stream.listen(
        handleWsMessage,
        onDone: () {
          wsChannel = null;
          wsConnecting = false;
          retryWs();
        },
        onError: (_) {
          wsChannel = null;
          wsConnecting = false;
          retryWs();
        },
      );
      print('[BG] WS 已连接');
    } catch (e) {
      print('[BG] WS连接失败: $e');
      wsChannel = null;
      wsConnecting = false;
      Future.delayed(const Duration(seconds: 5), connectWs);
    }
  };

  // ---- 服务启动主逻辑 ----

  // 监听前台发来的控制指令
  service.on('stop').listen((_) {
    service.stopSelf();
  });

  // 前台登录成功后发送 'start_monitor' 指令
  service.on('start_monitor').listen((_) async {
    print('[BG] 收到 start_monitor 指令');
    final t = await login();
    if (t == null) {
      print('[BG] 无法登录，等待重试');
      return;
    }
    deviceIds = await fetchDeviceIds();
    print('[BG] 设备列表: ${deviceIds.length} 个');
    connectWs();
  });

  // 前台通知清除角标：取消所有事件通知，角标自动消失
  service.on('clearBadge').listen((_) async {
    badgeCount = 0;
    prefs.setInt('badge_count', 0);
    try {
      await notifPlugin.cancelAll();
    } catch (_) {}
    try {
      await notifPlugin.cancel(_kSummaryNotifId);
    } catch (_) {}
    try {
      BadgeHelper.removeBadge();
    } catch (_) {}
    // 通知主 isolate 也清除角标
    service.invoke('removeBadge', null);
    print('[BG] 已清除所有通知和角标');
  });

  // 定期刷新 token + 重新获取设备列表
  Timer.periodic(const Duration(minutes: 100), (_) async {
    print('[BG] 定时 token 刷新...');
    final ok = await refreshTokenIfNeeded();
    if (ok) {
      deviceIds = await fetchDeviceIds();
      reconnectWs();
    }
  });

  // 定期同步设备列表（30秒）
  Timer.periodic(const Duration(seconds: 30), (_) async {
    if (token.isEmpty) return;
    final ok = await refreshTokenIfNeeded();
    if (!ok) return;
    final newIds = await fetchDeviceIds();
    if (newIds.isNotEmpty && newIds.length != deviceIds.length) {
      deviceIds = newIds;
      sendSubscriptions();
    }
  });

  // 更新前台服务通知内容
  if (service is AndroidServiceInstance) {
    service.setForegroundNotificationInfo(
      title: '智能信访箱',
      content: '正在监控信箱状态...',
    );
  }

  print('[BG] 后台服务已启动');
}
