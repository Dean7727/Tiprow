import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import '../services/vnc_client.dart';
import '../widgets/ui/app_ui.dart';

class VNCViewerScreen extends StatefulWidget {
  final String host;
  final int port;
  final String? password;
  final String? connectionName;

  const VNCViewerScreen({
    super.key,
    required this.host,
    required this.port,
    this.password,
    this.connectionName,
  });

  @override
  State<VNCViewerScreen> createState() => _VNCViewerScreenState();
}

class _VNCViewerScreenState extends State<VNCViewerScreen> {
  VNCClient? _client;
  ui.Image? _frame;
  bool _connecting = true;
  String? _error;
  bool _fullscreen = false;
  int _buttons = 0;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _connect();
  }

  @override
  void dispose() {
    _client?.disconnect();
    _focus.dispose();
    super.dispose();
  }

  void _connect() {
    setState(() {
      _connecting = true;
      _error = null;
    });
    _client = VNCClient(
      host: widget.host,
      port: widget.port,
      password: widget.password,
      onConnected: () {
        if (mounted) setState(() => _connecting = false);
      },
      onError: (e) {
        if (mounted) {
          setState(() {
            _connecting = false;
            _error = e;
          });
        }
      },
      onDisconnected: () {
        if (mounted) setState(() => _connecting = false);
      },
      onFrameUpdate: (img) {
        if (mounted) setState(() => _frame = img);
      },
    );
    _client!.connect();
  }

  void _handlePointer(PointerEvent e, BoxConstraints c) {
    if (_client == null || !_client!.isConnected || _frame == null) return;
    final vw = _client!.width.toDouble();
    final vh = _client!.height.toDouble();
    final sx = c.maxWidth / vw;
    final sy = c.maxHeight / vh;
    final s = sx < sy ? sx : sy;
    final sw = vw * s;
    final sh = vh * s;
    final ox = (c.maxWidth - sw) / 2;
    final oy = (c.maxHeight - sh) / 2;
    final lx = (e.localPosition.dx - ox) / s;
    final ly = (e.localPosition.dy - oy) / s;
    if (lx < 0 || lx >= vw || ly < 0 || ly >= vh) return;
    final x = lx.round();
    final y = ly.round();

    if (e is PointerDownEvent) {
      if (e.buttons & kPrimaryButton != 0) _buttons |= 1;
      if (e.buttons & kSecondaryButton != 0) _buttons |= 4;
      if (e.buttons & kMiddleMouseButton != 0) _buttons |= 2;
    } else if (e is PointerUpEvent) {
      _buttons = 0;
    } else if (e is PointerScrollEvent) {
      if (e.scrollDelta.dy < 0) {
        _client!.sendPointerEvent(x, y, 8);
        _client!.sendPointerEvent(x, y, 0);
      } else if (e.scrollDelta.dy > 0) {
        _client!.sendPointerEvent(x, y, 16);
        _client!.sendPointerEvent(x, y, 0);
      }
      return;
    }
    _client!.sendPointerEvent(x, y, _buttons);
  }

  void _handleKey(KeyEvent e) {
    if (_client == null || !_client!.isConnected) return;
    final ks = _keysymFor(e.logicalKey);
    if (ks != 0) _client!.sendKeyEvent(ks, e is KeyDownEvent);
  }

  int _keysymFor(LogicalKeyboardKey k) {
    final map = <LogicalKeyboardKey, int>{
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
    final hit = map[k];
    if (hit != null) return hit;
    final label = k.keyLabel;
    if (label.length == 1) return label.codeUnitAt(0);
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        top: !_fullscreen,
        child: Column(
          children: [
            if (!_fullscreen) _buildBar(t),
            Expanded(child: _buildBody(t)),
          ],
        ),
      ),
    );
  }

  Widget _buildBar(AppTheme t) {
    final connected = _client?.isConnected == true;
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.space4),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(bottom: BorderSide(color: t.border)),
      ),
      child: Row(children: [
        Icon(Icons.desktop_windows_outlined, size: 14, color: t.textSecondary),
        const SizedBox(width: 8),
        Text(widget.connectionName ?? 'VNC session',
            style: t.body(size: 13, weight: FontWeight.w600)),
        const SizedBox(width: 8),
        Text('${widget.host}:${widget.port}',
            style: t.mono(size: 11, color: t.textTertiary)),
        const SizedBox(width: AppTheme.space3),
        StatusPill(
          label: connected ? 'CONNECTED' : (_error != null ? 'ERROR' : 'IDLE'),
          kind: connected
              ? StatusKind.success
              : (_error != null ? StatusKind.danger : StatusKind.neutral),
        ),
        if (connected && _client != null) ...[
          const SizedBox(width: 6),
          StatusPill(
            label: '${_client!.width}×${_client!.height}',
            kind: StatusKind.neutral,
          ),
        ],
        const Spacer(),
        AppButton.ghost(
          label: 'Reconnect',
          icon: Icons.refresh,
          size: AppButtonSize.sm,
          onPressed: _connect,
        ),
        const SizedBox(width: 6),
        AppButton.ghost(
          label: _fullscreen ? 'Exit fullscreen' : 'Fullscreen',
          icon: _fullscreen
              ? Icons.fullscreen_exit
              : Icons.fullscreen_outlined,
          size: AppButtonSize.sm,
          onPressed: () => setState(() => _fullscreen = !_fullscreen),
        ),
        const SizedBox(width: 6),
        AppButton.danger(
          label: 'Close',
          icon: Icons.close,
          size: AppButtonSize.sm,
          onPressed: () {
            _client?.disconnect();
            Navigator.of(context).pop();
          },
        ),
      ]),
    );
  }

  Widget _buildBody(AppTheme t) {
    if (_connecting) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                  strokeWidth: 1.6, color: t.accent),
            ),
            const SizedBox(height: 14),
            Text('connecting to ${widget.host}…',
                style: t.mono(size: 12, color: t.textSecondary)),
          ],
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: AppEmptyState(
            icon: Icons.wifi_off_outlined,
            title: 'Connection failed',
            message: _error,
            action: AppButton.primary(
                label: 'Retry', icon: Icons.refresh, onPressed: _connect),
          ),
        ),
      );
    }
    if (_frame == null) {
      return Center(
        child: Text('awaiting frame…',
            style: t.mono(size: 12, color: t.textSecondary)),
      );
    }
    return KeyboardListener(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: LayoutBuilder(
        builder: (context, c) => MouseRegion(
          cursor: SystemMouseCursors.precise,
          child: Listener(
            onPointerDown: (e) => _handlePointer(e, c),
            onPointerUp: (e) => _handlePointer(e, c),
            onPointerMove: (e) => _handlePointer(e, c),
            onPointerSignal: (e) => _handlePointer(e, c),
            child: GestureDetector(
              onTap: () => _focus.requestFocus(),
              child: Container(
                width: c.maxWidth,
                height: c.maxHeight,
                color: Colors.black,
                child: CustomPaint(
                  size: Size(c.maxWidth, c.maxHeight),
                  painter: _VNCPainter(
                    image: _frame!,
                    containerWidth: c.maxWidth,
                    containerHeight: c.maxHeight,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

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
    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    final sx = containerWidth / iw;
    final sy = containerHeight / ih;
    final s = sx < sy ? sx : sy;
    final sw = iw * s;
    final sh = ih * s;
    final ox = (containerWidth - sw) / 2;
    final oy = (containerHeight - sh) / 2;
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, iw, ih),
      Rect.fromLTWH(ox, oy, sw, sh),
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(covariant _VNCPainter old) => old.image != image;
}
