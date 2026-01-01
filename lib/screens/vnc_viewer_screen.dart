import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import '../services/vnc_client.dart';

/// VNC Viewer Screen - 顯示 VNC 遠端桌面
class VNCViewerScreen extends StatefulWidget {
  final String host;
  final int port;
  final String? password;
  final String? connectionName;

  const VNCViewerScreen({
    Key? key,
    required this.host,
    required this.port,
    this.password,
    this.connectionName,
  }) : super(key: key);

  @override
  State<VNCViewerScreen> createState() => _VNCViewerScreenState();
}

class _VNCViewerScreenState extends State<VNCViewerScreen> {
  VNCClient? _client;
  ui.Image? _currentFrame;
  bool _isConnecting = true;
  String? _error;
  bool _isFullscreen = false;

  // 滑鼠按鈕狀態
  int _mouseButtons = 0;

  // 焦點節點用於鍵盤輸入
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _connect();
  }

  @override
  void dispose() {
    _client?.disconnect();
    _focusNode.dispose();
    super.dispose();
  }

  void _connect() {
    setState(() {
      _isConnecting = true;
      _error = null;
    });

    _client = VNCClient(
      host: widget.host,
      port: widget.port,
      password: widget.password,
      onConnected: () {
        debugPrint('[VNC Viewer] Connected');
        if (mounted) {
          setState(() {
            _isConnecting = false;
          });
        }
      },
      onError: (error) {
        debugPrint('[VNC Viewer] Error: $error');
        if (mounted) {
          setState(() {
            _isConnecting = false;
            _error = error;
          });
        }
      },
      onDisconnected: () {
        debugPrint('[VNC Viewer] Disconnected');
        if (mounted) {
          setState(() {
            _isConnecting = false;
          });
        }
      },
      onFrameUpdate: (image) {
        if (mounted) {
          setState(() {
            _currentFrame = image;
          });
        }
      },
    );

    _client!.connect();
  }

  void _toggleFullscreen() {
    setState(() {
      _isFullscreen = !_isFullscreen;
    });
  }

  void _handlePointerEvent(PointerEvent event, BoxConstraints constraints) {
    if (_client == null || !_client!.isConnected || _currentFrame == null) return;

    // 計算遠端座標
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null) return;

    // 計算顯示區域與實際 VNC 畫面的比例
    final displayWidth = constraints.maxWidth;
    final displayHeight = constraints.maxHeight;
    final vncWidth = _client!.width.toDouble();
    final vncHeight = _client!.height.toDouble();

    // 保持長寬比的縮放
    final scaleX = displayWidth / vncWidth;
    final scaleY = displayHeight / vncHeight;
    final scale = scaleX < scaleY ? scaleX : scaleY;

    final scaledWidth = vncWidth * scale;
    final scaledHeight = vncHeight * scale;
    final offsetX = (displayWidth - scaledWidth) / 2;
    final offsetY = (displayHeight - scaledHeight) / 2;

    // 轉換座標
    final localX = (event.localPosition.dx - offsetX) / scale;
    final localY = (event.localPosition.dy - offsetY) / scale;

    // 檢查是否在 VNC 畫面範圍內
    if (localX < 0 || localX >= vncWidth || localY < 0 || localY >= vncHeight) {
      return;
    }

    final x = localX.round();
    final y = localY.round();

    // 處理滑鼠按鈕
    if (event is PointerDownEvent) {
      if (event.buttons & kPrimaryButton != 0) {
        _mouseButtons |= 1; // 左鍵
      }
      if (event.buttons & kSecondaryButton != 0) {
        _mouseButtons |= 4; // 右鍵
      }
      if (event.buttons & kMiddleMouseButton != 0) {
        _mouseButtons |= 2; // 中鍵
      }
    } else if (event is PointerUpEvent) {
      _mouseButtons = 0;
    } else if (event is PointerScrollEvent) {
      // 滾輪事件
      if (event.scrollDelta.dy < 0) {
        _client!.sendPointerEvent(x, y, 8); // 滾輪上
        _client!.sendPointerEvent(x, y, 0);
      } else if (event.scrollDelta.dy > 0) {
        _client!.sendPointerEvent(x, y, 16); // 滾輪下
        _client!.sendPointerEvent(x, y, 0);
      }
      return;
    }

    _client!.sendPointerEvent(x, y, _mouseButtons);
  }

  void _handleKeyEvent(KeyEvent event) {
    if (_client == null || !_client!.isConnected) return;

    final key = _convertKeyToX11(event.logicalKey);
    if (key != 0) {
      _client!.sendKeyEvent(key, event is KeyDownEvent);
    }
  }

  // 將 Flutter 按鍵轉換為 X11 keysym
  int _convertKeyToX11(LogicalKeyboardKey key) {
    // 常用按鍵映射
    final Map<LogicalKeyboardKey, int> keyMap = {
      LogicalKeyboardKey.escape: 0xFF1B,
      LogicalKeyboardKey.f1: 0xFFBE,
      LogicalKeyboardKey.f2: 0xFFBF,
      LogicalKeyboardKey.f3: 0xFFC0,
      LogicalKeyboardKey.f4: 0xFFC1,
      LogicalKeyboardKey.f5: 0xFFC2,
      LogicalKeyboardKey.f6: 0xFFC3,
      LogicalKeyboardKey.f7: 0xFFC4,
      LogicalKeyboardKey.f8: 0xFFC5,
      LogicalKeyboardKey.f9: 0xFFC6,
      LogicalKeyboardKey.f10: 0xFFC7,
      LogicalKeyboardKey.f11: 0xFFC8,
      LogicalKeyboardKey.f12: 0xFFC9,
      LogicalKeyboardKey.backspace: 0xFF08,
      LogicalKeyboardKey.tab: 0xFF09,
      LogicalKeyboardKey.enter: 0xFF0D,
      LogicalKeyboardKey.shiftLeft: 0xFFE1,
      LogicalKeyboardKey.shiftRight: 0xFFE2,
      LogicalKeyboardKey.controlLeft: 0xFFE3,
      LogicalKeyboardKey.controlRight: 0xFFE4,
      LogicalKeyboardKey.altLeft: 0xFFE9,
      LogicalKeyboardKey.altRight: 0xFFEA,
      LogicalKeyboardKey.capsLock: 0xFFE5,
      LogicalKeyboardKey.space: 0x0020,
      LogicalKeyboardKey.insert: 0xFF63,
      LogicalKeyboardKey.delete: 0xFFFF,
      LogicalKeyboardKey.home: 0xFF50,
      LogicalKeyboardKey.end: 0xFF57,
      LogicalKeyboardKey.pageUp: 0xFF55,
      LogicalKeyboardKey.pageDown: 0xFF56,
      LogicalKeyboardKey.arrowUp: 0xFF52,
      LogicalKeyboardKey.arrowDown: 0xFF54,
      LogicalKeyboardKey.arrowLeft: 0xFF51,
      LogicalKeyboardKey.arrowRight: 0xFF53,
      LogicalKeyboardKey.numLock: 0xFF7F,
      LogicalKeyboardKey.scrollLock: 0xFF14,
      LogicalKeyboardKey.printScreen: 0xFF61,
      LogicalKeyboardKey.pause: 0xFF13,
    };

    if (keyMap.containsKey(key)) {
      return keyMap[key]!;
    }

    // 一般字元 (ASCII)
    final keyLabel = key.keyLabel;
    if (keyLabel.length == 1) {
      return keyLabel.codeUnitAt(0);
    }

    return 0;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: _isFullscreen ? null : AppBar(
        backgroundColor: Colors.grey[900],
        title: Text(
          widget.connectionName ?? 'VNC: ${widget.host}:${widget.port}',
          style: const TextStyle(fontSize: 14),
        ),
        actions: [
          // 連線狀態指示器
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 8),
            child: Center(
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _client?.isConnected == true ? Colors.green : Colors.red,
                ),
              ),
            ),
          ),
          // 伺服器資訊
          if (_client?.isConnected == true)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: Text(
                  '${_client!.width}x${_client!.height}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ),
            ),
          // 全螢幕按鈕
          IconButton(
            icon: Icon(_isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
            onPressed: _toggleFullscreen,
            tooltip: _isFullscreen ? '退出全螢幕' : '全螢幕',
          ),
          // 重新連線按鈕
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _connect,
            tooltip: '重新連線',
          ),
          // 關閉按鈕
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () {
              _client?.disconnect();
              Navigator.of(context).pop();
            },
            tooltip: '關閉',
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isConnecting) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text(
              '正在連線...',
              style: TextStyle(color: Colors.white),
            ),
          ],
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 64, color: Colors.red),
            const SizedBox(height: 16),
            Text(
              '連線失敗',
              style: const TextStyle(color: Colors.white, fontSize: 18),
            ),
            const SizedBox(height: 8),
            Text(
              _error!,
              style: const TextStyle(color: Colors.grey),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _connect,
              icon: const Icon(Icons.refresh),
              label: const Text('重試'),
            ),
          ],
        ),
      );
    }

    if (_currentFrame == null) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text(
              '等待畫面...',
              style: TextStyle(color: Colors.white),
            ),
          ],
        ),
      );
    }

    return KeyboardListener(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return MouseRegion(
            cursor: SystemMouseCursors.precise,
            child: Listener(
              onPointerDown: (e) => _handlePointerEvent(e, constraints),
              onPointerUp: (e) => _handlePointerEvent(e, constraints),
              onPointerMove: (e) => _handlePointerEvent(e, constraints),
              onPointerSignal: (e) => _handlePointerEvent(e, constraints),
              child: GestureDetector(
                onTap: () => _focusNode.requestFocus(),
                child: Container(
                  width: constraints.maxWidth,
                  height: constraints.maxHeight,
                  color: Colors.black,
                  child: Center(
                    child: CustomPaint(
                      size: Size(
                        constraints.maxWidth,
                        constraints.maxHeight,
                      ),
                      painter: _VNCPainter(
                        image: _currentFrame!,
                        containerWidth: constraints.maxWidth,
                        containerHeight: constraints.maxHeight,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 自訂繪製器用於繪製 VNC 畫面
class _VNCPainter extends CustomPainter {
  final ui.Image image;
  final double containerWidth;
  final double containerHeight;

  _VNCPainter({
    required this.image,
    required this.containerWidth,
    required this.containerHeight,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final imageWidth = image.width.toDouble();
    final imageHeight = image.height.toDouble();

    // 計算縮放以適應容器並保持長寬比
    final scaleX = containerWidth / imageWidth;
    final scaleY = containerHeight / imageHeight;
    final scale = scaleX < scaleY ? scaleX : scaleY;

    final scaledWidth = imageWidth * scale;
    final scaledHeight = imageHeight * scale;

    // 居中
    final offsetX = (containerWidth - scaledWidth) / 2;
    final offsetY = (containerHeight - scaledHeight) / 2;

    final srcRect = Rect.fromLTWH(0, 0, imageWidth, imageHeight);
    final dstRect = Rect.fromLTWH(offsetX, offsetY, scaledWidth, scaledHeight);

    canvas.drawImageRect(
      image,
      srcRect,
      dstRect,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(covariant _VNCPainter oldDelegate) {
    return oldDelegate.image != image;
  }
}
