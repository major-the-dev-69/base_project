import 'package:base_proj/components/app_logger.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

enum AppPermission {
  camera,
  microphone,
  photos,
  storage,
  location,
  locationAlways,
  notifications,
  contacts,
  phone,
  calendar,
  bluetooth,
  bluetoothScan,
  bluetoothConnect,
}

enum AppPermissionStatus {
  granted,
  denied,
  permanentlyDenied,
  restricted,
  limited,
  unavailable,
}

class PermissionService extends GetxService {
  static PermissionService get to => Get.find<PermissionService>();

  static const MethodChannel _channel = MethodChannel(
    'com.go.services/permissions',
  );

  /// Returns the current [AppPermissionStatus] without prompting the user.
  Future<AppPermissionStatus> status(AppPermission permission) async {
    if (kIsWeb) return AppPermissionStatus.unavailable;

    try {
      final raw = await _channel.invokeMethod<String>('checkStatus', {
        'permission': permission.name,
      });
      return _parseStatus(raw);
    } on PlatformException catch (e) {
      printMessage(
        'Permission check failed (${permission.name}): ${e.message}',
      );
      return AppPermissionStatus.denied;
    } on MissingPluginException {
      printMessage('Permission MethodChannel not implemented on platform.');
      return AppPermissionStatus.unavailable;
    }
  }

  /// Requests a single runtime [permission] and returns the resulting status.
  Future<AppPermissionStatus> request(AppPermission permission) async {
    if (kIsWeb) return AppPermissionStatus.unavailable;

    try {
      final raw = await _channel.invokeMethod<String>('requestPermission', {
        'permission': permission.name,
      });
      return _parseStatus(raw);
    } on PlatformException catch (e) {
      printMessage(
        'Permission request failed (${permission.name}): ${e.message}',
      );
      return AppPermissionStatus.denied;
    } on MissingPluginException {
      printMessage('Permission MethodChannel not implemented on platform.');
      return AppPermissionStatus.unavailable;
    }
  }

  /// Requests multiple [permissions] and returns a status map keyed by each
  /// requested [AppPermission].
  Future<Map<AppPermission, AppPermissionStatus>> requestMultiple(
    List<AppPermission> permissions,
  ) async {
    if (permissions.isEmpty) return const {};
    if (kIsWeb) {
      return {for (final p in permissions) p: AppPermissionStatus.unavailable};
    }

    try {
      final rawMap = await _channel.invokeMapMethod<String, String>(
        'requestMultiple',
        {'permissions': permissions.map((e) => e.name).toList()},
      );
      final result = <AppPermission, AppPermissionStatus>{};
      for (final p in permissions) {
        result[p] = _parseStatus(rawMap?[p.name]);
      }
      return result;
    } on PlatformException catch (e) {
      printMessage('Multiple permission request failed: ${e.message}');
      return {for (final p in permissions) p: AppPermissionStatus.denied};
    } on MissingPluginException {
      printMessage('Permission MethodChannel not implemented on platform.');
      return {for (final p in permissions) p: AppPermissionStatus.unavailable};
    }
  }

  /// Convenience helper returning `true` when [permission] is granted or
  /// limited (e.g. iOS limited photo library access).
  Future<bool> isGranted(AppPermission permission) async {
    final current = await status(permission);
    return current == AppPermissionStatus.granted ||
        current == AppPermissionStatus.limited;
  }

  /// Convenience helper returning `true` when [permission] is permanently
  /// denied and the user must enable it from system settings.
  Future<bool> isPermanentlyDenied(AppPermission permission) async {
    return (await status(permission)) == AppPermissionStatus.permanentlyDenied;
  }

  /// Opens the app's system settings page so users can grant denied
  /// permissions manually.
  Future<bool> openAppSettings() async {
    if (kIsWeb) return false;

    try {
      final opened = await _channel.invokeMethod<bool>('openAppSettings');
      return opened ?? false;
    } on PlatformException catch (e) {
      printMessage('Failed to open app settings: ${e.message}');
      return false;
    } on MissingPluginException {
      printMessage('Permission MethodChannel not implemented on platform.');
      return false;
    }
  }

  AppPermissionStatus _parseStatus(String? raw) {
    switch (raw) {
      case 'granted':
        return AppPermissionStatus.granted;
      case 'permanentlyDenied':
        return AppPermissionStatus.permanentlyDenied;
      case 'restricted':
        return AppPermissionStatus.restricted;
      case 'limited':
        return AppPermissionStatus.limited;
      case 'unavailable':
        return AppPermissionStatus.unavailable;
      case 'denied':
      default:
        return AppPermissionStatus.denied;
    }
  }
}
