import 'package:base_proj/components/app_state_widgets.dart';
import 'package:base_proj/core/utils/app_dimens.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Opens a centralized themed dialog wrapping [child].
///
/// Only [child] is required; all other options have sensible defaults.
Future<T?> openAppDialog<T>({
  required Widget child,
  bool barrierDismissible = true,
  bool canPop = true,
  EdgeInsetsGeometry? padding,
  double? radius,
}) {
  final cs = Get.theme.colorScheme;
  final resolvedRadius = radius ?? AppDimens.radiusLarge;

  return Get.dialog<T>(
    PopScope(
      canPop: canPop,
      child: Dialog(
        backgroundColor: cs.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        insetPadding: EdgeInsets.symmetric(horizontal: AppDimens.paddingLarge),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(resolvedRadius),
        ),
        child: Padding(
          padding: padding ?? EdgeInsets.all(AppDimens.paddingLarge),
          child: child,
        ),
      ),
    ),
    barrierDismissible: barrierDismissible,
  );
}

/// Opens a structured dialog accepting [Widget] slots for [icon], [title],
/// [content], and [actions].
Future<T?> openActionDialog<T>({
  Widget? icon,
  Widget? title,
  Widget? content,
  List<Widget>? actions,
  bool barrierDismissible = true,
  bool canPop = true,
}) {
  return openAppDialog<T>(
    barrierDismissible: barrierDismissible,
    canPop: canPop,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (icon != null) ...[
          Center(child: icon),
          SizedBox(height: AppDimens.spaceMedium),
        ],
        if (title != null) ...[
          DefaultTextStyle.merge(
            textAlign: TextAlign.center,
            style:
                Get.theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: Get.theme.colorScheme.onSurface,
                ) ??
                const TextStyle(),
            child: title,
          ),
          SizedBox(height: AppDimens.spaceSmall),
        ],
        if (content != null) ...[
          DefaultTextStyle.merge(
            textAlign: TextAlign.center,
            style:
                Get.theme.textTheme.bodyMedium?.copyWith(
                  color: Get.theme.colorScheme.onSurfaceVariant,
                  height: 1.4,
                ) ??
                const TextStyle(),
            child: content,
          ),
          SizedBox(height: AppDimens.spaceLarge),
        ],
        if (actions != null && actions.isNotEmpty)
          Row(
            children: [
              for (int i = 0; i < actions.length; i++) ...[
                if (i > 0) SizedBox(width: AppDimens.spaceSmall),
                Expanded(child: actions[i]),
              ],
            ],
          ),
      ],
    ),
  );
}

/// Opens a centralized themed bottom sheet reusing [AppBottomSheetContainer].
Future<T?> openAppBottomSheet<T>({
  required Widget child,
  bool isDismissible = true,
  bool enableDrag = true,
  bool isScrollControlled = true,
  bool showDragHandle = true,
  EdgeInsetsGeometry? padding,
}) {
  return Get.bottomSheet<T>(
    AppBottomSheetContainer(
      showDragHandle: showDragHandle,
      padding:
          padding ??
          EdgeInsets.fromLTRB(
            AppDimens.paddingMedium,
            AppDimens.paddingBasic,
            AppDimens.paddingMedium,
            AppDimens.paddingLarge,
          ),
      child: child,
    ),
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    isScrollControlled: isScrollControlled,
    backgroundColor: Colors.transparent,
  );
}

/// Opens a full-screen dialog wrapping [child].
Future<T?> openFullScreenDialog<T>({
  required Widget child,
  bool canPop = true,
}) {
  return Get.dialog<T>(
    PopScope(
      canPop: canPop,
      child: Dialog.fullscreen(
        backgroundColor: Get.theme.scaffoldBackgroundColor,
        child: child,
      ),
    ),
    useSafeArea: false,
  );
}

/// Safely closes the currently open dialog or bottom sheet, if any.
void closeModal<T>([T? result]) {
  if (Get.isDialogOpen == true || Get.isBottomSheetOpen == true) {
    Get.back<T>(result: result);
  }
}
