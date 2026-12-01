import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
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

/// 固定比例下按对角线拖动裁剪框（第 4 条 c）：拖动的角只能沿
/// “对角锚点 → 拖动角” 的对角线走（宽高按比例联动），取目标点
/// 在该对角线上的垂足投影——离手指最近、跟手性最好；
/// 再用 [fitCropRectToAspect] 按边界与最小尺寸夹紧（锚点不动）。
/// [anchor] 是不动的对角（拖动开始时的框角），[target] 是拖动角
/// 希望到达的位置（可超出图片区，夹紧时处理）。纯函数，可单测。
Rect resizeCropRectToAspect({
  required Offset anchor,
  required Offset target,
  required double aspect,
  required Rect bounds,
  double minWidth = 48,
}) {
  final d = target - anchor;
  // 对角线方向（宽 : 高 = aspect : 1），按拖动角相对锚点的象限取向。
  final len = math.sqrt(aspect * aspect + 1);
  final dir = Offset(
    (d.dx >= 0 ? aspect : -aspect) / len,
    (d.dy >= 0 ? 1 : -1) / len,
  );
  // 目标点在对角线上的投影长度；小于最小宽对应的长度时按最小宽算
  // （拖过锚点也不翻面）。
  var s = d.dx * dir.dx + d.dy * dir.dy;
  final minS = minWidth * len / aspect;
  if (s < minS) s = minS;
  final corner = anchor + dir * s;
  final rect = Rect.fromPoints(anchor, corner);
  return fitCropRectToAspect(
    rect: rect,
    aspect: aspect,
    bounds: bounds,
    fixedCorner: anchor,
  );
}

/// 抢先认领手势的缩放识别器：手指一落下就赢得手势竞技场，
/// 不让祖先的右滑返回手势抢走裁剪页里的横向拖动（第 4 条 c）。
/// 只在裁剪区域内生效；AppBar 与底部提示区不在其内，右滑返回
/// 在那里仍可用，返回按钮与“取消”也不受影响。
class _EagerScaleGestureRecognizer extends ScaleGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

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

  /// 角手柄命中半径（第 4 条 c：28→40，手指粗、角点小，
  /// 稍偏一点就该算调大小而不是移动框）。
  static const double _handleHit = 40;

  /// 图片缩放范围（第 4 条 c）：双指捏合 1x~4x。
  static const double _kMinScale = 1.0;
  static const double _kMaxScale = 4.0;

  Size? _imageSize;
  String? _loadError;
  Rect? _cropRect;
  _DragMode? _dragMode;
  Offset? _dragStart;
  Rect? _dragStartRect;

  /// 图片缩放/平移（第 4 条 c）：双指捏合缩放照片、双指拖动
  /// 移动照片；裁剪框仍在布局坐标系里，确认时按缩放/平移后
  /// 的实际图片显示区域换算。
  double _scale = 1.0;
  Offset _offset = Offset.zero;

  /// 手势会话：单指为框操作（移动/调角），双指为图片操作。
  /// 手指数变化时重定基线（缩放识别器在指针增减时也会重定
  /// 自己的基线），避免焦点跳变带出的位移。
  Offset _lastFocal = Offset.zero;
  int _lastPointerCount = 0;
  double _scaleBase = 1.0;
  double _imgScaleBase = 1.0;

  /// 手动旋转的圈数（第 4 条 b）：每点一次右上角旋转按钮顺时针转 90°。
  /// RotatedBox 与 image 包的 copyRotate 都是正角顺时针，方向一致。
  int _quarterTurns = 0;

  /// 正在确认裁剪：点下确认按钮的瞬间置 true——确认按钮置灰不可再点、
  /// 旋转与取消也禁用、图片区盖上等待转圈；裁剪页随即退出，
  /// 转圈在退出动画里一直可见，随后由调用方的“正在裁剪照片…”
  /// 等待框接力，直到裁剪 + 识别做完。
  bool _confirming = false;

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
      // 第 7 条：默认裁剪框取最大——自由裁剪时就是整张图（居中即整图）。
      _cropRect = rect;
    } else {
      // 第 7 条：固定比例取图片区能放下的最大比例框（居中），不再留
      // 80% 余量；需要裁小由用户自己调。
      final w = math.min(rect.width, rect.height * aspect);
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

  /// 缩放/平移后的实际图片显示区域（第 4 条 c）：基准 contain
  /// 矩形绕中心按 [_scale] 缩放、再按 [_offset] 平移。裁剪框的
  /// 夹紧边界与确认换算都用它，不用未缩放的基准矩形。
  Rect _effectiveImageRect(Size size, Size imageSize) {
    final base = _imageRect(size, imageSize);
    return Rect.fromCenter(
      center: base.center + _offset,
      width: base.width * _scale,
      height: base.height * _scale,
    );
  }

  /// 夹紧图片变换（第 4 条 c）：缩放不小于裁剪框（不够就放大
  /// 到刚好盖住），且平移后图片仍盖住裁剪框（否则框内没图）。
  void _clampImageTransform(Size size, Size imageSize) {
    final crop = _cropRect;
    if (crop == null) return;
    final base = _imageRect(size, imageSize);
    _scale = _scale.clamp(_kMinScale, _kMaxScale);
    var eff = _effectiveImageRect(size, imageSize);
    if (eff.width < crop.width || eff.height < crop.height) {
      final need = math.max(
        crop.width / base.width,
        crop.height / base.height,
      );
      _scale = need.clamp(_kMinScale, _kMaxScale);
      eff = _effectiveImageRect(size, imageSize);
    }
    var dx = 0.0;
    var dy = 0.0;
    if (eff.left > crop.left) dx = crop.left - eff.left;
    if (eff.right < crop.right) dx = crop.right - eff.right;
    if (eff.top > crop.top) dy = crop.top - eff.top;
    if (eff.bottom < crop.bottom) dy = crop.bottom - eff.bottom;
    _offset += Offset(dx, dy);
  }

  void _onScaleStart(ScaleStartDetails details) {
    final crop = _cropRect;
    if (crop == null) return;
    _lastFocal = details.localFocalPoint;
    _lastPointerCount = details.pointerCount;
    if (details.pointerCount == 1) {
      _dragMode = _modeFor(details.localFocalPoint, crop);
      _dragStart = details.localFocalPoint;
      _dragStartRect = crop;
    } else {
      _dragMode = null;
      _scaleBase = _scale;
      // 手势开始时缩放基线即 1.0（ScaleStartDetails 没有 scale；
      // 缩放系数只在 update 里相对手势开始给出）。
      _imgScaleBase = 1.0;
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final crop = _cropRect;
    final startRect = _dragStartRect;
    final displayedSize = _displayedImageSize;
    if (crop == null ||
        displayedSize == null ||
        _layoutSize == null) {
      return;
    }
    final focal = details.localFocalPoint;
    // 手指数变了：重定基线，本帧不应用（焦点跳变会带出位移）。
    if (details.pointerCount != _lastPointerCount) {
      _lastPointerCount = details.pointerCount;
      _lastFocal = focal;
      if (details.pointerCount == 1) {
        _dragMode = _modeFor(focal, crop);
        _dragStart = focal;
        _dragStartRect = crop;
      } else {
        _dragMode = null;
        _scaleBase = _scale;
        _imgScaleBase = details.scale;
      }
      return;
    }
    if (details.pointerCount >= 2) {
      // 双指：捏合缩放 + 拖动平移图片。缩放锚在焦点处：
      // 焦点下的图片点保持不动（纯捏合绕焦点缩放，纯拖动跟手平移）。
      final s1 =
          (_scaleBase * details.scale / _imgScaleBase).clamp(
        _kMinScale,
        _kMaxScale,
      );
      final center = _imageRect(_layoutSize!, displayedSize).center;
      final fOld = _lastFocal;
      final fNew = focal;
      _offset = fNew -
          center -
          (fOld - center - _offset) * (s1 / _scale);
      _scale = s1;
      _clampImageTransform(_layoutSize!, displayedSize);
      _lastFocal = focal;
      setState(() {});
      return;
    }
    // 单指：框操作（移动/调角），位移以拖动开始时为准（绝对量，
    // 不是逐帧累加，避免中途手指数变化带出的跳变）。
    final mode = _dragMode;
    final start = _dragStart;
    if (mode == null || start == null || startRect == null) return;
    _lastFocal = focal;
    final delta = focal - start;
    setState(() {
      _cropRect = _applyBoxDrag(mode, startRect, delta, displayedSize);
    });
  }

  void _onScaleEnd(ScaleEndDetails _) {
    _dragMode = null;
    _dragStart = null;
    _dragStartRect = null;
    _lastPointerCount = 0;
  }

  /// 单指框拖动（第 4 条 c）：移动直接平移；拖角时固定比例用
  /// [resizeCropRectToAspect] 沿对角线投影（拖动角跟手指走、
  /// 对角锚点取拖动开始时的框角，不取夹紧后的角——夹紧动过
  /// 锚点会让框跳变/异常放大）；自由裁剪仍按边改。边界一律
  /// 用缩放/平移后的实际图片区。
  Rect _applyBoxDrag(
    _DragMode mode,
    Rect startRect,
    Offset delta,
    Size displayedSize,
  ) {
    final imageRect = _effectiveImageRect(_layoutSize!, displayedSize);
    final aspect = _effectiveAspectRatio(displayedSize);
    if (mode != _DragMode.move &&
        aspect != null &&
        _layoutSize != null) {
      final anchor = switch (mode) {
        _DragMode.topLeft => startRect.bottomRight,
        _DragMode.topRight => startRect.bottomLeft,
        _DragMode.bottomLeft => startRect.topRight,
        _DragMode.bottomRight => startRect.topLeft,
        _DragMode.move => startRect.center,
      };
      final draggedCorner = switch (mode) {
        _DragMode.topLeft => startRect.topLeft,
        _DragMode.topRight => startRect.topRight,
        _DragMode.bottomLeft => startRect.bottomLeft,
        _DragMode.bottomRight => startRect.bottomRight,
        _DragMode.move => startRect.center,
      };
      return resizeCropRectToAspect(
        anchor: anchor,
        target: draggedCorner + delta,
        aspect: aspect,
        bounds: imageRect,
      );
    }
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
    // 宽高不小于最小值、且不超出图片显示区域（按缩放/平移后的
    // 实际图片区算）。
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
    return Rect.fromLTRB(left, top, right, bottom);
  }

  Size? _layoutSize;

  void _confirm() {
    if (_confirming) return;
    final crop = _cropRect;
    final imageSize = _displayedImageSize;
    final layout = _layoutSize;
    if (crop == null || imageSize == null || layout == null) return;
    final pixels = cropRectToPixels(
      cropRect: crop,
      // 第 4 条 c：按缩放/平移后的实际图片显示区域换算，
      // 不是未缩放的基准矩形。
      imageRect: _effectiveImageRect(layout, imageSize),
      imageSize: imageSize,
    );
    // 先置确认态再退出：下一帧按确认态重建，转圈在退出动画里可见、
    // 按钮已置灰，点下瞬间就有反馈，不会以为没点到。
    setState(() => _confirming = true);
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
      // 朝向变了，缩放/平移也重置（第 4 条 c）。
      _scale = 1.0;
      _offset = Offset.zero;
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

  Widget _handle(Offset center, {required Key key}) {
    return Positioned(
      left: center.dx - 12,
      top: center.dy - 12,
      child: Container(
        key: key,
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
            onPressed:
                (_imageSize == null || _confirming) ? null : _rotate,
          ),
          TextButton(
            onPressed:
                _confirming ? null : () => Navigator.of(context).pop(),
            child: const Text('取消', style: TextStyle(color: Colors.white)),
          ),
          TextButton(
            onPressed:
                (_cropRect == null || _confirming) ? null : _confirm,
            child: Text('确认裁剪',
                style: TextStyle(
                    color: _confirming ? Colors.white38 : Colors.white)),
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
                          // 第 4 条 c：图片按缩放/平移后的实际区域显示；
                          // 裁剪框仍在布局坐标系里。
                          final imageRect =
                              _effectiveImageRect(size, imageSize);
                          final crop = _cropRect;
                          // 第 4 条 c：抢先认领手势的缩放识别器（单指移框/
                          // 调角、双指捏合缩放照片+拖动移照片），手指一落
                          // 下就赢得竞技场，祖先的右滑返回抢不走横向拖动。
                          return RawGestureDetector(
                            behavior: HitTestBehavior.opaque,
                            gestures: <Type, GestureRecognizerFactory>{
                              _EagerScaleGestureRecognizer:
                                  GestureRecognizerFactoryWithHandlers<
                                      _EagerScaleGestureRecognizer>(
                                () => _EagerScaleGestureRecognizer(),
                                (_EagerScaleGestureRecognizer instance) {
                                  instance
                                    ..onStart = _onScaleStart
                                    ..onUpdate = _onScaleUpdate
                                    ..onEnd = _onScaleEnd;
                                },
                              ),
                            },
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
                                  _handle(crop.topLeft,
                                      key: const ValueKey(
                                          'crop-handle-topLeft')),
                                  _handle(crop.topRight,
                                      key: const ValueKey(
                                          'crop-handle-topRight')),
                                  _handle(crop.bottomLeft,
                                      key: const ValueKey(
                                          'crop-handle-bottomLeft')),
                                  _handle(crop.bottomRight,
                                      key: const ValueKey(
                                          'crop-handle-bottomRight')),
                                ],
                                // 确认态等待指示：点确认瞬间盖住图片区，
                                // 在退出动画里一直可见。
                                if (_confirming)
                                  const Positioned.fill(
                                    child: ColoredBox(
                                      color: Colors.black45,
                                      child: Center(
                                        child: CircularProgressIndicator(
                                          key: ValueKey(
                                              'crop-confirming-indicator'),
                                        ),
                                      ),
                                    ),
                                  ),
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
                            ? '点右上角旋转照片；拖动框内移动位置，拖四角调整大小${widget.cardAspectRatio == null ? '' : '（裁剪框已按卡片比例固定）'}；双指捏合缩放照片、双指拖动移动照片；确认后将重新识别照片内容'
                            : '点右上角旋转照片；拖动框内移动位置，拖四角调整大小${widget.cardAspectRatio == null ? '' : '（裁剪框已按卡片比例固定）'}；双指捏合缩放照片、双指拖动移动照片；确认后将按裁剪后的照片识别',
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
