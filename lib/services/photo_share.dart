import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:share_plus/share_plus.dart';

/// 证件照片分享与保存（全部由用户主动触发）：
/// - 分享：调起 iOS 系统分享菜单（微信、保存到相册、隔空投送等都在里面）；
/// - 保存到相册：用 gal 把沙盒里的原图文件写入系统相册。
///
/// 注意：保存到相册需要 Info.plist 里的
/// NSPhotoLibraryAddUsageDescription，否则系统会拒绝写入。
class PhotoShare {
  PhotoShare._();

  /// 调起系统分享菜单分享若干张照片。
  /// iPad 上分享菜单需要锚点位置，用触发按钮的 [originContext] 计算；
  /// 取不到时不传锚点（iPhone 上不需要）。
  static Future<void> sharePhotos(
    BuildContext originContext,
    List<String> paths, {
    String subject = '证件照片',
  }) async {
    final files = paths.map((p) => XFile(p)).toList();
    Rect? origin;
    final box = originContext.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      origin = box.localToGlobal(Offset.zero) & box.size;
    }
    await Share.shareXFiles(
      files,
      subject: subject,
      sharePositionOrigin: origin,
    );
  }

  /// 调起系统分享菜单分享一个备份 zip 文件（导出备份用）：
  /// 用户从分享菜单选隔空投送发到新手机，或存到“文件”里。
  static Future<void> shareBackupFile(
    BuildContext originContext,
    String zipPath,
  ) async {
    Rect? origin;
    final box = originContext.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      origin = box.localToGlobal(Offset.zero) & box.size;
    }
    await Share.shareXFiles(
      [XFile(zipPath)],
      subject: '证件夹夹备份',
      sharePositionOrigin: origin,
    );
  }

  /// 保存一张原图到系统相册。返回 true 表示已保存；
  /// 用户拒绝权限时返回 false（由调用方提示去系统设置开启）。
  static Future<bool> saveToAlbum(String path) async {
    final hasPermission = await Gal.hasPermission(toAlbum: true);
    if (!hasPermission) {
      final granted = await Gal.requestPermission(toAlbum: true);
      if (!granted) return false;
    }
    await Gal.putImage(path);
    return true;
  }
}
