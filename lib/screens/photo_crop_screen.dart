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

/// 把裁剪框按固定比例重算（第 4 条 a）：以 [fixedCorner] 对角为锚点，
/// 取当前宽为基准、另一边按比例算；超出图片区时按另一边反推。
/// 纯函数，可单测。锚点在左则框向右伸展，在右则向左伸展；
/// 在上则框向下伸展，在下则向上伸展。
Rect fitCropRectToAspect({
  required Rect rect,
  required double aspect,
  required Rect bounds,
  required Offset fixedCorner,
}) {
  final fixedLeft = fixedCorner.dx < rect.center.dx;
  final fixedTop = fixedCorner.dy < rect.center.dy;
  final maxW = fixedLeft
      ? bounds.right - fixedCorner.dx
      : fixedCorner.dx - bounds.left;
  final maxH = fixedTop
      ? bounds.bottom - fixedCorner.dy
      : fixedCorner.dy - bounds.top;
  var w = rect.width.clamp(0.0, maxW);
  var h = w / aspect;
  if (h > maxH) {
    h = maxH;
    w = h * aspect;
  }
  final left = fixedLeft ? fixedCorner.dx : fixedCorner.dx - w;
  final top = fixedTop ? fixedCorner.dy : fixedCorner.dy - h;
  return Rect.fromLTWH(left, top, w, h);
}

/// ISO/IEC 7810 ID-1 卡片尺寸比（银行卡 / 身份证 / 驾驶证 / 社保卡）：
/// 85.6mm × 53.98mm，约 1.586:1。裁剪框固定用这个比例。
const double kId1CardAspectRatio = 85.6 / 53.98;

/// 照片裁剪页（第 4 条）：全本地。
/// 图片按 contain 适配显示；裁剪框可拖动（框内拖动移动，拖四角缩放），
/// 确认后返回原图像素坐标的裁剪矩形与手动旋转的圈数
/// （由调用方先按圈数旋转文件、再裁剪，并重认），取消返回 null。
/// [cardAspectRatio] 非空时裁剪框固定成该比例（卡片类证件用
/// [kId1CardAspectRatio]；横拍用横框、竖拍用竖框）；为空时自由裁剪。
/// [willReRecognize] 只控制底部提示文案：true 表示确认后将重新识别
/// （上传后裁剪），false 表示确认后按裁剪后的照片识别（上传时裁剪）。
class PhotoCropScreen extends StatefulWidget {
  const PhotoCropScreen({
    super.key,
    required this.imagePath,
    this.willReRecognize = true,
    this.cardAspectRatio,
  });

  final String imagePath;
  final bool willReRecognize;

  /// 固定裁剪比例（宽 / 高，横向）；为 null 时自由裁剪。
  final double? cardAspectRatio;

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

  /// 手动旋转的圈数（第 4 条 b）：每点一次右上角旋转按钮顺时针转 90°。
  /// RotatedBox 与 image 包的 copyRotate 都是正角顺时针，方向一致。
  int _quarterTurns = 0;

  /// 旋转后显示的图片尺寸：奇数圈时宽高互换。
  Size? get _displayedImageSize {
    final size = _imageSize;
    if (size == null) return null;
    return _quarterTurns.isOdd
        ? Size(size.height, size.width)
        : size;
  }

  /// 当前生效的裁剪比例（第 4 条 a）：未传固定比例返回 null（自由裁剪）；
  /// 横向显示用横框比例，竖向显示用竖框比例（取倒数）。
  double? _effectiveAspectRatio(Size displayedSize) {
    final ratio = widget.cardAspectRatio;
    if (ratio == null) return null;
    return displayedSize.width >= displayedSize.height
        ? ratio
        : 1 / ratio;
  }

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
    if (_cropRect != null || _displayedImageSize == null) return;
    final imageSize = _displayedImageSize!;
    final rect = _imageRect(size, imageSize);
    final aspect = _effectiveAspectRatio(imageSize);
    if (aspect == null) {
      final w = rect.width * 0.8;
      final h = rect.height * 0.8;
      _cropRect = Rect.fromLTWH(
        rect.left + (rect.width - w) / 2,
        rect.top + (rect.height - h) / 2,
        w,
        h,
      );
    } else {
      // 固定比例：取图片区能放下的最大比例框，再留 80% 余量。
      final w = math.min(rect.width, rect.height * aspect) * 0.8;
      final h = w / aspect;
      _cropRect = Rect.fromLTWH(
        rect.left + (rect.width - w) / 2,
        rect.top + (rect.height - h) / 2,
        w,
        h,
      );
    }
    // 裁剪框在布局阶段才初始化；AppBar 的确认按钮在同一帧 build 时
    // 仍看到 _cropRect 为空而禁用——初始化后补一次重建让它生效。
    // 旋转后图片已缓存、不会再触发重建，不补这一次按钮会一直禁用。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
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
    if (mode == null ||
        start == null ||
        startRect == null ||
        _displayedImageSize == null) {
      return;
    }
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
    // 宽高不小于最小值、且不超出图片显示区域（按旋转后的显示尺寸算）。
    final displayedSize = _displayedImageSize!;
    final imageRect = _imageRect(_layoutSize!, displayedSize);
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
    var crop = Rect.fromLTRB(left, top, right, bottom);
    // 固定比例（第 4 条 a）：拖四角时按比例重算，对角锚点不动；
    // 框内拖动只移动、不改尺寸。
    final aspect = _effectiveAspectRatio(displayedSize);
    if (aspect != null && mode != _DragMode.move) {
      final fixedCorner = switch (mode) {
        _DragMode.topLeft => crop.bottomRight,
        _DragMode.topRight => crop.bottomLeft,
        _DragMode.bottomLeft => crop.topRight,
        _DragMode.bottomRight => crop.topLeft,
        _DragMode.move => crop.center,
      };
      crop = fitCropRectToAspect(
        rect: crop,
        aspect: aspect,
        bounds: imageRect,
        fixedCorner: fixedCorner,
      );
    }
    setState(() {
      _cropRect = crop;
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
    final imageSize = _displayedImageSize;
    final layout = _layoutSize;
    if (crop == null || imageSize == null || layout == null) return;
    final pixels = cropRectToPixels(
      cropRect: crop,
      imageRect: _imageRect(layout, imageSize),
      imageSize: imageSize,
    );
    Navigator.of(context)
        .pop<({math.Rectangle<int> rect, int quarterTurns})>(
      (rect: pixels, quarterTurns: _quarterTurns),
    );
  }

  /// 手动旋转（第 4 条 b）：每点一次顺时针转 90°；朝向变了，
  /// 裁剪框按新朝向重新初始化（固定比例随之翻横竖）。
  void _rotate() {
    setState(() {
      _quarterTurns = (_quarterTurns + 1) % 4;
      _cropRect = null;
    });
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
          // 手动旋转（第 4 条 b）：44×44 触摸目标（mobile-ui-design §1）。
          IconButton(
            tooltip: '旋转 90°',
            icon: const Icon(Icons.rotate_right),
            onPressed: _imageSize == null ? null : _rotate,
          ),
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
                          final imageSize = _displayedImageSize!;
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
                                  child: RotatedBox(
                                    quarterTurns: _quarterTurns,
                                    child: Image.file(
                                      File(widget.imagePath),
                                      fit: BoxFit.fill,
                                    ),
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
                            ? '点右上角旋转照片；拖动框内移动位置，拖四角调整大小${widget.cardAspectRatio == null ? '' : '（裁剪框已按卡片比例固定）'}；确认后将重新识别照片内容'
                            : '点右上角旋转照片；拖动框内移动位置，拖四角调整大小${widget.cardAspectRatio == null ? '' : '（裁剪框已按卡片比例固定）'}；确认后将按裁剪后的照片识别',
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
