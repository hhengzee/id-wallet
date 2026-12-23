import SwiftUI

/// 原型专用虚构数据。不要把真实证件数据放进这里。
struct DemoField: Identifiable, Equatable {
    let id = UUID()
    let label: String
    let value: String
}

struct DemoCard: Identifiable, Equatable {
    let id: UUID
    let typeName: String
    let title: String
    let subtitle: String
    let numberText: String
    let expiryText: String
    let symbolName: String
    let palette: CardPalette
    let fields: [DemoField]

    init(
        id: UUID = UUID(),
        typeName: String,
        title: String,
        subtitle: String,
        numberText: String,
        expiryText: String,
        symbolName: String,
        palette: CardPalette,
        fields: [DemoField]
    ) {
        self.id = id
        self.typeName = typeName
        self.title = title
        self.subtitle = subtitle
        self.numberText = numberText
        self.expiryText = expiryText
        self.symbolName = symbolName
        self.palette = palette
        self.fields = fields
    }
}

/// 贴近 Flutter 版默认「实验室配色」：浅灰上部 + 6pt 细色带 + 78pt 下部大色块。
struct CardPalette: Equatable {
    let top: Color
    let accent: Color
    let bottom: Color
    let stripe: Color
    let foreground: Color
    let bottomForeground: Color

    static let idCard = CardPalette(
        top: Color(hex: 0xF2F2F2), accent: Color(hex: 0x557EF2),
        bottom: Color(hex: 0x405EB6), stripe: Color(hex: 0xFE5417),
        foreground: Color(hex: 0x141419), bottomForeground: .white
    )
    static let passport = CardPalette(
        top: Color(hex: 0xF2F2F2), accent: Color(hex: 0xF73A2C),
        bottom: Color(hex: 0xB92C21), stripe: Color(hex: 0xB5DDFF),
        foreground: Color(hex: 0x141419), bottomForeground: .white
    )
    static let driverLicense = CardPalette(
        top: Color(hex: 0xF2F2F2), accent: Color(hex: 0xDDF977),
        bottom: Color(hex: 0xDDF977), stripe: Color(hex: 0x02C062),
        foreground: Color(hex: 0x141419), bottomForeground: Color(hex: 0x141419)
    )
    static let bankCard = CardPalette(
        top: Color(hex: 0xF2F2F2), accent: Color(hex: 0xA785FE),
        bottom: Color(hex: 0xA785FE), stripe: Color(hex: 0xFAD3EE),
        foreground: Color(hex: 0x141419), bottomForeground: Color(hex: 0x141419)
    )
    static let socialSecurity = CardPalette(
        top: Color(hex: 0xF2F2F2), accent: Color(hex: 0x45B4FC),
        bottom: Color(hex: 0x45B4FC), stripe: Color(hex: 0xE0F978),
        foreground: Color(hex: 0x141419), bottomForeground: Color(hex: 0x141419)
    )
    static let household = CardPalette(
        top: Color(hex: 0xF2F2F2), accent: Color(hex: 0xFEE717),
        bottom: Color(hex: 0xFEE717), stripe: Color(hex: 0xFFBB01),
        foreground: Color(hex: 0x141419), bottomForeground: Color(hex: 0x141419)
    )
    static let insurance = CardPalette(
        top: Color(hex: 0xF2F2F2), accent: Color(hex: 0xFF7131),
        bottom: Color(hex: 0xFF7131), stripe: Color(hex: 0xFFE71E),
        foreground: Color(hex: 0x141419), bottomForeground: Color(hex: 0x141419)
    )
    /// 自定义类型在 Flutter 版按类型 id 取实验室配色轮换；原型固定用一档青绿演示。
    static let custom = CardPalette(
        top: Color(hex: 0xF2F2F2), accent: Color(hex: 0x00C2A8),
        bottom: Color(hex: 0x00A896), stripe: Color(hex: 0xFFD166),
        foreground: Color(hex: 0x141419), bottomForeground: .white
    )
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

enum DemoData {
    static func makeCards() -> [DemoCard] {
        [
            DemoCard(
                typeName: "身份证", title: "示例身份证", subtitle: "示例用户",
                numberText: "示例号码 0000 0000", expiryText: "长期",
                symbolName: "person.text.rectangle", palette: .idCard,
                fields: [
                    DemoField(label: "姓名", value: "示例用户"),
                    DemoField(label: "性别", value: "示例"),
                    DemoField(label: "出生", value: "2000-01-01"),
                    DemoField(label: "住址", value: "示例市示例区示例路 1 号"),
                    DemoField(label: "身份证号", value: "示例号码 0000 0000"),
                    DemoField(label: "签发机关", value: "示例公安局"),
                    DemoField(label: "有效期限", value: "2020-01-01 至 2040-01-01"),
                ]
            ),
            DemoCard(
                typeName: "护照", title: "示例护照", subtitle: "EXAMPLE USER",
                numberText: "E00000000", expiryText: "2030-01",
                symbolName: "book.closed", palette: .passport,
                fields: [
                    DemoField(label: "姓名", value: "示例用户"),
                    DemoField(label: "拼音", value: "EXAMPLE USER"),
                    DemoField(label: "护照号码", value: "E00000000"),
                    DemoField(label: "出生日期", value: "2000-01-01"),
                    DemoField(label: "签发日期", value: "2020-01-01"),
                    DemoField(label: "有效期至", value: "2030-01-01"),
                ]
            ),
            DemoCard(
                typeName: "驾驶证", title: "示例驾驶证", subtitle: "C1",
                numberText: "示例证号 0000", expiryText: "2032-06",
                symbolName: "car", palette: .driverLicense,
                fields: [
                    DemoField(label: "姓名", value: "示例用户"),
                    DemoField(label: "准驾车型", value: "C1"),
                    DemoField(label: "初次领证", value: "2016-06-01"),
                    DemoField(label: "有效期限", value: "2026-06-01 至 2032-06-01"),
                    DemoField(label: "签发机关", value: "示例车管所"),
                ]
            ),
            DemoCard(
                typeName: "银行卡", title: "示例银行储蓄卡", subtitle: "银联",
                numberText: "6222 **** **** 0000", expiryText: "12/30",
                symbolName: "creditcard", palette: .bankCard,
                fields: [
                    DemoField(label: "发卡银行", value: "示例银行"),
                    DemoField(label: "卡组织", value: "银联"),
                    DemoField(label: "卡类", value: "储蓄卡"),
                    DemoField(label: "卡号", value: "6222 **** **** 0000"),
                    DemoField(label: "持卡人", value: "示例用户"),
                    DemoField(label: "有效期", value: "12/30"),
                ]
            ),
            DemoCard(
                typeName: "社保卡", title: "示例社保卡", subtitle: "示例市",
                numberText: "示例号码 0000", expiryText: "长期",
                symbolName: "cross.case", palette: .socialSecurity,
                fields: [
                    DemoField(label: "姓名", value: "示例用户"),
                    DemoField(label: "社会保障号码", value: "示例号码 0000"),
                    DemoField(label: "发卡日期", value: "2021-03-01"),
                    DemoField(label: "发卡机构", value: "示例市人社局"),
                ]
            ),
            DemoCard(
                typeName: "户口本", title: "示例户口本", subtitle: "家庭户",
                numberText: "户号 000000", expiryText: "—",
                symbolName: "house", palette: .household,
                fields: [
                    DemoField(label: "户主姓名", value: "示例用户"),
                    DemoField(label: "户号", value: "000000"),
                    DemoField(label: "户别", value: "家庭户"),
                    DemoField(label: "住址", value: "示例市示例区示例路 1 号"),
                    DemoField(label: "签发机关", value: "示例派出所"),
                ]
            ),
            DemoCard(
                typeName: "保险", title: "示例车险保单", subtitle: "示例保险",
                numberText: "保单号 DEMO-0001", expiryText: "2027-01",
                symbolName: "shield.lefthalf.filled", palette: .insurance,
                fields: [
                    DemoField(label: "保单名称", value: "示例车险"),
                    DemoField(label: "保险方", value: "示例保险公司"),
                    DemoField(label: "被保险方", value: "示例用户"),
                    DemoField(label: "保险期", value: "2026-01-01 至 2027-01-01"),
                    DemoField(label: "车牌", value: "示例车牌"),
                ]
            ),
            DemoCard(
                typeName: "自定义", title: "示例健身卡", subtitle: "自定义类型",
                numberText: "会员号 DEMO-88", expiryText: "2026-12",
                symbolName: "star", palette: .custom,
                fields: [
                    DemoField(label: "名称", value: "示例健身卡"),
                    DemoField(label: "会员号", value: "DEMO-88"),
                    DemoField(label: "门店", value: "示例门店"),
                    DemoField(label: "有效期", value: "2026-12-31"),
                ]
            ),
        ]
    }
}
