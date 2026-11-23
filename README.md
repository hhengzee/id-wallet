# 证件收纳

一款完全跑在本机的 iPhone 证件收纳应用，界面参考 Apple Wallet：证件以一叠圆角卡片的形式收在钱包里，点一张卡展开查看详情。

## 功能

- **钱包式首页**：每张证件是一张圆角渐变卡片，按类型配色（身份证深蓝、护照酒红、驾驶证墨绿、银行卡深灰、社保卡天蓝、户口本棕色，自定义类型自动配色），上下层叠、微微错开；点一张卡展开查看详情。
- **证件类型**：身份证、护照、驾驶证、银行卡、社保卡、户口本 6 种内置类型，支持新建自定义类型（重命名、删除）。
- **证件信息**：名称、证件号码（可打码显示 / 点击眼睛查看完整号码）、签发日期、有效期、备注。
- **拍照存档**：拍照或从相册选择证件正反面照片，全屏查看（可缩放），可改标注、可删除。
- **智能识别（OCR）**：拍照或选图后自动识别证件信息并填入表单，支持身份证、护照、驾驶证、银行卡、社保卡、户口本与自定义类型（见下文）。
- **搜索与筛选**：按名称 / 号码搜索，按证件类型筛选。
- **到期提醒**：到期前 30 天、7 天、1 天上午 9 点本地通知提醒；首页顶部有“即将到期”提示条，可一键只看即将到期的证件。
- **应用锁（强制）**：每次打开应用、从后台返回时都必须先验证面容 ID 才能看到证件内容；验证失败或取消时停留在锁定页，不进入主页。只有设备未录入面容 ID、或面容 ID 多次失败被系统锁定时，才允许用 6 位 PIN 码解锁（首次启动时设置，存于系统钥匙串）。应用锁不可关闭；设置页可修改 PIN、查看面容 ID 状态（跟随系统）。

## 智能识别（OCR）：全程本机离线

- **识别引擎**：iOS 原生 Apple Vision（`VNRecognizeTextRequest`），通过平台通道调用，支持简体中文；识别在设备上进行，**不联网、不上传图片或文字、无需下载模型**。
- **为什么不用 ML Kit**：`google_mlkit_text_recognition` 在 iOS 上目前只支持拉丁字符，中文会静默回退到拉丁识别器（认不出中文），且需手动下载 `LatinOCRResources.bundle` 加入工程，因此改用 Vision。
- **结构化解析**：每种证件单独一个 parser（`lib/services/ocr/parsers/`），共用校验工具（`lib/services/ocr/validators.dart`）：
  - 身份证：姓名、身份证号、性别、民族、出生、住址、签发机关、有效期限；18 位做 GB11643 校验码校验，出生日期与号码第 7–14 位交叉核对，性别与号码第 17 位奇偶交叉核对。
  - 护照：姓名（中文+拼音）、护照号码、性别、出生日期、出生地点、签发地点、签发日期、有效期至。
  - 驾驶证：姓名、证号（即身份证号，GB11643 校验）、性别、出生日期、住址、准驾车型、初次领证日期、有效期限、签发机关。
  - 银行卡：发卡银行（卡面文字或卡号 BIN 识别，对不上留空手填）、卡号（Luhn 校验）、持卡人姓名、有效期（月/年）。
  - 社保卡：姓名、社会保障号码（即身份证号，GB11643 校验）、发卡日期、有效期、发卡机构。
  - 户口本：户主姓名、户号、住址、签发机关、签发日期、户别；成员页尽量提取姓名、与户主关系。
  - 自定义类型：通用全文识别，自动提取姓名、号码、日期；识别不到结构化字段时至少保留全文，编辑页可点选填入。
- **校验与报错**：有问题的字段整行橙色显示（字段值橙色 + 一行小字说明错在哪），如校验码不符、出生日期与号码不一致、Luhn 未通过、日期不存在（13 月、2 月 30 日）、有效期起止颠倒等。校验函数可单元测试（`test/ocr_test.dart`）。
- **交互**：详情页陈列识别出的全部字段（标签：值），信息列表最下方有“修改”按钮进编辑页；编辑页表单预填识别结果，置信度低的字段旁有橙色小点“待确认”；“识别原文”区可把任意一段文字点选填入字段；保存时重新校验，有错误时留在编辑页用橙色标出并提示，再点一次保存即可保存（不强制拦截）。
- **拍摄提示**：添加照片时按证件类型提示（如身份证“请拍正面/反面”，银行卡“请拍卡号面”）；正反面分开识别、合并到同一条记录（同一字段取置信度高的）。
- **识别失败**：未识别到文字时提示“未识别到文字，请重新拍摄（光线充足、证件放平）”，不静默失败。

## 隐私：全部数据只在本机

- 证件记录保存在本机 SQLite 数据库，照片保存在应用沙盒目录，不写入系统相册。
- **不联网、不上传、不备份、不统计、不含广告**。卸载应用后数据随之删除，请自行注意备份（暂未提供导出功能）。
- PIN 码以加盐 SHA-256 摘要形式保存在系统钥匙串中，不保存明文。

## 打包与安装（未签名 IPA + 全能签）

本项目没有上架 App Store，安装方式为：云端构建未签名 IPA → 用全能签重签名安装。

### 1. 把代码推到 GitHub

```bash
git init
git add .
git commit -m "证件收纳"
git remote add origin https://github.com/<你的账号>/id-wallet.git
git push -u origin main
```

### 2. 在 Codemagic 构建未签名 IPA

1. 打开 <https://codemagic.io>，用 GitHub 账号登录（免费额度每月 500 分钟构建，一般一次构建约 5–10 分钟）。
2. Add application → 选择 `id-wallet` 仓库，项目类型选 **Flutter App (via codemagic.yaml)**。
3. Start new build → workflow 选择 **iOS unsigned build** → Start。
4. 构建成功后在 Artifacts 里下载 `id-wallet-unsigned.ipa`。

### 3. 用全能签安装到 iPhone

1. 把 `id-wallet-unsigned.ipa` 传到 iPhone（隔空投送、微信文件传输助手等均可）。
2. 在全能签中导入该 IPA，用你自己的证书签名后安装。
3. 首次打开：设置 6 位解锁密码（已录入面容 ID 的设备，每次打开都用面容 ID 验证；面容 ID 不可用时用密码解锁），然后点右上角 + 添加证件。

## 本地开发

需要 Flutter SDK（stable channel）：

```bash
flutter pub get
flutter analyze
flutter test
```

iOS 构建需要在 macOS + Xcode 环境下进行（`flutter build ios --release --no-codesign`），本机为 Linux 环境，故不在本地构建，统一走 Codemagic。

## 权限说明（iOS）

- 相机：拍摄证件照片。
- 照片图库：从相册选择证件照片（只读取所选照片，不写入相册）。
- 面容 ID：打开应用时必须验证身份（未录入或被系统锁定时用 PIN 码解锁）。
- 通知：证件到期本地提醒。

## 图标说明

仓库里不存放二进制图标文件（iOS 的 AppIcon / LaunchImage PNG、Android 的启动图标、gradle-wrapper.jar 等），因为本仓库的上传通道只接受文本文件。iOS 构建时由 `tools/generate_ios_icons.py` 按 `Contents.json` 现场生成深蓝色占位图标（只生成缺失的文件，已有真实图标不会被覆盖）。想换成自己的图标时，把真实 PNG 按 `Contents.json` 里的文件名放进 `ios/Runner/Assets.xcassets/AppIcon.appiconset/` 即可，构建会自动使用它们。

## 目录结构

```
lib/
  main.dart                  启动入口、锁屏生命周期（应用锁强制开启）
  models/document.dart       证件记录 / 类型 / 照片模型（含 OCR 结构化字段）
  services/
    database_service.dart    SQLite（sqflite，v2：OCR 字段与全文）
    document_repository.dart 业务层（数据库 + 照片 + 提醒）
    photo_service.dart       照片存取（仅应用沙盒）
    notification_service.dart 到期本地通知
    lock_service.dart        面容 ID 优先 + PIN 兜底的应用锁
    ocr/
      ocr_service.dart       Apple Vision 平台通道（设备端识别）
      ocr_models.dart        识别与解析数据模型
      validators.dart        校验工具（身份证校验码、Luhn、日期等）
      text_utils.dart        文本归一化与字段提取
      schemas.dart           各类型字段定义、拍摄提示、核心字段映射
      parser_registry.dart   解析器分发、正反面合并、映射到记录
      ocr_flow.dart          识别流程（loading + 失败提示）
      parsers/               各证件类型解析器（身份证/护照/驾驶证/银行卡/社保卡/户口本/通用）
  screens/
    home_screen.dart         钱包式卡片堆叠首页
    document_detail_screen.dart  证件详情（卡片正面 + 信息 + 识别字段 + 照片）
    document_edit_screen.dart    添加 / 编辑证件（含 OCR 预填、点选填入）
    lock_screen.dart         面容 ID 锁屏（PIN 仅作兜底）
    change_pin_screen.dart   修改密码
    settings_screen.dart     设置（锁状态、提醒、类型管理、清空数据）
  widgets/
    document_card.dart       钱包风格渐变卡片
    pin_pad.dart             PIN 数字键盘
  utils/
    card_colors.dart         各类型卡片配色
    format.dart              日期格式与号码打码
```

ios/Runner/VisionTextRecognizer.swift  Apple Vision 文字识别（Swift，平台通道，已在 Xcode 工程注册）
ios/Runner/AppDelegate.swift            注册 Vision 识别通道
