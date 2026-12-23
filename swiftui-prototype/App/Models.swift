import Foundation
import SwiftUI
import Combine

// MARK: - 基础模型（与 Flutter 版 document.dart 字段一一对应）

struct DocType: Identifiable, Equatable {
    var id: String
    var name: String
    var icon: String
    var isBuiltin: Bool
    var sortOrder: Int

    init(id: String, name: String, icon: String = "custom",
         isBuiltin: Bool = false, sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.icon = icon
        self.isBuiltin = isBuiltin
        self.sortOrder = sortOrder
    }
}

struct Member: Identifiable, Equatable {
    var id: String
    var name: String
    var isPrimary: Bool
    var createdAt: Date

    init(id: String = UUID().uuidString.lowercased(), name: String,
         isPrimary: Bool = false, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.isPrimary = isPrimary
        self.createdAt = createdAt
    }

    static let seedPrimaryId = "member_primary"
    static let seedPrimaryName = "我"
}

struct DocumentRecord: Identifiable, Equatable {
    var id: String
    var typeId: String
    var label: String
    var number: String
    var issueDate: Date?
    var expiryDate: Date?
    var notes: String
    var fields: [String: String]
    var fieldConfidence: [String: Double]
    var ocrText: String?
    var createdAt: Date
    var updatedAt: Date
    var sortOrder: Int
    var memberId: String?
    var hidden: Bool
    var deletedAt: Date?
    var sourcePdfPath: String?

    init(id: String = UUID().uuidString.lowercased(),
         typeId: String,
         label: String = "",
         number: String = "",
         issueDate: Date? = nil,
         expiryDate: Date? = nil,
         notes: String = "",
         fields: [String: String] = [:],
         fieldConfidence: [String: Double] = [:],
         ocrText: String? = nil,
         createdAt: Date = Date(),
         updatedAt: Date = Date(),
         sortOrder: Int = 0,
         memberId: String? = nil,
         hidden: Bool = false,
         deletedAt: Date? = nil,
         sourcePdfPath: String? = nil) {
        self.id = id
        self.typeId = typeId
        self.label = label
        self.number = number
        self.issueDate = issueDate
        self.expiryDate = expiryDate
        self.notes = notes
        self.fields = fields
        self.fieldConfidence = fieldConfidence
        self.ocrText = ocrText
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.sortOrder = sortOrder
        self.memberId = memberId
        self.hidden = hidden
        self.deletedAt = deletedAt
        self.sourcePdfPath = sourcePdfPath
    }

    /// 「最近删除」保留天数（Flutter kTrashRetentionDays 原值）。
    static let trashRetentionDays = 30

    /// 距到期天数，按日期算忽略时分秒；无有效期为 nil。
    var daysUntilExpiry: Int? {
        guard let expiry = expiryDate else { return nil }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let target = cal.startOfDay(for: expiry)
        let comps = cal.dateComponents([.day], from: today, to: target)
        return comps.day
    }

    var isExpired: Bool {
        guard let days = daysUntilExpiry else { return false }
        return days < 0
    }

    /// 含已过期（与 Flutter isExpiringSoon 一致）。
    var isExpiringSoon: Bool {
        guard let days = daysUntilExpiry else { return false }
        return days <= 30
    }

    /// 回收站剩余天数，按日期算：删除当天剩 30，第 30 天剩 0；未删除为 nil。
    var trashDaysRemaining: Int? {
        guard let deleted = deletedAt else { return nil }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let deletedDay = cal.startOfDay(for: deleted)
        let comps = cal.dateComponents([.day], from: deletedDay, to: today)
        let elapsed = comps.day ?? 0
        return DocumentRecord.trashRetentionDays - elapsed
    }
}

struct DocPhoto: Identifiable, Equatable {
    var id: String
    var documentId: String
    /// 只存 basename，文件在 Documents/photos/ 下。
    var path: String
    var label: String
    var createdAt: Date

    init(id: String = UUID().uuidString.lowercased(), documentId: String, path: String,
         label: String = "", createdAt: Date = Date()) {
        self.id = id
        self.documentId = documentId
        self.path = path
        self.label = label
        self.createdAt = createdAt
    }
}

// MARK: - 字段定义 / Schema（Flutter ocr/schemas.dart 原值）

enum FieldKind {
    case text
    case number
    case date
    case monthYear
    case period
}

struct FieldDef: Identifiable {
    var key: String
    var label: String
    var kind: FieldKind
    var options: [String]?

    var id: String { return key }

    init(key: String, label: String, kind: FieldKind = .text,
         options: [String]? = nil) {
        self.key = key
        self.label = label
        self.kind = kind
        self.options = options
    }
}

enum Schemas {
    /// 内置类型 7 种，顺序即 sortOrder（BuiltinTypes.all 原值）。
    static let builtinTypes: [DocType] = [
        DocType(id: "id_card", name: "身份证", icon: "id_card", isBuiltin: true, sortOrder: 1),
        DocType(id: "passport", name: "护照", icon: "passport", isBuiltin: true, sortOrder: 2),
        DocType(id: "driver_license", name: "驾驶证", icon: "driver_license", isBuiltin: true, sortOrder: 3),
        DocType(id: "bank_card", name: "银行卡", icon: "bank_card", isBuiltin: true, sortOrder: 4),
        DocType(id: "social_security", name: "社保卡", icon: "social_security", isBuiltin: true, sortOrder: 5),
        DocType(id: "household", name: "户口本", icon: "household", isBuiltin: true, sortOrder: 6),
        DocType(id: "insurance", name: "保险", icon: "insurance", isBuiltin: true, sortOrder: 7),
    ]

    /// 默认需要填写证件号码的内置类型（BuiltinTypes.numbered 原值）。
    static let numberedTypeIds: Set<String> = [
        "id_card", "passport", "driver_license", "bank_card", "social_security",
    ]

    private static let cardTypeOptions = ["储蓄卡", "信用卡"]
    private static let cardSchemeOptions = ["银联", "Visa", "万事达", "JCB", "美国运通", "Discover", "大来"]

    private static let schemasByType: [String: [FieldDef]] = [
        "id_card": [
            FieldDef(key: "name", label: "姓名"),
            FieldDef(key: "id_number", label: "身份证号", kind: .number),
            FieldDef(key: "gender", label: "性别"),
            FieldDef(key: "ethnicity", label: "民族"),
            FieldDef(key: "birth_date", label: "出生", kind: .date),
            FieldDef(key: "address", label: "住址"),
            FieldDef(key: "authority", label: "签发机关"),
            FieldDef(key: "valid_period", label: "有效期限", kind: .period),
        ],
        "passport": [
            FieldDef(key: "name", label: "姓名"),
            FieldDef(key: "name_pinyin", label: "姓名拼音"),
            FieldDef(key: "passport_number", label: "护照号码", kind: .number),
            FieldDef(key: "gender", label: "性别"),
            FieldDef(key: "birth_date", label: "出生日期", kind: .date),
            FieldDef(key: "birth_place", label: "出生地点"),
            FieldDef(key: "issue_place", label: "签发地点"),
            FieldDef(key: "valid_period", label: "有效期限", kind: .period),
        ],
        "driver_license": [
            FieldDef(key: "name", label: "姓名"),
            FieldDef(key: "license_number", label: "证号", kind: .number),
            FieldDef(key: "gender", label: "性别"),
            FieldDef(key: "birth_date", label: "出生日期", kind: .date),
            FieldDef(key: "address", label: "住址"),
            FieldDef(key: "vehicle_class", label: "准驾车型"),
            FieldDef(key: "first_issue_date", label: "初次领证日期", kind: .date),
            FieldDef(key: "valid_period", label: "有效期限", kind: .period),
            FieldDef(key: "authority", label: "签发机关"),
        ],
        "bank_card": [
            FieldDef(key: "holder_name", label: "持卡人姓名"),
            FieldDef(key: "card_type", label: "卡类", options: cardTypeOptions),
            FieldDef(key: "card_number", label: "卡号", kind: .number),
            FieldDef(key: "card_scheme", label: "卡组织", options: cardSchemeOptions),
            FieldDef(key: "bank_name", label: "发卡银行"),
            FieldDef(key: "opening_branch", label: "开户行"),
            FieldDef(key: "expiry_date", label: "有效期", kind: .monthYear),
            FieldDef(key: "security_code", label: "安全码", kind: .number),
        ],
        "social_security": [
            FieldDef(key: "name", label: "姓名"),
            FieldDef(key: "social_number", label: "社会保障号码", kind: .number),
            FieldDef(key: "valid_period", label: "有效期限", kind: .period),
            FieldDef(key: "authority", label: "发卡机构"),
        ],
        "household": [
            FieldDef(key: "holder_name", label: "户主姓名"),
            FieldDef(key: "household_number", label: "户号", kind: .number),
            FieldDef(key: "address", label: "住址"),
            FieldDef(key: "authority", label: "签发机关"),
            FieldDef(key: "issue_date", label: "签发日期", kind: .date),
            FieldDef(key: "household_type", label: "户别"),
            FieldDef(key: "member_name", label: "成员姓名"),
            FieldDef(key: "member_relation", label: "与户主关系"),
        ],
        "insurance": [
            FieldDef(key: "policy_name", label: "保单名称"),
            FieldDef(key: "policy_number", label: "保险单号", kind: .number),
            FieldDef(key: "insurer", label: "保险方"),
            FieldDef(key: "insured", label: "被保险方"),
            FieldDef(key: "insurance_period", label: "保险期", kind: .period),
            FieldDef(key: "premium", label: "保险费"),
            FieldDef(key: "plate_number", label: "车牌"),
        ],
    ]

    /// 自定义类型通用 schema（genericFieldSchema 原值）。
    static let genericFields: [FieldDef] = [
        FieldDef(key: "name", label: "姓名"),
        FieldDef(key: "number", label: "号码", kind: .number),
        FieldDef(key: "date", label: "日期", kind: .date),
    ]

    static func fields(for typeId: String) -> [FieldDef] {
        if let defs = schemasByType[typeId] {
            return defs
        }
        return genericFields
    }

    static func isBuiltin(_ typeId: String) -> Bool {
        return schemasByType[typeId] != nil
    }

    static func typeName(_ typeId: String, types: [DocType]) -> String {
        for t in types {
            if t.id == typeId {
                return t.name
            }
        }
        for t in builtinTypes {
            if t.id == typeId {
                return t.name
            }
        }
        return "证件"
    }

    // 核心映射表（schemas.dart 原值）
    private static let numberFieldByType: [String: String] = [
        "id_card": "id_number",
        "passport": "passport_number",
        "driver_license": "license_number",
        "bank_card": "card_number",
        "social_security": "social_number",
        "household": "household_number",
        "insurance": "policy_number",
    ]

    private static let issueDateFieldByType: [String: String] = [
        "household": "issue_date",
    ]

    private static let expiryFieldByType: [String: String] = [
        "id_card": "valid_period",
        "passport": "valid_period",
        "driver_license": "valid_period",
        "bank_card": "expiry_date",
        "social_security": "valid_period",
        "insurance": "insurance_period",
    ]

    private static let primaryNameFieldByType: [String: String] = [
        "id_card": "name",
        "passport": "name",
        "driver_license": "name",
        "bank_card": "holder_name",
        "social_security": "name",
        "household": "holder_name",
        "insurance": "policy_name",
    ]

    private static let keyCopyFieldKeysByType: [String: [String]] = [
        "id_card": ["name", "id_number"],
        "bank_card": ["holder_name", "card_number", "opening_branch"],
        "passport": ["name", "passport_number", "valid_period"],
        "driver_license": ["name", "license_number", "vehicle_class"],
        "social_security": ["name", "social_number", "valid_period"],
        "household": ["holder_name", "household_number", "address"],
        "insurance": ["policy_name", "insurer", "insurance_period"],
    ]

    private static let keyCopyFieldKeysGeneric = ["name", "number", "date"]

    /// 号码字段键（同步进 DocumentRecord.number）；自定义/未知为 nil。
    static func numberKey(for typeId: String) -> String? {
        return numberFieldByType[typeId]
    }

    /// 单独签发日期字段键（仅户口本 issue_date）。
    static func issueDateKey(for typeId: String) -> String? {
        return issueDateFieldByType[typeId]
    }

    /// 有效期字段键（期限类取截止日，银行卡 expiry_date 取月末）。
    static func expiryKey(for typeId: String) -> String? {
        return expiryFieldByType[typeId]
    }

    /// 期限字段键（kind == .period 的字段）；户口本/银行卡/自定义为 nil。
    static func periodKey(for typeId: String) -> String? {
        for def in fields(for: typeId) {
            if def.kind == .period {
                return def.key
            }
        }
        return nil
    }

    static func primaryNameKey(for typeId: String) -> String? {
        if let key = primaryNameFieldByType[typeId] {
            return key
        }
        return "name"
    }

    /// 「复制信息」重要字段键（按复制顺序）。
    static func keyCopyKeys(for typeId: String) -> [String] {
        if let keys = keyCopyFieldKeysByType[typeId] {
            return keys
        }
        return keyCopyFieldKeysGeneric
    }

    /// 核心行已覆盖、不再在结构化字段列表重复展示的键：
    /// 号码键 + 签发键 + 有效期键（含 period 键与 issue_date）。
    static func coreCoveredKeys(for typeId: String) -> Set<String> {
        var keys = Set<String>()
        if let k = numberFieldByType[typeId] {
            keys.insert(k)
        }
        if let k = issueDateFieldByType[typeId] {
            keys.insert(k)
        }
        if let k = expiryFieldByType[typeId] {
            keys.insert(k)
        }
        if let k = periodKey(for: typeId) {
            keys.insert(k)
        }
        return keys
    }

    static func fieldDef(for typeId: String, key: String) -> FieldDef? {
        for def in fields(for: typeId) {
            if def.key == key {
                return def
            }
        }
        return nil
    }

    static func symbolName(for typeId: String) -> String {
        switch typeId {
        case "id_card":
            return "person.text.rectangle"
        case "passport":
            return "book.closed"
        case "driver_license":
            return "car"
        case "bank_card":
            return "creditcard"
        case "social_security":
            return "cross.case"
        case "household":
            return "house"
        case "insurance":
            return "shield"
        default:
            return "folder"
        }
    }

    static func shootingTip(for typeId: String) -> String {
        let base: String
        switch typeId {
        case "id_card":
            base = "请拍身份证正面（人像面）或反面（国徽面），正反面可分开识别"
        case "passport":
            base = "请拍护照个人信息页，保持文字清晰"
        case "driver_license":
            base = "请拍驾驶证主页（正页）或副页，正反面可分开识别"
        case "bank_card":
            base = "请拍卡号面，保持卡号清晰"
        case "social_security":
            base = "请拍社保卡正面（带照片与号码的一面）"
        case "household":
            base = "请拍户口本首页或成员内页，可分开识别"
        case "insurance":
            base = "请拍保单首页或车辆信息页，也可上传 PDF 保单（每页转为图片识别）"
        default:
            base = "请拍证件信息面，保持文字清晰、光线充足"
        }
        return base + "，光线均匀、避免反光，证件占满画面"
    }
}

// MARK: - 配色主题（8 套，Flutter card_colors.dart 逐值转录）
//
// 色值来源：GitHub hhengzee/id-wallet main 分支 lib/utils/card_colors.dart
// （内置 7 类型 × 8 主题 + 自定义池：实验室/纯色 8 色、徽章 21 色、其余
// 12 色）与 badgeConfettiForType 碎片色，脚本解析生成、逐值核对，勿手改
// 单个色值。版式/质感在 CardView.swift 按 palette.theme 分流（对齐
// lib/widgets/document_card.dart）；主题持久化键 card_color_theme 与
// Flutter CardColorThemeService 一致，设置页与卡片共用 CardThemeStore.shared。

extension Color {
    init(hex: UInt) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

extension Notification.Name {
    /// 卡片颜色主题已切换（object 为 CardColorTheme rawValue 字符串）。
    static let cardColorThemeDidChange = Notification.Name("IdWalletCardColorThemeDidChange")
}

/// 卡片颜色主题 8 套，顺序即 Flutter 枚举/设置页展示顺序；rawValue 与
/// Flutter storageValue 一致，存 UserDefaults 键 "card_color_theme"。
enum CardColorTheme: String, CaseIterable, Identifiable {
    case wallet     // 真实卡面
    case moonwhite  // 月光白
    case colorblock // 白底大色块
    case colorlab   // 实验室配色（默认）
    case solid      // 纯色
    case badge      // 徽章亮色
    case vivid      // 深色
    case light      // 浅色

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .wallet: return "真实卡面"
        case .moonwhite: return "月光白"
        case .colorblock: return "白底大色块"
        case .colorlab: return "实验室配色"
        case .solid: return "纯色"
        case .badge: return "徽章亮色"
        case .vivid: return "深色"
        case .light: return "浅色"
        }
    }

    var subtitle: String {
        switch self {
        case .wallet: return "像真实卡片的实色卡面，白字"
        case .moonwhite: return "近白卡面，深字，点缀用饱和亮色"
        case .colorblock: return "近白卡面，左侧一条醒目的饱和色块"
        case .colorlab: return "浅灰上部＋细色带＋大色块，8 款参考图配色"
        case .solid: return "实验室配色大色块色做整张纯色"
        case .badge: return "彩色徽章照片里的扁平亮色"
        case .vivid: return "鲜明的深色卡面，白字"
        case .light: return "明亮的浅色卡面，深字"
        }
    }

    /// 无值/非法/已删旧值（metal/candy/dark）回落实验室配色（Flutter 口径）。
    static func fromStorage(_ value: String?) -> CardColorTheme {
        guard let value, let theme = CardColorTheme(rawValue: value) else {
            return .colorlab
        }
        return theme
    }
}

/// 当前主题的持有者：UserDefaults 持久化 + @Published 立即通知观察者，
/// 同时发 NotificationCenter 事件给不方便持有 ObservableObject 的页面。
/// 设置页写入、CardView 读取的是同一单例（与 Flutter
/// CardColorThemeService.instance.notifier 同口径）。
final class CardThemeStore: ObservableObject {
    static let shared = CardThemeStore()
    static let storageKey = "card_color_theme"

    @Published private(set) var theme: CardColorTheme

    private init() {
        theme = CardColorTheme.fromStorage(
            UserDefaults.standard.string(forKey: Self.storageKey))
    }

    func setTheme(_ newTheme: CardColorTheme) {
        guard newTheme != theme else { return }
        theme = newTheme
        UserDefaults.standard.set(newTheme.rawValue, forKey: Self.storageKey)
        NotificationCenter.default.post(
            name: .cardColorThemeDidChange, object: newTheme.rawValue)
    }
}

/// 卡面版式提示：.colorlab = 浅灰上部+细色带+下部大色块；
/// .colorblock = 近白卡面+左侧 84px 大色块；其余整卡对角渐变
/// （月光白另加顶部 5px 点缀色带、徽章另加小碎片、真实卡面另加颗粒，
/// 细节按 palette.theme 在 CardView 分流）。
enum CardPaletteLayout {
    case colorlab
    case gradient
    case colorblock
}

/// 一组配色（Flutter CardGradient 原值语义）：
/// top/mid/bottom 为对角渐变三档（stops 0 / 0.55 / 1，左上→右下；
/// 实验室配色 top/mid 为浅灰、bottom 为大色块下档）；
/// accentColor 只月光白/白底大色块/实验室配色有（Flutter accent，
/// 其余为 nil）；stripe/bottomForegroundColor 只实验室配色有，
/// 其余为 nil（下部文字直接用 foreground）。
/// accent/stripe/bottomForeground 为兼容既有调用的非空兜底
/// （accent ?? top、stripe ?? accent ?? top、bottomForeground ?? foreground），
/// 画卡面时用带 Color 后缀的可空原值判断有无。
struct CardPalette: Equatable {
    var theme: CardColorTheme
    var top: Color
    var mid: Color
    var bottom: Color
    var foreground: Color
    var accentColor: Color?
    var stripeColor: Color?
    var bottomForegroundColor: Color?
    var layout: CardPaletteLayout

    var accent: Color { accentColor ?? top }
    var stripe: Color { stripeColor ?? accent }
    var bottomForeground: Color { bottomForegroundColor ?? foreground }
}

/// 徽章亮色小碎片形状（Flutter BadgeConfettiShape）。
enum BadgeConfettiShape {
    case dot    // 小实心圆点，直径 11
    case tile   // 方正小方块，边长 15
    case wave   // 竖向胖 S 波浪条，高 26，描边 4.5
    case loop   // 圈形弯钩，圈直径 14，描边 4.0
}

/// 徽章亮色一枚小碎片：x/y 为中心相对位置（0–1），size 逻辑像素，
/// angleDegrees 顺时针旋转角（Flutter BadgeConfetti 原值）。
struct BadgeConfettiPiece: Equatable {
    var color: Color
    var x: Double
    var y: Double
    var size: Double
    var angleDegrees: Double
    var shape: BadgeConfettiShape
}

enum Palettes {
    /// 色值规格（0xRRGGBB），与 Dart Color(0xFFRRGGBB) 一一对应。
    private struct PaletteSpec {
        var top: UInt
        var mid: UInt
        var bottom: UInt
        var foreground: UInt
        var accent: UInt? = nil
        var stripe: UInt? = nil
        var bottomForeground: UInt? = nil
    }

    /// 内置 7 类型 × 8 主题（card_colors.dart 各 _xxxGradientForType 原值）。
    private static let builtinSpecs: [CardColorTheme: [String: PaletteSpec]] = [
        .wallet: [
            "id_card": PaletteSpec(top: 0x2B527C, mid: 0x274C74, bottom: 0x214266, foreground: 0xFFFFFF),
            "passport": PaletteSpec(top: 0x892929, mid: 0x7C2323, bottom: 0x6F2020, foreground: 0xFFFFFF),
            "driver_license": PaletteSpec(top: 0x2E5D43, mid: 0x28523A, bottom: 0x224631, foreground: 0xFFFFFF),
            "bank_card": PaletteSpec(top: 0x3E4A5E, mid: 0x374254, bottom: 0x2F3847, foreground: 0xFFFFFF),
            "social_security": PaletteSpec(top: 0x2C6E7E, mid: 0x276274, bottom: 0x215464, foreground: 0xFFFFFF),
            "household": PaletteSpec(top: 0x7A5731, mid: 0x6E4E2C, bottom: 0x654629, foreground: 0xFFFFFF),
            "insurance": PaletteSpec(top: 0x684968, mid: 0x5D4060, bottom: 0x553A5A, foreground: 0xFFFFFF),
        ],
        .moonwhite: [
            "id_card": PaletteSpec(top: 0xF3F6FA, mid: 0xEDF1F6, bottom: 0xE4EAF1, foreground: 0x14202E, accent: 0x2563EB),
            "passport": PaletteSpec(top: 0xFBF3F1, mid: 0xF7E9E6, bottom: 0xF2DDD8, foreground: 0x2E1410, accent: 0xDC2626),
            "driver_license": PaletteSpec(top: 0xF1F8F3, mid: 0xE6F2E9, bottom: 0xDAEBDE, foreground: 0x10291B, accent: 0x059669),
            "bank_card": PaletteSpec(top: 0xF2F4F7, mid: 0xE9ECEF, bottom: 0xDEE2E8, foreground: 0x1B2230, accent: 0x4F46E5),
            "social_security": PaletteSpec(top: 0xEFF8F9, mid: 0xE2F2F4, bottom: 0xD3E9EC, foreground: 0x0E2A30, accent: 0x0891B2),
            "household": PaletteSpec(top: 0xFBF6EC, mid: 0xF6EDDA, bottom: 0xF0E2C6, foreground: 0x2E2110, accent: 0xD97706),
            "insurance": PaletteSpec(top: 0xF8F3FB, mid: 0xF1E6F6, bottom: 0xE8D8F0, foreground: 0x2A1830, accent: 0x9333EA),
        ],
        .colorblock: [
            "id_card": PaletteSpec(top: 0xF2F7FC, mid: 0xE9F1FA, bottom: 0xDFE9F5, foreground: 0x12263E, accent: 0x2563EB),
            "passport": PaletteSpec(top: 0xFBF4F2, mid: 0xF7EBE7, bottom: 0xF1DEDA, foreground: 0x2E1410, accent: 0xDC2626),
            "driver_license": PaletteSpec(top: 0xF2F8F4, mid: 0xE7F2EA, bottom: 0xDBEBDF, foreground: 0x10291B, accent: 0x059669),
            "bank_card": PaletteSpec(top: 0xF3F5F8, mid: 0xEAEDF0, bottom: 0xDFE3E9, foreground: 0x1B2230, accent: 0x4F46E5),
            "social_security": PaletteSpec(top: 0xF0F9FA, mid: 0xE3F3F5, bottom: 0xD4EAED, foreground: 0x0E2A30, accent: 0x0891B2),
            "household": PaletteSpec(top: 0xFCF7ED, mid: 0xF7EEDB, bottom: 0xF1E3C7, foreground: 0x2E2110, accent: 0xD97706),
            "insurance": PaletteSpec(top: 0xF9F4FC, mid: 0xF2E7F7, bottom: 0xE9D9F1, foreground: 0x2A1830, accent: 0x9333EA),
        ],
        .colorlab: [
            "id_card": PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0x405EB6, foreground: 0x141419, accent: 0x557EF2, stripe: 0xFE5417, bottomForeground: 0xFFFFFF),
            "passport": PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0xB92C21, foreground: 0x141419, accent: 0xF73A2C, stripe: 0xB5DDFF, bottomForeground: 0xFFFFFF),
            "driver_license": PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0xDDF977, foreground: 0x141419, accent: 0xDDF977, stripe: 0x02C062, bottomForeground: 0x141419),
            "bank_card": PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0xA785FE, foreground: 0x141419, accent: 0xA785FE, stripe: 0xFAD3EE, bottomForeground: 0x141419),
            "social_security": PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0x45B4FC, foreground: 0x141419, accent: 0x45B4FC, stripe: 0xE0F978, bottomForeground: 0x141419),
            "household": PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0xFEE717, foreground: 0x141419, accent: 0xFEE717, stripe: 0xFFBB01, bottomForeground: 0x141419),
            "insurance": PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0xFF7131, foreground: 0x141419, accent: 0xFF7131, stripe: 0xFFE71E, bottomForeground: 0x141419),
        ],
        .solid: [
            "id_card": PaletteSpec(top: 0x405EB6, mid: 0x405EB6, bottom: 0x405EB6, foreground: 0xFFFFFF),
            "passport": PaletteSpec(top: 0xB92C21, mid: 0xB92C21, bottom: 0xB92C21, foreground: 0xFFFFFF),
            "driver_license": PaletteSpec(top: 0xDDF977, mid: 0xDDF977, bottom: 0xDDF977, foreground: 0x141419),
            "bank_card": PaletteSpec(top: 0xA785FE, mid: 0xA785FE, bottom: 0xA785FE, foreground: 0x141419),
            "social_security": PaletteSpec(top: 0x45B4FC, mid: 0x45B4FC, bottom: 0x45B4FC, foreground: 0x141419),
            "household": PaletteSpec(top: 0xFEE717, mid: 0xFEE717, bottom: 0xFEE717, foreground: 0x141419),
            "insurance": PaletteSpec(top: 0xFF7131, mid: 0xFF7131, bottom: 0xFF7131, foreground: 0x141419),
        ],
        .badge: [
            "id_card": PaletteSpec(top: 0x009DFA, mid: 0x0AA0FB, bottom: 0x0FA2FB, foreground: 0x141419),
            "passport": PaletteSpec(top: 0xBD1625, mid: 0xBD1625, bottom: 0xBD1625, foreground: 0xFFFA92),
            "driver_license": PaletteSpec(top: 0x00721F, mid: 0x00721F, bottom: 0x00721F, foreground: 0xFFFFFF),
            "bank_card": PaletteSpec(top: 0x2D388F, mid: 0x2D388F, bottom: 0x2D388F, foreground: 0xDED40D),
            "social_security": PaletteSpec(top: 0x1A6690, mid: 0x1A6690, bottom: 0x1A6690, foreground: 0xFCF7FE),
            "household": PaletteSpec(top: 0xFBE920, mid: 0xFBE920, bottom: 0xFBE920, foreground: 0x364400),
            "insurance": PaletteSpec(top: 0x4C4BDA, mid: 0x4C4BDA, bottom: 0x4C4BDA, foreground: 0xFFFFFF),
        ],
        .vivid: [
            "id_card": PaletteSpec(top: 0x1958AC, mid: 0x134787, bottom: 0x0D2C59, foreground: 0xFFFFFF),
            "passport": PaletteSpec(top: 0xAB1515, mid: 0x891111, bottom: 0x620C0C, foreground: 0xFFFFFF),
            "driver_license": PaletteSpec(top: 0x0D733B, mid: 0x09532B, bottom: 0x052D1A, foreground: 0xFFFFFF),
            "bank_card": PaletteSpec(top: 0x38387D, mid: 0x29295C, bottom: 0x191937, foreground: 0xFFFFFF),
            "social_security": PaletteSpec(top: 0x0F6D83, mid: 0x0B5364, bottom: 0x07333F, foreground: 0xFFFFFF),
            "household": PaletteSpec(top: 0x925512, mid: 0x73400E, bottom: 0x4A2B09, foreground: 0xFFFFFF),
            "insurance": PaletteSpec(top: 0x9926A0, mid: 0x741D7E, bottom: 0x551558, foreground: 0xFFFFFF),
        ],
        .light: [
            "id_card": PaletteSpec(top: 0xB7D9F5, mid: 0x96C6EE, bottom: 0x82BAE9, foreground: 0x12263E),
            "passport": PaletteSpec(top: 0xF8CDB4, mid: 0xF2B291, bottom: 0xEFAE88, foreground: 0x3D1F14),
            "driver_license": PaletteSpec(top: 0xBCE3C2, mid: 0x9CD6AB, bottom: 0x82C997, foreground: 0x14301F),
            "bank_card": PaletteSpec(top: 0xD2D7DF, mid: 0xB9C0CC, bottom: 0xACB4C4, foreground: 0x202634),
            "social_security": PaletteSpec(top: 0xB5E4E7, mid: 0x90D5D9, bottom: 0x74C9D0, foreground: 0x0F2F33),
            "household": PaletteSpec(top: 0xF6E0B2, mid: 0xEFCB8C, bottom: 0xE2B566, foreground: 0x33260E),
            "insurance": PaletteSpec(top: 0xE7D2F6, mid: 0xD2ADE8, bottom: 0xCEA2E4, foreground: 0x2C1E3A),
        ],
    ]

    /// 自定义类型配色池（customColorPalettes 原值，顺序即哈希取模顺序）：
    /// 实验室/纯色 8 色、徽章 21 色、其余 12 色。
    private static let customPoolSpecs: [CardColorTheme: [PaletteSpec]] = [
        .wallet: [
            PaletteSpec(top: 0x7A2E44, mid: 0x6E283D, bottom: 0x5E2235, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x2F5D36, mid: 0x295130, bottom: 0x224528, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x2E4A68, mid: 0x28425D, bottom: 0x223850, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x7A482C, mid: 0x6D4027, bottom: 0x633A24, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x2A5E5E, mid: 0x245252, bottom: 0x1E4646, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x575048, mid: 0x4E4740, bottom: 0x47413A, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x3A3E6A, mid: 0x33365D, bottom: 0x2E3155, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x7A5E22, mid: 0x6B521E, bottom: 0x5B461A, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x6E2F5E, mid: 0x622A53, bottom: 0x532347, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x5E5E2A, mid: 0x525225, bottom: 0x45451F, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x2A5E6E, mid: 0x245260, bottom: 0x1E4552, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x7E3A22, mid: 0x6F331E, bottom: 0x5F2C1A, foreground: 0xFFFFFF),
        ],
        .moonwhite: [
            PaletteSpec(top: 0xFDF2F5, mid: 0xFBE9EF, bottom: 0xF6DCE4, foreground: 0x33121F, accent: 0xE11D48),
            PaletteSpec(top: 0xF0F8F0, mid: 0xE4F1E2, bottom: 0xD6E9D2, foreground: 0x152B18, accent: 0x16A34A),
            PaletteSpec(top: 0xF1F5FA, mid: 0xE5EDF5, bottom: 0xD8E4F0, foreground: 0x16283C, accent: 0x2563EB),
            PaletteSpec(top: 0xFBF3ED, mid: 0xF7E7D8, bottom: 0xF0D9C2, foreground: 0x331E10, accent: 0xEA580C),
            PaletteSpec(top: 0xEFF8F7, mid: 0xE0F2F0, bottom: 0xCFE9E6, foreground: 0x0F2A28, accent: 0x0D9488),
            PaletteSpec(top: 0xF5F4F2, mid: 0xEDEBE7, bottom: 0xE2DDD6, foreground: 0x26221D, accent: 0xB45309),
            PaletteSpec(top: 0xF1F2FC, mid: 0xE4E6FA, bottom: 0xD5D9F7, foreground: 0x1A1C38, accent: 0x4F46E5),
            PaletteSpec(top: 0xFBF7E9, mid: 0xF6EDCE, bottom: 0xEFE0B4, foreground: 0x33270A, accent: 0xF59E0B),
            PaletteSpec(top: 0xFAF1F7, mid: 0xF5E4F0, bottom: 0xEDD2E4, foreground: 0x30142A, accent: 0xC026D3),
            PaletteSpec(top: 0xF6F7EA, mid: 0xEDF0D3, bottom: 0xE0E4BC, foreground: 0x2A2E0E, accent: 0x65A30D),
            PaletteSpec(top: 0xEFF8FA, mid: 0xDFF1F5, bottom: 0xCBE7EE, foreground: 0x0F2830, accent: 0x0891B2),
            PaletteSpec(top: 0xFBF2EE, mid: 0xF7E4DC, bottom: 0xF0D3C6, foreground: 0x33180E, accent: 0xDC2626),
        ],
        .colorblock: [
            PaletteSpec(top: 0xFEF3F6, mid: 0xFCE9F0, bottom: 0xF7DCE5, foreground: 0x33121F, accent: 0xE11D48),
            PaletteSpec(top: 0xF1F9F1, mid: 0xE5F2E3, bottom: 0xD7EAD3, foreground: 0x152B18, accent: 0x16A34A),
            PaletteSpec(top: 0xF2F6FB, mid: 0xE6EEF6, bottom: 0xD9E5F1, foreground: 0x16283C, accent: 0x2563EB),
            PaletteSpec(top: 0xFCF4EE, mid: 0xF8E8D9, bottom: 0xF1DAC3, foreground: 0x331E10, accent: 0xEA580C),
            PaletteSpec(top: 0xF0F9F8, mid: 0xE1F3F1, bottom: 0xD0EAE7, foreground: 0x0F2A28, accent: 0x0D9488),
            PaletteSpec(top: 0xF6F5F3, mid: 0xEEECE8, bottom: 0xE3DED7, foreground: 0x26221D, accent: 0xB45309),
            PaletteSpec(top: 0xF2F3FD, mid: 0xE5E7FB, bottom: 0xD6DAF8, foreground: 0x1A1C38, accent: 0x4F46E5),
            PaletteSpec(top: 0xFCF8EA, mid: 0xF7EECF, bottom: 0xF0E1B5, foreground: 0x33270A, accent: 0xF59E0B),
            PaletteSpec(top: 0xFBF2F8, mid: 0xF6E5F1, bottom: 0xEED3E5, foreground: 0x30142A, accent: 0xC026D3),
            PaletteSpec(top: 0xF7F8EB, mid: 0xEEF1D4, bottom: 0xE1E5BD, foreground: 0x2A2E0E, accent: 0x65A30D),
            PaletteSpec(top: 0xF0F9FB, mid: 0xE0F2F6, bottom: 0xCCE8EF, foreground: 0x0F2830, accent: 0x0891B2),
            PaletteSpec(top: 0xFCF3EF, mid: 0xF8E5DD, bottom: 0xF1D4C7, foreground: 0x33180E, accent: 0xDC2626),
        ],
        .colorlab: [
            PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0xA785FE, foreground: 0x141419, accent: 0xA785FE, stripe: 0xFAD3EE, bottomForeground: 0x141419),
            PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0xFF7BB5, foreground: 0x141419, accent: 0xFF7BB5, stripe: 0x179350, bottomForeground: 0x141419),
            PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0xDDF977, foreground: 0x141419, accent: 0xDDF977, stripe: 0x02C062, bottomForeground: 0x141419),
            PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0x405EB6, foreground: 0x141419, accent: 0x557EF2, stripe: 0xFE5417, bottomForeground: 0xFFFFFF),
            PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0x45B4FC, foreground: 0x141419, accent: 0x45B4FC, stripe: 0xE0F978, bottomForeground: 0x141419),
            PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0xFEE717, foreground: 0x141419, accent: 0xFEE717, stripe: 0xFFBB01, bottomForeground: 0x141419),
            PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0xFF7131, foreground: 0x141419, accent: 0xFF7131, stripe: 0xFFE71E, bottomForeground: 0x141419),
            PaletteSpec(top: 0xF2F2F2, mid: 0xF2F2F2, bottom: 0xB92C21, foreground: 0x141419, accent: 0xF73A2C, stripe: 0xB5DDFF, bottomForeground: 0xFFFFFF),
        ],
        .solid: [
            PaletteSpec(top: 0xA785FE, mid: 0xA785FE, bottom: 0xA785FE, foreground: 0x141419),
            PaletteSpec(top: 0xFF7BB5, mid: 0xFF7BB5, bottom: 0xFF7BB5, foreground: 0x141419),
            PaletteSpec(top: 0xDDF977, mid: 0xDDF977, bottom: 0xDDF977, foreground: 0x141419),
            PaletteSpec(top: 0x405EB6, mid: 0x405EB6, bottom: 0x405EB6, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x45B4FC, mid: 0x45B4FC, bottom: 0x45B4FC, foreground: 0x141419),
            PaletteSpec(top: 0xFEE717, mid: 0xFEE717, bottom: 0xFEE717, foreground: 0x141419),
            PaletteSpec(top: 0xFF7131, mid: 0xFF7131, bottom: 0xFF7131, foreground: 0x141419),
            PaletteSpec(top: 0xB92C21, mid: 0xB92C21, bottom: 0xB92C21, foreground: 0xFFFFFF),
        ],
        .badge: [
            PaletteSpec(top: 0xEFF0FA, mid: 0xEFF0FA, bottom: 0xEFF0FA, foreground: 0x141419),
            PaletteSpec(top: 0x009DFA, mid: 0x0AA0FB, bottom: 0x0FA2FB, foreground: 0x141419),
            PaletteSpec(top: 0xFBE920, mid: 0xFBE920, bottom: 0xFBE920, foreground: 0x364400),
            PaletteSpec(top: 0xC5D6E4, mid: 0xC5D6E4, bottom: 0xC5D6E4, foreground: 0x141419),
            PaletteSpec(top: 0x00721F, mid: 0x00721F, bottom: 0x00721F, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x1A6690, mid: 0x1A6690, bottom: 0x1A6690, foreground: 0xFCF7FE),
            PaletteSpec(top: 0xB5B300, mid: 0xB5B300, bottom: 0xB5B300, foreground: 0x08262F),
            PaletteSpec(top: 0xE7C6F1, mid: 0xE7C6F1, bottom: 0xE7C6F1, foreground: 0x141419),
            PaletteSpec(top: 0x4C4BDA, mid: 0x4C4BDA, bottom: 0x4C4BDA, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x2D388F, mid: 0x2D388F, bottom: 0x2D388F, foreground: 0xDED40D),
            PaletteSpec(top: 0xBD1625, mid: 0xBD1625, bottom: 0xBD1625, foreground: 0xFFFA92),
            PaletteSpec(top: 0xE9E47A, mid: 0xE9E47A, bottom: 0xE9E47A, foreground: 0x6C2E08),
            PaletteSpec(top: 0x0095E9, mid: 0x0A9BEB, bottom: 0x0FA2FB, foreground: 0x141419),
            PaletteSpec(top: 0xF4DF00, mid: 0xF4DF00, bottom: 0xF4DF00, foreground: 0x141419),
            PaletteSpec(top: 0xAD3A1D, mid: 0xAD3A1D, bottom: 0xAD3A1D, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x82259E, mid: 0x82259E, bottom: 0x82259E, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x276B20, mid: 0x276B20, bottom: 0x276B20, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x379EFB, mid: 0x379EFB, bottom: 0x379EFB, foreground: 0x141419),
            PaletteSpec(top: 0xFF7131, mid: 0xFF7131, bottom: 0xFF7131, foreground: 0x141419),
            PaletteSpec(top: 0xFAD3EE, mid: 0xFAD3EE, bottom: 0xFAD3EE, foreground: 0x141419),
            PaletteSpec(top: 0xB5DDFF, mid: 0xB5DDFF, bottom: 0xB5DDFF, foreground: 0x141419),
        ],
        .vivid: [
            PaletteSpec(top: 0x891634, mid: 0x6D122A, bottom: 0x500D20, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x187329, mid: 0x125527, bottom: 0x0B351B, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x154383, mid: 0x113169, bottom: 0x0C224B, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x9B4319, mid: 0x7C3414, bottom: 0x59250F, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x136C73, mid: 0x0F545C, bottom: 0x0A3A3F, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x6C563A, mid: 0x55442E, bottom: 0x3C3020, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x14199F, mid: 0x10157E, bottom: 0x0B105B, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x7D6014, mid: 0x624910, bottom: 0x42310B, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x7D1863, mid: 0x61134F, bottom: 0x440D39, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x676711, mid: 0x4E4E0D, bottom: 0x313108, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x12697B, mid: 0x0E5261, bottom: 0x0A3844, foreground: 0xFFFFFF),
            PaletteSpec(top: 0x913615, mid: 0x732A10, bottom: 0x501E0B, foreground: 0xFFFFFF),
        ],
        .light: [
            PaletteSpec(top: 0xF8D2DA, mid: 0xF2B2C0, bottom: 0xE88FA5, foreground: 0x3A1420),
            PaletteSpec(top: 0xD2E4C4, mid: 0xB5D4A2, bottom: 0x9CC78B, foreground: 0x1E2F16),
            PaletteSpec(top: 0xC6D2E8, mid: 0xA6B8D8, bottom: 0x9DB0D4, foreground: 0x1B2438),
            PaletteSpec(top: 0xF5D3B2, mid: 0xEDB988, bottom: 0xE4A973, foreground: 0x381E0F),
            PaletteSpec(top: 0xBAE6E2, mid: 0x93D6CF, bottom: 0x6FC6BA, foreground: 0x0F2B28),
            PaletteSpec(top: 0xDDD8CD, mid: 0xC8BFB1, bottom: 0xC0B6A6, foreground: 0x2A251F),
            PaletteSpec(top: 0xCDCFEF, mid: 0xAFB2E4, bottom: 0xA9ACE2, foreground: 0x1A1C3A),
            PaletteSpec(top: 0xF5E4B2, mid: 0xEDD28A, bottom: 0xE0BE67, foreground: 0x33270C),
            PaletteSpec(top: 0xFBE7C9, mid: 0xF5CF9E, bottom: 0xEDBE7E, foreground: 0x3A2410),
            PaletteSpec(top: 0xE9D9F7, mid: 0xDCC0EE, bottom: 0xCDA9E5, foreground: 0x2E1B40),
            PaletteSpec(top: 0xC2DFF8, mid: 0xA5CCF0, bottom: 0x8FBFEB, foreground: 0x12283F),
            PaletteSpec(top: 0xF7EFB9, mid: 0xF0DF8E, bottom: 0xE3CB66, foreground: 0x33290B),
        ],
    ]

    private static func layout(for theme: CardColorTheme) -> CardPaletteLayout {
        switch theme {
        case .colorlab: return .colorlab
        case .colorblock: return .colorblock
        default: return .gradient
        }
    }

    private static func palette(spec: PaletteSpec, theme: CardColorTheme) -> CardPalette {
        CardPalette(
            theme: theme,
            top: Color(hex: spec.top),
            mid: Color(hex: spec.mid),
            bottom: Color(hex: spec.bottom),
            foreground: Color(hex: spec.foreground),
            accentColor: spec.accent.map { Color(hex: $0) },
            stripeColor: spec.stripe.map { Color(hex: $0) },
            bottomForegroundColor: spec.bottomForeground.map { Color(hex: $0) },
            layout: layout(for: theme))
    }

    /// 与 Dart codeUnits（UTF-16 码元）逐字一致的哈希：
    /// hash = 7; hash = (hash * 31 + unit) & 0x7fffffff。
    private static func stableHash(_ typeId: String) -> Int {
        var hash = 7
        for unit in typeId.utf16 {
            hash = (hash * 31 + Int(unit)) & 0x7fffffff
        }
        return hash
    }

    /// 指定主题下某类型的配色（Flutter gradientForType 口径）：
    /// 内置 7 类型查表，自定义类型按 id 哈希从该主题池取模。
    static func palette(for typeId: String, theme: CardColorTheme) -> CardPalette {
        if let spec = builtinSpecs[theme]?[typeId] {
            return palette(spec: spec, theme: theme)
        }
        let pool = customPoolSpecs[theme] ?? []
        precondition(!pool.isEmpty, "配色池为空：\(theme.rawValue)")
        return palette(spec: pool[stableHash(typeId) % pool.count], theme: theme)
    }

    /// 当前主题下某类型的配色（读 CardThemeStore.shared，与设置页同一来源）。
    static func palette(for typeId: String) -> CardPalette {
        palette(for: typeId, theme: CardThemeStore.shared.theme)
    }

    /// 设置页主题预览色块（Flutter themeSwatches 口径）：
    /// 身份证/护照/驾驶证/保险四型的 accent ?? top。
    static func themeSwatches(for theme: CardColorTheme) -> [Color] {
        ["id_card", "passport", "driver_license", "insurance"].map {
            palette(for: $0, theme: theme).accent
        }
    }

    // MARK: 徽章亮色小碎片（Flutter badgeConfettiForType 原值）

    /// 五枚碎片排版（各档共用位置）：(x, y, angle)。
    private static let badgeConfettiLayout: [(x: Double, y: Double, angle: Double)] = [
        (0.88, 0.30, 0.0),
        (0.07, 0.44, 18.0),
        (0.93, 0.56, -8.0),
        (0.16, 0.72, 0.0),
        (0.72, 0.74, 12.0),
    ]

    private static let badgeConfettiShapes: [BadgeConfettiShape] = [
        .dot, .tile, .wave, .loop,
    ]

    private static let badgeConfettiTypeOrder = [
        "id_card", "passport", "driver_license", "bank_card",
        "social_security", "household_register", "insurance",
    ]

    private static let badgeConfettiColors: [String: [UInt]] = [
        "id_card": [0xFFFFFF, 0xF4DF00, 0xB5DDFF, 0x82259E, 0x338729],
        "passport": [0xFAD3EE, 0xB5DDFF, 0x0095E9, 0xFF7131, 0xFFFFFF],
        "driver_license": [0xF4DF00, 0xB5DDFF, 0xFFFFFF, 0xF4DF00, 0x0095E9],
        "bank_card": [0xE64E25, 0x338729, 0xFF7131, 0xFAD3EE, 0xF4DF00],
        "social_security": [0x0095E9, 0xF4DF00, 0xFAD3EE, 0x379EFB, 0xFFFFFF],
        "household_register": [0x82259E, 0x338729, 0x82259E, 0xE64E25, 0x0095E9],
        "insurance": [0xFFFFFF, 0xB5DDFF, 0x379EFB, 0xFFFFFF, 0xB5DDFF],
    ]

    /// 每种证件 5 枚碎片：形状按槽位轮换（槽 4 与槽 0 同形，
    /// 起始偏移按类型轮换），大小跟形状走（圆点 11/方块 15/
    /// 波浪 26/弯钩 14）。户口本 typeId household 归一到
    /// household_register（Flutter 同口径）。
    /// 自定义类型：Flutter 用 Dart String.hashCode 取色组/偏移，
    /// 该值实现相关、无法逐值复刻，这里用与配色池相同的稳定哈希
    /// 代替（同一 id 恒定不变，内置 7 类型不受影响）。
    static func badgeConfetti(for typeId: String) -> [BadgeConfettiPiece] {
        let key = typeId == "household" ? "household_register" : typeId
        let orderedKeys = badgeConfettiTypeOrder
        let colors: [UInt]
        if let own = badgeConfettiColors[key] {
            colors = own
        } else {
            let fallbackKey = orderedKeys[stableHash(key) % orderedKeys.count]
            colors = badgeConfettiColors[fallbackKey] ?? []
        }
        let shapeOffset: Int
        if let index = orderedKeys.firstIndex(of: key) {
            shapeOffset = index
        } else {
            shapeOffset = stableHash(key) % badgeConfettiShapes.count
        }
        return badgeConfettiLayout.enumerated().map { index, slot in
            let shape = badgeConfettiShapes[(index + shapeOffset) % badgeConfettiShapes.count]
            let size: Double
            switch shape {
            case .dot: size = 11
            case .tile: size = 15
            case .wave: size = 26
            case .loop: size = 14
            }
            return BadgeConfettiPiece(
                color: Color(hex: colors[index]),
                x: slot.x, y: slot.y, size: size,
                angleDegrees: slot.angle, shape: shape)
        }
    }
}

// MARK: - 日期解析（validators.dart parseDateText 等原值口径）

private func makeDate(year: Int, month: Int, day: Int) -> Date? {
    if year < 1900 || year > 2100 || month < 1 || month > 12 || day < 1 || day > 31 {
        return nil
    }
    var comps = DateComponents()
    comps.year = year
    comps.month = month
    comps.day = day
    let cal = Calendar.current
    guard let date = cal.date(from: comps) else { return nil }
    // 回读校验，挡住 2 月 30 日这类被自动进位的非法日期。
    let back = cal.dateComponents([.year, .month, .day], from: date)
    if back.year != year || back.month != month || back.day != day {
        return nil
    }
    return date
}

/// 单个日期文本解析：yyyy-MM-dd / yyyy/M/d / yyyy.M.d / yyyy年M月d日，
/// 2 位年 >=50 为 19xx、否则 20xx。解析不出返回 nil。
private func parseSingleDateText(_ raw: String) -> Date? {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty || s == "长期" {
        return nil
    }
    s = s.replacingOccurrences(of: "年", with: "-")
    s = s.replacingOccurrences(of: "月", with: "-")
    s = s.replacingOccurrences(of: "日", with: "")
    s = s.replacingOccurrences(of: "/", with: "-")
    s = s.replacingOccurrences(of: ".", with: "-")
    s = s.replacingOccurrences(of: " ", with: "")
    let parts = s.split(separator: "-", omittingEmptySubsequences: false)
    if parts.count != 3 {
        return nil
    }
    guard let y0 = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else {
        return nil
    }
    // 数字段不允许带符号/小数点等杂字符：长度与纯数字校验。
    for part in parts {
        for ch in part {
            if ch < "0" || ch > "9" {
                return nil
            }
        }
    }
    if parts[0].count != 2 && parts[0].count != 4 {
        return nil
    }
    if parts[1].count > 2 || parts[2].count > 2 {
        return nil
    }
    var year = y0
    if parts[0].count == 2 {
        year = y0 >= 50 ? 1900 + y0 : 2000 + y0
    }
    return makeDate(year: year, month: m, day: d)
}

/// 月/年解析，取该月最后一天。接受 MM/YY、MM-YY、yyyy.MM、yyyy-MM、
/// yyyy/MM、yyyy年M月。
func parseMonthYear(_ raw: String) -> Date? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty {
        return nil
    }
    var year: Int? = nil
    var month: Int? = nil

    if s.contains("年") && s.hasSuffix("月") {
        let cleaned = s.replacingOccurrences(of: "年", with: "-")
            .replacingOccurrences(of: "月", with: "")
        let parts = cleaned.split(separator: "-")
        if parts.count == 2 {
            year = Int(parts[0])
            month = Int(parts[1])
        }
    } else {
        let normalized = s.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ".", with: "-")
        let parts = normalized.split(separator: "-")
        if parts.count == 2 {
            if parts[0].count == 4 {
                year = Int(parts[0])
                month = Int(parts[1])
            } else if parts[0].count == 2 && parts[1].count == 2 {
                month = Int(parts[0])
                if let yy = Int(parts[1]) {
                    year = 2000 + yy
                }
            }
        }
    }

    guard let y = year, let m = month else { return nil }
    if m < 1 || m > 12 || y < 1900 || y > 2100 {
        return nil
    }
    // 该月最后一天 = 下月 1 日减一天。
    var comps = DateComponents()
    comps.year = y
    comps.month = m
    comps.day = 1
    let cal = Calendar.current
    guard let first = cal.date(from: comps) else { return nil }
    guard let range = cal.range(of: .day, in: .month, for: first) else { return nil }
    return makeDate(year: y, month: m, day: range.count)
}

/// 期限/日期文本解析。
/// - 双日期（—/–/至/~/带空格连字符分隔）：start、end 分别解析；
/// - 右侧或整串为「长期」：isLongTerm=true，end=nil；
/// - 单个日期：视为截止日（end），start=nil（与 Flutter period 口径一致）；
/// - 月/年单值：end 为该月最后一天。
func parseDateText(_ raw: String) -> (start: Date?, end: Date?, isLongTerm: Bool) {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty {
        return (nil, nil, false)
    }
    if s == "长期" {
        return (nil, nil, true)
    }

    // 期限分隔符：— – 至 ~
    var sides = splitPeriodSides(s)
    if sides.count != 2 {
        // 带空格连字符：2025-02-17 - 2035-02-17
        let hyphenParts = s.components(separatedBy: " - ")
        if hyphenParts.count == 2 {
            sides = hyphenParts
        }
    }
    if sides.count == 2 {
        let left = sides[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let right = sides[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let start = parseSingleDateText(left)
        if right == "长期" {
            return (start, nil, true)
        }
        let end = parseSingleDateText(right) ?? parseMonthYear(right)
        return (start, end, false)
    }

    if let single = parseSingleDateText(s) {
        return (nil, single, false)
    }
    if let monthYear = parseMonthYear(s) {
        return (nil, monthYear, false)
    }
    return (nil, nil, false)
}

/// 按 —/–/至/~ 切分（两侧可带空格）；切不出两边返回单元素数组。
private func splitPeriodSides(_ s: String) -> [String] {
    let separators: [Character] = ["—", "–", "~", "至"]
    var parts: [String] = []
    var current = ""
    for ch in s {
        if separators.contains(ch) {
            parts.append(current)
            current = ""
        } else {
            current.append(ch)
        }
    }
    parts.append(current)
    if parts.count == 2 {
        return parts
    }
    return [s]
}

// MARK: - 格式化（format.dart 原值口径）

/// yyyy年M月d日，无补零。
func formatDateCN(_ d: Date) -> String {
    let comps = Calendar.current.dateComponents([.year, .month, .day], from: d)
    let y = comps.year ?? 0
    let m = comps.month ?? 0
    let day = comps.day ?? 0
    return "\(y)年\(m)月\(day)日"
}

/// 有效期限展示：双有「起始 — 截止」，只有起始「起始 — 」，
/// 只有截止「— 截止」，都无「未填写」。
func formatPeriodRange(start: Date?, end: Date?) -> String {
    if let s = start, let e = end {
        return "\(formatDateCN(s)) — \(formatDateCN(e))"
    }
    if let s = start {
        return "\(formatDateCN(s)) — "
    }
    if let e = end {
        return "— \(formatDateCN(e))"
    }
    return "未填写"
}

/// 有效期限起始日：优先 issueDate，老记录为空时从期限文本取起始日兜底。
func validityStartOf(issueDate: Date?, periodText: String?) -> Date? {
    if let issue = issueDate {
        return issue
    }
    guard let text = periodText, !text.isEmpty else { return nil }
    return parseDateText(text).start
}

private func formatPeriodSide(_ side: String) -> String {
    let trimmed = side.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty || trimmed == "长期" {
        return trimmed
    }
    if let date = parseSingleDateText(trimmed) {
        return formatDateCN(date)
    }
    return trimmed
}

/// 月/年文本 → 中文年月（无补零）；解析不出返回 nil。
/// 接受 yyyy.MM、yyyy-MM、yyyy/MM、yyyy年M月、MM/YY。
private func formatMonthYearText(_ value: String) -> String? {
    let s = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.contains("年") && s.hasSuffix("月") {
        let cleaned = s.replacingOccurrences(of: "年", with: "-")
            .replacingOccurrences(of: "月", with: "")
        let parts = cleaned.split(separator: "-")
        if parts.count == 2, let y = Int(parts[0]), let m = Int(parts[1]),
           parts[0].count == 4, m >= 1, m <= 12 {
            return "\(y)年\(m)月"
        }
        return nil
    }
    let normalized = s.replacingOccurrences(of: "/", with: "-")
        .replacingOccurrences(of: ".", with: "-")
    let parts = normalized.split(separator: "-")
    if parts.count != 2 {
        return nil
    }
    if parts[0].count == 4, let y = Int(parts[0]), let m = Int(parts[1]),
       m >= 1, m <= 12 {
        return "\(y)年\(m)月"
    }
    if parts[0].count == 2 && parts[1].count == 2,
       let m = Int(parts[0]), let yy = Int(parts[1]), m >= 1, m <= 12 {
        return "\(2000 + yy)年\(m)月"
    }
    return nil
}

/// 日期文本归一化为中文年月日，只改显示不改存储；解析不出原样返回。
/// 分支顺序与 Flutter formatDateText 一致。
func formatDateText(_ raw: String) -> String {
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if value.isEmpty {
        return value
    }
    // 1. 期限分隔 —/–/至/~
    let periodParts = splitPeriodSides(value)
    if periodParts.count == 2 {
        let leftRaw = periodParts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let rightRaw = periodParts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let left = formatPeriodSide(leftRaw)
        let right = formatPeriodSide(rightRaw)
        if left != leftRaw || right != rightRaw {
            return "\(left) — \(right)"
        }
        return value
    }
    // 2. 连字符期限（两侧带空格）
    let hyphenParts = value.components(separatedBy: " - ")
    if hyphenParts.count == 2 {
        let leftRaw = hyphenParts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let rightRaw = hyphenParts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let left = formatPeriodSide(leftRaw)
        let right = formatPeriodSide(rightRaw)
        if left != leftRaw || right != rightRaw {
            return "\(left) — \(right)"
        }
        return value
    }
    // 3. 月年区间 2020.09-2023.06 → 2020年9月—2023年6月
    let rangeParts = value.split(separator: "-", omittingEmptySubsequences: false)
    if rangeParts.count == 2 {
        let left = formatMonthYearText(String(rangeParts[0]))
        let right = formatMonthYearText(String(rangeParts[1]))
        if let l = left, let r = right {
            return "\(l)—\(r)"
        }
    }
    // 4. 单个日期或月/年
    if let date = parseSingleDateText(value) {
        return formatDateCN(date)
    }
    if let monthYear = formatMonthYearText(value) {
        return monthYear
    }
    return value
}

/// 号码打码：前 3 后 4，中间 •；过短只留首尾；空返回「未填写」。
func maskNumber(_ s: String) -> String {
    let n = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if n.isEmpty {
        return "未填写"
    }
    let chars = Array(n)
    if chars.count <= 4 {
        return n
    }
    if chars.count <= 7 {
        let dots = String(repeating: "•", count: chars.count - 2)
        return "\(chars[0])\(dots)\(chars[chars.count - 1])"
    }
    let head = String(chars[0..<3])
    let tail = String(chars[(chars.count - 4)..<chars.count])
    let dots = String(repeating: "•", count: chars.count - 7)
    return "\(head)\(dots)\(tail)"
}

func expiryText(for doc: DocumentRecord) -> String {
    guard let days = doc.daysUntilExpiry else {
        return "无有效期"
    }
    if days < 0 {
        return "已过期 \(-days) 天"
    }
    if days == 0 {
        return "今天到期"
    }
    if days == 1 {
        return "明天到期"
    }
    return "还有 \(days) 天到期"
}

func displayFieldValue(kind: FieldKind, value: String) -> String {
    switch kind {
    case .date, .period, .monthYear:
        return formatDateText(value)
    case .text, .number:
        return value
    }
}

/// 去掉括号段（全角/半角，含嵌套），多余空白并成一格。
private func stripParenthetical(_ s: String) -> String {
    var result = ""
    var depth = 0
    for ch in s {
        if ch == "（" || ch == "(" {
            depth += 1
        } else if ch == "）" || ch == ")" {
            if depth > 0 {
                depth -= 1
            }
        } else if depth == 0 {
            result.append(ch)
        }
    }
    let words = result.split(whereSeparator: { (c: Character) -> Bool in
        return c == " " || c == "\t" || c == "\n"
    })
    return words.joined(separator: " ")
}

/// 卡片副标题（document_card.dart cardSubtitleFor 口径，成员名作前缀）。
/// 无可显示内容返回空串。
func cardSubtitle(for doc: DocumentRecord, memberName: String?) -> String {
    let number = doc.number.trimmingCharacters(in: .whitespacesAndNewlines)
    let start = validityStartOf(issueDate: doc.issueDate,
                                 periodText: doc.fields["valid_period"])
    let end = doc.expiryDate
    var base = ""

    if doc.typeId == "bank_card" {
        let bankName = (doc.fields["bank_name"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cardType = (doc.fields["card_type"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bankAndType = (bankName + cardType)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !bankAndType.isEmpty {
            base = bankAndType
        } else if number.count >= 4 {
            base = "尾号" + String(number.suffix(4))
        }
    } else {
        if doc.typeId == "insurance" {
            let policyName = stripParenthetical(doc.fields["policy_name"] ?? "")
            if !policyName.isEmpty {
                base = policyName
            }
        }
        if base.isEmpty {
            if let s = start, let e = end {
                let sc = Calendar.current.dateComponents([.year, .month], from: s)
                let ec = Calendar.current.dateComponents([.year, .month], from: e)
                let left = "\(sc.year ?? 0).\(String(format: "%02d", sc.month ?? 0))"
                let right = "\(ec.year ?? 0).\(String(format: "%02d", ec.month ?? 0))"
                base = formatDateText("\(left)-\(right)")
            } else if let e = end {
                base = formatDateCN(e)
            } else if let s = start {
                base = formatDateCN(s)
            } else if number.count >= 4 {
                base = "尾号" + String(number.suffix(4))
            }
        }
    }

    if let name = memberName {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty && trimmedName != Member.seedPrimaryName
            && !base.contains(trimmedName) {
            if base.isEmpty {
                return trimmedName
            }
            return "\(trimmedName) · \(base)"
        }
    }
    return base
}

/// 「复制信息」文本：按重要复制键顺序，每行「标签：值」，空值跳过；
/// 全部为空返回空串（调用方不复制、无提示）。号码键标签固定
/// 「证件号码」、值取 doc.number；期限键取格式化期限范围，两边都缺
/// 时为「未填写」照样成行（见下）。
func copyKeyInfoText(for doc: DocumentRecord) -> String {
    let keys = Schemas.keyCopyKeys(for: doc.typeId)
    let numberKey = Schemas.numberKey(for: doc.typeId)
    let periodKey = Schemas.periodKey(for: doc.typeId)
    var lines: [String] = []

    for key in keys {
        var label: String? = nil
        var value: String? = nil

        if let nk = numberKey, key == nk {
            label = "证件号码"
            value = doc.number
            if value == nil || value!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                value = doc.fields[key]
            }
        } else if let pk = periodKey, key == pk {
            if let def = Schemas.fieldDef(for: doc.typeId, key: key) {
                label = def.label
            } else {
                label = "有效期限"
            }
            let periodText = doc.fields[key]
            let start = validityStartOf(issueDate: doc.issueDate, periodText: periodText)
            if let text = periodText, text.contains("长期"), doc.expiryDate == nil {
                if let s = start {
                    value = "\(formatDateCN(s)) — 长期"
                } else {
                    value = "长期"
                }
            } else {
                // 怪癖照抄：期限两边都缺时值为「未填写」非空，
                // 会复制出「有效期限：未填写」（保险「保险期：未填写」）一行。
                value = formatPeriodRange(start: start, end: doc.expiryDate)
            }
        } else if key == "number" && numberKey == nil {
            // 自定义类型通用号码：退到核心号码。
            label = "号码"
            value = doc.number
            if value == nil || value!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                value = doc.fields[key]
            }
        } else {
            if let def = Schemas.fieldDef(for: doc.typeId, key: key) {
                label = def.label
                if let raw = doc.fields[key] {
                    value = displayFieldValue(kind: def.kind, value: raw)
                }
            } else {
                label = key
                value = doc.fields[key]
            }
        }

        guard let finalLabel = label, let finalValue = value else { continue }
        if finalValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            continue
        }
        lines.append("\(finalLabel)：\(finalValue)")
    }
    return lines.joined(separator: "\n")
}
