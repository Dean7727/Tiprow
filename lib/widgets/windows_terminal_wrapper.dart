import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

/// Windows 專用的 Terminal 包裝器
/// 解決 xterm 在 Windows 上的 IME 輸入問題
class WindowsTerminalWrapper extends StatefulWidget {
  final Terminal terminal;
  final TerminalController? controller;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool readOnly;
  final TerminalTheme theme;
  final TerminalStyle textStyle;
  final void Function(TapDownDetails, CellOffset)? onSecondaryTapDown;
  /// 用於發送文字到 PTY/SSH 的回調
  final void Function(Uint8List data)? onInput;

  const WindowsTerminalWrapper({
    super.key,
    required this.terminal,
    this.controller,
    this.focusNode,
    this.autofocus = false,
    this.readOnly = false,
    required this.theme,
    required this.textStyle,
    this.onSecondaryTapDown,
    this.onInput,
  });

  @override
  State<WindowsTerminalWrapper> createState() => _WindowsTerminalWrapperState();
}

class _WindowsTerminalWrapperState extends State<WindowsTerminalWrapper> {
  late FocusNode _inputFocusNode;
  late TextEditingController _inputController;
  final bool _isComposing = false;
  final String _composingText = '';

  @override
  void initState() {
    super.initState();
    _inputFocusNode = FocusNode();
    _inputController = TextEditingController();

    // 當 terminal focus node 獲得焦點時，也讓隱藏的 input 獲得焦點
    widget.focusNode?.addListener(_onTerminalFocusChange);
  }

  @override
  void dispose() {
    widget.focusNode?.removeListener(_onTerminalFocusChange);
    _inputFocusNode.dispose();
    _inputController.dispose();
    super.dispose();
  }

  void _onTerminalFocusChange() {
    if (widget.focusNode?.hasFocus == true && Platform.isWindows) {
      // 延遲一點讓 terminal 先處理
      Future.delayed(const Duration(milliseconds: 50), () {
        if (mounted) {
          _inputFocusNode.requestFocus();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // 非 Windows 平台直接返回原生 TerminalView
    if (!Platform.isWindows) {
      return TerminalView(
        widget.terminal,
        controller: widget.controller,
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        readOnly: widget.readOnly,
        hardwareKeyboardOnly: false,
        theme: widget.theme,
        textStyle: widget.textStyle,
        onSecondaryTapDown: widget.onSecondaryTapDown,
      );
    }

    // Windows 平台：原生 TerminalView（保持相容性）
    // IME 問題使用 Alt+I 的 overlay 方式處理
    return TerminalView(
      widget.terminal,
      controller: widget.controller,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      readOnly: widget.readOnly,
      hardwareKeyboardOnly: false,
      theme: widget.theme,
      textStyle: widget.textStyle,
      onSecondaryTapDown: widget.onSecondaryTapDown,
    );
  }
}
