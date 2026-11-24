import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/photo_service.dart';
import 'package:id_wallet/widgets/photo_image.dart';
import 'package:image/image.dart' as img;

/// 照片路径解析与缺失占位测试（第 8 条）。
void main() {
  late Directory photosDir;

  setUp(() {
    photosDir = Directory.systemTemp.createTempSync('id_wallet_path_test');
    PhotoService.photosDirOverride = photosDir;
  });

  tearDown(() {
    PhotoService.photosDirOverride = null;
    if (photosDir.existsSync()) photosDir.deleteSync(recursive: true);
  });

  group('相对路径存储形式', () {
    test('toStoredPath：绝对路径与 photos/ 前缀都归一化为文件名', () {
      expect(
        PhotoService.toStoredPath(
          '/var/mobile/Containers/Data/Application/OLD-UUID/Documents/photos/abc.jpg',
        ),
        'abc.jpg',
      );
      expect(PhotoService.toStoredPath('photos/abc.jpg'), 'abc.jpg');
      expect(PhotoService.toStoredPath('abc.jpg'), 'abc.jpg');
    });

    test('needsMigration：只有绝对路径需要迁移', () {
      expect(PhotoService.needsMigration('/var/mobile/abc.jpg'), isTrue);
      expect(PhotoService.needsMigration('abc.jpg'), isFalse);
      expect(PhotoService.needsMigration('photos/abc.jpg'), isFalse);
    });
  });

  group('resolvePhotoPath', () {
    test('相对文件名拼上当前 photos 目录', () async {
      final resolved = await PhotoService.instance.resolvePhotoPath('abc.jpg');
      expect(resolved, '${photosDir.path}/abc.jpg');
    });

    test('旧绝对路径（文件已不在该处）取 basename 拼当前目录', () async {
      final resolved = await PhotoService.instance.resolvePhotoPath(
        '/var/mobile/Containers/Data/Application/OLD-UUID/Documents/photos/abc.jpg',
      );
      expect(resolved, '${photosDir.path}/abc.jpg');
    });

    test('绝对路径且文件就在该处时直接用（测试临时文件/当前沙盒）', () async {
      final outside =
          File('${Directory.systemTemp.path}/id_wallet_outside.jpg');
      await outside.writeAsBytes(img.encodeJpg(img.Image(width: 2, height: 2)));
      addTearDown(() async {
        if (await outside.exists()) await outside.delete();
      });
      expect(
        await PhotoService.instance.resolvePhotoPath(outside.path),
        outside.path,
      );
    });
  });

  group('PhotoImage 缺失占位', () {
    testWidgets('文件不存在时显示缺失占位、不崩溃', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 200,
              height: 200,
              child: PhotoImage(path: '/nonexistent/photos/missing.jpg'),
            ),
          ),
        ),
      );
      expect(find.text('照片已丢失，可删除后重新上传'), findsOneWidget);
      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('文件存在时正常显示图片', (tester) async {
      final file = File('${photosDir.path}/real.jpg');
      // testWidgets 体内是 FakeAsync 区，真实异步 I/O 等不到：
      // 用同步写（与 wallet_stack_test 的 makePng 相同做法）。
      file.writeAsBytesSync(
        img.encodeJpg(img.Image(width: 4, height: 4)),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 200,
              height: 200,
              child: PhotoImage(path: file.path),
            ),
          ),
        ),
      );
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('照片已丢失，可删除后重新上传'), findsNothing);
    });
  });
}
