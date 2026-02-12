import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

void main() {
  runApp(const MyApp());
}

class MailboxDetailPage extends StatefulWidget {
  final DeviceInfo device;
  final String token;
  const MailboxDetailPage(
      {super.key, required this.device, required this.token});

  @override
  State<MailboxDetailPage> createState() => _MailboxDetailPageState();
}

class _MailboxDetailPageState extends State<MailboxDetailPage> {
  late DeviceInfo _device;
  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
    _device = widget.device;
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

  Future<void> _refresh() async {
    setState(() {
      _isRefreshing = true;
    });
    try {
      final telemetryResponse = await http.get(
        Uri.parse(
            'https://iot.glink-zk.com/api/plugins/telemetry/DEVICE/${_device.deviceId}/values/timeseries'),
        headers: {
          'Authorization': 'Bearer ${widget.token}',
          'Content-Type': 'application/json'
        },
      ).timeout(const Duration(seconds: 6));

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

        setState(() {
          _device = DeviceInfo(
              deviceId: _device.deviceId,
              deviceName: _device.deviceName,
              telemetry: telemetry,
              lastTs: maxTs > 0 ? maxTs : _device.lastTs);
        });
      }
    } catch (e) {
      print('详情页刷新失败: $e');
    } finally {
      if (mounted)
        setState(() {
          _isRefreshing = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(_device.mailboxNumber),
          backgroundColor: Colors.indigo[700]),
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
              _isRefreshing
                  ? const SizedBox(
                      width: 40,
                      height: 40,
                      child: CircularProgressIndicator(color: Colors.white))
                  : ElevatedButton(
                      onPressed: _refresh,
                      style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8))),
                      child: const Text('刷新',
                          style: TextStyle(color: Colors.indigo))),
            ]),
          ),
          const SizedBox(height: 16),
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
        if (!mounted) return;
        Navigator.pushReplacement(context,
            MaterialPageRoute(builder: (context) => HomePage(token: token)));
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

  DeviceInfo(
      {required this.deviceId,
      required this.deviceName,
      this.telemetry,
      this.lastTs});

  factory DeviceInfo.fromJson(Map<String, dynamic> json) {
    return DeviceInfo(
        deviceId: json['id']?['id'] ?? '', deviceName: json['name'] ?? '');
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
  final String token;
  const HomePage({super.key, required this.token});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late Timer _timeTimer;
  late Timer _dataTimer;
  String _currentTime = '';
  List<DeviceInfo> _devices = [];
  bool _isLoading = true;
  bool _isRefreshing = false;
  final Duration _refreshInterval = const Duration(seconds: 30);

  @override
  void initState() {
    super.initState();
    _currentTime = DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
    _timeTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() {
        _currentTime = DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
      });
    });
    _dataTimer = Timer.periodic(_refreshInterval, (_) {
      if (!_isRefreshing) _loadData();
    });
    _loadData();
  }

  @override
  void dispose() {
    _timeTimer.cancel();
    _dataTimer.cancel();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (_isRefreshing) return;
    setState(() {
      _isRefreshing = true;
      _isLoading = true;
    });
    try {
      final deviceResponse = await http.get(
          Uri.parse(
              'https://iot.glink-zk.com/api/tenant/devices?pageSize=100&page=0'),
          headers: {
            'Authorization': 'Bearer ${widget.token}',
            'Content-Type': 'application/json'
          }).timeout(const Duration(seconds: 8));
      if (deviceResponse.statusCode == 200) {
        final deviceData = json.decode(deviceResponse.body);
        final devices = (deviceData['data'] as List)
            .map((e) => DeviceInfo.fromJson(e))
            .toList();
        final List<DeviceInfo> list = [];
        for (final d in devices) {
          final refreshed = await _fetchDeviceTelemetry(d);
          if (refreshed.mailboxNumber.isNotEmpty) list.add(refreshed);
        }
        list.sort((a, b) {
          final na =
              int.tryParse(a.mailboxNumber.replaceAll(RegExp(r'[^0-9]'), '')) ??
                  0;
          final nb =
              int.tryParse(b.mailboxNumber.replaceAll(RegExp(r'[^0-9]'), '')) ??
                  0;
          return na.compareTo(nb);
        });
        setState(() {
          _devices = list;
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

  Future<DeviceInfo> _fetchDeviceTelemetry(DeviceInfo device) async {
    try {
      final telemetryResponse = await http.get(
          Uri.parse(
              'https://iot.glink-zk.com/api/plugins/telemetry/DEVICE/${device.deviceId}/values/timeseries'),
          headers: {
            'Authorization': 'Bearer ${widget.token}',
            'Content-Type': 'application/json'
          }).timeout(const Duration(seconds: 5));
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

  Future<void> _openMailbox(DeviceInfo device) async {
    if (!mounted) return;
    showDialog(
        context: context,
        barrierDismissible: false,
        builder: (c) => const Center(child: CircularProgressIndicator()));
    final refreshed = await _fetchDeviceTelemetry(device);
    if (!mounted) return;
    Navigator.of(context).pop();
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (c) =>
                MailboxDetailPage(device: refreshed, token: widget.token)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          Container(
              width: 35,
              height: 35,
              child: Image.asset('assets/logo.png',
                  errorBuilder: (context, error, stackTrace) =>
                      const Icon(Icons.mail, color: Colors.white, size: 28))),
          const SizedBox(width: 8),
          const Text('捷联智控', style: TextStyle(fontSize: 18)),
          const Spacer(),
          Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(_currentTime,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.bold))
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
                            const SizedBox(height: 20),
                            ElevatedButton(
                                onPressed: _loadData,
                                child: const Text('重新加载')),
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
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 14),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      Colors.white,
                                      Colors.blue.withOpacity(0.03)
                                    ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 52,
                                      height: 52,
                                      decoration: BoxDecoration(
                                        color: Colors.blue[50],
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Icon(
                                          Icons.markunread_mailbox,
                                          color: Colors.blue,
                                          size: 30),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(d.mailboxNumber,
                                              style: const TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.bold,
                                                  color: Colors.black87)),
                                          const SizedBox(height: 8),
                                          Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.end,
                                            children: [
                                              Text(d.mailCount,
                                                  style: const TextStyle(
                                                      fontSize: 20,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: Colors.indigo)),
                                              const SizedBox(width: 6),
                                              const Text('封',
                                                  style: TextStyle(
                                                      fontSize: 13,
                                                      color: Colors.black54)),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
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
                ElevatedButton.icon(
                  onPressed: _loadData,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                    elevation: 2,
                  ),
                  icon: _isRefreshing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation(Colors.white)),
                        )
                      : const Icon(Icons.refresh, size: 18),
                  label: Text(
                    _isRefreshing ? '刷新中...' : '刷新数据',
                    style: const TextStyle(fontSize: 14, color: Colors.white),
                  ),
                ),
                const SizedBox(height: 10),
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
                      Row(
                        children: [
                          const Icon(Icons.access_time,
                              size: 14, color: Colors.blue),
                          const SizedBox(width: 4),
                          Text('刷新间隔: ${_refreshInterval.inSeconds}秒',
                              style: TextStyle(
                                  color: Colors.grey[700], fontSize: 12)),
                        ],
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
