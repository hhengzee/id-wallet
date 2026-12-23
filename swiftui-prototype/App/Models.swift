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

    init(id: String = UUID().uuidString, name: String,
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

    init(id: String = UUID().uuidString,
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

    init(id: String = UUID().uuidString, documentId: String, path: String,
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

// MARK: - 配色主题（8 套，Flutter card_colors.dart 口径）
//
// 实验室配色（colorlab，默认）色值为 Flutter 原值；其余 7 套的逐类型色值
// 规格未转录（spec-data-backup §7.1），下表按各主题描述以高饱和色重配
// （避开莫兰迪低饱和），拿到 card_colors.dart 原值后只需替换 hues 表。
//
// CardView 接入点（另一路在改 CardView，本次未动）：
// - 现有调用 Palettes.palette(for:) 已自动按当前主题返回配色，无需改调用处；
// - 要让已显示的卡片切换主题立即重绘，在卡片/首页加
//   @ObservedObject var themeStore = CardThemeStore.shared，
//   或监听 Notification.Name.cardColorThemeDidChange；
// - 版式差异看 palette.layout：.colorlab = 浅灰上部+细色带+下部大色块（现版式）；
//   .gradient = top→mid→bottom 整卡渐变（真实卡面/月光白/纯色/徽章亮色/深色/浅色）；
//   .colorblock = 近白卡面+左侧大色块（色块色 = palette.accent/bottom，深字 foreground）。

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

/// 卡片颜色主题 8 套，顺序即设置页展示顺序；rawValue 与 Flutter
/// storageValue 一致，存 UserDefaults 键 "card_color_theme"。
enum CardColorTheme: String, CaseIterable, Identifiable {
    case wallet     // 真实卡面
    case moonwhite  // 月光白
    case colorblock // 白底大色块
    case vivid      // 深色
    case light      // 浅色
    case colorlab   // 实验室配色（默认）
    case solid      // 纯色
    case badge      // 徽章亮色

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .wallet: return "真实卡面"
        case .moonwhite: return "月光白"
        case .colorblock: return "白底大色块"
        case .vivid: return "深色"
        case .light: return "浅色"
        case .colorlab: return "实验室配色"
        case .solid: return "纯色"
        case .badge: return "徽章亮色"
        }
    }

    var subtitle: String {
        switch self {
        case .wallet: return "像真实卡片的实色卡面，白字"
        case .moonwhite: return "近白卡面，深字，点缀用饱和亮色"
        case .colorblock: return "近白卡面，左侧一条醒目的饱和色块"
        case .vivid: return "鲜明的深色卡面，白字"
        case .light: return "明亮的浅色卡面，深字"
        case .colorlab: return "浅灰上部＋细色带＋大色块，8 款参考图配色"
        case .solid: return "实验室配色大色块色做整张纯色"
        case .badge: return "彩色徽章照片里的扁平亮色"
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

/// 卡面版式提示，CardView 按此决定画法；未接入时现有版式也能用各主题色值。
enum CardPaletteLayout {
    case colorlab   // 浅灰上部 + 细色带 + 下部大色块
    case gradient   // top→mid→bottom 整卡渐变
    case colorblock // 近白卡面 + 左侧大色块（accent）
}

struct CardPalette: Equatable {
    var top: Color
    /// 渐变中间档（stops 0 / 0.55 / 1）；实验室版式下与 top 同色。
    var mid: Color
    var stripe: Color
    var bottom: Color
    var foreground: Color
    var bottomForeground: Color
    /// 大色块色（右上角图标/设置色块用）；默认与 bottom 相同，
    /// 仅亮蓝/亮红两款 bottom 压深时与 bottom 不同。
    var accent: Color
    var layout: CardPaletteLayout

    init(top: Color, stripe: Color, bottom: Color,
         foreground: Color, bottomForeground: Color, accent: Color? = nil,
         mid: Color? = nil, layout: CardPaletteLayout = .colorlab) {
        self.top = top
        self.mid = mid ?? top
        self.stripe = stripe
        self.bottom = bottom
        self.foreground = foreground
        self.bottomForeground = bottomForeground
        self.accent = accent ?? bottom
        self.layout = layout
    }
}

enum Palettes {
    private static let labTop = Color(hex: 0xF2F2F2)
    private static let darkText = Color(hex: 0x141419)

    /// 一款色相在各主题下的色值。accent/bottom/stripe/bottomForegroundWhite
    /// 为实验室配色原值；其余主题按描述重配（高饱和，避开莫兰迪）。
    private struct Hue {
        var accent: UInt
        var bottom: UInt
        var stripe: UInt
        var bottomForegroundWhite: Bool
        var walletTop: UInt
        var walletBottom: UInt
        var vividTop: UInt
        var vividBottom: UInt
        var lightTop: UInt
        var lightBottom: UInt
        var badge: UInt
        var badgeForegroundWhite: Bool
    }

    /// 8 款色相（顺序即实验室自定义池顺序，哈希取模顺序不变）。
    private static let hues: [Hue] = [
        // 01 紫
        Hue(accent: 0xA785FE, bottom: 0xA785FE, stripe: 0xFAD3EE, bottomForegroundWhite: false,
            walletTop: 0x7C3AED, walletBottom: 0x4C1D95,
            vividTop: 0x5B21B6, vividBottom: 0x2E1065,
            lightTop: 0xDDD6FE, lightBottom: 0xC4B5FD,
            badge: 0x8B5CF6, badgeForegroundWhite: true),
        // 02 粉
        Hue(accent: 0xFF7BB5, bottom: 0xFF7BB5, stripe: 0x179350, bottomForegroundWhite: false,
            walletTop: 0xDB2777, walletBottom: 0x9D174D,
            vividTop: 0xBE185D, vividBottom: 0x831843,
            lightTop: 0xFBCFE8, lightBottom: 0xF9A8D4,
            badge: 0xEC4899, badgeForegroundWhite: true),
        // 03 荧光黄绿
        Hue(accent: 0xDDF977, bottom: 0xDDF977, stripe: 0x02C062, bottomForegroundWhite: false,
            walletTop: 0x65A30D, walletBottom: 0x3F6212,
            vividTop: 0x4D7C0F, vividBottom: 0x365314,
            lightTop: 0xECFCCB, lightBottom: 0xBEF264,
            badge: 0x84CC16, badgeForegroundWhite: false),
        // 04 亮蓝（bottom 压深保白字）
        Hue(accent: 0x557EF2, bottom: 0x405EB6, stripe: 0xFE5417, bottomForegroundWhite: true,
            walletTop: 0x2563EB, walletBottom: 0x1E3A8A,
            vividTop: 0x1E40AF, vividBottom: 0x172554,
            lightTop: 0xBFDBFE, lightBottom: 0x93C5FD,
            badge: 0x2563EB, badgeForegroundWhite: true),
        // 05 天蓝
        Hue(accent: 0x45B4FC, bottom: 0x45B4FC, stripe: 0xE0F978, bottomForegroundWhite: false,
            walletTop: 0x0284C7, walletBottom: 0x0C4A6E,
            vividTop: 0x0369A1, vividBottom: 0x082F49,
            lightTop: 0xBAE6FD, lightBottom: 0x7DD3FC,
            badge: 0x0EA5E9, badgeForegroundWhite: true),
        // 06 黄
        Hue(accent: 0xFEE717, bottom: 0xFEE717, stripe: 0xFFBB01, bottomForegroundWhite: false,
            walletTop: 0xCA8A04, walletBottom: 0x713F12,
            vividTop: 0xA16207, vividBottom: 0x422006,
            lightTop: 0xFEF08A, lightBottom: 0xFDE047,
            badge: 0xFACC15, badgeForegroundWhite: false),
        // 07 橙
        Hue(accent: 0xFF7131, bottom: 0xFF7131, stripe: 0xFFE71E, bottomForegroundWhite: false,
            walletTop: 0xEA580C, walletBottom: 0x7C2D12,
            vividTop: 0xC2410C, vividBottom: 0x431407,
            lightTop: 0xFED7AA, lightBottom: 0xFDBA74,
            badge: 0xF97316, badgeForegroundWhite: true),
        // 08 红（bottom 压深保白字）
        Hue(accent: 0xF73A2C, bottom: 0xB92C21, stripe: 0xB5DDFF, bottomForegroundWhite: true,
            walletTop: 0xDC2626, walletBottom: 0x7F1D1D,
            vividTop: 0x991B1B, vividBottom: 0x450A0A,
            lightTop: 0xFECACA, lightBottom: 0xFCA5A5,
            badge: 0xEF4444, badgeForegroundWhite: true),
    ]

    /// 内置类型 → 色相下标（与实验室映射一致）。
    private static let builtinHueIndex: [String: Int] = [
        "bank_card": 0,        // 紫
        "driver_license": 2,   // 荧光黄绿
        "id_card": 3,          // 亮蓝
        "social_security": 4,  // 天蓝
        "household": 5,        // 黄
        "insurance": 6,        // 橙
        "passport": 7,         // 亮红
    ]

    private static func hue(for typeId: String) -> Hue {
        if let index = builtinHueIndex[typeId] {
            return hues[index]
        }
        // 自定义类型哈希取色：与 Dart codeUnits（UTF-16 码元）逐字一致。
        var hash = 7
        for unit in typeId.utf16 {
            hash = (hash * 31 + Int(unit)) & 0x7fffffff
        }
        return hues[hash % hues.count]
    }

    /// 指定主题下某类型的配色。
    static func palette(for typeId: String, theme: CardColorTheme) -> CardPalette {
        let hue = hue(for: typeId)
        let accent = Color(hex: hue.accent)
        let stripe = Color(hex: hue.stripe)
        let bottomForeground: Color = hue.bottomForegroundWhite ? .white : darkText

        switch theme {
        case .colorlab:
            return CardPalette(top: labTop, stripe: stripe,
                               bottom: Color(hex: hue.bottom),
                               foreground: darkText,
                               bottomForeground: bottomForeground,
                               accent: accent, mid: labTop, layout: .colorlab)
        case .solid:
            // 实验室大色块色做整张纯色，字色沿用大色块字色。
            let solid = Color(hex: hue.bottom)
            return CardPalette(top: solid, stripe: stripe, bottom: solid,
                               foreground: bottomForeground,
                               bottomForeground: bottomForeground,
                               accent: accent, mid: solid, layout: .gradient)
        case .wallet:
            return CardPalette(top: Color(hex: hue.walletTop), stripe: accent,
                               bottom: Color(hex: hue.walletBottom),
                               foreground: .white, bottomForeground: .white,
                               accent: accent, mid: Color(hex: hue.walletBottom),
                               layout: .gradient)
        case .vivid:
            return CardPalette(top: Color(hex: hue.vividTop), stripe: accent,
                               bottom: Color(hex: hue.vividBottom),
                               foreground: .white, bottomForeground: .white,
                               accent: accent, mid: Color(hex: hue.vividBottom),
                               layout: .gradient)
        case .light:
            return CardPalette(top: Color(hex: hue.lightTop), stripe: accent,
                               bottom: Color(hex: hue.lightBottom),
                               foreground: darkText, bottomForeground: darkText,
                               accent: accent, mid: Color(hex: hue.lightBottom),
                               layout: .gradient)
        case .badge:
            let flat = Color(hex: hue.badge)
            let fg: Color = hue.badgeForegroundWhite ? .white : darkText
            return CardPalette(top: flat, stripe: stripe, bottom: flat,
                               foreground: fg, bottomForeground: fg,
                               accent: accent, mid: flat, layout: .gradient)
        case .moonwhite:
            // 近白卡面深字，饱和亮色只作点缀（stripe/accent）。
            return CardPalette(top: Color(hex: 0xFFFFFF), stripe: accent,
                               bottom: Color(hex: 0xF1F5F9),
                               foreground: darkText, bottomForeground: darkText,
                               accent: accent, mid: Color(hex: 0xF8FAFC),
                               layout: .gradient)
        case .colorblock:
            // 近白卡面 + 左侧大色块；未接版式时下部色块即 accent 色。
            return CardPalette(top: Color(hex: 0xFFFFFF), stripe: accent,
                               bottom: accent,
                               foreground: darkText,
                               bottomForeground: bottomForeground,
                               accent: accent, mid: Color(hex: 0xFFFFFF),
                               layout: .colorblock)
        }
    }

    /// 当前主题下某类型的配色（CardView 现有调用处不变，自动跟随主题）。
    static func palette(for typeId: String) -> CardPalette {
        palette(for: typeId, theme: CardThemeStore.shared.theme)
    }

    /// 设置页主题预览色块：id_card/passport/driver_license/insurance 四型 accent。
    static func themeSwatches(for theme: CardColorTheme) -> [Color] {
        ["id_card", "passport", "driver_license", "insurance"].map {
            palette(for: $0, theme: theme).accent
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

/// 「复制信息」文本：按重要复制键顺序，每行「标签：值」，空值跳过。
/// 号码键标签固定「证件号码」、值取 doc.number；期限键取格式化期限范围。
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
                let range = formatPeriodRange(start: start, end: doc.expiryDate)
                if range != "未填写" {
                    value = range
                }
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
