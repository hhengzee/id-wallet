# 证件夹夹 SwiftUI 完整版

与 Flutter 版 v1.0.40 功能对齐的原生 SwiftUI 版，独立共存安装，
通过导入 Flutter 版导出的备份 zip 迁移旧数据。

- 显示名：证件夹夹
- Bundle ID：`com.home.idWallet.prototype`（与正式版 `com.home.idWallet` 不同，
  可共存，不覆盖正式版数据；目录名与分支名沿用 swiftui-prototype）
- 版本：1.0.0 (106)
- 部署目标：iOS 17，竖屏 iPhone
- 数据完全本地：SQLite（与 Flutter 版同一 schema v7）+ 沙盒照片/PDF，
  无云端、无联网识别（Apple Vision 本地 OCR）

## 功能

卡堆首页（点按展开/返回按钮/上滑右滑收起/左滑隐藏删除/长按排序）、
详情字段陈列与复制重要信息、添加/编辑、拍照/相册/PDF 上传、
Vision 本地 OCR 智能填字段（身份证/银行卡卡组织卡类 CVV/日期不拆分/
橙色校验/识别原文）、照片裁剪旋转、Face ID + 6 位 PIN、
成员管理、已隐藏、最近删除 30 天、搜索、到期提醒（30/7/1 天）、
实验室配色、备份导出/导入（兼容 Flutter 版 zip 格式，导入前自动安全备份）。

## 导入旧数据

1. 正式版（Flutter）设置里导出备份，得到 `id-wallet-backup-日期.zip`。
2. 把 zip 传到装了本版的手机（隔空投送/文件）。
3. 本版设置 → 导入备份 → 选择该 zip → 确认覆盖导入。
   导入前会自动在本机 Documents 留一份安全备份。

## 构建

Codemagic workflow `swiftui-prototype-unsigned`（仅 swiftui-prototype 分支），
产出未签名 IPA，全能签签名时保持 Bundle ID 不变。
本地 Mac：`brew install xcodegen && xcodegen generate` 后打开工程。
