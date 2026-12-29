import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/svg.dart';
import 'package:get/get.dart';

import '../components/app_buttons.dart';
import '../components/app_scaffold.dart';
import '../components/app_state_widgets.dart';
import '../components/app_text_fields.dart';
import '../components/empty_state_widget.dart';
import '../core/utils/app_assets.dart';
import '../core/utils/app_dimens.dart';
import 'base_controller.dart';

abstract class BaseWidget<T extends BaseController> extends GetWidget<T> {
  const BaseWidget({super.key});

  Widget baseIconButton(
    dynamic source, {
    required VoidCallback onTap,
    double size = 30,
    Color? color,
  }) {
    return IconButton(
      onPressed: onTap,
      icon: baseIcon(source, size: size, color: color),
    );
  }

  ThemeData get theme => Get.theme;
  TextTheme get textTheme => Get.theme.textTheme;
  ColorScheme get cs => Get.theme.colorScheme;

  String? get title => null;
  bool get showAppBar => true;
  bool get useSafeArea => true;
  List<Widget>? get actions => null;
  Widget? get leading => null;
  Widget? get bottomNavigationBar => null;
  Widget? get floatingActionButton => null;

  Widget scaffold(BuildContext context, {required Widget child}) {
    return AppScaffold(
      title: title,
      isOnDashboard: !showAppBar,
      useSafeArea: useSafeArea,
      actions: actions,
      leading: leading,
      bottomNavigationBar: bottomNavigationBar,
      floatingActionButton: floatingActionButton,
      body: child,
    );
  }

  Widget baseIcon(dynamic source, {Color? color, double size = 30}) {
    ColorFilter? filter() {
      if (color == null) {
        return null;
      }
      return ColorFilter.mode(color, BlendMode.srcIn);
    }

    if (source == null) return const SizedBox.shrink();
    if (source is Widget) return source;
    if (source is IconData) {
      return Icon(source, size: size, color: color);
    } else if (source is String) {
      if (source.contains('.svg')) {
        if (source.startsWith('http')) {
          return SvgPicture.network(
            source,
            height: size,
            width: size,
            fit: BoxFit.contain,
            colorFilter: filter(),
          );
        }
        return SvgPicture.asset(
          source,
          height: size,
          width: size,
          fit: BoxFit.contain,
          colorFilter: filter(),
        );
      } else if (source.startsWith('assets')) {
        return Image.asset(
          source,
          height: size,
          width: size,
          fit: BoxFit.contain,
          color: color,
        );
      } else if (source.startsWith('http')) {
        return Image.network(
          source,
          height: size,
          width: size,
          fit: BoxFit.contain,
          color: color,
          loadingBuilder: (context, child, progress) {
            if (progress == null) {
              return child;
            }
            return SizedBox(
              height: size,
              width: size,
              child: const Center(
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            );
          },
          errorBuilder: (context, error, stackTrace) {
            return Icon(
              AppAssets.imagePlaceholder,
              size: size,
              color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
            );
          },
        );
      }
    }
    return const SizedBox.shrink();
  }

  // 1. BottomSheetDecoration
  BoxDecoration baseBottomSheetDecoration(
    BuildContext context, {
    Color? color,
  }) {
    return AppDecorations.bottomSheet(context, color: color);
  }

  Widget baseBottomSheet({required Widget child, bool showDragHandle = true}) {
    return AppBottomSheetContainer(
      showDragHandle: showDragHandle,
      child: child,
    );
  }

  // 2. Selected / UnSelected Background
  BoxDecoration baseSelectionDecoration(
    BuildContext context, {
    required bool isSelected,
  }) {
    return AppDecorations.selection(context, isSelected: isSelected);
  }

  Widget baseSelectableBackground({
    required bool isSelected,
    required Widget child,
    VoidCallback? onTap,
  }) {
    return AppSelectableContainer(
      isSelected: isSelected,
      onTap: onTap,
      child: child,
    );
  }

  // 3. TextFormFields
  Widget baseTextField({
    AppTextFieldController? controller,
    String? hint,
    String label = "",
    FormFieldValidator<String>? validator,
    TextInputType? keyboardType,
    bool obscureText = false,
    bool readOnly = false,
    int maxLines = 1,
    Widget? prefixIcon,
    Widget? suffixIcon,
    ValueChanged<String>? onChanged,
    VoidCallback? onTap,
    List<TextInputFormatter>? inputFormatters,
    int? maxLength,
    TextInputAction? textInputAction,
    ValueChanged<String>? onSubmitted,
  }) {
    return AppTextFields(
      controller: controller,
      hint: hint,
      label: label,
      validator: validator,
      keyboardType: keyboardType,
      obscureText: obscureText,
      readOnly: readOnly,
      maxLines: maxLines,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      onChanged: onChanged,
      onTap: onTap,
      inputFormatters: inputFormatters,
      maxLength: maxLength,
      textInputAction: textInputAction,
      onSubmitted: onSubmitted,
    );
  }

  // 4. DropDown
  Widget baseDropdown<V>({
    required List<DropdownMenuItem<V>> items,
    required ValueChanged<V?>? onChanged,
    V? value,
    String? hint,
    String label = "",
    FormFieldValidator<V>? validator,
    Widget? prefixIcon,
  }) {
    return AppDropdownField<V>(
      items: items,
      onChanged: onChanged,
      value: value,
      hint: hint,
      label: label,
      validator: validator,
      prefixIcon: prefixIcon,
    );
  }

  // 5. Radio
  Widget baseRadio<V>({
    required V value,
    required V? groupValue,
    required ValueChanged<V?>? onChanged,
    String? title,
  }) {
    return AppRadio<V>(
      value: value,
      groupValue: groupValue,
      onChanged: onChanged,
      title: title,
    );
  }

  // 6. Button
  Widget baseButton(
    String title, {
    VoidCallback? onTap,
    bool isLoading = false,
    bool isOutlined = false,
    Widget? icon,
  }) {
    return AppButton(
      title: title,
      onTap: onTap,
      isLoading: isLoading,
      isOutlined: isOutlined,
      icon: icon,
    );
  }

  // 7. Loading State
  Widget baseLoadingState({String? message}) {
    return AppLoadingWidget(message: message);
  }

  // 8. Empty State
  Widget baseEmptyState({
    required String title,
    String? subtitle,
    IconData icon = AppAssets.emptyInbox,
    String? actionTitle,
    VoidCallback? onAction,
  }) {
    return EmptyStateWidget(
      title: title,
      subtitle: subtitle,
      icon: icon,
      actionTitle: actionTitle,
      onAction: onAction,
    );
  }

  // 8b. Reusable Section Card
  Widget baseSectionCard(
    BuildContext context, {
    required Widget child,
    EdgeInsetsGeometry? padding,
    bool isHighlighted = false,
  }) {
    return Container(
      padding: padding ?? EdgeInsets.all(AppDimens.paddingMedium),
      decoration: BoxDecoration(
        color: baseCardBackground(isHighlighted, context: context),
        borderRadius: BorderRadius.circular(AppDimens.cardRadius),
        border: Border.all(
          color: baseCardBorderColor(isHighlighted, context: context),
        ),
      ),
      child: child,
    );
  }

  // 9. Reusable Style Helpers
  ColorScheme _resolveScheme(BuildContext? context) {
    if (context != null) {
      return Theme.of(context).colorScheme;
    }
    return cs;
  }

  Color baseChipBorderColor(bool isSelected, {BuildContext? context}) {
    final scheme = _resolveScheme(context);
    if (isSelected) {
      return scheme.primary;
    }
    return scheme.outline;
  }

  Color baseAccentColor({bool isError = false, BuildContext? context}) {
    final scheme = _resolveScheme(context);
    if (isError) {
      return scheme.error;
    }
    return scheme.primary;
  }

  Color baseCardBackground(bool isHighlighted, {BuildContext? context}) {
    final scheme = _resolveScheme(context);
    if (isHighlighted) {
      return scheme.primaryContainer.withValues(alpha: 0.35);
    }
    return scheme.surface;
  }

  Color baseCardBorderColor(bool isHighlighted, {BuildContext? context}) {
    final scheme = _resolveScheme(context);
    if (isHighlighted) {
      return scheme.primary.withValues(alpha: 0.4);
    }
    return scheme.outlineVariant;
  }

  FontWeight baseTitleFontWeight(bool isHighlighted) {
    if (isHighlighted) {
      return FontWeight.w700;
    }
    return FontWeight.w600;
  }

  // 10. Reusable List / Empty State Builder
  Widget baseListOrEmpty<E>({
    required List<E> items,
    required Widget Function(BuildContext context, int index, E item)
    itemBuilder,
    required String emptyTitle,
    String? emptySubtitle,
    IconData emptyIcon = AppAssets.emptyInbox,
    String? emptyActionTitle,
    VoidCallback? onEmptyAction,
    Future<void> Function()? onRefresh,
    EdgeInsetsGeometry padding = const EdgeInsets.all(16),
    double spacing = 8,
  }) {
    if (items.isEmpty) {
      return baseEmptyState(
        title: emptyTitle,
        subtitle: emptySubtitle,
        icon: emptyIcon,
        actionTitle: emptyActionTitle,
        onAction: onEmptyAction,
      );
    }

    final listView = ListView.separated(
      padding: padding,
      itemCount: items.length,
      separatorBuilder: (_, __) => SizedBox(height: spacing),
      itemBuilder: (context, index) {
        return itemBuilder(context, index, items[index]);
      },
    );

    if (onRefresh != null) {
      return RefreshIndicator(onRefresh: onRefresh, child: listView);
    }
    return listView;
  }
}
