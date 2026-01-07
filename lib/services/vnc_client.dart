import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:pointycastle/pointycastle.dart';

/// VNC Client implementation using RFB (Remote Framebuffer) Protocol
/// Supports RFB 3.3, 3.7, 3.8
class VNCClient {
  final String host;
  final int port;
  final String? password;

  Socket? _socket;
  StreamSubscription? _subscription;

  // Connection state
  bool _isConnected = false;
  bool get isConnected => _isConnected;

  // Screen info
  int _width = 0;
  int _height = 0;
  int get width => _width;
  int get height => _height;
  String _serverName = '';
  String get serverName => _serverName;

  // Frame buffer
  Uint8List? _frameBuffer;
  ui.Image? _currentImage;
  ui.Image? get currentImage => _currentImage;

  // Pixel format
  int _bitsPerPixel = 32;
  int _depth = 24;
  bool _bigEndian = false;
  bool _trueColor = true;
  int _redMax = 255;
  int _greenMax = 255;
  int _blueMax = 255;
  int _redShift = 16;
  int _greenShift = 8;
  int _blueShift = 0;

  // Callbacks
  final Function()? onConnected;
  final Function(String error)? onError;
  final Function()? onDisconnected;
  final Function(ui.Image image)? onFrameUpdate;

  // Buffer for incoming data
  final List<int> _buffer = [];
  int _expectedBytes = 0;
  String _state = 'init';

  VNCClient({
    required this.host,
    required this.port,
    this.password,
    this.onConnected,
    this.onError,
    this.onDisconnected,
    this.onFrameUpdate,
  });

  Future<void> connect() async {
    try {
      debugPrint('[VNC] Connecting to $host:$port');
      _socket = await Socket.connect(host, port, timeout: const Duration(seconds: 10));
      _isConnected = true;

      _subscription = _socket!.listen(
        _onData,
        onError: (error) {
          debugPrint('[VNC] Socket error: $error');
          onError?.call('Connection error: $error');
          disconnect();
        },
        onDone: () {
          debugPrint('[VNC] Socket closed');
          disconnect();
        },
      );

      debugPrint('[VNC] Connected, waiting for protocol version');
    } catch (e) {
      debugPrint('[VNC] Connection failed: $e');
      onError?.call('Connection failed: $e');
      _isConnected = false;
    }
  }

  void _onData(Uint8List data) {
    _buffer.addAll(data);
    _processBuffer();
  }

  void _processBuffer() {
    while (_buffer.isNotEmpty) {
      switch (_state) {
        case 'init':
          // Wait for protocol version (12 bytes: "RFB xxx.yyy\n")
          if (_buffer.length >= 12) {
            final version = String.fromCharCodes(_buffer.sublist(0, 12));
            debugPrint('[VNC] Server version: $version');
            _buffer.removeRange(0, 12);

            // Send our version (RFB 003.008)
            _socket?.add(Uint8List.fromList('RFB 003.008\n'.codeUnits));
            _state = 'security';
          } else {
            return;
          }
          break;

        case 'security':
          // RFB 3.8: Number of security types + list
          if (_buffer.isEmpty) return;

          final numTypes = _buffer[0];
          if (numTypes == 0) {
            // Connection failed, read error message
            _state = 'error';
            _buffer.removeAt(0);
            return;
          }

          if (_buffer.length >= 1 + numTypes) {
            final types = _buffer.sublist(1, 1 + numTypes);
            debugPrint('[VNC] Security types: $types');
            _buffer.removeRange(0, 1 + numTypes);

            // Choose security type
            // 1 = None, 2 = VNC Authentication
            if (types.contains(1) && (password == null || password!.isEmpty)) {
              // No authentication
              _socket?.add(Uint8List.fromList([1]));
              _state = 'security_result';
            } else if (types.contains(2)) {
              // VNC Authentication
              _socket?.add(Uint8List.fromList([2]));
              _state = 'vnc_auth';
            } else {
              onError?.call('No supported security type');
              disconnect();
              return;
            }
          } else {
            return;
          }
          break;

        case 'vnc_auth':
          // Wait for 16-byte challenge
          if (_buffer.length >= 16) {
            final challenge = Uint8List.fromList(_buffer.sublist(0, 16));
            _buffer.removeRange(0, 16);

            // Encrypt challenge with password using DES
            final response = _encryptChallenge(challenge, password ?? '');
            _socket?.add(response);
            _state = 'security_result';
          } else {
            return;
          }
          break;

        case 'security_result':
          // Wait for 4-byte security result
          if (_buffer.length >= 4) {
            final result = _readUint32(_buffer, 0);
            _buffer.removeRange(0, 4);

            if (result == 0) {
              debugPrint('[VNC] Authentication successful');
              // Send ClientInit (shared flag = 1)
              _socket?.add(Uint8List.fromList([1]));
              _state = 'server_init';
            } else {
              debugPrint('[VNC] Authentication failed');
              onError?.call('Authentication failed');
              disconnect();
              return;
            }
          } else {
            return;
          }
          break;

        case 'server_init':
          // Wait for ServerInit message
          // width (2) + height (2) + pixel_format (16) + name_length (4) + name
          if (_buffer.length >= 24) {
            _width = _readUint16(_buffer, 0);
            _height = _readUint16(_buffer, 2);

            // Pixel format
            _bitsPerPixel = _buffer[4];
            _depth = _buffer[5];
            _bigEndian = _buffer[6] != 0;
            _trueColor = _buffer[7] != 0;
            _redMax = _readUint16(_buffer, 8);
            _greenMax = _readUint16(_buffer, 10);
            _blueMax = _readUint16(_buffer, 12);
            _redShift = _buffer[14];
            _greenShift = _buffer[15];
            _blueShift = _buffer[16];

            final nameLength = _readUint32(_buffer, 20);

            if (_buffer.length >= 24 + nameLength) {
              _serverName = String.fromCharCodes(_buffer.sublist(24, 24 + nameLength));
              _buffer.removeRange(0, 24 + nameLength);

              debugPrint('[VNC] Server: $_serverName, Size: ${_width}x$_height');
              debugPrint('[VNC] Pixel format: $_bitsPerPixel bpp, depth $_depth');

              // Initialize frame buffer
              _frameBuffer = Uint8List(_width * _height * 4); // RGBA

              // Set preferred pixel format (RGBA 32-bit)
              _sendSetPixelFormat();

              // Request encodings
              _sendSetEncodings();

              // Request full screen update
              _sendFramebufferUpdateRequest(0, 0, _width, _height, false);

              _state = 'running';
              onConnected?.call();
            } else {
              return;
            }
          } else {
            return;
          }
          break;

        case 'running':
          _processServerMessage();
          return;

        case 'error':
          // Read error message length
          if (_buffer.length >= 4) {
            final len = _readUint32(_buffer, 0);
            if (_buffer.length >= 4 + len) {
              final msg = String.fromCharCodes(_buffer.sublist(4, 4 + len));
              _buffer.removeRange(0, 4 + len);
              onError?.call(msg);
              disconnect();
            }
          }
          return;
      }
    }
  }

  void _processServerMessage() {
    if (_buffer.isEmpty) return;

    final messageType = _buffer[0];

    switch (messageType) {
      case 0: // FramebufferUpdate
        if (_buffer.length < 4) return;

        final numRects = _readUint16(_buffer, 2);
        int offset = 4;

        for (int i = 0; i < numRects; i++) {
          if (_buffer.length < offset + 12) return;

          final x = _readUint16(_buffer, offset);
          final y = _readUint16(_buffer, offset + 2);
          final w = _readUint16(_buffer, offset + 4);
          final h = _readUint16(_buffer, offset + 6);
          final encoding = _readInt32(_buffer, offset + 8);
          offset += 12;

          if (encoding == 0) {
            // Raw encoding
            final bytesPerPixel = _bitsPerPixel ~/ 8;
            final dataLen = w * h * bytesPerPixel;

            if (_buffer.length < offset + dataLen) return;

            // Copy pixel data to frame buffer
            for (int py = 0; py < h; py++) {
              for (int px = 0; px < w; px++) {
                final srcOffset = offset + (py * w + px) * bytesPerPixel;
                final dstOffset = ((y + py) * _width + (x + px)) * 4;

                if (dstOffset + 3 < _frameBuffer!.length && srcOffset + bytesPerPixel <= _buffer.length) {
                  // Convert to RGBA
                  int r, g, b;
                  if (bytesPerPixel == 4) {
                    r = (_buffer[srcOffset + _redShift ~/ 8] >> (_redShift % 8)) & _redMax;
                    g = (_buffer[srcOffset + _greenShift ~/ 8] >> (_greenShift % 8)) & _greenMax;
                    b = (_buffer[srcOffset + _blueShift ~/ 8] >> (_blueShift % 8)) & _blueMax;
                  } else {
                    r = _buffer[srcOffset];
                    g = _buffer[srcOffset + 1];
                    b = _buffer[srcOffset + 2];
                  }

                  _frameBuffer![dstOffset] = (r * 255 ~/ (_redMax > 0 ? _redMax : 255));
                  _frameBuffer![dstOffset + 1] = (g * 255 ~/ (_greenMax > 0 ? _greenMax : 255));
                  _frameBuffer![dstOffset + 2] = (b * 255 ~/ (_blueMax > 0 ? _blueMax : 255));
                  _frameBuffer![dstOffset + 3] = 255; // Alpha
                }
              }
            }

            offset += dataLen;
          } else if (encoding == 1) {
            // CopyRect encoding
            if (_buffer.length < offset + 4) return;
            final srcX = _readUint16(_buffer, offset);
            final srcY = _readUint16(_buffer, offset + 2);
            offset += 4;

            // Copy from source to destination
            for (int py = 0; py < h; py++) {
              for (int px = 0; px < w; px++) {
                final srcOffset = ((srcY + py) * _width + (srcX + px)) * 4;
                final dstOffset = ((y + py) * _width + (x + px)) * 4;

                if (dstOffset + 3 < _frameBuffer!.length && srcOffset + 3 < _frameBuffer!.length) {
                  _frameBuffer![dstOffset] = _frameBuffer![srcOffset];
                  _frameBuffer![dstOffset + 1] = _frameBuffer![srcOffset + 1];
                  _frameBuffer![dstOffset + 2] = _frameBuffer![srcOffset + 2];
                  _frameBuffer![dstOffset + 3] = _frameBuffer![srcOffset + 3];
                }
              }
            }
          } else {
            debugPrint('[VNC] Unsupported encoding: $encoding');
            // Skip unknown encoding - can't determine size, so disconnect
            onError?.call('Unsupported encoding: $encoding');
            disconnect();
            return;
          }
        }

        _buffer.removeRange(0, offset);

        // Create image from frame buffer
        _updateImage();

        // Request next update
        _sendFramebufferUpdateRequest(0, 0, _width, _height, true);
        break;

      case 1: // SetColourMapEntries - not supported
        if (_buffer.length < 6) return;
        final numColors = _readUint16(_buffer, 4);
        final len = 6 + numColors * 6;
        if (_buffer.length < len) return;
        _buffer.removeRange(0, len);
        break;

      case 2: // Bell
        _buffer.removeAt(0);
        debugPrint('[VNC] Bell');
        break;

      case 3: // ServerCutText
        if (_buffer.length < 8) return;
        final len = _readUint32(_buffer, 4);
        if (_buffer.length < 8 + len) return;
        final text = String.fromCharCodes(_buffer.sublist(8, 8 + len));
        _buffer.removeRange(0, 8 + len);
        debugPrint('[VNC] Server clipboard: $text');
        break;

      default:
        debugPrint('[VNC] Unknown message type: $messageType');
        _buffer.removeAt(0);
    }
  }

  void _updateImage() async {
    if (_frameBuffer == null || _width == 0 || _height == 0) return;

    try {
      final completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        _frameBuffer!,
        _width,
        _height,
        ui.PixelFormat.rgba8888,
        (image) => completer.complete(image),
      );

      _currentImage = await completer.future;
      onFrameUpdate?.call(_currentImage!);
    } catch (e) {
      debugPrint('[VNC] Error creating image: $e');
    }
  }

  void _sendSetPixelFormat() {
    // Set pixel format to BGRA 32-bit (common format)
    final msg = Uint8List(20);
    msg[0] = 0; // Message type
    // bytes 1-3 padding
    msg[4] = 32; // bits-per-pixel
    msg[5] = 24; // depth
    msg[6] = 0; // big-endian = false
    msg[7] = 1; // true-colour = true
    // Red max (16-bit, big-endian in protocol)
    msg[8] = 0; msg[9] = 255;
    // Green max
    msg[10] = 0; msg[11] = 255;
    // Blue max
    msg[12] = 0; msg[13] = 255;
    // Shifts
    msg[14] = 0; // red shift
    msg[15] = 8; // green shift
    msg[16] = 16; // blue shift
    // padding bytes 17-19

    _socket?.add(msg);

    // Update our local format
    _bitsPerPixel = 32;
    _depth = 24;
    _bigEndian = false;
    _trueColor = true;
    _redMax = 255;
    _greenMax = 255;
    _blueMax = 255;
    _redShift = 0;
    _greenShift = 8;
    _blueShift = 16;
  }

  void _sendSetEncodings() {
    // Request Raw and CopyRect encodings
    final encodings = [0, 1]; // Raw, CopyRect
    final msg = Uint8List(4 + encodings.length * 4);
    msg[0] = 2; // Message type
    // byte 1 padding
    msg[2] = 0;
    msg[3] = encodings.length;

    for (int i = 0; i < encodings.length; i++) {
      final offset = 4 + i * 4;
      _writeInt32(msg, offset, encodings[i]);
    }

    _socket?.add(msg);
  }

  void _sendFramebufferUpdateRequest(int x, int y, int w, int h, bool incremental) {
    final msg = Uint8List(10);
    msg[0] = 3; // Message type
    msg[1] = incremental ? 1 : 0;
    _writeUint16(msg, 2, x);
    _writeUint16(msg, 4, y);
    _writeUint16(msg, 6, w);
    _writeUint16(msg, 8, h);
    _socket?.add(msg);
  }

  void sendPointerEvent(int x, int y, int buttons) {
    if (!_isConnected || _socket == null) return;

    final msg = Uint8List(6);
    msg[0] = 5; // Message type
    msg[1] = buttons;
    _writeUint16(msg, 2, x.clamp(0, _width - 1));
    _writeUint16(msg, 4, y.clamp(0, _height - 1));
    _socket?.add(msg);
  }

  void sendKeyEvent(int key, bool down) {
    if (!_isConnected || _socket == null) return;

    final msg = Uint8List(8);
    msg[0] = 4; // Message type
    msg[1] = down ? 1 : 0;
    // bytes 2-3 padding
    _writeUint32(msg, 4, key);
    _socket?.add(msg);
  }

  void disconnect() {
    _isConnected = false;
    _subscription?.cancel();
    _socket?.destroy();
    _socket = null;
    _buffer.clear();
    _state = 'init';
    onDisconnected?.call();
  }

  // DES encryption for VNC authentication
  Uint8List _encryptChallenge(Uint8List challenge, String password) {
    // VNC uses a modified DES where bits in each key byte are reversed
    final key = Uint8List(8);
    final pwd = password.padRight(8, '\x00').substring(0, 8).codeUnits;

    for (int i = 0; i < 8; i++) {
      // Reverse bits in each byte (VNC-specific modification)
      int b = pwd[i];
      int rb = 0;
      for (int j = 0; j < 8; j++) {
        rb |= ((b >> j) & 1) << (7 - j);
      }
      key[i] = rb;
    }

    // Use proper DES encryption with pointycastle registry
    final cipher = BlockCipher('DES/ECB')..init(true, KeyParameter(key));

    final result = Uint8List(16);

    // Encrypt first 8-byte block
    cipher.processBlock(challenge, 0, result, 0);
    // Encrypt second 8-byte block
    cipher.processBlock(challenge, 8, result, 8);

    return result;
  }

  // Helper methods for reading/writing binary data
  int _readUint16(List<int> data, int offset) {
    return (data[offset] << 8) | data[offset + 1];
  }

  int _readUint32(List<int> data, int offset) {
    return (data[offset] << 24) | (data[offset + 1] << 16) |
           (data[offset + 2] << 8) | data[offset + 3];
  }

  int _readInt32(List<int> data, int offset) {
    final unsigned = _readUint32(data, offset);
    return unsigned >= 0x80000000 ? unsigned - 0x100000000 : unsigned;
  }

  void _writeUint16(Uint8List data, int offset, int value) {
    data[offset] = (value >> 8) & 0xFF;
    data[offset + 1] = value & 0xFF;
  }

  void _writeUint32(Uint8List data, int offset, int value) {
    data[offset] = (value >> 24) & 0xFF;
    data[offset + 1] = (value >> 16) & 0xFF;
    data[offset + 2] = (value >> 8) & 0xFF;
    data[offset + 3] = value & 0xFF;
  }

  void _writeInt32(Uint8List data, int offset, int value) {
    _writeUint32(data, offset, value < 0 ? value + 0x100000000 : value);
  }
}
