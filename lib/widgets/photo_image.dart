import 'dart:io';

import 'package:flutter/material.dart';

/// 证件照片显示（第 8 条）：文件存在时正常显示，不存在时显示缺失占位、
/// 不崩溃——旧绝对路径记录在文件确实丢了时走到这里，用户可删除该条
/// 或重新上传。调用方传入的 [path] 须是解析后的当前沙盒绝对路径
/// （见 [DocumentRepository.getPhotos]）。
class PhotoImage extends StatelessWidget {
  const PhotoImage({
    super.key,
    required this.path,
    this.fit = BoxFit.cover,
    this.cacheWidth,
  });

  final String path;
  final BoxFit fit;

  /// 按显示宽度解码（第 1 条 v1.0.19，flutter-performance 规则 6）：
  /// 大图按显示槽位解码，不把原图全分辨率解进小条带（条带里一张
  /// 照片只显示约 170pt 宽，1600px 原图全解是浪费）；全屏查看器
  /// 不传（要支持双指放大看细节）。
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) {
    final file = File(path);
    if (!file.existsSync()) {
      return Container(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.broken_image_outlined,
                size: 36,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 6),
              Text(
                '照片已丢失，可删除后重新上传',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }
    return Image.file(file, fit: fit, cacheWidth: cacheWidth);
  }
}
