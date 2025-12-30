# xterm.dart Windows IME Bug 修復說明

## 問題描述

在 Flutter 3.32+ 版本中，xterm.dart 在 Windows 上無法正常輸入文字（包括中英文），會出現以下錯誤：

```
PlatformException(Bad Arguments, Could not set client, view ID is null., null, null)
PlatformException(Internal Consistency Error, Set editing state has been invoked, but no client is set., null, null)
```

## 問題原因

Flutter 3.32+ 對 `TextInputConfiguration` API 進行了破壞性更改，現在需要明確傳入 `viewId` 參數。舊版 xterm.dart (4.0.0) 沒有傳入這個參數，導致 Windows 上的 TextInput 系統無法正常工作。

## 解決方案來源

- **GitHub Issue**: https://github.com/TerminalStudio/xterm.dart/issues/207
- **修復 PR**: https://github.com/TerminalStudio/xterm.dart/pull/210
- **參考實作**: re-editor repository PR #88

## 修復方法

### 1. 修改 `lib/src/ui/custom_text_edit.dart`

在檔案開頭加入 import：

```dart
import 'dart:ui';
```

### 2. 修改 `_openInputConnection` 方法

在創建 `TextInputConfiguration` 前，先獲取 `viewId`：

```dart
void _openInputConnection() {
  if (!_shouldCreateInputConnection) {
    return;
  }

  try {
    if (hasInputConnection) {
      _connection!.show();
    } else {
      // 獲取 viewId - Flutter 3.32+ 需要這個
      final viewId = View.maybeOf(context)?.viewId ??
                     PlatformDispatcher.instance.implicitView?.viewId;

      if (viewId == null) {
        debugPrint('[xterm] Warning: viewId is null, skipping TextInput connection');
        return;
      }

      final config = TextInputConfiguration(
        viewId: viewId,  // 新增這行
        inputType: widget.inputType,
        inputAction: widget.inputAction,
        keyboardAppearance: widget.keyboardAppearance,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
      );

      _connection = TextInput.attach(this, config);

      if (_connection != null && _connection!.attached) {
        _connection!.show();
        _connection!.setEditingState(_initEditingState);
      }
    }
  } catch (e) {
    debugPrint('[xterm] _openInputConnection error: $e');
  }
}
```

## 使用方式

在 `pubspec.yaml` 中使用本地 fork：

```yaml
dependencies:
  xterm:
    path: ../xterm-fork
```

在 `TerminalView` 中設定：

```dart
TerminalView(
  terminal,
  hardwareKeyboardOnly: false,  // 使用 IME 輸入
  // ...其他設定
)
```

## 測試環境

- Flutter: 3.32.8 (stable channel)
- Dart: 3.8.1
- Platform: Windows 10/11

## 相關連結

- xterm.dart GitHub: https://github.com/TerminalStudio/xterm.dart
- pub.dev: https://pub.dev/packages/xterm
- Flutter TextInputConfiguration 文檔: https://api.flutter.dev/flutter/services/TextInputConfiguration-class.html
