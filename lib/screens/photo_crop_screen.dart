import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 裁剪框与图片显示区域的坐标换算（纯函数，可单测）：
/// [cropRect] 是裁剪框在布局坐标系里的矩形，[imageRect] 是图片按
/// contain 适配后在同一坐标系里的实际显示区域，[imageSize] 是
/// 图片本身的像素尺寸。返回裁剪框对应的原图像素矩形（已夹到图片内）。
math.Rectangle<int> cropRectToPixels({
  required Rect cropRect,
  required Rect imageRect,
  required Size imageSize,
}) {
  final scale = imageRect.width / imageSize.width;
  final intersect = cropRect.intersect(imageRect);
  final left = ((intersect.left - imageRect.left) / scale)
      .round()
      .clamp(0, imageSize.width.toInt() - 1);
  final top = ((intersect.top - imageRect.top) / scale)
      .round()
      .clamp(0, imageSize.height.toInt() - 1);
  final right = ((intersect.right - imageRect.left) / scale)
      .round()
      .clamp(0, imageSize.width.toInt());
  final bottom = ((intersect.bottom - imageRect.top) / scale)
      .round()
      .clamp(0, imageSize.height.toInt());
  return math.Rectangle<int>(
    left,
    top,
    math.max(1, right - left),
    math.max(1, bottom - top),
  );
}

/// 照片裁剪页（第 4 条）：全本地。
/// 图片按 contain 适配显示；裁剪框可拖动（框内拖动移动，拖四角缩放），
/// 确认后返回原图像素坐标的裁剪矩形（由调用方执行裁剪并重认），
/// 取消返回 null。
/// [willReRecognize] 只控制底部提示文案：true 表示确认后将重新识别
/// （上传后裁剪），false 表示确认后按裁剪后的照片识别（上传时裁剪）。
class PhotoCropScreen extends StatefulWidget {
  const PhotoCropScreen({
    super.key,
    required this.imagePath,
    this.willReRecognize = true,
  });

  final String imagePath;
  final bool willReRecognize;

  @override
  State<PhotoCropScreen> createState() => _PhotoCropScreenState();
}

enum _DragMode { move, topLeft, topRight, bottomLeft, bottomRight }

class _PhotoCropScreenState extends State<PhotoCropScreen> {
  static const double _minCropSize = 48;
  static const double _handleHit = 28;

  Size? _imageSize;
  String? _loadError;
  Rect? _cropRect;
  _DragMode? _dragMode;
  Offset? _dragStart;
  Rect? _dragStartRect;

  @override
  void initState() {
    super.initState();
    _loadImageSize();
  }

  Future<void> _loadImageSize() async {
    final provider = FileImage(File(widget.imagePath));
    final stream = provider.resolve(const ImageConfiguration());
    final completer = Completer<ImageInfo>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!completer.isCompleted) completer.complete(info);
        stream.removeListener(listener);
      },
      onError: (error, _) {
        if (!completer.isCompleted) completer.completeError(error);
        stream.removeListener(listener);
      },
    );
    stream.addListener(listener);
    try {
      final info = await completer.future;
      if (!mounted) return;
      setState(() {
        _imageSize =
            Size(info.image.width.toDouble(), info.image.height.toDouble());
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadError = '图片无法读取');
    }
  }

  /// 图片按 contain 适配后在 [size] 布局里的实际显示区域。
  Rect _imageRect(Size size, Size imageSize) {
    final scale = math.min(
      size.width / imageSize.width,
      size.height / imageSize.height,
    );
    final w = imageSize.width * scale;
    final h = imageSize.height * scale;
    return Rect.fromLTWH((size.width - w) / 2, (size.height - h) / 2, w, h);
  }

  void _initCropRect(Size size) {
    if (_cropRect != null || _imageSize == null) return;
    final rect = _imageRect(size, _imageSize!);
    final w = rect.width * 0.8;
    final h = rect.height * 0.8;
    _cropRect = Rect.fromLTWH(
      rect.left + (rect.width - w) / 2,
      rect.top + (rect.height - h) / 2,
      w,
      h,
    );
  }

  _DragMode _modeFor(Offset pos, Rect crop) {
    if ((pos - crop.topLeft).distance < _handleHit) return _DragMode.topLeft;
    if ((pos - crop.topRight).distance < _handleHit) {
      return _DragMode.topRight;
    }
    if ((pos - crop.bottomLeft).distance < _handleHit) {
      return _DragMode.bottomLeft;
    }
    if ((pos - crop.bottomRight).distance < _handleHit) {
      return _DragMode.bottomRight;
    }
    return _DragMode.move;
  }

  void _onPanStart(DragStartDetails details) {
    final crop = _cropRect;
    if (crop == null) return;
    _dragMode = _modeFor(details.localPosition, crop);
    _dragStart = details.localPosition;
    _dragStartRect = crop;
  }

  void _onPanUpdate(DragUpdateDetails details) {
    final mode = _dragMode;
    final start = _dragStart;
    final startRect = _dragStartRect;
    final imageSize = _imageSize;
    if (mode == null || start == null || startRect == null) return;
    final delta = details.localPosition - start;
    var next = startRect;
    switch (mode) {
      case _DragMode.move:
        next = next.shift(delta);
      case _DragMode.topLeft:
        next = Rect.fromLTRB(
          startRect.left + delta.dx,
          startRect.top + delta.dy,
          startRect.right,
          startRect.bottom,
        );
      case _DragMode.topRight:
        next = Rect.fromLTRB(
          startRect.left,
          startRect.top + delta.dy,
          startRect.right + delta.dx,
          startRect.bottom,
        );
      case _DragMode.bottomLeft:
        next = Rect.fromLTRB(
          startRect.left + delta.dx,
          startRect.top,
          startRect.right,
          startRect.bottom + delta.dy,
        );
      case _DragMode.bottomRight:
        next = Rect.fromLTRB(
          startRect.left,
          startRect.top,
          startRect.right + delta.dx,
          startRect.bottom + delta.dy,
        );
    }
    // 宽高不小于最小值、且不超出图片显示区域。
    final imageRect = _imageRect(_layoutSize!, imageSize!);
    var left = next.left.clamp(imageRect.left, imageRect.right - _minCropSize);
    var top = next.top.clamp(imageRect.top, imageRect.bottom - _minCropSize);
    var right =
        next.right.clamp(imageRect.left + _minCropSize, imageRect.right);
    var bottom =
        next.bottom.clamp(imageRect.top + _minCropSize, imageRect.bottom);
    if (right - left < _minCropSize) {
      if (mode == _DragMode.topLeft || mode == _DragMode.bottomLeft) {
        left = right - _minCropSize;
      } else {
        right = left + _minCropSize;
      }
    }
    if (bottom - top < _minCropSize) {
      if (mode == _DragMode.topLeft || mode == _DragMode.topRight) {
        top = bottom - _minCropSize;
      } else {
        bottom = top + _minCropSize;
      }
    }
    setState(() {
      _cropRect = Rect.fromLTRB(left, top, right, bottom);
    });
  }

  void _onPanEnd(DragEndDetails _) {
    _dragMode = null;
    _dragStart = null;
    _dragStartRect = null;
  }

  Size? _layoutSize;

  void _confirm() {
    final crop = _cropRect;
    final imageSize = _imageSize;
    final layout = _layoutSize;
    if (crop == null || imageSize == null || layout == null) return;
    final pixels = cropRectToPixels(
      cropRect: crop,
      imageRect: _imageRect(layout, imageSize),
      imageSize: imageSize,
    );
    Navigator.of(context).pop<math.Rectangle<int>>(pixels);
  }

  Widget _shade(Rect crop, Size size) {
    // 裁剪框外罩一层半透明遮罩，框内保持原图亮度。
    return Stack(
      children: [
        Positioned(
          left: 0,
          top: 0,
          width: size.width,
          height: crop.top,
          child: Container(color: Colors.black54),
        ),
        Positioned(
          left: 0,
          top: crop.bottom,
          width: size.width,
          height: size.height - crop.bottom,
          child: Container(color: Colors.black54),
        ),
        Positioned(
          left: 0,
          top: crop.top,
          width: crop.left,
          height: crop.height,
          child: Container(color: Colors.black54),
        ),
        Positioned(
          left: crop.right,
          top: crop.top,
          width: size.width - crop.right,
          height: crop.height,
          child: Container(color: Colors.black54),
        ),
      ],
    );
  }

  Widget _handle(Offset center) {
    return Positioned(
      left: center.dx - 12,
      top: center.dy - 12,
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.black54, width: 1),
          borderRadius: BorderRadius.circular(4),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('裁剪照片'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消', style: TextStyle(color: Colors.white)),
          ),
          TextButton(
            onPressed: _cropRect == null ? null : _confirm,
            child: const Text('确认裁剪',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
      body: _loadError != null
          ? Center(
              child: Text(_loadError!,
                  style: const TextStyle(color: Colors.white70)),
            )
          : _imageSize == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final size = Size(
                            constraints.maxWidth,
                            constraints.maxHeight,
                          );
                          _layoutSize = size;
                          _initCropRect(size);
                          final imageSize = _imageSize!;
                          final imageRect = _imageRect(size, imageSize);
                          final crop = _cropRect;
                          return GestureDetector(
                            onPanStart: _onPanStart,
                            onPanUpdate: _onPanUpdate,
                            onPanEnd: _onPanEnd,
                            child: Stack(
                              children: [
                                Positioned.fromRect(
                                  rect: imageRect,
                                  child: Image.file(
                                    File(widget.imagePath),
                                    fit: BoxFit.fill,
                                  ),
                                ),
                                if (crop != null) ...[
                                  _shade(crop, size),
                                  Positioned.fromRect(
                                    rect: crop,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 2,
                                        ),
                                      ),
                                    ),
                                  ),
                                  _handle(crop.topLeft),
                                  _handle(crop.topRight),
                                  _handle(crop.bottomLeft),
                                  _handle(crop.bottomRight),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                      child: Text(
                        widget.willReRecognize
                            ? '拖动框内移动位置，拖四角调整大小；确认后将重新识别照片内容'
                            : '拖动框内移动位置，拖四角调整大小；确认后将按裁剪后的照片识别',
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 13),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ),
    );
  }
}
