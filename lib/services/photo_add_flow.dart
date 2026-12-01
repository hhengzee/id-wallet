import 'dart:async';

import 'package:flutter/material.dart';

import 'photo_service.dart';

/// 选图流程：选图耗时超过 [progressDelay] 才弹出等待框——本地照片瞬间完成，不闪框；
/// 原图在 iCloud 上需要下载时，等待框会出现“正在从 iCloud 下载原图…”。
/// 失败时弹出明确原因与处理办法，不静默无反应。
///
/// [progressDelay] 默认 600ms：已知慢的操作（裁剪整张原图）传
/// [Duration.zero] 立即显示，否则点确认后先冻住几秒、用户不知道
/// 自己到底点到了没有。
///
/// 局限：image_picker 不提供下载进度回调，只能显示不定式转圈；
/// iCloud 下载本身由系统在 pickImage 内部完成（能等到下载完成就返回文件，
/// 下不来则抛错），本应用无法控制下载超时时间，也无法直接替用户
/// 把原图拉到本地——下载失败时只能提示用户先在相册里打开一次。
class PhotoAddFlow {
  PhotoAddFlow._();

  static Future<T?> pickWithProgress<T>(
    BuildContext context, {
    required Future<T?> Function() pick,
    required String progressLabel,
    String failureTitle = '照片添加失败',
    Duration progressDelay = const Duration(milliseconds: 600),
  }) async {
    var dialogShown = false;
    PhotoAddFailure? failure;
    T? result;
    final timer = Timer(progressDelay, () {
      if (!context.mounted) return;
      dialogShown = true;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          content: Row(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 16),
              Expanded(child: Text(progressLabel)),
            ],
          ),
        ),
      );
    });
    try {
      result = await pick();
    } on PhotoAddFailure catch (e) {
      failure = e;
    } catch (e) {
      failure = PhotoAddFailure.fromPickError(e);
    } finally {
      timer.cancel();
      if (dialogShown && context.mounted) {
        Navigator.of(context).pop();
      }
    }
    if (failure != null && context.mounted) {
      final message = failure.message;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(failureTitle),
          content: Text(message),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
      return null;
    }
    return result;
  }
}
