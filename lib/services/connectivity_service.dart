import 'dart:async';

import 'package:base_proj/components/app_logger.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';

enum ConnectivityStatus { online, slow, offline }

/// Monitors internet availability and latency via a native [MethodChannel]
/// (`com.go.services/connectivity`) with zero third-party Flutter packages.
///
/// Updates [connectivityError] (`Rxn<String>`) whenever the connection is slow
/// or unavailable, and clears it (`null`) automatically once internet recovers.
class ConnectivityService extends GetxService with WidgetsBindingObserver {
  static ConnectivityService get to => Get.find<ConnectivityService>();

  static const MethodChannel _channel = MethodChannel(
    'com.go.services/connectivity',
  );

  static const String offlineMessage =
      'No internet connection. Please check your network settings.';
  static const String slowMessage =
      'Your internet connection appears to be slow.';

  /// Periodic health check interval while the app is in the foreground so
  /// silent upstream outages or degraded speeds are detected even when the
  /// transport stays connected.
  static const Duration _pollInterval = Duration(seconds: 20);

  final Rx<ConnectivityStatus> status = ConnectivityStatus.online.obs;
  final RxString connectionType = 'none'.obs;
  final Rxn<int> latencyMs = Rxn<int>();
  final Rxn<int> downstreamKbps = Rxn<int>();

  /// Non-null while internet is unavailable or slow; cleared (`null`) once
  /// a healthy connection is restored.
  final Rxn<String> connectivityError = Rxn<String>();

  /// Convenience reactive getters.
  bool get isOnline => status.value == ConnectivityStatus.online;
  bool get isSlow => status.value == ConnectivityStatus.slow;
  bool get isOffline => status.value == ConnectivityStatus.offline;
  bool get hasInternet => status.value != ConnectivityStatus.offline;

  Timer? _pollTimer;
  bool _isMonitoring = false;

  Future<ConnectivityService> init() async {
    if (kIsWeb) {
      return this;
    }

    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler(_handleNativeCall);
    // Start monitoring without blocking app startup on the initial network probe.
    unawaited(startMonitoring());
    return this;
  }

  /// Starts native network callbacks and performs an initial check.
  Future<void> startMonitoring() async {
    if (kIsWeb || _isMonitoring) return;
    _isMonitoring = true;

    try {
      await _channel.invokeMethod<bool>('startMonitoring');
    } on PlatformException catch (e) {
      printMessage('Connectivity startMonitoring failed: ${e.message}');
    } on MissingPluginException {
      printMessage('Connectivity MethodChannel not implemented on platform.');
      return;
    }

    await checkConnectivity();
    _startPolling();
  }

  /// Stops native network callbacks and periodic polling.
  Future<void> stopMonitoring() async {
    _stopPolling();
    if (kIsWeb || !_isMonitoring) return;
    _isMonitoring = false;

    try {
      await _channel.invokeMethod<bool>('stopMonitoring');
    } catch (_) {
      // Ignore during teardown.
    }
  }

  /// Runs an on-demand native connectivity and latency check.
  Future<ConnectivityStatus> checkConnectivity() async {
    if (kIsWeb) return ConnectivityStatus.online;

    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'checkConnectivity',
      );
      if (result != null) {
        _applyPayload(result);
      }
    } on PlatformException catch (e) {
      printMessage('Connectivity check failed: ${e.message}');
    } on MissingPluginException {
      printMessage('Connectivity MethodChannel not implemented on platform.');
    }

    return status.value;
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onConnectivityChanged' && call.arguments is Map) {
      final data = Map<String, dynamic>.from(call.arguments as Map);
      _applyPayload(data);
    }
  }

  void _applyPayload(Map<String, dynamic> data) {
    final rawStatus = data['status']?.toString() ?? 'offline';
    final nextStatus = _parseStatus(rawStatus);
    final previousStatus = status.value;

    status.value = nextStatus;
    connectionType.value = data['type']?.toString() ?? 'none';
    latencyMs.value = data['latencyMs'] is int
        ? data['latencyMs'] as int
        : null;
    downstreamKbps.value = data['downstreamKbps'] is int
        ? data['downstreamKbps'] as int
        : null;

    switch (nextStatus) {
      case ConnectivityStatus.offline:
        connectivityError.value = offlineMessage;
        break;
      case ConnectivityStatus.slow:
        connectivityError.value = slowMessage;
        break;
      case ConnectivityStatus.online:
        // Release error once internet is restored.
        connectivityError.value = null;
        break;
    }

    if (previousStatus != nextStatus) {
      printMessage(
        'Connectivity changed: ${previousStatus.name} -> ${nextStatus.name} '
        '(type=${connectionType.value}, latency=${latencyMs.value}ms, '
        'kbps=${downstreamKbps.value})',
      );
    }
  }

  ConnectivityStatus _parseStatus(String raw) {
    switch (raw) {
      case 'online':
        return ConnectivityStatus.online;
      case 'slow':
        return ConnectivityStatus.slow;
      default:
        return ConnectivityStatus.offline;
    }
  }

  void _startPolling() {
    _stopPolling();
    _pollTimer = Timer.periodic(_pollInterval, (_) => checkConnectivity());
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_isMonitoring) return;
    if (state == AppLifecycleState.resumed) {
      checkConnectivity();
      _startPolling();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _stopPolling();
    }
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    _channel.setMethodCallHandler(null);
    unawaited(stopMonitoring());
    super.onClose();
  }
}
