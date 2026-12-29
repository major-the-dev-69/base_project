import 'dart:async';

import 'package:base_proj/components/app_buttons.dart';
import 'package:base_proj/components/app_logger.dart';
import 'package:base_proj/components/modal_opening_function.dart';
import 'package:base_proj/core/utils/app_dimens.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:in_app_update/in_app_update.dart';

/// Handles Google Play In-App Updates on Android using `package:in_app_update`.
///
/// On non-Android platforms (iOS, web, desktop), all checks safely no-op.
class AppUpdate {
  AppUpdate._();

  static StreamSubscription<InstallStatus>? _installStatusSub;

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Checks Google Play for an available update.
  ///
  /// Returns `null` on non-Android platforms or if the check fails (for
  /// example, in debug or sideloaded builds not installed via Google Play).
  static Future<AppUpdateInfo?> checkForUpdate() async {
    if (!_isAndroid) return null;

    try {
      final info = await InAppUpdate.checkForUpdate();
      printMessage('InAppUpdate check: $info');
      return info;
    } catch (e) {
      printMessage('InAppUpdate check failed: $e');
      return null;
    }
  }

  /// Returns `true` when Google Play reports an update is available.
  static Future<bool> isUpdateAvailable() async {
    final info = await checkForUpdate();
    return info?.updateAvailability == UpdateAvailability.updateAvailable;
  }

  /// Entry point for checking and triggering an in-app update.
  ///
  /// - If [immediate] is `true` (default), prefers the blocking immediate flow
  ///   when allowed and falls back to the flexible flow otherwise.
  /// - If [autoCompleteFlexible] is `true`, a downloaded flexible update is
  ///   installed immediately; otherwise the user is prompted to restart.
  /// - Also resumes an already-in-progress developer-triggered update.
  static Future<AppUpdateResult?> initialize({
    bool immediate = true,
    bool autoCompleteFlexible = false,
  }) async {
    final info = await checkForUpdate();
    if (info == null) return null;

    if (info.updateAvailability ==
        UpdateAvailability.developerTriggeredUpdateInProgress) {
      if (info.installStatus == InstallStatus.downloaded) {
        await completeFlexibleUpdate();
        return AppUpdateResult.success;
      }
      return performImmediateUpdate();
    }

    if (info.updateAvailability != UpdateAvailability.updateAvailable) {
      return null;
    }

    if (immediate && info.immediateUpdateAllowed) {
      return performImmediateUpdate();
    }
    if (info.flexibleUpdateAllowed) {
      return startFlexibleUpdate(autoComplete: autoCompleteFlexible);
    }
    if (info.immediateUpdateAllowed) {
      return performImmediateUpdate();
    }

    return null;
  }

  /// Starts the full-screen blocking immediate update flow.
  static Future<AppUpdateResult> performImmediateUpdate() async {
    if (!_isAndroid) return AppUpdateResult.inAppUpdateFailed;

    try {
      final result = await InAppUpdate.performImmediateUpdate();
      printMessage('InAppUpdate immediate result: $result');
      return result;
    } catch (e) {
      printMessage('InAppUpdate immediate update failed: $e');
      return AppUpdateResult.inAppUpdateFailed;
    }
  }

  /// Starts the background flexible update download.
  ///
  /// Listens to [InAppUpdate.installUpdateListener] and either calls
  /// [completeFlexibleUpdate] automatically when [autoComplete] is `true`, or
  /// displays a snackbar prompting the user to restart once downloaded.
  static Future<AppUpdateResult> startFlexibleUpdate({
    bool autoComplete = false,
  }) async {
    if (!_isAndroid) return AppUpdateResult.inAppUpdateFailed;

    _listenToInstallStatus(autoComplete: autoComplete);

    try {
      final result = await InAppUpdate.startFlexibleUpdate();
      printMessage('InAppUpdate flexible result: $result');
      if (result != AppUpdateResult.success) {
        await _cancelListener();
      }
      return result;
    } catch (e) {
      printMessage('InAppUpdate flexible update failed: $e');
      await _cancelListener();
      return AppUpdateResult.inAppUpdateFailed;
    }
  }

  /// Installs a flexible update that has finished downloading.
  static Future<void> completeFlexibleUpdate() async {
    if (!_isAndroid) return;

    try {
      await InAppUpdate.completeFlexibleUpdate();
    } catch (e) {
      printMessage('InAppUpdate completeFlexibleUpdate failed: $e');
    } finally {
      await _cancelListener();
    }
  }

  static void _listenToInstallStatus({required bool autoComplete}) {
    _installStatusSub?.cancel();
    _installStatusSub = InAppUpdate.installUpdateListener.listen(
      (status) {
        printMessage('InAppUpdate install status: $status');
        if (status == InstallStatus.downloaded) {
          if (autoComplete) {
            unawaited(completeFlexibleUpdate());
          } else {
            _showUpdateReadyPrompt();
          }
        } else if (status == InstallStatus.installed ||
            status == InstallStatus.failed ||
            status == InstallStatus.canceled) {
          unawaited(_cancelListener());
        }
      },
      onError: (Object error) {
        printMessage('InAppUpdate install listener error: $error');
        unawaited(_cancelListener());
      },
    );
  }

  static void _showUpdateReadyPrompt() {
    final cs = Get.theme.colorScheme;
    unawaited(
      openActionDialog<void>(
        barrierDismissible: false,
        canPop: false,
        icon: Container(
          padding: EdgeInsets.all(AppDimens.paddingMedium),
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.system_update_rounded,
            size: AppDimens.iconLarge,
            color: cs.primary,
          ),
        ),
        title: const Text('Update Ready'),
        content: const Text(
          'An update has been downloaded. Restart the app to finish installing it.',
        ),
        actions: [
          AppButton(
            title: 'Later',
            isOutlined: true,
            onTap: () => closeModal<void>(),
          ),
          AppButton(
            title: 'Restart',
            onTap: () {
              closeModal<void>();
              unawaited(completeFlexibleUpdate());
            },
          ),
        ],
      ),
    );
  }

  static Future<void> _cancelListener() async {
    await _installStatusSub?.cancel();
    _installStatusSub = null;
  }

  /// Cancels any active flexible update status listener.
  static Future<void> dispose() => _cancelListener();
}
