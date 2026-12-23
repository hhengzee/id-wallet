# 证件夹夹 SwiftUI 原型

只为在 iPhone 上与 Flutter 版 v1.0.40 对比手感的独立原型。全部虚构示例数据，
不接真实证件、不联网、不存数据（关掉 App 即还原）。

- 显示名：证件夹夹原型
- Bundle ID：`com.home.idWallet.prototype`（与正式版 `com.home.idWallet` 不同，可共存，不覆盖正式版数据）
- 版本：0.1.0 (1)
- 部署目标：iOS 17，竖屏 iPhone
- 玻璃栏：系统 material + 高光描边模拟液态玻璃，不依赖 iOS 26 专属 API

## 已实现（对比项）

1. Apple Wallet 式竖向卡堆：8 张虚构卡（身份证/护照/驾驶证/银行卡/社保卡/
   户口本/保险/自定义），等大、无阴影、重叠露出标题区。尺寸贴 Flutter 版：
   卡高 200、露出 56、圆角 24；配色贴默认「实验室配色」
   （浅灰上部 + 6pt 细色带 + 78pt 下部大色块）。
2. 顶部悬浮玻璃栏：左「证件夹夹原型」，右「全部」「设置」；
   底部搜索/添加玻璃按钮（占位，点击有说明）。「设置」里有「重置演示」。
3. 点按展开：选中卡升到上方，下方其余卡收起只露前三张（露出 48）；
   展开区陈列虚构字段，最下方「修改」按钮（占位反馈）。
4. 展开态上滑收起、点按已展开卡收起；右滑返回跟手位移，信息面板以
   0.35 倍幅度跟随形成视差。收起时返回卡立刻回到卡堆绘制顺序，
   邻居从底边盖住它插回卡堆，不全高盖住后跳变。
5. 卡堆态左滑露出「隐藏」「删除」，点后移除，底部提示可撤销/重置；
   左滑打开时点任意卡只关闭左滑，不误触展开。
6. 长按 0.35 秒进入拖动排序，其他卡 spring 让位；长按不误触展开，
   普通点按仍展开，左滑仍只露操作。排序后展开/收起保持新顺序。
7. 动画用 SwiftUI spring（response 0.42 / damping 0.86），展开/收起/
   排序/删除带轻触感反馈。

手势状态机互斥：卡堆态可左滑/排序/展开；展开态禁用左滑与排序；
左滑打开时点按只关闭；排序中抑制左滑与 tap；展开/收起/删除/重置
都会清掉左滑与拖动态，避免残留。

## 未实现（原型范围外）

- 真实数据、数据库、照片/PDF、OCR、Face ID、到期提醒、成员管理、
  已隐藏/最近删除列表、搜索、添加/编辑表单、主题切换。
- 搜索/添加/修改均为占位反馈；隐藏与删除在原型里效果相同（移除+撤销）。
- 卡堆不滚动：8 张卡按屏幕高度自适应露出高度（40–56），小屏露出略少。

## 本地构建（Mac）

需要 Xcode + XcodeGen：

```bash
brew install xcodegen
cd swiftui-prototype
xcodegen generate
open IdWalletPrototype.xcodeproj
```

或命令行打未签名包：

```bash
xcodebuild -project IdWalletPrototype.xcodeproj -scheme IdWalletPrototype \
  -configuration Release -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
mkdir Payload
cp -r build/Build/Products/Release-iphoneos/IdWalletPrototype.app Payload/
zip -r -y id-wallet-prototype-unsigned.ipa Payload
```

图标已生成在 `App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`，
重生成：`python3 Scripts/make_icon.py`（需要 Pillow）。

## 云端构建（Codemagic，未执行）

见 `codemagic-prototype.yaml.txt`：把本目录放到仓库 `swiftui-prototype/`，
将草案 workflow 合并进现有 `codemagic.yaml`（与 `ios-unsigned` 并列，
不改 main 触发规则），只在 `swiftui-prototype` 分支推送时触发，
产出未签名 IPA。推送分支或触发构建前需用户确认，本次未推送、未触发。

## 与 Flutter 版对比清单（装机后逐项试）

- [ ] 点按展开：升起速度、spring 弹性、其余卡收到底部只露三张是否顺
- [ ] 上滑收起 / 点已展开卡收起：是否插回卡堆、无跳变
- [ ] 右滑返回：跟手程度、信息面板视差、松手回弹或收起的阈值
- [ ] 左滑隐藏/删除：露出宽度、松手吸附、点别处关闭、不误触展开
- [ ] 长按排序：长按时长、拖动跟手、其他卡让位、松手落位、不误触展开
- [ ] 普通点按：展开是否灵敏，有没有被长按/拖动吞掉
- [ ] 玻璃栏：顶部/底部悬浮栏的磨砂与高光，滚动感（原型卡堆不滚动）
- [ ] 卡面：实验室配色、标题/号码位置、圆角与 Flutter 版是否一致
- [ ] 触感：展开/收起/排序/删除的震动是否合适
