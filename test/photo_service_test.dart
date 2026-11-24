import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/photo_service.dart';
import 'package:image_picker/image_picker.dart';

void main() {
  group('PhotoAddFailure.fromPickError', () {
    test('相册权限拒绝 -> permission + 相册文案', () {
      final failure = PhotoAddFailure.fromPickError(
        PlatformException(code: 'photo_access_denied'),
      );
      expect(failure.kind, PhotoAddFailureKind.permission);
      expect(failure.message, PhotoAddFailure.galleryPermissionMessage);
    });

    test('相册权限受限 -> permission', () {
      final failure = PhotoAddFailure.fromPickError(
        PlatformException(code: 'photo_access_restricted'),
      );
      expect(failure.kind, PhotoAddFailureKind.permission);
    });

    test('相机权限拒绝 -> permission + 相机文案', () {
      final failure = PhotoAddFailure.fromPickError(
        PlatformException(code: 'camera_access_denied'),
      );
      expect(failure.kind, PhotoAddFailureKind.permission);
      expect(failure.message, PhotoAddFailure.cameraPermissionMessage);
    });

    test('invalid_image（无详情）-> iCloud', () {
      final failure = PhotoAddFailure.fromPickError(
        PlatformException(code: 'invalid_image'),
      );
      expect(failure.kind, PhotoAddFailureKind.icloud);
      expect(failure.message, PhotoAddFailure.icloudMessage);
    });

    test('invalid_image + 无法解码 -> unknown + 换一张', () {
      final failure = PhotoAddFailure.fromPickError(
        PlatformException(
          code: 'invalid_image',
          message: 'Could not decode image data',
        ),
      );
      expect(failure.kind, PhotoAddFailureKind.unknown);
      expect(failure.message, contains('换一张'));
    });

    test('未知错误码但文案提到 iCloud 下载 -> iCloud', () {
      final failure = PhotoAddFailure.fromPickError(
        PlatformException(
          code: 'unknown',
          message: 'iCloud download failed',
        ),
      );
      expect(failure.kind, PhotoAddFailureKind.icloud);
    });

    test('FileSystemException（源文件取不到）-> iCloud 缺失文件文案', () {
      final failure = PhotoAddFailure.fromPickError(
        const FileSystemException('No such file', '/tmp/x.jpg'),
      );
      expect(failure.kind, PhotoAddFailureKind.icloud);
      expect(
          failure.message, PhotoAddFailure.icloudMissingFileMessage);
    });

    test('其他异常 -> unknown', () {
      final failure =
          PhotoAddFailure.fromPickError(Exception('boom'));
      expect(failure.kind, PhotoAddFailureKind.unknown);
    });

    test('RENDER_ERROR（pdfx 打不开 PDF）-> 文件无法打开文案', () {
      final failure = PhotoAddFailure.fromPickError(
        PlatformException(
          code: 'RENDER_ERROR',
          message: 'Invalid PDF format',
        ),
      );
      expect(failure.kind, PhotoAddFailureKind.unknown);
      expect(failure.message, PhotoAddFailure.pdfUnreadableMessage);
    });

    test('MissingPluginException（插件未注册）-> 组件加载失败文案', () {
      final failure = PhotoAddFailure.fromPickError(
        MissingPluginException('No implementation found for method x'),
      );
      expect(failure.kind, PhotoAddFailureKind.unknown);
      expect(failure.message, PhotoAddFailure.pdfComponentMessage);
    });

    test('传入已是 PhotoAddFailure 时原样返回', () {
      const original = PhotoAddFailure(
          PhotoAddFailureKind.permission, 'x');
      expect(PhotoAddFailure.fromPickError(original),
          same(original));
    });
  });

  group('PhotoService.copyToSandbox', () {
    late Directory tempDir;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = await Directory.systemTemp.createTemp('id_wallet_test');
      // 模拟 path_provider 的应用文档目录。
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (MethodCall call) async {
          if (call.method == 'getApplicationDocumentsDirectory') {
            return tempDir.path;
          }
          return null;
        },
      );
    });

    tearDownAll(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('源文件不存在 -> 抛 iCloud 类失败', () async {
      final missing = XFile(
          '${tempDir.path}/not-exist-${DateTime.now().microsecondsSinceEpoch}.jpg');
      expect(
        () => PhotoService.instance
            .copyToSandbox(missing, 'doc-1', '正面'),
        throwsA(isA<PhotoAddFailure>().having(
            (e) => e.kind, 'kind', PhotoAddFailureKind.icloud)),
      );
    });

    test('源文件为空 -> 抛 iCloud 类失败', () async {
      final empty = File('${tempDir.path}/empty.jpg');
      await empty.create();
      expect(
        () => PhotoService.instance
            .copyToSandbox(XFile(empty.path), 'doc-1', '正面'),
        throwsA(isA<PhotoAddFailure>().having(
            (e) => e.kind, 'kind', PhotoAddFailureKind.icloud)),
      );
    });

    test('正常文件 -> 拷贝到沙盒 photos/ 并返回记录', () async {
      final source = File('${tempDir.path}/source.jpg');
      final bytes = List<int>.generate(256, (i) => i % 256);
      await source.writeAsBytes(bytes);
      final photo = await PhotoService.instance
          .copyToSandbox(XFile(source.path), 'doc-1', '正面');
      expect(photo.documentId, 'doc-1');
      expect(photo.label, '正面');
      expect(photo.path, contains('photos'));
      final copied = File(photo.path);
      expect(await copied.exists(), isTrue);
      expect(await copied.readAsBytes(), bytes);
    });
  });
}
