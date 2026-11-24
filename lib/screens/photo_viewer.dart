import 'dart:io';

import 'package:flutter/material.dart';

import '../models/document.dart';
import '../services/document_repository.dart';
import '../services/photo_share.dart';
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

class _PhotoViewerState extends State<PhotoViewer> {
  final _repo = DocumentRepository.instance;
  late final PageController _controller;
  late int _index;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _controller = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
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
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (context, i) {
          final photo = _photos[i];
          return Column(
            children: [
              Expanded(
                child: InteractiveViewer(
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
    );
  }
}
