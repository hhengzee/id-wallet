import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../models/document.dart';
import '../services/document_repository.dart';
import '../services/photo_share.dart';
import '../widgets/apple_design.dart';
import '../widgets/photo_image.dart';

/// 全屏照片查看器（第 4 条）：横滑切换多张照片，双指缩放查看
/// （[InteractiveViewer]，1–4 倍），底部显示当前照片标注。
///
/// 共享组件：详情页、首页展开面板、编辑页都用它。
/// - 改标注 / 删除默认走仓库（照片已入库的场景）；
/// - 编辑页的照片还是暂存状态、未入库，父级可传 [onRenamePhoto] /
///   [onDeletePhoto] 覆盖默认行为；
/// - [onCropPhoto] 不为空时显示“裁剪”按钮（编辑页传入；详情页与
///   首页展开面板是只读视图，不带裁剪——裁剪后要重认，流程在编辑页）。
/// - 每次改动后调 [onPhotosChanged] 通知父级重载照片列表。
class PhotoViewer extends StatefulWidget {
  const PhotoViewer({
    super.key,
    required this.photos,
    this.initialIndex = 0,
    this.onPhotosChanged,
    this.onRenamePhoto,
    this.onDeletePhoto,
    this.onCropPhoto,
  });

  final List<DocumentPhoto> photos;
  final int initialIndex;
  final VoidCallback? onPhotosChanged;

  /// 覆盖默认的改标注行为（编辑页暂存照片用）。不传则走仓库。
  final Future<void> Function(DocumentPhoto photo, String newLabel)?
      onRenamePhoto;

  /// 覆盖默认的删除行为（编辑页暂存照片用）。不传则走仓库。
  final Future<void> Function(DocumentPhoto photo)? onDeletePhoto;

  /// 裁剪当前照片；返回 true 表示已裁剪（查看器会刷新图片缓存）。
  /// 不传则不显示裁剪按钮。
  final Future<bool> Function(DocumentPhoto photo)? onCropPhoto;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer>
    with SingleTickerProviderStateMixin {
  final _repo = DocumentRepository.instance;
  late final PageController _controller;
  late int _index;

  /// 放大态下滑关闭（第 10 条）：查看器自己的变换控制器——缩放/平移
  /// 状态从这里读（InteractiveViewer 没传 controller 时内部自建、
  /// 外面读不到），下滑关闭的“照片推不动”判断就靠它。
  late final TransformationController _transformationController;

  /// 当前下滑关闭的位移（px，≥ 0）：整页跟手下移的量。
  double _dismissDy = 0;

  /// 松手后归位/滑出的弹簧控制器：直接存 _dismissDy（unbounded，
  /// 弹簧可轻微超调），与 _SwipeBackPage 的归位控制器同款做法。
  late final AnimationController _dismissSettleController;

  /// 归位/滑出动画的代际：新一轮手势开始（_onInteractionStart）或
  /// 新一次 _settleDismiss 启动时 +1；在跑的旧动画随后醒来发现
  /// 代际变了就直接收手，不再碰 _dismissDy、也不 pop——否则用户
  /// 在回弹中途一把抓住页面、旧动画醒来还会把它滑走甚至误关。
  int _dismissSettleGeneration = 0;

  /// 上一次 interaction 更新时的照片平移 y：与当前值一比，就知道
  /// 这一下滑有多少被照片平移吃掉了、剩多少该交给整页下移。
  double _prevTranslationY = 0;

  /// 本次手势里 onInteractionUpdate 已回调的次数。框架的缩放手势
  /// 竞技场在第一次移动事件结束时才确认获胜，所以 onStart 实际在
  /// 第二次移动事件里才触发、且把 _referenceFocalPoint 记成当时
  /// 的手指位置——于是第一次 onUpdate 的平移量恒为 0（照片没动），
  /// 但 focalPointDelta 已有位移。第一次更新绝不能算“照片推不动”，
  /// 否则每次放大后下滑开头都会先让整页白白下移一段（探针实测：
  /// 25px 步进的下滑，前两步照片都不动，第二步的 25px 曾被误算
  /// 成整页位移）。从第二次更新起，照片的平移才与手指同步。
  int _interactionUpdateCount = 0;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _controller = PageController(initialPage: widget.initialIndex);
    _transformationController = TransformationController();
    _dismissSettleController = AnimationController.unbounded(vsync: this);
  }

  @override
  void dispose() {
    _controller.dispose();
    _transformationController.dispose();
    _dismissSettleController.dispose();
    super.dispose();
  }

  List<DocumentPhoto> get _photos => widget.photos;

  Future<void> _rename() async {
    final photo = _photos[_index];
    final controller = TextEditingController(text: photo.label);
    final label = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('照片标注'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 10,
          decoration: const InputDecoration(hintText: '如：正面、反面'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (label == null || label.isEmpty) return;
    if (widget.onRenamePhoto != null) {
      await widget.onRenamePhoto!(photo, label);
    } else {
      await _repo.renamePhoto(photo, label);
    }
    widget.onPhotosChanged?.call();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    final photo = _photos[_index];
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这张照片？'),
        content: const Text('照片文件将从本机删除，无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    if (widget.onDeletePhoto != null) {
      await widget.onDeletePhoto!(photo);
    } else {
      await _repo.deletePhoto(photo);
    }
    widget.onPhotosChanged?.call();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _crop() async {
    final crop = widget.onCropPhoto;
    if (crop == null) return;
    final photo = _photos[_index];
    final cropped = await crop(photo);
    if (!cropped || !mounted) return;
    // 文件已就地改写：清掉图片缓存再重建，否则仍显示裁剪前的旧图。
    await FileImage(File(photo.path)).evict();
    widget.onPhotosChanged?.call();
    if (mounted) setState(() {});
  }

  Future<void> _shareCurrent(BuildContext buttonContext) async {
    final photo = _photos[_index];
    // 第 8 条：文件已丢失时不调分享（XFile 指向不存在的文件会报错），
    // 提示用户删除后重新上传。
    if (!File(photo.path).existsSync()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('照片文件已丢失，无法分享，可删除后重新上传')),
      );
      return;
    }
    await PhotoShare.sharePhotos(buttonContext, [photo.path]);
  }

  Future<void> _saveCurrent() async {
    final photo = _photos[_index];
    if (!File(photo.path).existsSync()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('照片文件已丢失，无法保存，可删除后重新上传')),
      );
      return;
    }
    try {
      final saved = await PhotoShare.saveToAlbum(photo.path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(saved
              ? '已保存到相册'
              : '没有相册写入权限，请在系统设置里允许后重试'),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('保存失败，请重试')),
      );
    }
  }

  /// 放大态下滑关闭（第 10 条）：手势开始时停掉可能还在跑的归位动画，
  /// 记下当前照片平移量当基准。
  void _onInteractionStart(ScaleStartDetails _) {
    _dismissSettleController.stop();
    // 新手势接管：作废正在跑的旧归位/滑出动画。
    _dismissSettleGeneration++;
    _prevTranslationY =
        _transformationController.value.getTranslation().y;
    _interactionUpdateCount = 0;
  }

  /// 放大态下滑关闭（第 10 条）：单指下滑时，先让照片自己平移；
  /// 照片平移到边界推不动了（平移量不再跟着手指走），剩下的下滑量
  /// 才交给整页下移（跟手，1:1）。未放大（scale≈1）时不参与——
  /// 右滑返回与翻页保持原样。
  ///
  /// 为什么不另加一个纵向拖动手势：照片区的任何单指拖动都先到
  /// InteractiveViewer 的 ScaleGestureRecognizer（它在竞技场里最深，
  /// 焦点一动超 18px 就认领），祖先的 GestureDetector 抢不到；
  /// 只有从 InteractiveViewer 自己的 onInteractionUpdate 里接，
  /// 才能拿到这部分手势。探针实测：照片区右滑在 scale=1 时也不返回
  /// （被 PageView 越位吃掉）、放大后右滑同样不返回；纵向下拖放大后
  /// 确实能平移照片、到边界被夹住。
  void _onInteractionUpdate(ScaleUpdateDetails details) {
    final matrix = _transformationController.value;
    final scale = matrix.getMaxScaleOnAxis();
    final newTy = matrix.getTranslation().y;
    _interactionUpdateCount++;
    // 第一次更新照片恒不平移（见 _interactionUpdateCount 注释），
    // 不能算成“推不动”的剩余量。
    if (_interactionUpdateCount == 1) {
      _prevTranslationY = newTy;
      return;
    }
    if (details.pointerCount == 1 && scale > 1.01) {
      final dy = details.focalPointDelta.dy;
      if (dy > 0) {
        // 向下滑：照片实际平移了多少，剩下的就是推不动的部分。
        final dPan = (newTy - _prevTranslationY).clamp(0.0, dy);
        final excess = dy - dPan;
        // 0.5px 死区：浮点锚定误差不该一点点攒出位移。
        if (excess > 0.5) {
          setState(() {
            _dismissDy = (_dismissDy + excess)
                .clamp(0.0, MediaQuery.sizeOf(context).height);
          });
        }
      } else if (dy < 0 && _dismissDy > 0) {
        // 往回滑：先把整页推回去（照片保持不动，总位移仍是 1:1），
        // 否则照片与整页会各走一份、手指一动画面动两份。
        final take = (-dy).clamp(0.0, _dismissDy);
        final corrected = matrix.clone();
        final t = corrected.getTranslation();
        corrected.setTranslationRaw(t.x, t.y + take, t.z);
        _transformationController.value = corrected;
        setState(() => _dismissDy -= take);
        _prevTranslationY = newTy + take;
        return;
      }
    }
    _prevTranslationY = newTy;
  }

  /// 放大态下滑关闭（第 10 条）：松手按 1/3 屏高判定（与右滑返回同款
  /// 阈值），超过就滑出后关闭，否则弹簧回弹；回弹/滑出都继承松手速度。
  /// 未放大时 _dismissDy 恒为 0，直接回弹即可。
  void _onInteractionEnd(ScaleEndDetails details) {
    if (_dismissDy <= 0) return;
    final height = MediaQuery.sizeOf(context).height;
    final velocity = details.velocity.pixelsPerSecond.dy;
    if (_dismissDy > height / 3) {
      unawaited(_settleDismiss(height, thenPop: true, velocity: velocity));
    } else {
      unawaited(_settleDismiss(0, thenPop: false, velocity: velocity));
    }
  }

  /// 松手后把下滑位移用弹簧动画到目标（0 = 回弹，屏高 = 滑出后关闭）；
  /// 滑出完成后再 pop——页面已在屏外，pop 的反向过渡看不见，不跳变。
  /// pop 被拦截时弹簧滑回原位。
  Future<void> _settleDismiss(
    double target, {
    required bool thenPop,
    double dampingRatio = 0.8,
    double velocity = 0,
  }) async {
    final generation = ++_dismissSettleGeneration;
    final start = _dismissDy;
    if ((target - start).abs() < 0.5) {
      setState(() => _dismissDy = target);
      if (thenPop) await _popAfterDismiss();
      return;
    }
    _dismissSettleController.stop();
    _dismissSettleController.value = start;
    void tick() {
      if (!mounted) return;
      setState(() => _dismissDy = _dismissSettleController.value);
    }

    _dismissSettleController.addListener(tick);
    try {
      await _dismissSettleController.springTo(
        target,
        dampingRatio: dampingRatio,
        response: 0.35,
        velocity: velocity,
      );
    } on TickerCanceled {
      // 手势中途打断（或页面已销毁）：新一轮手势接管，旧动画收手。
      return;
    } finally {
      _dismissSettleController.removeListener(tick);
    }
    if (!mounted || generation != _dismissSettleGeneration) return;
    setState(() => _dismissDy = target);
    if (thenPop) await _popAfterDismiss();
  }

  Future<void> _popAfterDismiss() async {
    final popped = await Navigator.of(context).maybePop();
    if (!popped && mounted) {
      // 被 PopScope 拦截：弹簧滑回原位。
      await _settleDismiss(0, thenPop: false, dampingRatio: 0.8);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      key: const ValueKey('photo-viewer-dismiss'),
      offset: Offset(0, _dismissDy),
      child: Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('${_index + 1} / ${_photos.length}'),
        actions: [
          Builder(
            builder: (buttonContext) => IconButton(
              tooltip: '分享',
              icon: const Icon(Icons.share_outlined),
              onPressed: () => _shareCurrent(buttonContext),
            ),
          ),
          IconButton(
            tooltip: '保存到相册',
            icon: const Icon(Icons.download_outlined),
            onPressed: _saveCurrent,
          ),
          if (widget.onCropPhoto != null)
            IconButton(
              tooltip: '裁剪',
              icon: const Icon(Icons.crop_outlined),
              onPressed: _crop,
            ),
          IconButton(
            tooltip: '改标注',
            icon: const Icon(Icons.edit_outlined),
            onPressed: _rename,
          ),
          IconButton(
            tooltip: '删除',
            icon: const Icon(Icons.delete_outlined),
            onPressed: _delete,
          ),
        ],
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: _photos.length,
        onPageChanged: (i) {
          // 翻页后缩放归位（与系统相册一致）：上一张的放大态不带到下一张，
          // 下滑关闭的位移也清掉。
          _transformationController.value = Matrix4.identity();
          _prevTranslationY = 0;
          setState(() {
            _index = i;
            _dismissDy = 0;
          });
        },
        itemBuilder: (context, i) {
          final photo = _photos[i];
          return Column(
            children: [
              Expanded(
                child: InteractiveViewer(
                  transformationController: _transformationController,
                  onInteractionStart: _onInteractionStart,
                  onInteractionUpdate: _onInteractionUpdate,
                  onInteractionEnd: _onInteractionEnd,
                  minScale: 1,
                  maxScale: 4,
                  child: Center(
                    child: PhotoImage(path: photo.path),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 32, top: 8),
                child: Text(
                  photo.label,
                  style: const TextStyle(color: Colors.white70, fontSize: 15),
                ),
              ),
            ],
          );
        },
      ),
      ),
    );
  }
}
