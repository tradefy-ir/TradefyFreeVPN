import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_v2ray_client/flutter_v2ray.dart';
import 'package:tradefy_vpn/core/config/app_config.dart';

/// Runs the bundled Xray core (xray.exe) on Windows and points the Windows
/// system proxy at its local HTTP inbound.
class WindowsXrayBackend {
  WindowsXrayBackend({required this.onStatusChanged, String? xrayPath})
    : _xrayPathOverride = xrayPath;

  final void Function(V2RayStatus status) onStatusChanged;
  final String? _xrayPathOverride;

  static const int _socksPort = 10808;
  static const int _httpPort = 10809;
  static const int _maxConcurrentPings = 4;

  Process? _process;
  bool _connected = false;
  bool _proxyChanged = false;
  Map<String, String> _previousProxy = <String, String>{};

  int _activePings = 0;
  final List<Completer<void>> _pingWaiters = <Completer<void>>[];

  final Map<String, String> _ipv4Cache = <String, String>{};
  int _metricsPort = 0;
  Timer? _speedTimer;
  HttpClient? _metricsClient;
  bool _speedSampleInFlight = false;
  bool _hasSpeedSample = false;
  int _lastUplink = 0;
  int _lastDownlink = 0;
  DateTime _lastSpeedAt = DateTime.now();

  String get _exeDir => File(Platform.resolvedExecutable).parent.path;

  String get _xrayPath {
    if (_xrayPathOverride != null) return _xrayPathOverride;
    final sep = Platform.pathSeparator;
    final candidates = <String>[
      '$_exeDir${sep}xray.exe',
      '$_exeDir${sep}xray${sep}xray.exe',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return candidates.first;
  }

  String get _workDir {
    final base = Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
    final dir = Directory('$base${Platform.pathSeparator}TradefyVPN');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir.path;
  }

  String get _runtimeConfigPath => '$_workDir${Platform.pathSeparator}runtime.json';
  String get _proxyScriptPath => '$_workDir${Platform.pathSeparator}proxy.ps1';
  String get _backupPath => '$_workDir${Platform.pathSeparator}proxy_backup.json';
  String get _pidPath => '$_workDir${Platform.pathSeparator}xray.pid';

  Future<void> initialize() async {
    _writeProxyScript();
    await _cleanupStaleSession();
  }

  Future<void> _cleanupStaleSession() async {
    final pidFile = File(_pidPath);
    if (pidFile.existsSync()) {
      final pid = int.tryParse(pidFile.readAsStringSync().trim());
      if (pid != null) {
        try {
          await Process.run('taskkill', <String>['/PID', '$pid', '/T', '/F']);
        } catch (_) {}
      }
      try {
        pidFile.deleteSync();
      } catch (_) {}
    }
    if (File(_backupPath).existsSync()) {
      await _restoreProxy();
    }
  }

  Future<bool> requestPermission() async => true;

  Future<bool> start({required String remark, required String configJson}) async {
    await stop();
    final xray = File(_xrayPath);
    if (!xray.existsSync()) {
      debugPrint('WindowsXrayBackend: xray.exe not found at ${xray.path}');
      _emit(false);
      return false;
    }
    try {
      _metricsPort = await _freePort();
      final config = await _runtimeConfig(configJson, _metricsPort);
      File(_runtimeConfigPath).writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(config),
      );
      final process = await Process.start(
        xray.path,
        <String>['run', '-c', _runtimeConfigPath],
        workingDirectory: _workDir,
        runInShell: false,
      );
      _process = process;
      File(_pidPath).writeAsStringSync('${process.pid}');
      process.stdout.drain<void>();
      process.stderr.drain<void>();

      final ready = await _waitForPort(_httpPort, const Duration(seconds: 10));
      if (!ready) {
        await _killProcess();
        _emit(false);
        return false;
      }

      await _captureAndSetProxy();
      _connected = true;
      _startSpeedMonitor();
      _emit(true);

      unawaited(
        process.exitCode.then((_) {
          if (!identical(_process, process)) return;
          _process = null;
          _stopSpeedMonitor();
          if (_connected) {
            _connected = false;
            _emit(false);
          }
        }),
      );
      return true;
    } catch (error) {
      debugPrint('WindowsXrayBackend: start failed: $error');
      await _killProcess();
      _emit(false);
      return false;
    }
  }

  Future<void> stop() async {
    final wasConnected = _connected || _proxyChanged;
    _connected = false;
    _stopSpeedMonitor();
    await _killProcess();
    if (wasConnected || _proxyChanged) {
      await _restoreProxy();
    }
    _emit(false);
  }

  Future<void> _killProcess() async {
    final process = _process;
    _process = null;
    if (process != null) {
      try {
        process.kill();
      } catch (_) {}
      try {
        await process.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {
        try {
          await Process.run('taskkill', <String>[
            '/PID',
            '${process.pid}',
            '/T',
            '/F',
          ]);
        } catch (_) {}
      }
    }
    try {
      final pidFile = File(_pidPath);
      if (pidFile.existsSync()) pidFile.deleteSync();
    } catch (_) {}
  }

  Future<int> measureDelay(String configJson) async {
    await _acquirePing();
    try {
      return await _measureDelayInner(configJson);
    } catch (error) {
      debugPrint('WindowsXrayBackend: ping failed: $error');
      return AppConfig.delayFailureMs;
    } finally {
      _releasePing();
    }
  }

  Future<int> _measureDelayInner(String configJson) async {
    final xray = File(_xrayPath);
    if (!xray.existsSync()) return AppConfig.delayFailureMs;

    final target = Uri.tryParse(AppConfig.delayTestUrl);
    final targetHost = target?.host ?? '';
    if (target == null || targetHost.isEmpty) return AppConfig.delayFailureMs;
    final targetPort = target.hasPort ? target.port : 443;
    final targetPath = target.path.isEmpty ? '/' : target.path;

    final port = await _freePort();
    final readyPort = await _freePort();
    final config = await _pingConfig(
      configJson,
      port: port,
      readyPort: readyPort,
      host: targetHost,
      targetPort: targetPort,
    );
    final tag = '$pid-$port-${DateTime.now().microsecondsSinceEpoch}';
    final configPath = '$_workDir${Platform.pathSeparator}ping_$tag.json';
    File(configPath).writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(config),
    );

    Process? process;
    Socket? socket;
    SecureSocket? tls;
    try {
      process = await Process.start(
        xray.path,
        <String>['run', '-c', configPath],
        workingDirectory: _workDir,
        runInShell: false,
      );
      process.stdout.drain<void>();
      process.stderr.drain<void>();

      final ready = await _waitForPort(
        readyPort,
        const Duration(seconds: 6),
        process: process,
      );
      if (!ready) {
        debugPrint('WindowsXrayBackend: ping core did not listen on $readyPort');
        return AppConfig.delayFailureMs;
      }

      // The local dokodemo-door inbound forwards this socket to the test host,
      // so the TLS connection and keep-alive reuse behave like Android's test.
      socket = await Socket.connect(
        '127.0.0.1',
        port,
        timeout: const Duration(seconds: 4),
      );
      tls = await SecureSocket.secure(socket, host: targetHost).timeout(
        const Duration(seconds: 6),
      );
      final reader = _HttpConnReader(tls);

      Future<int> fetch() async {
        final stopwatch = Stopwatch()..start();
        tls!.add(
          utf8.encode(
            'GET $targetPath HTTP/1.1\r\n'
            'Host: $targetHost\r\n'
            'Connection: keep-alive\r\n\r\n',
          ),
        );
        final status = await reader.readResponse().timeout(
          const Duration(seconds: 6),
        );
        stopwatch.stop();
        if (status >= 200 && status < 400) {
          return stopwatch.elapsedMilliseconds;
        }
        return AppConfig.delayFailureMs;
      }

      // First request opens the tunnel and keeps the TLS connection open. The
      // reported value is the fastest of two requests on that warm connection,
      // the same way Android's core probe reports its delay.
      final warmup = await fetch();
      if (warmup < 0) return warmup;
      var best = -1;
      final deadline = DateTime.now().add(const Duration(seconds: 9));
      for (var i = 0; i < 2; i++) {
        if (DateTime.now().isAfter(deadline)) break;
        try {
          final warm = await fetch();
          if (warm >= 0 && (best < 0 || warm < best)) best = warm;
        } catch (_) {}
      }
      return best >= 0 ? best : warmup;
    } finally {
      try {
        tls?.destroy();
      } catch (_) {}
      try {
        socket?.destroy();
      } catch (_) {}
      if (process != null) {
        try {
          process.kill();
        } catch (_) {}
        try {
          await process.exitCode.timeout(const Duration(milliseconds: 800));
        } catch (_) {}
      }
      try {
        final file = File(configPath);
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>> _pingConfig(
    String configJson, {
    required int port,
    required int readyPort,
    required String host,
    required int targetPort,
  }) async {
    final config = await _baseConfig(configJson);
    config['log'] = <String, dynamic>{'loglevel': 'error'};
    config.remove('dns');
    config.remove('routing');
    config['inbounds'] = <dynamic>[
      <String, dynamic>{
        'tag': 'in_ready',
        'port': readyPort,
        'listen': '127.0.0.1',
        'protocol': 'socks',
        'settings': <String, dynamic>{'auth': 'noauth', 'udp': false},
        'sniffing': <String, dynamic>{'enabled': false},
      },
      <String, dynamic>{
        'tag': 'in_ping',
        'port': port,
        'listen': '127.0.0.1',
        'protocol': 'dokodemo-door',
        'settings': <String, dynamic>{
          'address': host,
          'port': targetPort,
          'network': 'tcp',
          'timeout': 0,
        },
        'sniffing': <String, dynamic>{'enabled': false},
      },
    ];
    return config;
  }

  Future<Map<String, dynamic>> _runtimeConfig(
    String configJson,
    int metricsPort,
  ) async {
    final config = await _baseConfig(configJson);
    final existing = (config['inbounds'] as List?) ?? <dynamic>[];
    final inbounds = <dynamic>[];
    for (final inbound in existing) {
      if (inbound is! Map) continue;
      final map = Map<String, dynamic>.from(inbound);
      if (map['protocol'] == 'http') continue;
      inbounds.add(map);
    }
    if (!inbounds.any((inbound) => inbound is Map && inbound['protocol'] == 'socks')) {
      inbounds.add(<String, dynamic>{
        'tag': 'in_proxy',
        'port': _socksPort,
        'listen': '127.0.0.1',
        'protocol': 'socks',
        'settings': <String, dynamic>{'auth': 'noauth', 'udp': true},
      });
    }
    inbounds.add(<String, dynamic>{
      'tag': 'in_http',
      'port': _httpPort,
      'listen': '127.0.0.1',
      'protocol': 'http',
      'settings': <String, dynamic>{'allowTransparent': false},
      'sniffing': <String, dynamic>{'enabled': false},
    });
    config['inbounds'] = inbounds;

    config['stats'] = <String, dynamic>{};
    config['metrics'] = <String, dynamic>{'listen': '127.0.0.1:$metricsPort'};
    final policy = config['policy'] is Map
        ? Map<String, dynamic>.from(config['policy'] as Map)
        : <String, dynamic>{};
    final system = policy['system'] is Map
        ? Map<String, dynamic>.from(policy['system'] as Map)
        : <String, dynamic>{};
    system['statsInboundUplink'] = true;
    system['statsInboundDownlink'] = true;
    system['statsOutboundUplink'] = true;
    system['statsOutboundDownlink'] = true;
    policy['system'] = system;
    config['policy'] = policy;
    return config;
  }

  void _startSpeedMonitor() {
    _stopSpeedMonitor();
    _metricsClient = HttpClient()
      ..connectionTimeout = const Duration(seconds: 2);
    _hasSpeedSample = false;
    _lastUplink = 0;
    _lastDownlink = 0;
    _lastSpeedAt = DateTime.now();
    _speedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(_sampleSpeed());
    });
  }

  void _stopSpeedMonitor() {
    _speedTimer?.cancel();
    _speedTimer = null;
    _metricsClient?.close(force: true);
    _metricsClient = null;
    _speedSampleInFlight = false;
    _hasSpeedSample = false;
    _lastUplink = 0;
    _lastDownlink = 0;
  }

  Future<void> _sampleSpeed() async {
    if (_speedSampleInFlight || !_connected) return;
    final client = _metricsClient;
    if (client == null || _metricsPort == 0) return;
    _speedSampleInFlight = true;
    try {
      final request = await client
          .getUrl(Uri.parse('http://127.0.0.1:$_metricsPort/debug/vars'))
          .timeout(const Duration(seconds: 2));
      final response = await request.close().timeout(
        const Duration(seconds: 2),
      );
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 2));
      if (response.statusCode != 200 || !_connected) return;
      final decoded = jsonDecode(body);
      if (decoded is! Map) return;
      final stats = decoded['stats'];
      if (stats is! Map) return;
      var uplink = 0;
      var downlink = 0;
      final inbound = stats['inbound'];
      if (inbound is Map) {
        for (final entry in inbound.values) {
          if (entry is! Map) continue;
          uplink += (entry['uplink'] as num?)?.toInt() ?? 0;
          downlink += (entry['downlink'] as num?)?.toInt() ?? 0;
        }
      }
      final now = DateTime.now();
      if (!_hasSpeedSample) {
        _hasSpeedSample = true;
        _lastUplink = uplink;
        _lastDownlink = downlink;
        _lastSpeedAt = now;
        _emit(true, upload: uplink, download: downlink);
        return;
      }
      final elapsedMs = now.difference(_lastSpeedAt).inMilliseconds;
      if (elapsedMs <= 0) return;
      final deltaUp = uplink >= _lastUplink ? uplink - _lastUplink : 0;
      final deltaDown = downlink >= _lastDownlink ? downlink - _lastDownlink : 0;
      final uploadSpeed = (deltaUp * 1000 / elapsedMs).round();
      final downloadSpeed = (deltaDown * 1000 / elapsedMs).round();
      _lastUplink = uplink;
      _lastDownlink = downlink;
      _lastSpeedAt = now;
      _emit(
        true,
        uploadSpeed: uploadSpeed,
        downloadSpeed: downloadSpeed,
        upload: uplink,
        download: downlink,
      );
    } catch (_) {
      // Metrics are best-effort; keep the current connection state.
    } finally {
      _speedSampleInFlight = false;
    }
  }

  Future<Map<String, dynamic>> _baseConfig(String configJson) async {
    final decoded = jsonDecode(configJson);
    final map = decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{};
    final cleaned = Map<String, dynamic>.from(_stripNulls(map) as Map);
    await _pinIpv4Servers(cleaned);
    return cleaned;
  }

  /// Windows often gets a broken IPv6 route to the proxy host, and Go then
  /// falls back to IPv4 only after a stall. Resolve the proxy host to IPv4 and
  /// keep the original host for TLS SNI and the WebSocket Host header.
  Future<void> _pinIpv4Servers(Map<String, dynamic> config) async {
    final outbounds = config['outbounds'];
    if (outbounds is! List) return;
    for (final outbound in outbounds) {
      if (outbound is! Map) continue;
      final protocol = '${outbound['protocol'] ?? ''}'.toLowerCase();
      if (protocol == 'freedom' ||
          protocol == 'blackhole' ||
          protocol == 'dns' ||
          protocol == 'loopback') {
        continue;
      }
      final settings = outbound['settings'];
      if (settings is! Map) continue;
      final entries = <dynamic>[];
      final vnext = settings['vnext'];
      if (vnext is List) entries.addAll(vnext);
      final servers = settings['servers'];
      if (servers is List) entries.addAll(servers);
      for (final entry in entries) {
        if (entry is! Map) continue;
        final address = entry['address'];
        if (address is! String || address.isEmpty) continue;
        if (InternetAddress.tryParse(address) != null) continue;
        final ipv4 = await _resolveIpv4(address);
        if (ipv4 == null) continue;
        entry['address'] = ipv4;
        _keepServerName(outbound, address);
      }
    }
  }

  Future<String?> _resolveIpv4(String host) async {
    final cached = _ipv4Cache[host];
    if (cached != null) return cached;
    try {
      final list = await InternetAddress.lookup(
        host,
        type: InternetAddressType.IPv4,
      ).timeout(const Duration(seconds: 3));
      if (list.isEmpty) return null;
      final ip = list.first.address;
      _ipv4Cache[host] = ip;
      return ip;
    } catch (_) {
      return null;
    }
  }

  void _keepServerName(Map outbound, String host) {
    final stream = outbound['streamSettings'];
    if (stream is! Map) return;
    final tls = stream['tlsSettings'];
    if (tls is Map &&
        (tls['serverName'] == null || '${tls['serverName']}'.isEmpty)) {
      tls['serverName'] = host;
    }
    final ws = stream['wsSettings'];
    if (ws is Map) {
      if (ws['host'] == null || '${ws['host']}'.isEmpty) {
        ws['host'] = host;
      }
      final headers = ws['headers'];
      if (headers is Map && headers['Host'] == null) {
        headers['Host'] = host;
      }
    }
    final grpc = stream['grpcSettings'];
    if (grpc is Map &&
        (grpc['authority'] == null || '${grpc['authority']}'.isEmpty)) {
      grpc['authority'] = host;
    }
  }

  Object? _stripNulls(Object? value) {
    if (value is Map) {
      final out = <String, dynamic>{};
      value.forEach((key, item) {
        if (item == null) return;
        out['$key'] = _stripNulls(item);
      });
      return out;
    }
    if (value is List) {
      return value
          .where((item) => item != null)
          .map(_stripNulls)
          .toList(growable: false);
    }
    return value;
  }

  Future<bool> _waitForPort(
    int port,
    Duration timeout, {
    Process? process,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (process != null && !await _isAlive(process)) return false;
      try {
        final socket = await Socket.connect(
          '127.0.0.1',
          port,
          timeout: const Duration(milliseconds: 400),
        );
        socket.destroy();
        return true;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    return false;
  }

  Future<bool> _isAlive(Process process) async {
    try {
      final code = await process.exitCode.timeout(
        const Duration(milliseconds: 50),
        onTimeout: () => -999,
      );
      return code == -999;
    } catch (_) {
      return false;
    }
  }

  Future<int> _freePort() async {
    final socket = await ServerSocket.bind('127.0.0.1', 0);
    final port = socket.port;
    await socket.close();
    return port;
  }

  Future<void> _acquirePing() async {
    if (_activePings < _maxConcurrentPings) {
      _activePings += 1;
      return;
    }
    final waiter = Completer<void>();
    _pingWaiters.add(waiter);
    await waiter.future;
  }

  void _releasePing() {
    if (_pingWaiters.isNotEmpty) {
      _pingWaiters.removeAt(0).complete();
    } else if (_activePings > 0) {
      _activePings -= 1;
    }
  }

  void _emit(
    bool connected, {
    int uploadSpeed = 0,
    int downloadSpeed = 0,
    int upload = 0,
    int download = 0,
  }) {
    onStatusChanged(
      V2RayStatus(
        uploadSpeed: uploadSpeed,
        downloadSpeed: downloadSpeed,
        upload: upload,
        download: download,
        state: connected ? 'CONNECTED' : 'DISCONNECTED',
      ),
    );
  }

  void _writeProxyScript() {
    const script = r'''param(
  [string]$Mode = 'query',
  [int]$Enable = 0,
  [string]$Server = '',
  [string]$Override = ''
)
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
if ($Mode -eq 'set') {
  Set-ItemProperty -Path $key -Name ProxyEnable -Value $Enable -Type DWord
  if ($Server -ne '') { Set-ItemProperty -Path $key -Name ProxyServer -Value $Server -Type String }
  if ($Override -ne '') { Set-ItemProperty -Path $key -Name ProxyOverride -Value $Override -Type String }
}
$src = @'
using System;
using System.Runtime.InteropServices;
public class TradefyWinInet {
  [DllImport("wininet.dll", SetLastError = true)]
  public static extern bool InternetSetOption(IntPtr hInternet, int dwOption, IntPtr lpBuffer, int dwBufferLength);
  public static void Refresh() {
    InternetSetOption(IntPtr.Zero, 39, IntPtr.Zero, 0);
    InternetSetOption(IntPtr.Zero, 37, IntPtr.Zero, 0);
  }
}
'@
try {
  Add-Type -TypeDefinition $src -ErrorAction Stop
} catch {}
try {
  [TradefyWinInet]::Refresh()
} catch {}
''';
    File(_proxyScriptPath).writeAsStringSync(script);
  }

  Future<void> _captureAndSetProxy() async {
    _previousProxy = await _readProxyValues();
    File(_backupPath).writeAsStringSync(jsonEncode(_previousProxy));
    await _runProxyScript(
      mode: 'set',
      enable: 1,
      server: '127.0.0.1:$_httpPort',
      override: '<local>;localhost;127.0.0.1',
    );
    _proxyChanged = true;
  }

  Future<Map<String, String>> _readProxyValues() async {
    final result = <String, String>{};
    try {
      final output = await Process.run('reg', <String>[
        'query',
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
      ]);
      for (final line in '${output.stdout}'.split(RegExp(r'\r?\n'))) {
        final trimmed = line.trim();
        for (final name in <String>[
          'ProxyEnable',
          'ProxyServer',
          'ProxyOverride',
        ]) {
          if (trimmed.startsWith(name)) {
            final parts = trimmed.split(RegExp(r'\s{2,}'));
            if (parts.length >= 3) {
              result[name] = parts.sublist(2).join('  ').trim();
            }
          }
        }
      }
    } catch (_) {}
    return result;
  }

  Future<void> _restoreProxy() async {
    final backupFile = File(_backupPath);
    Map<String, dynamic> saved = _previousProxy;
    if (backupFile.existsSync()) {
      try {
        final decoded = jsonDecode(backupFile.readAsStringSync());
        if (decoded is Map) saved = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    final enableRaw = '${saved['ProxyEnable'] ?? '0x0'}'.toLowerCase();
    final enabled = enableRaw.contains('0x1') || enableRaw == '1' ? 1 : 0;
    final server = '${saved['ProxyServer'] ?? ''}';
    final override = '${saved['ProxyOverride'] ?? ''}';
    await _runProxyScript(
      mode: 'set',
      enable: enabled,
      server: server,
      override: override,
    );
    _proxyChanged = false;
    try {
      if (backupFile.existsSync()) backupFile.deleteSync();
    } catch (_) {}
    _previousProxy = <String, String>{};
  }

  Future<void> _runProxyScript({
    required String mode,
    required int enable,
    required String server,
    required String override,
  }) async {
    try {
      await Process.run(
        'powershell',
        <String>[
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          _proxyScriptPath,
          '-Mode',
          mode,
          '-Enable',
          '$enable',
          '-Server',
          server,
          '-Override',
          override,
        ],
        runInShell: false,
      ).timeout(const Duration(seconds: 20));
    } catch (error) {
      debugPrint('WindowsXrayBackend: proxy script failed: $error');
    }
  }
}

/// Reads HTTP/1.1 responses from one keep-alive TCP/TLS connection.
class _HttpConnReader {
  _HttpConnReader(Stream<List<int>> stream) {
    _sub = stream.listen(
      (chunk) {
        _buffer.addAll(chunk);
        _wake();
      },
      onError: (Object error) {
        _error = error;
        _wake();
      },
      onDone: () {
        _closed = true;
        _wake();
      },
    );
  }

  late final StreamSubscription<List<int>> _sub;
  final List<int> _buffer = <int>[];
  Completer<void>? _waiter;
  Object? _error;
  bool _closed = false;

  void _wake() {
    final waiter = _waiter;
    _waiter = null;
    if (waiter != null && !waiter.isCompleted) waiter.complete();
  }

  Future<void> _await(bool Function() ready) async {
    while (!ready()) {
      if (_error != null) throw _error!;
      if (_closed) throw const SocketException('connection closed');
      final waiter = Completer<void>();
      _waiter = waiter;
      await waiter.future;
    }
  }

  Future<int> readResponse() async {
    await _await(() => _headerEndIndex() >= 0);
    final end = _headerEndIndex();
    final head = latin1.decode(_buffer.sublist(0, end));
    _buffer.removeRange(0, end + 4);
    final lines = head.split('\r\n');
    final statusParts = lines.first.split(' ');
    final status = statusParts.length > 1
        ? int.tryParse(statusParts[1]) ?? -1
        : -1;
    if (status < 0) return -1;
    if (status == 204 || status == 304 || (status >= 100 && status < 200)) {
      return status;
    }
    var contentLength = -1;
    var chunked = false;
    for (final line in lines.skip(1)) {
      final lower = line.toLowerCase();
      if (lower.startsWith('content-length:')) {
        contentLength = int.tryParse(line.substring(15).trim()) ?? -1;
      } else if (lower.startsWith('transfer-encoding:') &&
          lower.contains('chunked')) {
        chunked = true;
      }
    }
    if (contentLength > 0) {
      await _await(() => _buffer.length >= contentLength);
      _buffer.removeRange(0, contentLength);
    } else if (chunked) {
      await _await(_hasChunkEnd);
      _buffer.clear();
    }
    return status;
  }

  int _headerEndIndex() {
    for (var i = 0; i + 3 < _buffer.length; i++) {
      if (_buffer[i] == 13 &&
          _buffer[i + 1] == 10 &&
          _buffer[i + 2] == 13 &&
          _buffer[i + 3] == 10) {
        return i;
      }
    }
    return -1;
  }

  bool _hasChunkEnd() {
    for (var i = 0; i + 4 < _buffer.length; i++) {
      if (_buffer[i] == 48 &&
          _buffer[i + 1] == 13 &&
          _buffer[i + 2] == 10 &&
          _buffer[i + 3] == 13 &&
          _buffer[i + 4] == 10) {
        return true;
      }
    }
    return false;
  }

  void close() {
    unawaited(_sub.cancel());
  }
}
