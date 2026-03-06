import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'badge_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'background_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeBackgroundService();
  runApp(const MyApp());
}

/// 集中管理认证状态，支持 token 过期自动刷新
class AuthManager {
  static final AuthManager _instance = AuthManager._();
  factory AuthManager() => _instance;
  AuthManager._();

  String _username = '';
  String _password = '';
  String _token = '';
  DateTime _tokenTime = DateTime.now();
  bool _refreshing = false;

  String get token => _token;
  bool get hasToken => _token.isNotEmpty;

  void setCredentials(String username, String password) {
    _username = username;
    _password = password;
  }

  void setToken(String token) {
    _token = token;
    _tokenTime = DateTime.now();
    print('Token 已更新: ${_tokenTime.toIso8601String()}');
  }

  /// token 是否可能已过期（超过7天视为即将过期）
  bool get isTokenExpiringSoon {
    return DateTime.now().difference(_tokenTime).inDays >= 7;
  }

  /// 发起登录请求获取新 token
  Future<bool> refreshToken() async {
    if (_refreshing) return false;
    if (_username.isEmpty || _password.isEmpty) return false;
    _refreshing = true;
    try {
      print('正在刷新 token...');
      final response = await http
          .post(Uri.parse('https://iot.glink-zk.com/api/auth/login'),
              headers: {'Content-Type': 'application/json'},
              body: json
                  .encode({'username': _username, 'password': _password}))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final newToken = data['token'];
        if (newToken != null && newToken.toString().isNotEmpty) {
          setToken(newToken);
          _refreshing = false;
          print('Token 刷新成功');
          return true;
        }
      }
      print('Token 刷新失败: ${response.statusCode}');
    } catch (e) {
      print('Token 刷新异常: $e');
    }
    _refreshing = false;
    return false;
  }

  /// 带自动 token 刷新的 GET 请求
  Future<http.Response> authGet(Uri url,
      {Duration timeout = const Duration(seconds: 8)}) async {
    var resp = await http.get(url, headers: _headers()).timeout(timeout);
    if (resp.statusCode == 401) {
      if (await refreshToken()) {
        resp = await http.get(url, headers: _headers()).timeout(timeout);
      }
    }
    return resp;
  }

  /// 带自动 token 刷新的 POST 请求
  Future<http.Response> authPost(Uri url,
      {Object? body, Duration timeout = const Duration(seconds: 8)}) async {
    var resp =
        await http.post(url, headers: _headers(), body: body).timeout(timeout);
    if (resp.statusCode == 401) {
      if (await refreshToken()) {
        resp = await http
            .post(url, headers: _headers(), body: body)
            .timeout(timeout);
      }
    }
    return resp;
  }

  Map<String, String> _headers() => {
        'X-Authorization': 'Bearer $_token',
        'Content-Type': 'application/json',
      };

  void clear() {
    _token = '';
    _username = '';
    _password = '';
  }
}

class MailboxDetailPage extends StatefulWidget {
  final DeviceInfo device;
  final ValueListenable<DeviceInfo>? notifier;
  final VoidCallback? onDelete;
  final String? location;
  final Future<String?> Function()? onEditLocation;
  const MailboxDetailPage(
      {super.key,
      required this.device,
      this.notifier,
      this.onDelete,
      this.location,
      this.onEditLocation});

  @override
  State<MailboxDetailPage> createState() => _MailboxDetailPageState();
}

class _MailboxDetailPageState extends State<MailboxDetailPage> {
  late DeviceInfo _device;
  String _location = '';
  @override
  void initState() {
    super.initState();
    _device = widget.notifier?.value ?? widget.device;
    _location = widget.location ?? '';
    widget.notifier?.addListener(_onNotified);
  }

  @override
  void dispose() {
    widget.notifier?.removeListener(_onNotified);
    super.dispose();
  }

  void _onNotified() {
    if (!mounted) return;
    setState(() {
      _device = widget.notifier!.value;
    });
  }

  Future<void> _editLocation() async {
    if (widget.onEditLocation == null) return;
    final updated = await widget.onEditLocation!.call();
    if (!mounted || updated == null) return;
    setState(() {
      _location = updated;
    });
  }

  void _confirmDelete() {
    final isRemoved = _device.isRemoved;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Row(children: [
          Icon(isRemoved ? Icons.remove_circle_outline : Icons.delete_outline,
              color: Colors.red),
          const SizedBox(width: 8),
          Text(isRemoved ? '移除信箱' : '删除信箱'),
        ]),
        content: Text(isRemoved
            ? '${_device.mailboxNumber} 已从平台移除，确定从列表中清除吗？'
            : '确定要从列表中移除 ${_device.mailboxNumber} 吗？\n该信箱仍保留在平台上，可稍后重新添加。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              widget.onDelete?.call();
              Navigator.pop(context);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: Text(isRemoved ? '确认移除' : '确认删除'),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(String title, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(title, style: const TextStyle(color: Colors.black87)),
          SelectableText(value,
              style: TextStyle(
                  fontFamily: 'RobotoMono',
                  color: valueColor ?? Colors.black87,
                  fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(_device.mailboxNumber),
          backgroundColor: Colors.indigo[700],
          actions: [
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.white),
              tooltip: '删除信箱',
              onPressed: _confirmDelete,
            ),
          ]),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                  colors: [Colors.indigo.shade700, Colors.blue.shade400]),
              borderRadius: BorderRadius.circular(12),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withOpacity(0.08),
                    blurRadius: 6,
                    offset: const Offset(0, 3))
              ],
            ),
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.mail_outline,
                      size: 36, color: Colors.white)),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(
                        _device.deviceName.isNotEmpty
                            ? _device.deviceName
                            : '设备 ${_device.deviceId}',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    Row(children: [
                      Text('${_device.mailCount}',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 28,
                              fontWeight: FontWeight.w900)),
                      const SizedBox(width: 8),
                      const Text('封',
                          style: TextStyle(color: Colors.white70, fontSize: 14))
                    ])
                  ])),
            ]),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.grey[200]!),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withOpacity(0.04),
                    blurRadius: 4,
                    offset: const Offset(0, 2))
              ],
            ),
            child: Row(
              children: [
                const Icon(Icons.location_on, size: 18, color: Colors.indigo),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _location.isNotEmpty ? _location : '信箱位置',
                    style: TextStyle(
                        color: _location.isNotEmpty
                            ? Colors.black87
                            : Colors.grey[500],
                        fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: _editLocation,
                  child: const Text('编辑'),
                ),
              ],
            ),
          ),
          Card(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
              elevation: 1,
              child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('状态详情',
                            style: TextStyle(
                                fontSize: 14, fontWeight: FontWeight.bold)),
                        const Divider(),
                        _buildRow('信件投递', _device.mailDelivery,
                            valueColor: _device.mailDelivery == '有'
                                ? Colors.green
                                : Colors.grey),
                        _buildRow('门状态', _device.doorStatus,
                            valueColor: _device.doorStatus == '开'
                                ? Colors.red
                                : Colors.green),
                        _buildRow('电池电压(V)', '${_device.batteryVoltage}V',
                            valueColor:
                                double.tryParse(_device.batteryVoltage) !=
                                            null &&
                                        double.parse(_device.batteryVoltage) <
                                            3.0
                                    ? Colors.red
                                    : Colors.green),
                        _buildRow('电量低告警', _device.lowBatteryAlarm,
                            valueColor: _device.lowBatteryAlarm == '有'
                                ? Colors.red
                                : Colors.green),
                        _buildRow('超时超量告警', _device.timeoutOverloadAlarm,
                            valueColor: _device.timeoutOverloadAlarm == '有'
                                ? Colors.red
                                : Colors.green),
                        _buildRow('最后上报时间', _device.lastReportTime),
                      ]))),
          const SizedBox(height: 12),
          const Text('更多信息',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: Colors.grey[50],
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey[200]!)),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText('设备ID: ${_device.deviceId}',
                        style: const TextStyle(color: Colors.black54)),
                    const SizedBox(height: 6),
                    SelectableText('上次上报原始时间戳: ${_device.lastTs ?? '无'}',
                        style: const TextStyle(color: Colors.black54))
                  ])),
          if (_device.isRemoved) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red[50],
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.red[200]!)),
              child: Row(children: [
                const Icon(Icons.warning_amber_rounded, color: Colors.red, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('该信箱已从平台移除',
                    style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
              ])),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _confirmDelete,
              icon: Icon(_device.isRemoved ? Icons.remove_circle_outline : Icons.delete_outline),
              label: Text(_device.isRemoved ? '移除此信箱' : '删除此信箱'),
              style: ElevatedButton.styleFrom(
                backgroundColor: _device.isRemoved ? Colors.red : Colors.red[400],
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ]),
      ),
    );
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '智能信访箱',
      theme: ThemeData(
        primarySwatch: Colors.blue,
        scaffoldBackgroundColor: Colors.grey[50],
        appBarTheme: const AppBarTheme(
            backgroundColor: Colors.blue, foregroundColor: Colors.white),
      ),
      home: const LoginPage(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _isLoading = false;
  String _errorMessage = '';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('智能信访箱')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(height: 60),
            const Icon(Icons.mail_outline, size: 80, color: Colors.blue),
            const SizedBox(height: 30),
            const Text('智能信访箱管理系统',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 30),
            Container(
              decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(
                        color: Colors.grey.withOpacity(0.2),
                        spreadRadius: 2,
                        blurRadius: 5,
                        offset: Offset(0, 3))
                  ]),
              child: Padding(
                padding: const EdgeInsets.all(20.0),
                child: Column(children: [
                  TextField(
                      controller: _usernameController,
                      decoration: const InputDecoration(
                          labelText: '用户名',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.person),
                          hintText: '请输入用户名')),
                  const SizedBox(height: 20),
                  TextField(
                      controller: _passwordController,
                      obscureText: true,
                      decoration: const InputDecoration(
                          labelText: '密码',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.lock),
                          hintText: '请输入密码')),
                  const SizedBox(height: 20),
                  if (_errorMessage.isNotEmpty)
                    Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                            color: Colors.red[50],
                            borderRadius: BorderRadius.circular(5)),
                        child: Text(_errorMessage,
                            style: const TextStyle(color: Colors.red))),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      onPressed: _isLoading ? null : _login,
                      style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.blue,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8))),
                      child: _isLoading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor:
                                      AlwaysStoppedAnimation(Colors.white)))
                          : const Text('登录',
                              style:
                                  TextStyle(fontSize: 16, color: Colors.white)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton(
                      onPressed: () {
                        _usernameController.text = 'zuhu-f';
                        _passwordController.text = 'Glink2011.';
                      },
                      child: const Text('使用测试账号')),
                ]),
              ),
            ),
            const SizedBox(height: 60),
          ],
        ),
      ),
    );
  }

  Future<void> _login() async {
    if (_usernameController.text.isEmpty || _passwordController.text.isEmpty) {
      setState(() {
        _errorMessage = '请输入用户名和密码';
      });
      return;
    }
    setState(() {
      _isLoading = true;
      _errorMessage = '';
    });
    try {
      final response = await http
          .post(Uri.parse('https://iot.glink-zk.com/api/auth/login'),
              headers: {'Content-Type': 'application/json'},
              body: json.encode({
                'username': _usernameController.text,
                'password': _passwordController.text
              }))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final token = data['token'];

        // 保存凭据到 AuthManager 以支持 token 自动刷新
        AuthManager().setCredentials(
            _usernameController.text, _passwordController.text);
        AuthManager().setToken(token);

        // 保存凭据到 SharedPreferences 供后台服务使用
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('auth_username', _usernameController.text);
        await prefs.setString('auth_password', _passwordController.text);

        // 启动后台监控服务
        final bgService = FlutterBackgroundService();
        await bgService.startService();
        bgService.invoke('start_monitor');

        if (!mounted) return;
        Navigator.pushReplacement(
            context,
            MaterialPageRoute(
                builder: (context) =>
                    const HomePage()));
      } else {
        setState(() {
          _errorMessage = '登录失败: ${response.statusCode}';
          _isLoading = false;
        });
      }
    } catch (e) {
      setState(() {
        _errorMessage = '网络错误: $e';
        _isLoading = false;
      });
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }
}

class DeviceInfo {
  String deviceId;
  String deviceName;
  Map<String, dynamic>? telemetry;
  int? lastTs;
  bool isRemoved;

  DeviceInfo(
      {required this.deviceId,
      required this.deviceName,
      this.telemetry,
      this.lastTs,
      this.isRemoved = false});

  factory DeviceInfo.fromJson(Map<String, dynamic> json) {
    // 兼容 ThingsKit（id为字符串, tbDeviceId）和 ThingsBoard（id.id）
    String deviceId = '';
    if (json['tbDeviceId'] is String && (json['tbDeviceId'] as String).isNotEmpty) {
      deviceId = json['tbDeviceId'];
    } else if (json['id'] is String) {
      deviceId = json['id'];
    } else if (json['id'] is Map) {
      deviceId = json['id']['id'] ?? '';
    }
    // ThingsKit 用 alias 作为显示名称，fallback 到 name
    final deviceName = (json['alias'] as String?)?.isNotEmpty == true
        ? json['alias']
        : (json['name'] ?? '');
    return DeviceInfo(deviceId: deviceId, deviceName: deviceName);
  }

  String get mailboxNumber {
    if (telemetry != null) {
      final keys = ['imeiLast4', 'imeilast4', 'IMEILast4', 'IMEILAST4'];
      for (final key in keys) {
        if (telemetry!.containsKey(key) && telemetry![key] != null) {
          final value = telemetry![key];
          final formatted = value.toString().padLeft(4, '0');
          return '信箱${formatted}#';
        }
      }
    }
    final suffix = deviceId.length >= 4
        ? deviceId.substring(deviceId.length - 4)
        : deviceId;
    return '信箱${suffix}#';
  }

  String get mailCount {
    if (telemetry != null) {
      final keys = ['mailNum', 'mailnum', 'MAILNUM', 'mailCount', 'mail_count'];
      for (final k in keys) {
        if (telemetry!.containsKey(k) && telemetry![k] != null)
          return telemetry![k].toString();
      }
    }
    return '0';
  }

  String get mailDelivery {
    if (telemetry != null) {
      final keys = ['In1', 'IN1', 'in1', 'mailDelivery', 'mail_delivery'];
      for (final k in keys) {
        if (telemetry!.containsKey(k) && telemetry![k] != null) {
          final v = telemetry![k];
          if (v == 1 || v == '1' || v == true) return '有';
          if (v == 0 || v == '0' || v == false) return '无';
        }
      }
    }
    return '未知';
  }

  String get doorStatus {
    if (telemetry != null) {
      final keys = ['In2', 'IN2', 'in2', 'doorStatus', 'door_status'];
      for (final k in keys) {
        if (telemetry!.containsKey(k) && telemetry![k] != null) {
          final v = telemetry![k];
          if (v == 1 || v == '1' || v == true) return '开';
          if (v == 0 || v == '0' || v == false) return '关';
        }
      }
    }
    return '未知';
  }

  String get batteryVoltage {
    if (telemetry != null) {
      final keys = ['vbat', 'VBAT', 'battery', 'BATTERY'];
      for (final k in keys) {
        if (telemetry!.containsKey(k) && telemetry![k] != null) {
          final value = telemetry![k];
          if (value is num) return (value / 1000).toStringAsFixed(2);
          if (value is String) {
            final n = double.tryParse(value);
            if (n != null) return (n / 1000).toStringAsFixed(2);
          }
        }
      }
    }
    return '0.00';
  }

  String get lowBatteryAlarm {
    if (telemetry != null) {
      final keys = ['vbatAlarm', 'vbat_alarm', 'lowBattery', 'low_battery'];
      for (final k in keys) {
        if (telemetry!.containsKey(k) && telemetry![k] != null) {
          final v = telemetry![k];
          if (v == 1 || v == '1' || v == true) return '有';
          if (v == 0 || v == '0' || v == false) return '无';
        }
      }
    }
    return '无';
  }

  String get timeoutOverloadAlarm {
    if (telemetry != null) {
      final keys = ['timeAlarm', 'time_alarm', 'timeoutAlarm', 'timeout_alarm'];
      for (final k in keys) {
        if (telemetry!.containsKey(k) && telemetry![k] != null) {
          final v = telemetry![k];
          if (v == 1 || v == '1' || v == true) return '有';
          if (v == 0 || v == '0' || v == false) return '无';
        }
      }
    }
    return '无';
  }

  String get lastReportTime {
    if (lastTs == null || lastTs! <= 0) return '未知';
    final date = DateTime.fromMillisecondsSinceEpoch(lastTs!);
    return DateFormat('yyyy-MM-dd HH:mm:ss').format(date);
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final _auth = AuthManager();
  late Timer _syncTimer;
  late Timer _tokenTimer;
  late Timer _pollTimer; // HTTP 轮询兜底 Timer
  final Map<String, ValueNotifier<DeviceInfo>> _deviceNotifiers = {};
  String _latestReportTime = '未知';
  List<DeviceInfo> _devices = [];
  bool _isLoading = true;
  bool _isRefreshing = false;
  // 平台设备同步
  Set<String> _platformDeviceIds = {};
  List<DeviceInfo> _availableNewDevices = [];
  // 通知服务
  final NotificationService _notif = NotificationService();
  // 每个信箱的未读消息计数（在信箱名旁显示红点）
  final Map<String, int> _deviceUnreadCounts = {};
  // 记录每个设备上一次的遥测值，用于变化检测
  final Map<String, Map<String, dynamic>> _prevTelemetry = {};
  // 每个信箱的用户自定义位置
  final Map<String, String> _mailboxLocations = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initNotifications();
    _listenBackgroundService();
    _loadBadgeCount(); // 恢复持久化的角标计数（后台服务累积的）
    _loadData();
    _loadDeviceUnreadCounts(); // 恢复每设备未读数
    _loadMailboxLocations(); // 恢复每设备位置
    _ensureBackgroundServiceRunning(); // 如果用户已登陆但服务被杀死，重启后台服务
    // 每30秒同步平台设备列表，检测新增/移除
    _syncTimer = Timer.periodic(
        const Duration(seconds: 30), (_) => _syncPlatformDevices());
    // 每15秒 HTTP 轮询遥测数据 —— 兜底方案，当后台服务 IPC 不可靠时保证 UI 更新
    _pollTimer = Timer.periodic(
        const Duration(seconds: 15), (_) => _pollTelemetry());
    // 每12小时主动刷新token，减少频繁请求但保持长期登录
    _tokenTimer = Timer.periodic(
      const Duration(hours: 12), (_) => _proactiveTokenRefresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _syncTimer.cancel();
    _pollTimer.cancel();
    _tokenTimer.cancel();
    super.dispose();
  }

  Future<void> _initNotifications() async {
    await _notif.init();
    // Android 13+ 请求通知权限
    if (Platform.isAndroid) {
      final status = await Permission.notification.status;
      if (!status.isGranted) {
        await Permission.notification.request();
      }
      // 请求忽略电池优化 —— 防止 MIUI/HyperOS/华为/Vivo 杀死后台服务
      final batteryStatus = await Permission.ignoreBatteryOptimizations.status;
      if (!batteryStatus.isGranted) {
        await Permission.ignoreBatteryOptimizations.request();
      }
    }
    // iOS: 明确请求通知权限（含角标权限）
    if (Platform.isIOS) {
      final status = await Permission.notification.status;
      if (!status.isGranted) {
        await Permission.notification.request();
      }
      // 额外：通过 flutter_local_notifications 申请角标权限
      final iosPlugin = _notif.plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      await iosPlugin?.requestPermissions(
        alert: true,
        badge: true,
        sound: true,
      );
    }
  }

  /// 启动时清除角标 —— 打开 App 即视为"已阅读"，角标归零
  /// 后台服务在 App 不可见时继续累积 badgeCount
  Future<void> _loadBadgeCount() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('badge_count', 0);
    try {
      BadgeHelper.removeBadge();
      FlutterBackgroundService().invoke('clearBadge');
    } catch (_) {}
  }

  /// 恢复持久化的信箱位置
  Future<void> _loadMailboxLocations() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('mailbox_locations');
    if (raw == null || raw.isEmpty) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      if (mounted) {
        setState(() {
          _mailboxLocations.clear();
          map.forEach((k, v) => _mailboxLocations[k] = v.toString());
        });
      }
    } catch (_) {}
  }

  Future<void> _saveMailboxLocations() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('mailbox_locations', jsonEncode(_mailboxLocations));
  }

  /// 弹出编辑信箱位置对话框
  Future<String?> _editMailboxLocation(DeviceInfo device) async {
    final controller = TextEditingController(
        text: _mailboxLocations[device.deviceId] ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('编辑 ${device.mailboxNumber} 位置'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '例：3号楼1单元101',
            border: OutlineInputBorder(),
          ),
          maxLength: 30,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result != null) {
      setState(() {
        if (result.isEmpty) {
          _mailboxLocations.remove(device.deviceId);
        } else {
          _mailboxLocations[device.deviceId] = result;
        }
      });
      await _saveMailboxLocations();
    }
    return result;
  }

  /// 恢复持久化的每设备未读计数
  Future<void> _loadDeviceUnreadCounts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('device_unread_counts');
    if (raw == null || raw.isEmpty) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      if (mounted) {
        setState(() {
          _deviceUnreadCounts.clear();
          map.forEach((k, v) => _deviceUnreadCounts[k] = (v as num).toInt());
        });
      }
    } catch (_) {}
  }

  /// 持久化每设备未读计数
  Future<void> _saveDeviceUnreadCounts() async {
    final prefs = await SharedPreferences.getInstance();
    prefs.setString(
        'device_unread_counts', jsonEncode(Map<String, int>.from(_deviceUnreadCounts)));
  }

  /// 确保后台服务正在运行（App 重启后若用户已登陆则自动重启服务）
  Future<void> _ensureBackgroundServiceRunning() async {
    if (_auth.token.isEmpty) return;
    try {
      final bgService = FlutterBackgroundService();
      final isRunning = await bgService.isRunning();
      if (!isRunning) {
        print('[BG] 后台服务未运行，重新启动...');
        await bgService.startService();
        bgService.invoke('start_monitor');
      } else {
        print('[BG] 后台服务已在运行');
      }
    } catch (e) {
      print('[BG] 检查/重启服务失败: $e');
    }
  }

  /// 监听后台服务发来的通知和遥测更新
  void _listenBackgroundService() {
    final bgService = FlutterBackgroundService();

    // 后台服务发来通知事件 → 更新设备未读红点 + 前台显示横幅
    bgService.on('notification').listen((event) {
      if (event == null || !mounted) return;
      final title = event['title'] as String? ?? '';
      final body  = event['body']  as String? ?? '';
      final deviceId = event['deviceId'] as String? ?? '';
      // 始终更新设备未读计数（后台服务是唯一事件源）
      if (deviceId.isNotEmpty) {
        setState(() {
          _deviceUnreadCounts[deviceId] = (_deviceUnreadCounts[deviceId] ?? 0) + 1;
        });
        _saveDeviceUnreadCounts();
      }
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Row(children: [
            const Icon(Icons.notifications_active, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(
                    fontWeight: FontWeight.bold, fontSize: 14)),
                if (body.isNotEmpty)
                  Text(body, style: const TextStyle(fontSize: 12)),
              ],
            )),
          ]),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          backgroundColor: Colors.blueGrey.shade800,
          margin: const EdgeInsets.only(top: 8, left: 12, right: 12, bottom: 8),
        ));
      }
    });

    // 后台服务请求更新角标数字（后台服务是唯一计数源）
    bgService.on('updateBadge').listen((event) {
      if (event == null) return;
      final count = event['count'] as int? ?? 0;
      // 直接同步：后台服务的 badgeCount 是权威値
      if (count > 0) {
        BadgeHelper.updateBadgeCount(count);
        SharedPreferences.getInstance().then((p) => p.setInt('badge_count', count));
      } else {
        BadgeHelper.removeBadge();
        SharedPreferences.getInstance().then((p) => p.setInt('badge_count', 0));
      }
      print('[Badge] 后台同步角标: $count');
    });

    // 后台服务请求清除角标
    bgService.on('removeBadge').listen((_) {
      BadgeHelper.removeBadge();
    });

    // 后台服务发来遥测更新 → 前台刷新 UI（不做变化检测，避免重复触发通知）
    bgService.on('telemetry').listen((event) {
      if (event == null) return;
      final deviceId = event['deviceId'] as String?;
      final data = event['data'] as Map<String, dynamic>?;
      final ts = event['ts'] as int?;
      if (deviceId != null && data != null) {
        // 直接更新 UI 数据，跳过变化检测（后台服务已处理通知）
        _applyDeviceUpdateUIOnly(deviceId, data, lastTs: ts);
      }
    });
  }

  /// 定时主动刷新 token，防止前台长时间运行时 token 悄悄过期
  Future<void> _proactiveTokenRefresh() async {
    print('定时 token 刷新检查...');
    if (_auth.isTokenExpiringSoon) {
      final ok = await _auth.refreshToken();
      if (ok) {
        print('定时刷新成功');
      } else {
        _forceRelogin('登录已过期，请重新登录');
      }
    }
  }

  /// App 生命周期监听：从后台恢复时清除角标并检查 token
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      print('App 从后台恢复, 清除角标并检查 token...');
      // 清除角标：取消所有通知 + 通知后台服务重置计数
      SharedPreferences.getInstance().then((p) => p.setInt('badge_count', 0));
      try {
        _notif.cancelAll();
        BadgeHelper.removeBadge();
        FlutterBackgroundService().invoke('clearBadge');
      } catch (_) {}
      _onAppResumed();
    }
  }

  Future<void> _onAppResumed() async {
    if (_auth.isTokenExpiringSoon) {
      print('Token 即将过期，刷新中...');
      final ok = await _auth.refreshToken();
      if (ok) {
        _isRefreshing = false;
        _loadData();
      } else {
        _forceRelogin('登录已过期，请重新登录');
      }
    }
  }

  void _forceRelogin(String message) {
    if (!mounted) return;
    _auth.clear();
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (route) => false,
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _loadData() async {
    if (_isRefreshing) return;
    setState(() {
      _isRefreshing = true;
      _isLoading = true;
    });
    try {
      // ThingsKit 平台用户获取设备列表接口（自动根据登录用户过滤）
      const deviceUrl = 'https://iot.glink-zk.com/api/yt/device?page=1&pageSize=100';
      print('设备列表接口: $deviceUrl');
      final deviceResponse = await _auth.authPost(
          Uri.parse(deviceUrl));
      if (deviceResponse.statusCode == 401) {
        _forceRelogin('登录已过期，请重新登录');
        return;
      }
      if (deviceResponse.statusCode == 200) {
        final deviceData = json.decode(deviceResponse.body);
        print('设备列表响应: $deviceData');
        // ThingsKit 返回 {"total": N, "items": [...]}，兼容 ThingsBoard {"data": [...]}
        final rawList = (deviceData['items'] ?? deviceData['data']) as List?;
        if (rawList == null || rawList.isEmpty) {
          print('设备列表为空');
          setState(() { _isLoading = false; _isRefreshing = false; });
          return;
        }
        final devices = rawList.map((e) => DeviceInfo.fromJson(e)).toList();
        _platformDeviceIds = devices.map((d) => d.deviceId).toSet();
        final List<DeviceInfo> list = [];
        for (final d in devices) {
          final refreshed = await _fetchDeviceTelemetry(d);
          if (refreshed.mailboxNumber.isNotEmpty) list.add(refreshed);
        }
        list.sort(_sortDevices);
        setState(() {
          _devices = list;
          _availableNewDevices = [];
          for (final d in list) {
            _deviceNotifiers.putIfAbsent(d.deviceId, () => ValueNotifier(d)).value = d;
          }
          _latestReportTime = _computeLatestReportTime(_devices);
          _isLoading = false;
          _isRefreshing = false;
        });
      } else {
        setState(() {
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    } catch (e) {
      print('加载设备失败: $e');
      setState(() {
        _isLoading = false;
        _isRefreshing = false;
      });
    }
  }

  String _computeLatestReportTime(List<DeviceInfo> devices) {
    int? maxTs;
    for (final d in devices) {
      final ts = d.lastTs;
      if (ts != null && ts > 0) {
        maxTs = (maxTs == null || ts > maxTs) ? ts : maxTs;
      }
    }
    if (maxTs == null) return '未知';
    return DateFormat('yyyy-MM-dd HH:mm:ss')
        .format(DateTime.fromMillisecondsSinceEpoch(maxTs));
  }

  /// 仅更新 UI 数据，不做变化检测（用于后台服务发来的遥测事件）
  void _applyDeviceUpdateUIOnly(String id, Map<String, dynamic> flat,
      {int? lastTs}) {
    if (flat.isEmpty) return;
    // 更新缓存（不触发通知）
    final prev = _prevTelemetry[id] ?? {};
    _prevTelemetry[id] = {...prev, ...flat};
    // 更新 UI
    setState(() {
      _devices = _devices.map((d) {
        if (d.deviceId != id) return d;
        final mergedTele = {...?d.telemetry, ...flat};
        final updatedLastTs = (lastTs != null &&
                (d.lastTs == null || lastTs > d.lastTs!))
            ? lastTs
            : d.lastTs;
        final updated = DeviceInfo(
            deviceId: d.deviceId,
            deviceName: d.deviceName,
            telemetry: mergedTele,
            lastTs: updatedLastTs,
            isRemoved: d.isRemoved);
        final notifier = _deviceNotifiers.putIfAbsent(id, () => ValueNotifier(updated));
        notifier.value = updated;
        return updated;
      }).toList();
      _latestReportTime = _computeLatestReportTime(_devices);
    });
  }

  // _checkTrigger / _checkMailNumIncrease / _fireNotification 已移除
  // 所有事件检测与通知统一由 background_service.dart 处理

  /// HTTP 轮询兜底：定时从服务器拉取每个设备的最新遥测
  /// 当后台服务 IPC 不可靠时（Samsung/Huawei/Vivo/HyperOS），保证 UI 数据刷新 + 红点更新
  bool _isPolling = false;
  Future<void> _pollTelemetry() async {
    if (_isPolling || _devices.isEmpty || !_auth.hasToken) return;
    _isPolling = true;
    try {
      for (final device in _devices) {
        if (!mounted) break;
        try {
          final resp = await _auth.authGet(
              Uri.parse(
                  'https://iot.glink-zk.com/api/plugins/telemetry/DEVICE/${device.deviceId}/values/timeseries'),
              timeout: const Duration(seconds: 5));
          if (resp.statusCode == 200) {
            final telemetryData = json.decode(resp.body) as Map<String, dynamic>;
            final Map<String, dynamic> flat = {};
            int? maxTs;
            telemetryData.forEach((key, value) {
              if (value is List && value.isNotEmpty) {
                final first = value[0];
                if (first is Map<String, dynamic>) {
                  final val = first['value'];
                  final ts = first['ts'] as int?;
                  if (val != null) flat[key] = val;
                  if (ts != null && (maxTs == null || ts > maxTs!)) {
                    maxTs = ts;
                  }
                }
              }
            });
            if (flat.isEmpty) continue;

            // 检测 mailNum 是否增加 —— 用于更新红点
            final prev = _prevTelemetry[device.deviceId] ?? {};
            const mailNumKeys = ['mailNum', 'mailnum', 'MAILNUM', 'mailCount', 'mail_count'];
            for (final k in mailNumKeys) {
              if (!flat.containsKey(k)) continue;
              final newNum = int.tryParse(flat[k]?.toString() ?? '');
              final oldNum = int.tryParse(prev[k]?.toString() ?? '');
              if (newNum != null && oldNum != null && newNum > oldNum) {
                // mailNum 增加了，但角标/通知由后台服务负责
                // 这里只更新前台红点（防止 IPC 丢失导致红点不出现）
                if (mounted) {
                  setState(() {
                    _deviceUnreadCounts[device.deviceId] =
                        (_deviceUnreadCounts[device.deviceId] ?? 0) + (newNum - oldNum);
                  });
                  _saveDeviceUnreadCounts();
                  print('[Poll] mailNum 增加: device=${device.deviceId}, $oldNum→$newNum, 已更新红点');
                }
              }
              break;
            }

            // 更新 UI 数据
            _applyDeviceUpdateUIOnly(device.deviceId, flat, lastTs: maxTs);
          }
        } catch (e) {
          // 单个设备失败不影响其他设备
          print('[Poll] 设备 ${device.deviceId} 拉取失败: $e');
        }
      }
    } finally {
      _isPolling = false;
    }
  }

  Future<DeviceInfo> _fetchDeviceTelemetry(DeviceInfo device) async {
    try {
      final telemetryResponse = await _auth.authGet(
          Uri.parse(
              'https://iot.glink-zk.com/api/plugins/telemetry/DEVICE/${device.deviceId}/values/timeseries'),
          timeout: const Duration(seconds: 5));
      if (telemetryResponse.statusCode == 200) {
        final telemetryData =
            json.decode(telemetryResponse.body) as Map<String, dynamic>;
        final Map<String, dynamic> telemetry = {};
        int maxTs = 0;
        telemetryData.forEach((key, value) {
          if (value is List && value.isNotEmpty) {
            final first = value[0];
            if (first is Map<String, dynamic>) {
              final ts = first['ts'] as int?;
              final val = first['value'];
              if (ts != null && ts > maxTs) maxTs = ts;
              if (val != null) telemetry[key] = val;
            }
          }
        });
        return DeviceInfo(
            deviceId: device.deviceId,
            deviceName: device.deviceName,
            telemetry: telemetry,
            lastTs: maxTs > 0 ? maxTs : device.lastTs);
      }
    } catch (e) {
      print('刷新设备失败: $e');
    }
    return device;
  }

  static int _sortDevices(DeviceInfo a, DeviceInfo b) {
    final na = int.tryParse(a.mailboxNumber.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    final nb = int.tryParse(b.mailboxNumber.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    return na.compareTo(nb);
  }

  /// 定期同步平台设备列表，检测新增/移除
  Future<void> _syncPlatformDevices() async {
    try {
      const deviceUrl = 'https://iot.glink-zk.com/api/yt/device?page=1&pageSize=100';
      final deviceResponse = await _auth.authPost(
          Uri.parse(deviceUrl));
      if (deviceResponse.statusCode == 401) {
        _forceRelogin('登录已过期，请重新登录');
        return;
      }
      if (deviceResponse.statusCode == 200) {
        final deviceData = json.decode(deviceResponse.body);
        final rawList = (deviceData['items'] ?? deviceData['data']) as List?;
        if (rawList == null) return;

        final platformDevices = rawList
            .map((e) => DeviceInfo.fromJson(e as Map<String, dynamic>))
            .toList();
        _platformDeviceIds = platformDevices.map((d) => d.deviceId).toSet();

        final localIds = _devices.map((d) => d.deviceId).toSet();

        // 检测新设备（在平台但不在本地列表）
        final newDevices = <DeviceInfo>[];
        for (final pd in platformDevices) {
          if (!localIds.contains(pd.deviceId)) {
            final refreshed = await _fetchDeviceTelemetry(pd);
            newDevices.add(refreshed);
          }
        }

        setState(() {
          // 标记已从平台移除的设备
          for (var d in _devices) {
            final wasRemoved = d.isRemoved;
            d.isRemoved = !_platformDeviceIds.contains(d.deviceId);
            if (d.isRemoved != wasRemoved) {
              final notifier = _deviceNotifiers[d.deviceId];
              if (notifier != null) {
                notifier.value = DeviceInfo(
                  deviceId: d.deviceId,
                  deviceName: d.deviceName,
                  telemetry: d.telemetry,
                  lastTs: d.lastTs,
                  isRemoved: d.isRemoved,
                );
              }
            }
          }
          _availableNewDevices = newDevices;
        });

        // 如果有新设备可添加，订阅它们 (预备WS)
        if (newDevices.isNotEmpty) {
          print('发现 ${newDevices.length} 个新设备可添加');
        }
      }
    } catch (e) {
      print('同步平台设备失败: $e');
    }
  }

  void _deleteDevice(String deviceId) {
    setState(() {
      _devices.removeWhere((d) => d.deviceId == deviceId);
      _deviceNotifiers.remove(deviceId);
    });
    // 触发一次同步，让被删设备出现在"可添加"列表中
    _syncPlatformDevices();
  }

  void _showAddDeviceDialog() {
    if (_availableNewDevices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('暂无新设备可添加'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final selected = <String>{};
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Row(children: [
            Icon(Icons.add_circle_outline, color: Colors.indigo[700]),
            const SizedBox(width: 8),
            const Text('添加信箱'),
          ]),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('发现 ${_availableNewDevices.length} 个新设备',
                    style: TextStyle(color: Colors.grey[600], fontSize: 13)),
                const SizedBox(height: 8),
                Row(children: [
                  TextButton.icon(
                    onPressed: () {
                      setDialogState(() {
                        if (selected.length == _availableNewDevices.length) {
                          selected.clear();
                        } else {
                          selected.addAll(
                              _availableNewDevices.map((d) => d.deviceId));
                        }
                      });
                    },
                    icon: Icon(
                      selected.length == _availableNewDevices.length
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                      size: 20,
                      color: Colors.indigo[700],
                    ),
                    label: Text(
                      selected.length == _availableNewDevices.length
                          ? '取消全选'
                          : '全选',
                      style: TextStyle(color: Colors.indigo[700]),
                    ),
                  ),
                ]),
                const Divider(),
                ConstrainedBox(
                  constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(ctx).size.height * 0.4),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _availableNewDevices.length,
                    itemBuilder: (c, i) {
                      final d = _availableNewDevices[i];
                      final isSelected = selected.contains(d.deviceId);
                      return ListTile(
                        leading: Icon(
                          isSelected
                              ? Icons.check_box
                              : Icons.check_box_outline_blank,
                          color: Colors.indigo[700],
                        ),
                        title: Text(d.mailboxNumber,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text(
                            d.deviceName.isNotEmpty
                                ? d.deviceName
                                : d.deviceId,
                            style: TextStyle(
                                fontSize: 12, color: Colors.grey[600])),
                        onTap: () {
                          setDialogState(() {
                            if (isSelected) {
                              selected.remove(d.deviceId);
                            } else {
                              selected.add(d.deviceId);
                            }
                          });
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            ElevatedButton(
              onPressed: selected.isEmpty
                  ? null
                  : () {
                      Navigator.pop(ctx);
                      _addSelectedDevices(selected);
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.indigo[700],
                foregroundColor: Colors.white,
              ),
              child: Text('添加 (${selected.length})'),
            ),
          ],
        ),
      ),
    );
  }

  void _addSelectedDevices(Set<String> selectedIds) {
    setState(() {
      final toAdd = _availableNewDevices
          .where((d) => selectedIds.contains(d.deviceId))
          .toList();
      _devices.addAll(toAdd);
      _devices.sort(_sortDevices);
      _availableNewDevices
          .removeWhere((d) => selectedIds.contains(d.deviceId));
      for (final d in toAdd) {
        _deviceNotifiers
            .putIfAbsent(d.deviceId, () => ValueNotifier(d))
            .value = d;
      }
      _latestReportTime = _computeLatestReportTime(_devices);
    });
  }

  Future<void> _openMailbox(DeviceInfo device) async {
    if (!mounted) return;
    showDialog(
        context: context,
        barrierDismissible: false,
        builder: (c) => const Center(child: CircularProgressIndicator()));
    final refreshed = await _fetchDeviceTelemetry(device);
    final notifier = _deviceNotifiers.putIfAbsent(
      device.deviceId, () => ValueNotifier(refreshed));
    notifier.value = refreshed;
    if (!mounted) return;
    Navigator.of(context).pop();
    // 进入信箱详情页，等待返回后再清除未读红点
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (c) =>
          MailboxDetailPage(
            device: refreshed,
            notifier: notifier,
            onDelete: () => _deleteDevice(device.deviceId),
            location: _mailboxLocations[device.deviceId] ?? '',
            onEditLocation: () => _editMailboxLocation(device))));
    // 从信箱详情页返回后，清除该设备未读计数
    if ((_deviceUnreadCounts[device.deviceId] ?? 0) > 0 && mounted) {
      setState(() { _deviceUnreadCounts[device.deviceId] = 0; });
      _saveDeviceUnreadCounts();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          Container(
              width: 35,
              height: 35,
              child: Image.asset('glogo.png',
                  errorBuilder: (context, error, stackTrace) =>
                      const Icon(Icons.mail, color: Colors.white, size: 28))),
          const SizedBox(width: 8),
          const Text('捷联智控', style: TextStyle(fontSize: 18)),
          const Spacer(),
          Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
              const Text('最新上报',
                style: TextStyle(fontSize: 10, color: Colors.white70)),
              Text(_latestReportTime,
                style: const TextStyle(
                  fontSize: 12, fontWeight: FontWeight.bold))
              ])
        ]),
      ),
      body: Container(
        color: Colors.grey[50],
        child: Column(children: [
          Container(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
              decoration: BoxDecoration(color: Colors.white, boxShadow: [
                BoxShadow(
                    color: Colors.grey.withOpacity(0.1),
                    blurRadius: 2,
                    offset: const Offset(0, 1))
              ]),
              child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('智能信访箱',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.blue))
                  ])),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _devices.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.warning,
                                size: 50, color: Colors.orange),
                            const SizedBox(height: 20),
                            const Text('暂无设备数据'),
                          ],
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        child: ListView.builder(
                          itemCount: _devices.length,
                          itemBuilder: (context, index) {
                            final d = _devices[index];
                            return Card(
                              margin: const EdgeInsets.symmetric(vertical: 8),
                              elevation: 2,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10)),
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(
                                    18, 14, 12, 14),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      Colors.indigo.withOpacity(0.06),
                                      Colors.blue.withOpacity(0.015)
                                    ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(children: [
                                            Text(d.mailboxNumber,
                                                style: const TextStyle(
                                                    fontSize: 16,
                                                    fontWeight: FontWeight.bold,
                                                    color: Colors.black87)),
                                            // 未读消息红点（纯实心圆，无数字）
                                            if ((_deviceUnreadCounts[d.deviceId] ?? 0) > 0) ...[  
                                              const SizedBox(width: 6),
                                              Container(
                                                width: 10,
                                                height: 10,
                                                decoration: const BoxDecoration(
                                                  color: Colors.red,
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                            ],
                                            if (d.isRemoved) ...[
                                              const SizedBox(width: 8),
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                    horizontal: 6, vertical: 2),
                                                decoration: BoxDecoration(
                                                    color: Colors.red,
                                                    borderRadius:
                                                        BorderRadius.circular(4)),
                                                child: const Text('已移除',
                                                    style: TextStyle(
                                                        color: Colors.white,
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.bold)),
                                              ),
                                            ],
                                          ]),
                                          const SizedBox(height: 8),
                                          // 信件数 + 编辑位置按钮 + 位置文字
                                          Container(
                                            margin: const EdgeInsets.only(right: 16),
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                            decoration: BoxDecoration(
                                              color: Colors.indigo.withOpacity(0.06),
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.center,
                                            children: [
                                              Text(d.mailCount,
                                                  style: const TextStyle(
                                                      fontSize: 20,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: Colors.indigo)),
                                              const SizedBox(width: 4),
                                              const Text('封',
                                                  style: TextStyle(
                                                      fontSize: 16,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: Colors.black54)),
                                              const SizedBox(width: 6),
                                              Flexible(
                                                child: Text(
                                                  _mailboxLocations[d.deviceId]?.isNotEmpty == true
                                                      ? _mailboxLocations[d.deviceId]!
                                                      : '信箱位置',
                                                  style: TextStyle(
                                                    fontSize: 16,
                                                    color: _mailboxLocations[d.deviceId]?.isNotEmpty == true
                                                        ? Colors.black87
                                                        : Colors.grey[400],
                                                  ),
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        ],
                                      ),
                                    ),
                                    // 右侧：进入信箱按钮 + 更新时间
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        ElevatedButton(
                                          onPressed: () async {
                                            await _openMailbox(d);
                                          },
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: Colors.indigo[700],
                                            shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(8)),
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 12, vertical: 10),
                                          ),
                                          child: const Text('进入信箱',
                                              style:
                                                  TextStyle(color: Colors.white)),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          d.lastReportTime,
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: Colors.grey[500],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
          ),
          Container(
            padding: const EdgeInsets.all(12.0),
            color: Colors.white,
            child: Column(
              children: [
                Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.grey[100],
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.grey[200]!, width: 1),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.mail, size: 14, color: Colors.blue),
                            const SizedBox(width: 4),
                            Text('共 ${_devices.length} 个信箱',
                                style: TextStyle(
                                    color: Colors.grey[700], fontSize: 12)),
                          ],
                        ),
                        GestureDetector(
                          onTap: _showAddDeviceDialog,
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: Colors.indigo[700],
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.indigo.withOpacity(0.3),
                                  blurRadius: 4,
                                  offset: const Offset(0, 2)),
                              ],
                            ),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                const Icon(Icons.add, color: Colors.white, size: 22),
                                if (_availableNewDevices.isNotEmpty)
                                  Positioned(
                                    right: 0,
                                    top: 0,
                                    child: Container(
                                      padding: const EdgeInsets.all(2),
                                      decoration: const BoxDecoration(
                                        color: Colors.red,
                                        shape: BoxShape.circle),
                                      constraints: const BoxConstraints(
                                          minWidth: 16, minHeight: 16),
                                      child: Text(
                                          '${_availableNewDevices.length}',
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold)),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

// ==================== 通知服务 ====================

class NotificationService {
  static final NotificationService _instance = NotificationService._();
  factory NotificationService() => _instance;
  NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  int _notifId = 0;
  bool _initialized = false;

  /// 暴露底层 plugin 实例，供外部申请平台特定权限
  FlutterLocalNotificationsPlugin get plugin => _plugin;

  Future<void> init() async {
    if (_initialized) return;

    // Android 初始化配置
    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');

    // iOS 初始化配置
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _plugin.initialize(initSettings);

    // 创建 Android 通知渠道（自定义铃声）
    const channel = AndroidNotificationChannel(
      'gsb_alerts',
      '信箱提醒',
      description: '智能信访箱实时事件提醒',
      importance: Importance.high,
      sound: RawResourceAndroidNotificationSound('notification'),
      enableVibration: true,
      playSound: true,
    );

    final androidPlugin =
        _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(channel);

    _initialized = true;
    print('NotificationService 初始化完成');
  }

  /// 发送一条系统通知
  Future<void> show(String title, String body) async {
    if (!_initialized) return;
    _notifId++;

    final androidDetails = AndroidNotificationDetails(
      'gsb_alerts',
      '信箱提醒',
      channelDescription: '智能信访箱实时事件提醒',
      importance: Importance.high,
      priority: Priority.high,
      sound: const RawResourceAndroidNotificationSound('notification'),
      playSound: true,
      enableVibration: true,
      icon: '@mipmap/ic_launcher',
      number: _notifId,
    );

    const iosDetails = DarwinNotificationDetails(
      sound: 'notification.mp3',
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );

    await _plugin.show(_notifId, title, body, details);
    print('系统通知已发送: #$_notifId $title');
  }

  /// 取消所有通知
  Future<void> cancelAll() async {
    try {
      await _plugin.cancelAll();
      _notifId = 0;
    } catch (e) {
      print('取消通知失败: $e');
    }
  }
}
