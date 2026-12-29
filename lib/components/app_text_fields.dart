import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

/// Centralized themed [TextFormField] with minimal required arguments.
class AppTextFields extends StatelessWidget {
  const AppTextFields({
    super.key,
    this.controller,
    this.hint,
    this.label = "",
    this.validator,
    this.keyboardType,
    this.obscureText = false,
    this.readOnly = false,
    this.maxLines = 1,
    this.prefixIcon,
    this.suffixIcon,
    this.onChanged,
    this.onTap,
    this.inputFormatters,
    this.maxLength,
    this.textInputAction,
    this.onSubmitted,
  });

  final AppTextFieldController? controller;
  final String? hint;
  final String label;
  final FormFieldValidator<String>? validator;
  final TextInputType? keyboardType;
  final bool obscureText;
  final bool readOnly;
  final int maxLines;
  final Widget? prefixIcon;
  final Widget? suffixIcon;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onTap;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLength;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    int effectiveMaxLines = maxLines;
    if (obscureText) {
      effectiveMaxLines = 1;
    }

    InputDecoration buildDecoration(String? errorText) {
      Color? fillColor;
      InputBorder? enabledBorder;
      InputBorder? focusedBorder;
      if (readOnly) {
        fillColor = scheme.surfaceContainerLow;
        enabledBorder = OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outlineVariant),
        );
        focusedBorder = enabledBorder;
      }

      return InputDecoration(
        hintText: hint,
        errorText: errorText,
        prefixIcon: prefixIcon,
        suffixIcon: suffixIcon,
        counterText: maxLength != null ? '' : null,
        filled: readOnly ? true : null,
        fillColor: fillColor,
        enabledBorder: enabledBorder,
        focusedBorder: focusedBorder,
      );
    }

    if (controller == null) {
      return TextFormField(
        validator: validator,
        keyboardType: keyboardType,
        obscureText: obscureText,
        readOnly: readOnly,
        maxLines: effectiveMaxLines,
        onChanged: onChanged,
        onTap: onTap,
        inputFormatters: inputFormatters,
        maxLength: maxLength,
        textInputAction: textInputAction,
        onFieldSubmitted: onSubmitted,
        decoration: buildDecoration(null),
      );
    }

    return Column(
      children: [
        if (label.isNotEmpty)
          Text(
            label.toUpperCase(),
            style: context.textTheme.labelLarge?.copyWith(letterSpacing: 2),
          ),
        Obx(
          () => TextFormField(
            controller: controller!.ctrl,
            focusNode: controller!.focusNode,
            validator: validator,
            keyboardType: keyboardType,
            obscureText: obscureText,
            readOnly: readOnly,
            maxLines: effectiveMaxLines,
            onChanged: onChanged,
            onTap: onTap,
            inputFormatters: inputFormatters,
            maxLength: maxLength,
            textInputAction: textInputAction,
            onFieldSubmitted: onSubmitted,
            decoration: buildDecoration(controller!.error.value),
          ),
        ),
      ],
    );
  }
}

/// Centralized themed [DropdownButtonFormField] with minimal required arguments.
class AppDropdownField<T> extends StatelessWidget {
  const AppDropdownField({
    super.key,
    required this.items,
    required this.onChanged,
    this.value,
    this.hint,
    this.label = "",
    this.validator,
    this.prefixIcon,
  });

  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final T? value;
  final String? hint;
  final String label;
  final FormFieldValidator<T>? validator;
  final Widget? prefixIcon;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (label.isNotEmpty)
          Text(
            label.toUpperCase(),
            style: context.textTheme.labelLarge?.copyWith(letterSpacing: 2),
          ),
        DropdownButtonFormField<T>(
          initialValue: value,
          items: items,
          onChanged: onChanged,
          validator: validator,
          isExpanded: true,
          decoration: InputDecoration(
            hintText: hint,
            labelText: label,
            prefixIcon: prefixIcon,
          ),
        ),
      ],
    );
  }
}

class AppTextFieldController {
  final ctrl = TextEditingController();
  final focusNode = FocusNode();
  final error = Rxn<String>();

  // Text
  String get text => ctrl.text;
  set text(String value) => ctrl.text = value;

  bool get isEmpty => ctrl.text.trim().isEmpty;
  bool get isNotEmpty => ctrl.text.trim().isNotEmpty;

  // Selection
  void setSelection(int offset) {
    ctrl.selection = TextSelection.collapsed(
      offset: offset.clamp(0, ctrl.text.length),
    );
  }

  // Focus
  void requestFocus() => focusNode.requestFocus();
  void unfocus() => focusNode.unfocus();

  // Error
  void setError(String? message) => error.value = message;
  void clearError() => error.value = null;
  bool get hasError => error.value != null;

  // Text operations
  void clear() {
    ctrl.clear();
    clearError();
  }

  void setText(String value) {
    ctrl.text = value;
    clearError();
  }

  // Lifecycle
  void dispose() {
    ctrl.dispose();
    focusNode.dispose();
    error.close();
  }
}
