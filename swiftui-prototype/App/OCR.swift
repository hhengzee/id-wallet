// OCR.swift — 证件夹夹 SwiftUI 完整版：Vision 识别 + 方向判定 + 类型判定 + 字段解析 + 校验
// 规格来源：swiftui-full-spec/spec-ocr.md、spec-data-backup.md §2（字段 key 与 Schemas 一致）
// 约定：认不到留空不编造；period 单字段存「yyyy-MM-dd 至 yyyy-MM-dd」或「长期」；
//       置信度照 Flutter 真实分档（spec §3/§4.1/§11）：字段 = 来源行 Vision
//       observation 置信度；跨行命中取含年份行、无年份取全行最低；period 取
//       两边较小；BIN 推导取卡号置信度、卡面文字路取标志行（找不到 0.9）；
//       保险跨行期间固定 0.8；低置信度行纠 4 个的卡号候选 ×0.9。

import CoreImage
import Foundation
import UIKit
import Vision

// MARK: - 对外接口

struct OCRResult {
    var typeId: String?
    var fields: [String: String]
    var confidence: [String: Double]
    var rawText: String
    var debugText: String
    var correctedImage: UIImage?

    init(typeId: String? = nil,
         fields: [String: String] = [:],
         confidence: [String: Double] = [:],
         rawText: String = "",
         debugText: String = "",
         correctedImage: UIImage? = nil) {
        self.typeId = typeId
        self.fields = fields
        self.confidence = confidence
        self.rawText = rawText
        self.debugText = debugText
        self.correctedImage = correctedImage
    }
}

/// 卡组织 BIN 判定（纯数字串才判；对不上返回 nil，留空手选不猜）。顺序照 spec §9.4。
func cardSchemeFromBin(_ number: String) -> String? {
    let digits = number.filter { $0 != " " && $0 != "-" }
    guard !digits.isEmpty, digits.allSatisfy({ $0.isNumber }) else { return nil }
    if digits.hasPrefix("62") { return "银联" }
    if digits.hasPrefix("4") { return "Visa" }
    if digits.hasPrefix("35") { return "JCB" }
    if digits.hasPrefix("34") || digits.hasPrefix("37") { return "美国运通" }
    if digits.hasPrefix("6011") || digits.hasPrefix("65") { return "Discover" }
    if digits.hasPrefix("36") || digits.hasPrefix("38") || digits.hasPrefix("30") { return "大来" }
    if digits.count >= 2, digits.hasPrefix("5"),
       let second = Int(String(digits[digits.index(digits.startIndex, offsetBy: 1)])),
       (1...5).contains(second) { return "万事达" }
    if digits.count >= 4, let head4 = Int(String(digits.prefix(4))),
       (2221...2720).contains(head4) { return "万事达" }
    return nil
}

// MARK: - 校验（橙色报错文案照 spec §10；空值返回 nil）

enum Validators {
    static func issue(typeId: String, key: String, value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if trimmed.contains("\u{FFFD}") { return "含有乱码，请核对" }
        switch key {
        case "id_number", "license_number", "social_number":
            return validateIdNumber(trimmed)
        case "card_number":
            return validateBankCardNumber(trimmed)
        case "passport_number":
            return validatePassportNumber(trimmed)
        case "household_number":
            return validateHouseholdNumber(trimmed)
        case "security_code":
            return validateSecurityCode(trimmed)
        case "gender":
            return (trimmed == "男" || trimmed == "女") ? nil : "性别应为男或女"
        case "ethnicity":
            return ocrMatchesEntirely("^[\\u4e00-\\u9fa5]{1,4}$", trimmed) ? nil : "民族应为汉字"
        case "name", "holder_name", "member_name", "name_pinyin":
            return ocrMatchesEntirely("^[\\u4e00-\\u9fa5A-Za-z·•\\s]{2,20}$", trimmed)
                ? nil : "姓名格式不正确"
        case "card_scheme":
            let options = ["银联", "Visa", "万事达", "JCB", "美国运通", "Discover", "大来"]
            return options.contains(trimmed) ? nil : "卡组织应为银联、Visa 等已知卡组织"
        case "card_type":
            return ["储蓄卡", "信用卡"].contains(trimmed) ? nil : "卡类应为储蓄卡或信用卡"
        case "plate_number":
            let compact = trimmed.filter { !$0.isWhitespace }
            return ocrMatchesEntirely("^[\\u4e00-\\u9fa5][A-Z][A-Z0-9]{5,6}$", compact)
                ? nil : "车牌格式可能不正确，请核对"
        case "birth_date", "first_issue_date", "issue_date", "date":
            return ocrParseDate(trimmed) == nil ? "日期不存在或格式非法" : nil
        case "expiry_date":
            return validateMonthYear(trimmed)
        case "valid_period", "insurance_period":
            return validatePeriod(trimmed)
        default:
            // policy_number、通用 number 及其余 text 字段：仅乱码检查（已在上方处理）
            return nil
        }
    }

    /// 交叉校验：出生/性别与身份证号（驾驶证证号）内嵌信息不一致时标橙。
    /// 仅当号码本身校验通过才核对（号码错时先报号码本身的问题，不叠加误报）；
    /// 不自动改值。birthDate 须为可解析日期文本（ISO / 中文年月日均可，
    /// 调用方 EditView 先归一化为 ISO 再传入亦可）。一致或无法核对返回 nil。
    static func crossIssue(typeId: String, key: String, value: String,
                           idNumber: String) -> String? {
        let numberName: String
        switch typeId {
        case "id_card": numberName = "身份证号"
        case "driver_license": numberName = "证号"
        default: return nil
        }
        let number = ocrCleanNumber(idNumber).uppercased()
        guard !number.isEmpty, validateIdNumber(number) == nil else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch key {
        case "birth_date":
            guard let embedded = ocrBirthDateFromId(number),
                  let parsed = ocrParseDate(trimmed) else { return nil }
            let iso = ocrIsoDate(parsed.0, parsed.1, parsed.2)
            return iso == embedded ? nil : "与\(numberName)内嵌日期不一致"
        case "gender":
            guard trimmed == "男" || trimmed == "女",
                  let embedded = ocrGenderFromId(number) else { return nil }
            return trimmed == embedded ? nil : "与\(numberName)第 17 位奇偶不一致"
        default:
            return nil
        }
    }

    // GB11643 身份证校验（15 位老证只查数字与内嵌出生日期）
    private static func validateIdNumber(_ raw: String) -> String? {
        let number = ocrCleanNumber(raw).uppercased()
        if number.count == 15 {
            guard number.allSatisfy({ $0.isNumber }) else { return "含有非法字符" }
            return ocrBirthDateFromId(number) == nil ? "出生日期无效" : nil
        }
        guard number.count == 18 else { return "长度应为 15 或 18 位" }
        let chars = Array(number)
        guard chars.prefix(17).allSatisfy({ $0.isNumber }) else { return "含有非法字符" }
        guard chars[17].isNumber || chars[17] == "X" else { return "末位应为数字或 X" }
        guard ocrBirthDateFromId(number) != nil else { return "出生日期无效" }
        let weights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2]
        let checkCodes: [Character] = ["1", "0", "X", "9", "8", "7", "6", "5", "4", "3", "2"]
        var sum = 0
        for i in 0..<17 { sum += (Int(String(chars[i])) ?? 0) * weights[i] }
        return checkCodes[sum % 11] == chars[17] ? nil : "校验码不正确"
    }

    private static func validateBankCardNumber(_ raw: String) -> String? {
        let number = ocrCleanNumber(raw)
        guard number.allSatisfy({ $0.isNumber }) else { return "卡号应为数字" }
        guard [16, 18, 19].contains(number.count) else { return "卡号应为 16、18 或 19 位" }
        return ocrLuhnValid(number) ? nil : "卡号校验未通过（Luhn）"
    }

    private static func validatePassportNumber(_ raw: String) -> String? {
        let number = ocrCleanNumber(raw).uppercased()
        guard (8...9).contains(number.count) else { return "护照号码应为 8~9 位" }
        guard ocrMatchesEntirely("^[A-Z0-9]+$", number) else { return "护照号码应为字母与数字" }
        let hasLetter = number.contains { $0.isLetter }
        let hasDigit = number.contains { $0.isNumber }
        return (hasLetter && hasDigit) ? nil : "护照号码应同时包含字母与数字"
    }

    private static func validateHouseholdNumber(_ raw: String) -> String? {
        let number = ocrCleanNumber(raw)
        guard number.allSatisfy({ $0.isNumber }) else { return "户号应为数字" }
        return (6...18).contains(number.count) ? nil : "户号应为 6~18 位"
    }

    private static func validateSecurityCode(_ raw: String) -> String? {
        let code = ocrCleanNumber(raw)
        guard code.allSatisfy({ $0.isNumber }) else { return "安全码应为数字" }
        return [3, 4].contains(code.count) ? nil : "安全码应为 3 或 4 位"
    }

    private static func validateMonthYear(_ raw: String) -> String? {
        let value = raw.filter { !$0.isWhitespace }
        if let groups = ocrRegexGroups("^(\\d{2})[/\\-](\\d{2})$", in: value).first,
           let month = Int(groups[1]) {
            return (1...12).contains(month) ? nil : "月份应在 1~12 之间"
        }
        if let groups = ocrRegexGroups("^(\\d{4})年(\\d{1,2})月$", in: value).first,
           let month = Int(groups[2]) {
            return (1...12).contains(month) ? nil : "月份应在 1~12 之间"
        }
        return "有效期格式应为 月/年（如 09/28）"
    }

    private static func validatePeriod(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        if value == "长期" { return nil }
        let candidates = ocrRegexGroups(
            "\\d{4}[年\\-/.]\\d{1,2}[月\\-/.]\\d{1,2}日?", in: value).map { $0[0] }
        if candidates.isEmpty { return "有效期限格式应为起止日期" }
        if candidates.count > 2 { return "有效期限格式应为起止日期" }
        var parsed: [(Int, Int, Int)] = []
        for candidate in candidates {
            guard let date = ocrParseDate(candidate) else {
                return "有效期限中的日期不存在或格式非法"
            }
            parsed.append(date)
        }
        // 单边日期（只认出起始或截止）/ 起始—长期 均有效；双边须起 ≤ 止
        if parsed.count == 2 {
            let start = parsed[0].0 * 10000 + parsed[0].1 * 100 + parsed[0].2
            let end = parsed[1].0 * 10000 + parsed[1].1 * 100 + parsed[1].2
            if start > end { return "有效期起止颠倒" }
        }
        return nil
    }
}

// MARK: - 日期与号码基础件（私有）

private func ocrCleanNumber(_ raw: String) -> String {
    raw.filter { !$0.isWhitespace && $0 != "-" }
}

private func ocrIsValidDate(_ year: Int, _ month: Int, _ day: Int) -> Bool {
    guard (1900...2100).contains(year), (1...12).contains(month), day >= 1 else { return false }
    return day <= ocrDaysInMonth(year: year, month: month)
}

private func ocrDaysInMonth(year: Int, month: Int) -> Int {
    switch month {
    case 1, 3, 5, 7, 8, 10, 12: return 31
    case 4, 6, 9, 11: return 30
    case 2:
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        return leap ? 29 : 28
    default: return 30
    }
}

/// 解析日期文本（yyyy-MM-dd / yyyy/MM/dd / yyyy.MM.dd / yyyy年M月d日 / yy-M-d），合法才返回。
private func ocrParseDate(_ raw: String) -> (Int, Int, Int)? {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    text = text.replacingOccurrences(of: "年", with: "-")
        .replacingOccurrences(of: "月", with: "-")
        .replacingOccurrences(of: "日", with: "")
        .replacingOccurrences(of: "/", with: "-")
        .replacingOccurrences(of: ".", with: "-")
        .filter { !$0.isWhitespace }
    guard let groups = ocrRegexGroups("^(\\d{2,4})-(\\d{1,2})-(\\d{1,2})$", in: text).first,
          var year = Int(groups[1]), let month = Int(groups[2]), let day = Int(groups[3])
    else { return nil }
    if year < 100 { year += year >= 50 ? 1900 : 2000 }
    guard ocrIsValidDate(year, month, day) else { return nil }
    return (year, month, day)
}

private func ocrIsoDate(_ year: Int, _ month: Int, _ day: Int) -> String {
    String(format: "%04d-%02d-%02d", year, month, day)
}

/// 身份证号内嵌出生日期（不校验校验码，只看长度/数字/日期合法）。返回 ISO。
private func ocrBirthDateFromId(_ number: String) -> String? {
    let chars = Array(number)
    if chars.count == 18, chars.prefix(17).allSatisfy({ $0.isNumber }) {
        guard let year = Int(String(chars[6..<10])),
              let month = Int(String(chars[10..<12])),
              let day = Int(String(chars[12..<14])),
              ocrIsValidDate(year, month, day) else { return nil }
        return ocrIsoDate(year, month, day)
    }
    if chars.count == 15, chars.allSatisfy({ $0.isNumber }) {
        guard let yy = Int(String(chars[6..<8])),
              let month = Int(String(chars[8..<10])),
              let day = Int(String(chars[10..<12])),
              ocrIsValidDate(1900 + yy, month, day) else { return nil }
        return ocrIsoDate(1900 + yy, month, day)
    }
    return nil
}

/// 18 位身份证第 17 位奇偶推导性别；15 位不推导。
private func ocrGenderFromId(_ number: String) -> String? {
    let chars = Array(number)
    guard chars.count == 18, let digit = Int(String(chars[16])) else { return nil }
    return digit % 2 == 1 ? "男" : "女"
}

private func ocrLuhnValid(_ number: String) -> Bool {
    guard !number.isEmpty, number.allSatisfy({ $0.isNumber }) else { return false }
    var sum = 0
    for (index, char) in number.reversed().enumerated() {
        var digit = Int(String(char)) ?? 0
        if index % 2 == 1 {
            digit *= 2
            if digit > 9 { digit -= 9 }
        }
        sum += digit
    }
    return sum % 10 == 0
}

// MARK: - 正则与文本工具（私有）

/// 返回全部匹配的分组数组（每项 [整串, 组1, 组2, ...]，未参与分组为空串）。
private func ocrRegexGroups(_ pattern: String, in text: String,
                            caseInsensitive: Bool = false) -> [[String]] {
    let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
    guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
        return []
    }
    let nsText = text as NSString
    let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
    return matches.map { match in
        (0..<match.numberOfRanges).map { index in
            let range = match.range(at: index)
            return range.location == NSNotFound ? "" : nsText.substring(with: range)
        }
    }
}

private func ocrMatchesEntirely(_ pattern: String, _ text: String) -> Bool {
    !ocrRegexGroups(pattern, in: text).isEmpty
}

/// 全角转半角（U+FF01–U+FF5E 减 0xFEE0；U+3000 全角空格转空格），空白折叠为单空格并 trim。
private func ocrNormalizeLine(_ raw: String) -> String {
    var scalars: [UnicodeScalar] = []
    for scalar in raw.unicodeScalars {
        if scalar.value >= 0xFF01 && scalar.value <= 0xFF5E,
           let converted = UnicodeScalar(scalar.value - 0xFEE0) {
            scalars.append(converted)
        } else if scalar.value == 0x3000 {
            scalars.append(" ")
        } else {
            scalars.append(scalar)
        }
    }
    let halfWidth = String(String.UnicodeScalarView(scalars))
    let collapsed = halfWidth.split(whereSeparator: { $0.isWhitespace })
        .joined(separator: " ")
    // 身份证正面标签字距大（姓 名/住 址），Vision 常输出带空格；删汉字与汉字/数字间空格，
    // 否则按「住址/民族」找标签会落空。英文词间、数字分组间空格保留（持卡人拼音/卡号分组）。
    func isCJK(_ char: Character) -> Bool {
        guard let scalar = char.unicodeScalars.first else { return false }
        return (0x4E00...0x9FFF).contains(scalar.value)
    }
    let chars = Array(collapsed)
    var result = ""
    for (index, char) in chars.enumerated() {
        if char == " ", index > 0, index + 1 < chars.count {
            let prev = chars[index - 1]
            let next = chars[index + 1]
            let prevCJK = isCJK(prev)
            let nextCJK = isCJK(next)
            if (prevCJK && (nextCJK || next.isNumber))
                || (prev.isNumber && nextCJK) {
                continue
            }
        }
        result.append(char)
    }
    return result
}

private let ocrFieldLabels: [String] = [
    "公民身份号码", "社会保障号码", "初次领证日期", "与户主的关系", "与户主关系",
    "出生日期", "签发机关", "签发单位", "发证机关", "发证单位", "户籍地址",
    "签发地点", "出生地点", "有效期限", "有效期至",
    "户主姓名", "准驾车型", "初次领证", "发卡日期", "发卡机构", "发卡单位", "证件号码",
    "身份证号", "护照号码", "签发日期", "现住址", "签发地", "出生地", "有效期", "持卡人",
    "姓名", "性别", "民族", "出生", "住址", "地址", "户号", "户别", "户主", "发卡", "证号",
]

/// 清洗字段值：删乱码/零宽字符，循环剥离开头分隔符与字段标签前缀，空白折叠。
private func ocrCleanFieldValue(_ raw: String) -> String {
    var value = raw.filter { char in
        guard let scalar = char.unicodeScalars.first else { return true }
        let v = scalar.value
        return !(v == 0xFFFD || (0x200B...0x200D).contains(v) || v == 0xFEFF
            || v <= 0x001F || (0x007F...0x009F).contains(v))
    }
    let labelsByLength = ocrFieldLabels.sorted { $0.count > $1.count }
    for _ in 0..<3 {
        value = value.trimmingCharacters(in: .whitespaces)
        while let first = value.first, ":：·•-".contains(first) {
            value = String(value.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        var stripped = false
        for label in labelsByLength where value.hasPrefix(label) {
            value = String(value.dropFirst(label.count))
            stripped = true
            break
        }
        if !stripped { break }
    }
    return value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        .trimmingCharacters(in: .whitespaces)
}

/// 在 value 中截断到任一标签最早出现处之前（标签须不在开头）。
private func ocrCutAtLabels(_ value: String, _ labels: [String]) -> String {
    var cutIndex: String.Index?
    for label in labels {
        if let range = value.range(of: label), range.lowerBound > value.startIndex {
            if cutIndex == nil || range.lowerBound < cutIndex! {
                cutIndex = range.lowerBound
            }
        }
    }
    guard let index = cutIndex else { return value }
    return String(value[..<index]).trimmingCharacters(in: .whitespaces)
}

// MARK: - 解析器核心

/// 护照机读区（MRZ）兜底字段，标签路认不到时补号码/出生/性别/有效期至/拼音。
private struct OCRPassportMRZ {
    var number: String?
    var birthDate: String?
    var gender: String?
    var expiryDate: String?
    var namePinyin: String?
    var confidence: Double = 0   // MRZ 来源行置信度（跨行命中走跨行规则）
}

private struct OCRHit {
    var value: String
    var confidence: Double
}

private struct OCRLabelHit {
    var value: String   // 标签后余文（已剥开头分隔符，未清洗）
    var lineIndex: Int
}

private let ocrDatePattern = "(\\d{4})[年\\-/.](\\d{1,2})[月\\-/.](\\d{1,2})日?"
private let ocrNameStopLabels = [
    "姓名", "性别", "民族", "出生", "住址", "地址", "现住址", "公民", "身份", "证件",
    "号码", "签发", "有效", "户主", "户号", "户别", "发卡", "准驾", "初次", "持卡人",
]

private struct OCRParser {
    let lines: [String]          // 已 normalize 的行
    let lineConfidences: [Double]  // 与 lines 平行的 Vision 行置信度（可为空）
    let compact: String          // 全文去空白拼接（跨行匹配）
    let upperCompact: String
    var fields: [String: String] = [:]
    var confidence: [String: Double] = [:]

    init(lines: [String], lineConfidences: [Double] = []) {
        self.lines = lines
        self.lineConfidences = lineConfidences
        self.compact = lines.joined().filter { !$0.isWhitespace }
        self.upperCompact = compact.uppercased()
    }

    /// 某行 Vision 置信度；无记录（纯文本构造的解析器）按 1.0，
    /// 不误触发低置信度纠错档。
    func lineConfidence(at index: Int) -> Double {
        guard lineConfidences.indices.contains(index) else { return 1.0 }
        return lineConfidences[index]
    }

    /// 跨行命中置信度（spec §4.1 _crossLineConfidence）：取含匹配中首个
    /// 4 位年份的那行置信度，找不到取全部行最低值，空行集 0。
    /// 纯文本构造（无行置信度记录）时各行按 1.0，与 lineConfidence 一致。
    func crossLineConfidence(matchedText: String) -> Double {
        guard !lines.isEmpty else { return 0 }
        if let year = ocrRegexGroups("\\d{4}", in: matchedText).first?[0],
           let index = lines.firstIndex(where: { $0.contains(year) }) {
            return lineConfidence(at: index)
        }
        return lines.indices.map { lineConfidence(at: $0) }.min() ?? 0
    }

    mutating func set(_ key: String, _ hit: OCRHit?) {
        guard let hit = hit else { return }
        let value = ocrCleanFieldValue(hit.value)
        guard !value.isEmpty, fields[key] == nil else { return }
        fields[key] = value
        confidence[key] = hit.confidence
    }

    mutating func setValue(_ key: String, _ value: String?, _ conf: Double) {
        guard let value = value, !value.isEmpty else { return }
        set(key, OCRHit(value: value, confidence: conf))
    }

    // 标签后余文（逐行逐标签子串查找，大小写不敏感，剥开头分隔符）
    func rawAfterLabel(_ labels: [String]) -> OCRLabelHit? {
        for (index, line) in lines.enumerated() {
            for label in labels {
                guard let range = line.range(of: label, options: .caseInsensitive)
                else { continue }
                var rest = String(line[range.upperBound...])
                    .trimmingCharacters(in: .whitespaces)
                while let first = rest.first, ":：·•-".contains(first) {
                    rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                if !rest.isEmpty { return OCRLabelHit(value: rest, lineIndex: index) }
            }
        }
        return nil
    }

    func valueAfterLabel(_ labels: [String]) -> OCRHit? {
        guard let hit = rawAfterLabel(labels) else { return nil }
        let value = ocrCleanFieldValue(hit.value)
        return value.isEmpty ? nil
            : OCRHit(value: value, confidence: lineConfidence(at: hit.lineIndex))
    }

    /// 标签同行余文优先；标签独占一行时取下一非空行作值（Vision 常把标签与值拆成两行，
    /// 如「住址」/地址、「签发机关」/公安局全称）。下一行若是别的字段标签则放弃，不误填。
    /// 返回的 lineIndex 指向值所在行，供住址等字段继续向下续接。
    func labelHitOrNextLine(_ labels: [String]) -> OCRLabelHit? {
        if let hit = rawAfterLabel(labels) { return hit }
        for (index, line) in lines.enumerated() {
            let noSpace = line.filter { !$0.isWhitespace }
            let isLabelOnly = labels.contains { label in
                noSpace == label || noSpace == label + ":"
                    || noSpace == label + "："
            }
            guard isLabelOnly else { continue }
            for nextIndex in (index + 1)..<lines.count {
                let next = lines[nextIndex]
                    .trimmingCharacters(in: .whitespaces)
                if next.isEmpty { continue }
                let nextNoSpace = next.filter { !$0.isWhitespace }
                if ocrFieldLabels.contains(where: { nextNoSpace.hasPrefix($0) }) {
                    return nil
                }
                return OCRLabelHit(value: next, lineIndex: nextIndex)
            }
            return nil
        }
        return nil
    }

    func firstMatchInLines(_ pattern: String,
                           caseInsensitive: Bool = false) -> OCRHit? {
        for (index, line) in lines.enumerated() {
            if let groups = ocrRegexGroups(pattern, in: line,
                                           caseInsensitive: caseInsensitive).first {
                return OCRHit(value: groups[0],
                              confidence: lineConfidence(at: index))
            }
        }
        return nil
    }

    // 文本中全部合法日期（ISO）
    func extractDates(_ text: String) -> [String] {
        ocrRegexGroups(ocrDatePattern, in: text).compactMap { groups in
            guard let year = Int(groups[1]), let month = Int(groups[2]),
                  let day = Int(groups[3]), ocrIsValidDate(year, month, day)
            else { return nil }
            return ocrIsoDate(year, month, day)
        }
    }

    /// 找日期：有标签时先标签值、再去空白全文「标签后首个日期」；无标签取全文首个。
    func findDate(afterLabels labels: [String]? = nil) -> OCRHit? {
        if let labels = labels {
            if let hit = rawAfterLabel(labels),
               let date = extractDates(hit.value).first {
                return OCRHit(value: date,
                              confidence: lineConfidence(at: hit.lineIndex))
            }
            for label in labels {
                guard let range = compact.range(of: label) else { continue }
                let tail = String(compact[range.upperBound...].prefix(48))
                if let date = extractDates(tail).first {
                    return OCRHit(value: date,
                                  confidence: crossLineConfidence(
                                    matchedText: label + date))
                }
            }
            return nil
        }
        for (index, line) in lines.enumerated() {
            if let date = extractDates(line).first {
                return OCRHit(value: date, confidence: lineConfidence(at: index))
            }
        }
        if let date = extractDates(compact).first {
            return OCRHit(value: date,
                          confidence: crossLineConfidence(matchedText: date))
        }
        return nil
    }

    /// 找有效期限：日期—日期 / 日期—长期 / 有效期限标签值 / 单独「长期」。
    func findPeriod() -> OCRHit? {
        let pattern = ocrDatePattern + "\\s*(?:-|—|–|至|~)\\s*(?:"
            + ocrDatePattern + "|长期)"
        for (index, text) in (lines + [compact]).enumerated() {
            guard let groups = ocrRegexGroups(pattern, in: text).first,
                  let start = isoFromGroups(groups, offset: 1) else { continue }
            // 单行命中取该行置信度；去空白全文命中走跨行规则
            let conf = index < lines.count
                ? lineConfidence(at: index)
                : crossLineConfidence(matchedText: groups[0])
            if groups[0].contains("长期") {
                return OCRHit(value: "\(start) 至 长期", confidence: conf)
            }
            if let end = isoFromGroups(groups, offset: 4) {
                return OCRHit(value: "\(start) 至 \(end)", confidence: conf)
            }
        }
        if let hit = rawAfterLabel(["有效期限", "有效期"]) {
            let conf = lineConfidence(at: hit.lineIndex)
            if hit.value.contains("长期") {
                let dates = extractDates(hit.value)
                if let start = dates.first {
                    return OCRHit(value: "\(start) 至 长期", confidence: conf)
                }
                return OCRHit(value: "长期", confidence: conf)
            }
            let dates = extractDates(hit.value)
            if dates.count >= 2 {
                return OCRHit(value: "\(dates[0]) 至 \(dates[1])", confidence: conf)
            }
            if let single = dates.first {
                return OCRHit(value: single, confidence: conf)
            }
        }
        for (index, line) in lines.enumerated()
        where line.contains("长期") && line.count <= 24 {
            return OCRHit(value: "长期", confidence: lineConfidence(at: index))
        }
        return nil
    }

    func isoFromGroups(_ groups: [String], offset: Int) -> String? {
        guard groups.count > offset + 2,
              let year = Int(groups[offset]), let month = Int(groups[offset + 1]),
              let day = Int(groups[offset + 2]), ocrIsValidDate(year, month, day)
        else { return nil }
        return ocrIsoDate(year, month, day)
    }

    func buildPeriod(start: OCRHit?, end: OCRHit?) -> OCRHit? {
        switch (start, end) {
        case let (start?, end?):
            return OCRHit(value: "\(start.value) 至 \(end.value)",
                          confidence: min(start.confidence, end.confidence))
        case let (start?, nil):
            return start
        case let (nil, end?):
            return end
        case (nil, nil):
            return nil
        }
    }

    // 姓名：标签同行 → 去空白全文标签后 → 标签独占行看下行 → 锚点行附近裸姓名行
    func findName(labels: [String] = ["姓名"]) -> OCRHit? {
        if let hit = rawAfterLabel(labels),
           let name = nameFromText(hit.value) {
            return OCRHit(value: name,
                          confidence: lineConfidence(at: hit.lineIndex))
        }
        for label in labels {
            guard let range = compact.range(of: label) else { continue }
            let tail = String(compact[range.upperBound...].prefix(12))
            if let name = nameFromText(tail) {
                return OCRHit(value: name,
                              confidence: crossLineConfidence(
                                matchedText: label + name))
            }
        }
        for (index, line) in lines.enumerated() {
            let isLabelOnly = labels.contains { label in
                line == label || (line.hasPrefix(label)
                    && ocrCleanFieldValue(String(line.dropFirst(label.count))).isEmpty)
            }
            if isLabelOnly {
                for offset in 1...2 where index + offset < lines.count {
                    if let name = bareName(lines[index + offset]) {
                        return OCRHit(
                            value: name,
                            confidence: lineConfidence(at: index + offset))
                    }
                }
            }
        }
        let anchors = ["性别", "民族", "出生", "公民身份号码", "身份证号"]
        for (index, line) in lines.enumerated()
        where anchors.contains(where: { line.contains($0) }) {
            for offset in [-2, -1, 1, 2] {
                let target = index + offset
                guard lines.indices.contains(target),
                      let name = bareName(lines[target]) else { continue }
                return OCRHit(value: name,
                              confidence: lineConfidence(at: target))
            }
        }
        return nil
    }

    func nameFromText(_ text: String) -> String? {
        let noSpace = text.filter { !$0.isWhitespace }
        guard let groups = ocrRegexGroups("^[\\u4e00-\\u9fa5]+", in: noSpace).first
        else { return nil }
        return nameFromRun(groups[0])
    }

    func nameFromRun(_ run: String) -> String? {
        guard run.count >= 2 else { return nil }
        if ocrNameStopLabels.contains(where: { run.hasPrefix($0) }) { return nil }
        for cut in 2...4 where cut < run.count {
            let rest = String(run.dropFirst(cut))
            if ocrNameStopLabels.contains(where: { rest.hasPrefix($0) }) {
                return String(run.prefix(cut))
            }
        }
        return run.count > 4 ? String(run.prefix(4)) : run
    }

    func bareName(_ line: String) -> String? {
        let noSpace = line.filter { !$0.isWhitespace }
        guard ocrMatchesEntirely("^[\\u4e00-\\u9fa5]{2,4}$", noSpace) else { return nil }
        return nameFromRun(noSpace)
    }

    func findGender() -> OCRHit? {
        if let hit = rawAfterLabel(["性别"]),
           let groups = ocrRegexGroups("[男女]", in: hit.value).first {
            return OCRHit(value: groups[0],
                          confidence: lineConfidence(at: hit.lineIndex))
        }
        if let groups = ocrRegexGroups("性别\\s*[男女]", in: compact).first,
           let gender = groups[0].last {
            return OCRHit(value: String(gender),
                          confidence: crossLineConfidence(
                            matchedText: groups[0]))
        }
        // 护照英文 Sex/M/F 兜底
        for (index, line) in lines.enumerated()
        where line.lowercased().contains("sex") {
            if let groups = ocrRegexGroups("\\b([MF])\\b", in: line.uppercased()).first {
                return OCRHit(value: groups[1] == "M" ? "男" : "女",
                              confidence: lineConfidence(at: index))
            }
        }
        return nil
    }

    func findEthnicity() -> OCRHit? {
        guard let hit = labelHitOrNextLine(["民族"]),
              let groups = ocrRegexGroups("^[\\u4e00-\\u9fa5]{1,4}",
                                          in: hit.value.filter { !$0.isWhitespace }).first
        else { return nil }
        var value = groups[0]
        if value.count >= 2, value.hasSuffix("族") { value = String(value.dropLast()) }
        return OCRHit(value: value, confidence: lineConfidence(at: hit.lineIndex))
    }

    func findAuthority(labels: [String]) -> OCRHit? {
        guard let hit = labelHitOrNextLine(labels) else { return nil }
        var value = ocrCutAtLabels(hit.value,
                                   ["有效期限", "有效期", "签发日期", "发卡日期", "出生"])
        value = ocrCleanFieldValue(value)
        guard !value.isEmpty else { return nil }
        // 机关名被拆两行且首行未以局/所/厅等结尾时续接一行（如「嘉兴市公安局」下行「南湖分局」已完整则不续）
        let completeSuffixes = ["局", "所", "厅", "部", "中心", "支队", "大队", "委员会"]
        if !completeSuffixes.contains(where: { value.hasSuffix($0) }),
           hit.lineIndex + 1 < lines.count {
            let next = lines[hit.lineIndex + 1].filter { !$0.isWhitespace }
            if next.count <= 12, !next.contains(where: { $0.isNumber }),
               ocrMatchesEntirely("^[\\u4e00-\\u9fa5]+$", next),
               !ocrFieldLabels.contains(where: { next.hasPrefix($0) }),
               !next.contains("居民身份证"), !next.contains("中华人民共和国") {
                value += next
            }
        }
        return OCRHit(value: value, confidence: lineConfidence(at: hit.lineIndex))
    }

    func findPlace(labels: [String]) -> OCRHit? {
        guard let hit = labelHitOrNextLine(labels) else { return nil }
        var value = ocrCutAtLabels(hit.value,
                                   ["签发地点", "签发地", "出生地点", "出生地",
                                    "有效期", "签发日期", "出生日期"])
        value = ocrCleanFieldValue(value)
        return value.isEmpty ? nil
            : OCRHit(value: value, confidence: lineConfidence(at: hit.lineIndex))
    }

    // 住址：标签行余文 + 向后续行（最多 3 行、总长 80、遇下一字段标签/号码行停），删全部空白
    func findAddress() -> OCRHit? {
        // 标签变体长词优先；标签独占行时值在下行（labelHitOrNextLine），续接从值行之后开始
        for label in ["户籍地址", "现住址", "住址", "地址"] {
            guard let hit = labelHitOrNextLine([label]) else { continue }
            var value = ocrCutAtLabels(hit.value,
                                       ["签发机关", "签发单位", "发证机关", "有效期限",
                                        "公民身份号码", "身份证号"])
                .filter { !$0.isWhitespace }
            guard !value.isEmpty else { continue }
            var continued = 0
            var index = hit.lineIndex + 1
            while continued < 4, index < lines.count, value.count < 80 {
                let noSpace = lines[index].filter { !$0.isWhitespace }
                if noSpace.isEmpty { break }
                // 下一字段/号码行/日期行出现即停，避免把身份证号、有效期限拼进地址
                if ocrFieldLabels.contains(where: { noSpace.hasPrefix($0) }) { break }
                if noSpace.contains("公民身份号码") || noSpace.contains("签发机关")
                    || noSpace.contains("有效期限") { break }
                if ocrMatchesEntirely("^\\d{15,}[\\dXx]?$", noSpace) { break }
                if !extractDates(noSpace).isEmpty,
                   noSpace.count <= 16 { break }
                // 续行须含汉字或数字（容忍「A座」「3幢」等字母/数字开头），纯符号/英文行停
                guard noSpace.contains(where: {
                    $0.isNumber
                        || ocrMatchesEntirely("^[\\u4e00-\\u9fa5]$", String($0))
                }) else { break }
                value += ocrCutAtLabels(noSpace,
                                        ["公民身份号码", "签发机关", "有效期限"])
                continued += 1
                index += 1
            }
            if value.count > 80 { value = String(value.prefix(80)) }
            if !value.isEmpty {
                return OCRHit(value: value,
                              confidence: lineConfidence(at: hit.lineIndex))
            }
        }
        return nil
    }

    func findIdNumber() -> OCRHit? {
        let pattern = "(?<!\\d)(\\d{17}[\\dXx])(?![\\dXx])|(?<!\\d)(\\d{15})(?!\\d)"
        for (index, text) in (lines + [compact]).enumerated() {
            guard let groups = ocrRegexGroups(pattern, in: text).first else { continue }
            let value = groups[1].isEmpty ? groups[2] : groups[1]
            if !value.isEmpty {
                let conf = index < lines.count
                    ? lineConfidence(at: index)
                    : crossLineConfidence(matchedText: value)
                return OCRHit(value: value.uppercased(), confidence: conf)
            }
        }
        // 易混字母纠错兜底（O→0、l→1 等）：纠正后必须通过 GB11643 校验码+出生日期才产出，不猜号
        let stripped = lines.map { $0.filter { !$0.isWhitespace } } + [compact]
        let confusionPattern = "(?<![0-9A-Za-z])([0-9lLIOoSsBbGgZzTtAaEeQq]{17}[0-9lLIOoSsBbGgZzTtAaEeQqXx])(?![0-9A-Za-z])"
        for (index, text) in stripped.enumerated() {
            for groups in ocrRegexGroups(confusionPattern, in: text) {
                let raw = groups[1]
                guard raw.contains(where: { !$0.isNumber }),
                      raw.filter({ $0.isNumber }).count >= 14 else { continue }
                var corrected = ""
                var corrections = 0
                var valid = true
                for (index, char) in raw.enumerated() {
                    if char.isNumber {
                        corrected.append(char)
                    } else if index == 17, char == "X" || char == "x" {
                        corrected.append("X")
                    } else if let digit = ocrDigitConfusions[char] {
                        corrected.append(digit)
                        corrections += 1
                    } else {
                        valid = false
                        break
                    }
                }
                guard valid, corrections <= 3,
                      Validators.issue(typeId: "id_card", key: "id_number",
                                       value: corrected) == nil else { continue }
                // 纠错命中：来源行置信度 ×0.9（与银行卡低置信度纠错档同口径）
                let baseConf = index < lines.count
                    ? lineConfidence(at: index)
                    : crossLineConfidence(matchedText: corrected)
                return OCRHit(value: corrected, confidence: baseConf * 0.9)
            }
        }
        return nil
    }

    func findPassportNumber() -> OCRHit? {
        let pattern = "(?<![A-Z0-9])([A-Z]{1,2}\\d{7,8})(?![A-Z0-9])"
        for (index, text) in (lines.map({ $0.uppercased() }) + [upperCompact])
            .enumerated() {
            if let groups = ocrRegexGroups(pattern, in: text).first {
                let conf = index < lines.count
                    ? lineConfidence(at: index)
                    : crossLineConfidence(matchedText: groups[1])
                return OCRHit(value: groups[1], confidence: conf)
            }
        }
        return nil
    }

    /// MRZ 第二行：护照号(9位补<)+校验位+CHN+出生YYMMDD+校验位+性别+有效期YYMMDD；
    /// 第一行 P<CHN姓<<名。只作兜底，调用处仅填空。
    func passportMRZ() -> OCRPassportMRZ? {
        let stripped = lines.map {
            $0.uppercased().filter { !$0.isWhitespace }
        }
        var result = OCRPassportMRZ()
        let line2Pattern = "([A-Z0-9<]{9})[0-9<]CHN(\\d{2})(\\d{2})(\\d{2})[0-9<]([MF<])(\\d{2})(\\d{2})(\\d{2})"
        for (index, text) in (stripped + [upperCompact]).enumerated() {
            guard let groups = ocrRegexGroups(line2Pattern, in: text).first,
                  let birthYY = Int(groups[2]), let birthMonth = Int(groups[3]),
                  let birthDay = Int(groups[4]),
                  let expiryYY = Int(groups[6]), let expiryMonth = Int(groups[7]),
                  let expiryDay = Int(groups[8]) else { continue }
            let currentYY = Calendar.current.component(.year, from: Date()) % 100
            let birthYear = birthYY > currentYY ? 1900 + birthYY : 2000 + birthYY
            guard ocrIsValidDate(birthYear, birthMonth, birthDay),
                  ocrIsValidDate(2000 + expiryYY, expiryMonth, expiryDay)
            else { continue }
            let number = groups[1].replacingOccurrences(of: "<", with: "")
            if (8...9).contains(number.count) { result.number = number }
            result.birthDate = ocrIsoDate(birthYear, birthMonth, birthDay)
            result.expiryDate = ocrIsoDate(2000 + expiryYY, expiryMonth, expiryDay)
            if groups[5] == "M" { result.gender = "男" }
            if groups[5] == "F" { result.gender = "女" }
            result.confidence = index < lines.count
                ? lineConfidence(at: index)
                : crossLineConfidence(matchedText: groups[0])
            break
        }
        for (index, text) in (stripped + [upperCompact]).enumerated() {
            guard let groups = ocrRegexGroups("P<CHN([A-Z<]{2,})", in: text).first
            else { continue }
            if result.confidence == 0 {
                result.confidence = index < lines.count
                    ? lineConfidence(at: index)
                    : crossLineConfidence(matchedText: groups[0])
            }
            let parts = groups[1].components(separatedBy: "<<")
                .map {
                    $0.replacingOccurrences(of: "<", with: " ")
                        .trimmingCharacters(in: .whitespaces)
                }
                .filter { !$0.isEmpty }
            if !parts.isEmpty {
                result.namePinyin = parts.joined(separator: " ")
            }
            break
        }
        let hasAny = result.number != nil || result.birthDate != nil
            || result.namePinyin != nil
        return hasAny ? result : nil
    }
}

// MARK: - 银行卡号候选（易混字母纠错 + Luhn/BIN 分档选号）

private let ocrDigitConfusions: [Character: Character] = [
    "l": "1", "L": "1", "I": "1", "O": "0", "o": "0", "S": "5", "s": "5",
    "B": "8", "b": "8", "G": "6", "g": "6", "Z": "2", "z": "2", "T": "7",
    "t": "7", "A": "4", "a": "4", "E": "3", "e": "3", "Q": "9", "q": "9",
]
private let ocrConfusionCharset = "0-9lLIOoSsBbGgZzTtAaEeQq"

private struct OCRCardCandidate {
    var value: String
    var confidence: Double
    var tier: Int   // 0=已知BIN+Luhn 1=Luhn 2=已知BIN 3=其余
}

/// 纠错预算分层（浮雕银字易混字母）：无上下文 ≤2、强银行卡上下文 ≤3、
/// 来源行 Vision 置信度 <0.6 时 ≤4，但纠 4 个的候选须同时过 Luhn 与已知
/// BIN 且置信度 ×0.9。纠错串一律须过 Luhn；数字读成另一数字不纠（猜号）。
private func ocrCardCandidate(_ raw: String, baseConfidence: Double,
                              strongContext: Bool,
                              lineConfidence: Double) -> OCRCardCandidate? {
    guard [16, 18, 19].contains(raw.count) else { return nil }
    var corrected = ""
    var corrections = 0
    for char in raw {
        if char.isNumber {
            corrected.append(char)
        } else if let digit = ocrDigitConfusions[char] {
            corrected.append(digit)
            corrections += 1
        } else {
            return nil
        }
    }
    let budget = lineConfidence < 0.6 ? 4 : (strongContext ? 3 : 2)
    guard corrections <= budget else { return nil }
    let luhn = ocrLuhnValid(corrected)
    if corrections > 0 && !luhn { return nil }   // 纠错串必须过 Luhn 才产出
    let knownBin = cardSchemeFromBin(corrected) != nil
    if corrections > 3 && !(luhn && knownBin) { return nil }  // 低置信度 4 档双门槛
    let tier = knownBin && luhn ? 0 : (luhn ? 1 : (knownBin ? 2 : 3))
    // 真实分档（spec §11）：候选置信度 = 来源行/窗口最低置信度，
    // 档位只决定选号顺序不改置信度；仅纠 4 个的低置信度档 ×0.9
    var conf = baseConfidence
    if corrections > 3 { conf *= 0.9 }
    return OCRCardCandidate(value: corrected, confidence: conf, tier: tier)
}

extension OCRParser {
    /// 强银行卡上下文（纠错预算放宽到 3 的依据，照 spec §4.6）：
    /// 银行/卡组织/借贷记词，或卡面 MM/YY 有效期。
    var hasBankCardContext: Bool {
        let words = ["银行", "银联", "万事达", "美国运通", "大来", "借记卡", "贷记卡",
                     "信用卡", "储蓄卡"]
        if words.contains(where: { compact.contains($0) }) { return true }
        let english = ["VISA", "MASTERCARD", "UNIONPAY", "JCB", "AMEX", "DISCOVER",
                       "DINERS", "DEBIT", "CREDIT"]
        if english.contains(where: { upperCompact.contains($0) }) { return true }
        return lines.contains {
            !ocrRegexGroups("\\b(0[1-9]|1[0-2])[/\\-]\\d{2}\\b", in: $0).isEmpty
        }
    }

    func bankCardCandidates() -> [OCRCardCandidate] {
        var candidates: [OCRCardCandidate] = []
        let strongContext = hasBankCardContext
        let strippedLines = lines.map { $0.filter { !$0.isWhitespace && $0 != "-" } }
        // 单行：纯数字串与易混字母串（预算按该行 Vision 置信度分层）
        for (index, line) in strippedLines.enumerated() {
            let lineConf = lineConfidence(at: index)
            for groups in ocrRegexGroups("(?<!\\d)\\d{16,19}(?!\\d)", in: line) {
                if let candidate = ocrCardCandidate(
                    groups[0], baseConfidence: lineConf,
                    strongContext: strongContext, lineConfidence: lineConf) {
                    candidates.append(candidate)
                }
            }
            let pattern = "(?<![0-9A-Za-z])[\(ocrConfusionCharset)]{16,19}(?![0-9A-Za-z])"
            for groups in ocrRegexGroups(pattern, in: line)
            where groups[0].contains(where: { !$0.isNumber }) {
                let digitCount = groups[0].filter { $0.isNumber }.count
                guard digitCount >= 12,
                      let candidate = ocrCardCandidate(
                        groups[0], baseConfidence: lineConf,
                        strongContext: strongContext, lineConfidence: lineConf)
                else { continue }
                candidates.append(candidate)
            }
        }
        // 相邻多行分组拼接（2–5 行纯片段，非末段 4/8/12 位）；行置信度取窗口最低
        let fragmentPattern = "^[\(ocrConfusionCharset)]+$"
        for start in strippedLines.indices {
            var joined = ""
            for end in start..<min(start + 5, strippedLines.count) {
                let fragment = strippedLines[end]
                guard ocrMatchesEntirely(fragmentPattern, fragment) else { break }
                if end > start, ![4, 8, 12].contains(strippedLines[end - 1].count) { break }
                joined += fragment
                if end > start, [16, 18, 19].contains(joined.count) {
                    let windowConf = (start...end)
                        .map { lineConfidence(at: $0) }.min() ?? 1.0
                    if let candidate = ocrCardCandidate(
                        joined, baseConfidence: windowConf,
                        strongContext: strongContext, lineConfidence: windowConf) {
                        candidates.append(candidate)
                    }
                }
                if joined.count >= 19 { break }
            }
        }
        // 无银行卡上下文时，合法身份证号不作卡号
        if !hasBankCardContext {
            candidates = candidates.filter {
                Validators.issue(typeId: "id_card", key: "id_number", value: $0.value) != nil
                    || $0.value.count == 16 || $0.value.count == 19
            }
        }
        var seen = Set<String>()
        return candidates.filter { seen.insert($0.value).inserted }
    }

    func findBankCardNumber() -> OCRHit? {
        let sorted = bankCardCandidates().sorted {
            $0.tier != $1.tier ? $0.tier < $1.tier : $0.confidence > $1.confidence
        }
        guard let best = sorted.first else { return nil }
        return OCRHit(value: best.value, confidence: best.confidence)
    }
}

// 发卡银行：全称表（长度降序匹配）+ 短名映射 + BIN 前 6 位表（spec §9.4）
private let ocrBankFullNames: [String] = [
    "深圳农村商业银行", "广州农村商业银行", "重庆农村商业银行", "中国邮政储蓄银行",
    "中国工商银行", "中国农业银行", "中国建设银行", "中国民生银行", "中国光大银行",
    "上海农商银行", "北京农商银行", "成都农商银行", "福建海峡银行", "中国银行",
    "招商银行", "交通银行", "兴业银行", "华夏银行", "广发银行", "平安银行", "中信银行",
    "浦发银行", "上海银行", "北京银行", "浙商银行", "渤海银行", "南京银行", "嘉兴银行",
    "杭州银行", "宁波银行", "江苏银行", "徽商银行", "盛京银行", "哈尔滨银行", "成都银行",
    "重庆银行", "广州银行", "长沙银行", "西安银行", "青岛银行", "天津银行", "厦门银行",
    "苏州银行", "郑州银行", "大连银行", "吉林银行", "江西银行", "贵州银行", "甘肃银行",
    "宁夏银行", "青海银行", "内蒙古银行", "河北银行",
]
private let ocrBankShortNames: [(String, String)] = [
    ("工商银行", "中国工商银行"), ("农业银行", "中国农业银行"),
    ("建设银行", "中国建设银行"), ("中国银行", "中国银行"),
    ("招商银行", "招商银行"), ("邮政储蓄", "中国邮政储蓄银行"),
    ("交通银行", "交通银行"), ("兴业银行", "兴业银行"), ("华夏银行", "华夏银行"),
    ("光大银行", "中国光大银行"), ("广发银行", "广发银行"),
    ("民生银行", "中国民生银行"), ("平安银行", "平安银行"), ("中信银行", "中信银行"),
    ("浦发银行", "浦发银行"), ("上海银行", "上海银行"), ("北京银行", "北京银行"),
    ("浙商银行", "浙商银行"), ("渤海银行", "渤海银行"), ("南京银行", "南京银行"),
    ("嘉兴银行", "嘉兴银行"), ("杭州银行", "杭州银行"), ("宁波银行", "宁波银行"),
    ("江苏银行", "江苏银行"), ("徽商银行", "徽商银行"), ("盛京银行", "盛京银行"),
    ("哈尔滨银行", "哈尔滨银行"), ("成都银行", "成都银行"), ("重庆银行", "重庆银行"),
    ("广州银行", "广州银行"), ("长沙银行", "长沙银行"), ("西安银行", "西安银行"),
    ("青岛银行", "青岛银行"), ("天津银行", "天津银行"), ("厦门银行", "厦门银行"),
    ("苏州银行", "苏州银行"), ("郑州银行", "郑州银行"), ("大连银行", "大连银行"),
    ("吉林银行", "吉林银行"), ("江西银行", "江西银行"), ("贵州银行", "贵州银行"),
    ("甘肃银行", "甘肃银行"), ("宁夏银行", "宁夏银行"), ("青海银行", "青海银行"),
    ("内蒙古银行", "内蒙古银行"), ("河北银行", "河北银行"),
    ("福建海峡银行", "福建海峡银行"), ("上海农商银行", "上海农商银行"),
    ("北京农商银行", "北京农商银行"), ("成都农商银行", "成都农商银行"),
    ("深圳农村商业银行", "深圳农村商业银行"), ("广州农村商业银行", "广州农村商业银行"),
    ("重庆农村商业银行", "重庆农村商业银行"),
]
private let ocrBankBin6: [String: String] = [
    "622202": "中国工商银行", "622203": "中国工商银行", "621226": "中国工商银行",
    "622848": "中国农业银行", "622849": "中国农业银行", "621336": "中国农业银行",
    "622700": "中国建设银行", "622701": "中国建设银行", "621700": "中国建设银行",
    "621661": "中国银行", "621666": "中国银行", "456351": "中国银行",
    "622588": "招商银行", "621483": "招商银行",
    "622622": "中国邮政储蓄银行", "621799": "中国邮政储蓄银行",
    "622155": "交通银行", "621335": "交通银行",
    "622909": "兴业银行", "622908": "兴业银行",
    "622630": "华夏银行", "622521": "华夏银行",
    "622620": "中国光大银行", "622663": "中国光大银行",
    "622568": "广发银行", "622556": "广发银行",
    "623058": "中国民生银行", "622619": "中国民生银行",
    "622575": "平安银行",
    "622150": "中信银行", "621771": "中信银行",
    "622442": "浦发银行", "623020": "上海银行", "622172": "北京银行",
]

// MARK: - 类型自动判定（打分表照 spec §7 简化实现，最高分 <30 或并列 → nil）

private func ocrDetectType(lines: [OCRLine]) -> String? {
    let parser = OCRParser(lines: lines.map { $0.text },
                           lineConfidences: lines.map { $0.confidence })
    let compact = parser.compact
    let upper = parser.upperCompact
    func has(_ word: String) -> Bool { compact.contains(word) }

    let idHit = parser.findIdNumber()
    let hasValidId = idHit != nil
        && Validators.issue(typeId: "id_card", key: "id_number", value: idHit!.value) == nil
    let passportHit = parser.findPassportNumber()
    let hasValidPassport = passportHit != nil
        && Validators.issue(typeId: "passport", key: "passport_number",
                            value: passportHit!.value) == nil
    let cardHit = parser.findBankCardNumber()
    let cardIsId = cardHit != nil
        && Validators.issue(typeId: "id_card", key: "id_number", value: cardHit!.value) == nil
    let hasValidBankCard = cardHit != nil && !cardIsId && ocrLuhnValid(cardHit!.value)
    let hasCardDigitRun = cardHit != nil && !cardIsId
    let hasBankName = ocrBankShortNames.contains { compact.contains($0.0) }
    var hasMonthYearExpiry = false
    for (index, line) in lines.enumerated()
    where line.text.contains("有效") || line.text.uppercased().contains("VALID") {
        let window = line.text + " " + (index + 1 < lines.count ? lines[index + 1].text : "")
        if !ocrRegexGroups("\\b(0[1-9]|1[0-2])[/\\-](\\d{2})\\b", in: window).isEmpty {
            hasMonthYearExpiry = true
        }
    }
    let hasMrz = lines.contains { $0.text.trimmingCharacters(in: .whitespaces).hasPrefix("P<CHN") }

    var scores: [String: Int] = [:]
    var idScore = 0
    if hasValidId { idScore += 50 } else if idHit != nil { idScore += 25 }
    if has("公民身份号码") { idScore += 20 }
    if has("民族") { idScore += 10 }
    if has("住址") { idScore += 10 }
    // 身份证背面单独识别：只有国徽面标题/签发机关/有效期限，没有姓名与号码，
    // 旧打分最高 5 分判不出类型、走通用解析，authority/valid_period 全丢。背面词单独给分。
    if has("居民身份证") { idScore += 35 }
    if has("签发机关") || has("签发单位") { idScore += 15 }
    if has("有效期限") { idScore += 10 }
    if has("公安局") { idScore += 10 }
    scores["id_card"] = idScore

    var passportScore = 0
    if has("护照") || upper.contains("PASSPORT") { passportScore += 30 }
    if hasValidPassport { passportScore += 40 }
    if has("出生地点") { passportScore += 10 }
    if has("签发地点") { passportScore += 10 }
    if hasMrz { passportScore += 40 }
    scores["passport"] = passportScore

    var driverScore = 0
    if has("驾驶证") || upper.contains("DRIVING") { driverScore += 30 }
    if has("准驾车型") { driverScore += 30 }
    if has("初次领证") { driverScore += 20 }
    if hasValidId { driverScore += 20 }
    if has("证号") { driverScore += 10 }
    scores["driver_license"] = driverScore

    var bankScore = 0
    if hasValidBankCard { bankScore += 50 } else if hasCardDigitRun { bankScore += 25 }
    if hasBankName { bankScore += 20 }
    if hasMonthYearExpiry { bankScore += 10 }
    if ["借记卡", "贷记卡", "信用卡", "储蓄卡"].contains(where: { has($0) }) { bankScore += 10 }
    if has("银联") || upper.contains("UNIONPAY") { bankScore += 10 }
    if upper.contains("DEBIT") || upper.contains("CREDIT") { bankScore += 10 }
    if ["VISA", "MASTERCARD", "JCB", "AMEX", "AMERICANEXPRESS", "DISCOVER", "DINERS"]
        .contains(where: { upper.contains($0) }) || has("万事达") || has("大来") {
        bankScore += 10
    }
    scores["bank_card"] = bankScore

    var socialScore = 0
    if has("社会保障") { socialScore += 30 }
    if has("社会保障号码") { socialScore += 20 }
    if hasValidId { socialScore += 20 }
    if has("发卡机构") || has("发卡单位") { socialScore += 10 }
    if has("发卡日期") { socialScore += 5 }
    scores["social_security"] = socialScore

    var householdScore = 0
    if has("户口本") || has("居民户口簿") { householdScore += 30 }
    if has("户号") { householdScore += 25 }
    if has("户主") { householdScore += 15 }
    if has("户别") { householdScore += 15 }
    if has("与户主关系") || has("与户主的关系") { householdScore += 15 }
    scores["household"] = householdScore

    var insuranceScore = 0
    if has("保单") || has("保险单") { insuranceScore += 45 }
    if has("保险公司") { insuranceScore += 15 }
    if has("被保险人") { insuranceScore += 10 }
    if has("保险期间") || has("保险期限") { insuranceScore += 10 }
    if has("保险费") || has("保费") { insuranceScore += 10 }
    if has("交强险") || has("商业险") { insuranceScore += 15 }
    if has("保单号") { insuranceScore += 10 }
    if has("保险") && !has("社会保险") { insuranceScore += 10 }
    scores["insurance"] = insuranceScore

    let ranked = scores.sorted { $0.value > $1.value }
    guard let best = ranked.first, best.value >= 30 else { return nil }
    if ranked.count > 1, ranked[1].value == best.value { return nil }
    return best.key
}

// MARK: - 各证件解析器

extension OCRParser {
    mutating func parse(typeId: String?) {
        switch typeId {
        case "id_card": parseIdCard()
        case "passport": parsePassport()
        case "driver_license": parseDriverLicense()
        case "bank_card": parseBankCard()
        case "social_security": parseSocialSecurity()
        case "household": parseHousehold()
        case "insurance": parseInsurance()
        default: parseGeneric()
        }
    }

    /// 身份证号推导出生/性别（仅缺失时填，置信度取号码来源行；已有识别值不覆盖、只靠校验标橙）
    mutating func deriveFromIdNumber(_ idHit: OCRHit?) {
        guard let idHit = idHit else { return }
        if fields["birth_date"] == nil, let birth = ocrBirthDateFromId(idHit.value) {
            setValue("birth_date", birth, idHit.confidence)
        }
        if fields["gender"] == nil, let gender = ocrGenderFromId(idHit.value) {
            setValue("gender", gender, idHit.confidence)
        }
    }

    mutating func parseIdCard() {
        set("name", findName())
        let idHit = findIdNumber()
        set("id_number", idHit)
        set("gender", findGender())
        set("ethnicity", findEthnicity())
        set("birth_date", findDate(afterLabels: ["出生"]))
        deriveFromIdNumber(idHit)
        set("address", findAddress())
        set("authority", findAuthority(labels: ["签发机关", "签发单位", "发证机关", "发证单位"]))
        set("valid_period", findPeriod())
    }

    mutating func parsePassport() {
        set("name", findName(labels: ["姓名", "Name"]))
        // 姓名拼音：整行大写字母+空格，排除 CHINA/PASSPORT 等卡面词
        for (index, line) in lines.enumerated() {
            let upperLine = line.uppercased()
            guard ocrMatchesEntirely("^[A-Z][A-Z\\s]{3,}$", upperLine),
                  !upperLine.contains("CHINA"), !upperLine.contains("PASSPORT"),
                  !upperLine.contains("REPUBLIC") else { continue }
            setValue("name_pinyin", upperLine, lineConfidence(at: index))
            break
        }
        let mrz = passportMRZ()
        set("passport_number", findPassportNumber())
        if fields["passport_number"] == nil {
            setValue("passport_number", mrz?.number, mrz?.confidence ?? 0)
        }
        if fields["name_pinyin"] == nil {
            setValue("name_pinyin", mrz?.namePinyin, mrz?.confidence ?? 0)
        }
        set("gender", findGender())
        if fields["gender"] == nil {
            setValue("gender", mrz?.gender, mrz?.confidence ?? 0)
        }
        set("birth_date", findDate(afterLabels: ["出生日期", "出生"]))
        if fields["birth_date"] == nil {
            setValue("birth_date", mrz?.birthDate, mrz?.confidence ?? 0)
        }
        if fields["birth_date"] == nil { set("birth_date", findDate()) }
        set("birth_place", findPlace(labels: ["出生地点", "出生地", "Place of birth"]))
        set("issue_place", findPlace(labels: ["签发地点", "签发地", "Place of issue"]))
        let start = findDate(afterLabels: ["签发日期"])
        var end = findDate(afterLabels: ["有效期至", "有效期"])
        if end == nil, let expiry = mrz?.expiryDate {
            end = OCRHit(value: expiry, confidence: mrz?.confidence ?? 0)
        }
        set("valid_period", buildPeriod(start: start, end: end) ?? findPeriod())
    }

    mutating func parseDriverLicense() {
        set("name", findName())
        let licenseHit = findIdNumber()
        set("license_number", licenseHit)
        set("gender", findGender())
        set("birth_date", findDate(afterLabels: ["出生日期", "出生"]))
        deriveFromIdNumber(licenseHit)
        set("address", findAddress())
        if let hit = rawAfterLabel(["准驾车型"]),
           let groups = ocrRegexGroups("[A-Z][0-9]?", in: hit.value.uppercased()).first {
            setValue("vehicle_class", groups[0],
                     lineConfidence(at: hit.lineIndex))
        } else if let groups = ocrRegexGroups("准驾车型([A-Z][0-9]?)", in: upperCompact).first {
            setValue("vehicle_class", groups[1],
                     crossLineConfidence(matchedText: groups[0]))
        }
        set("first_issue_date", findDate(afterLabels: ["初次领证日期", "初次领证"]))
        // 新版驾驶证为「有效起始日期/有效期限至」分开两栏，旧版「有效期限 起-止」
        let periodStart = findDate(afterLabels: ["有效起始日期", "有效期起"])
        let periodEnd = findDate(afterLabels: ["有效期限至", "有效期至"])
        set("valid_period",
            buildPeriod(start: periodStart, end: periodEnd) ?? findPeriod())
        set("authority", findAuthority(labels: ["签发机关", "签发单位", "发证机关", "发证单位"]))
    }

    mutating func parseBankCard() {
        let cardHit = findBankCardNumber()
        set("card_number", cardHit)

        // 卡组织：BIN 优先（置信度取卡号，spec §9.4），对不上看卡面文字（取标志行）
        if let cardHit = cardHit, let scheme = cardSchemeFromBin(cardHit.value) {
            setValue("card_scheme", scheme, cardHit.confidence)
        } else {
            let schemeWords: [(String, String)] = [
                ("银联", "银联"), ("UNIONPAY", "银联"), ("VISA", "Visa"),
                ("MASTERCARD", "万事达"), ("万事达", "万事达"), ("JCB", "JCB"),
                ("AMERICAN EXPRESS", "美国运通"), ("AMEX", "美国运通"),
                ("美国运通", "美国运通"), ("DISCOVER", "Discover"),
                ("DINERS", "大来"), ("大来", "大来"),
            ]
            outer: for (index, line) in lines.enumerated() {
                let upperLine = line.uppercased()
                for (word, scheme) in schemeWords
                where upperLine.contains(word) || line.contains(word) {
                    setValue("card_scheme", scheme, lineConfidence(at: index))
                    break outer
                }
            }
        }

        // 卡类：只看卡面文字，不猜；置信度取首个含关键词行（spec §9.4）
        for (index, line) in lines.enumerated() {
            let upperLine = line.uppercased()
            if line.contains("借记卡") || line.contains("储蓄卡")
                || upperLine.contains("DEBIT") {
                setValue("card_type", "储蓄卡", lineConfidence(at: index))
                break
            }
            if line.contains("贷记卡") || line.contains("信用卡")
                || upperLine.contains("CREDIT") {
                setValue("card_type", "信用卡", lineConfidence(at: index))
                break
            }
        }

        // 发卡银行：全称 → 短名映射 → BIN 前 6 位；卡面文字路取含行名行置信度，
        // 跨行拼出的行名走跨行规则，BIN 路取卡号置信度（spec §11）
        var bankName: String?
        var bankMatchedText = ""
        for name in ocrBankFullNames where compact.contains(name) {
            bankName = name
            bankMatchedText = name
            break
        }
        if bankName == nil {
            for (short, full) in ocrBankShortNames where compact.contains(short) {
                bankName = full
                bankMatchedText = short
                break
            }
        }
        if let bankName = bankName {
            let conf: Double
            if let index = lines.firstIndex(where: {
                $0.filter { !$0.isWhitespace }.contains(bankMatchedText)
            }) {
                conf = lineConfidence(at: index)
            } else {
                conf = crossLineConfidence(matchedText: bankMatchedText)
            }
            setValue("bank_name", bankName, conf)
        } else if let cardHit = cardHit,
                  let name = ocrBankBin6[String(cardHit.value.prefix(6))] {
            setValue("bank_name", name, cardHit.confidence)
        }

        // 有效期 MM/YY（或含「有效」行的 yyyy年M月 → MM/YY）
        for (index, line) in lines.enumerated() {
            if let groups = ocrRegexGroups("\\b(0[1-9]|1[0-2])[/\\-](\\d{2})\\b",
                                           in: line).first {
                setValue("expiry_date", "\(groups[1])/\(groups[2])",
                         lineConfidence(at: index))
                break
            }
            if line.contains("有效"),
               let groups = ocrRegexGroups("(\\d{4})年(\\d{1,2})月", in: line).first,
               let year = Int(groups[1]), let month = Int(groups[2]),
               (1...12).contains(month) {
                setValue("expiry_date",
                         String(format: "%02d/%02d", month, year % 100),
                         lineConfidence(at: index))
                break
            }
        }

        set("security_code", findSecurityCode(allowUnlabeled: cardHit == nil))
        set("holder_name", findHolderName())
        // opening_branch 卡面无此信息，不做 OCR，手动填
    }

    func findSecurityCode(allowUnlabeled: Bool) -> OCRHit? {
        // 标签路：含 CVV/CVC/CID 行取最后一个独立 3–4 位，同行无则看下行、再上行
        for (index, line) in lines.enumerated() {
            let upperLine = line.uppercased()
            guard upperLine.contains("CVV") || upperLine.contains("CVC")
                || upperLine.contains("CID") else { continue }
            for target in [index, index + 1, index - 1] where lines.indices.contains(target) {
                let groups = ocrRegexGroups("(?<!\\d)(\\d{3,4})(?!\\d)", in: lines[target])
                if let last = groups.last {
                    return OCRHit(value: last[1],
                                  confidence: lineConfidence(at: target))
                }
            }
        }
        // 无标签兜底仅在没认出卡号时启用，防正面 3 位数误认
        guard allowUnlabeled else { return nil }
        for (index, line) in lines.enumerated() {
            let stripped = line.filter { !$0.isWhitespace && $0 != "-" }
            if ocrMatchesEntirely("^\\d{7}$", stripped) {
                return OCRHit(value: String(stripped.suffix(3)),
                              confidence: lineConfidence(at: index))
            }
        }
        for (index, line) in lines.enumerated() {
            let stripped = line.filter { !$0.isWhitespace && $0 != "-" }
            if ocrMatchesEntirely("^\\d{3}$", stripped) {
                return OCRHit(value: stripped,
                              confidence: lineConfidence(at: index))
            }
        }
        return nil
    }

    func findHolderName() -> OCRHit? {
        if let hit = rawAfterLabel(["持卡人"]) {
            if let name = nameFromText(hit.value) {
                return OCRHit(value: name,
                              confidence: lineConfidence(at: hit.lineIndex))
            }
            let pinyin = hit.value.uppercased()
                .trimmingCharacters(in: .whitespaces)
            if ocrMatchesEntirely("^[A-Z][A-Z\\s]{1,19}$", pinyin) {
                return OCRHit(value: pinyin,
                              confidence: lineConfidence(at: hit.lineIndex))
            }
        }
        let abbreviations: Set<String> = [
            "ICBC", "ABC", "CCB", "BOC", "CMB", "PSBC", "BCM", "CIB", "HXB", "CEB",
            "GDB", "CMBC", "PAB", "SPDB", "CITIC", "BOB", "BOS", "CZB", "NBCB", "BOH",
            "UNIONPAY", "DEBIT", "CREDIT",
        ]
        let labelWords: Set<String> = [
            "SIGNATURE", "AUTHORIZED", "VALID", "THRU", "MONTH", "YEAR", "MEMBER",
            "SINCE", "EXPIRES", "EXPIRY", "BANK", "CARD",
        ]
        for (index, line) in lines.enumerated() {
            let upperLine = line.uppercased().trimmingCharacters(in: .whitespaces)
            guard ocrMatchesEntirely("^[A-Z]+ [A-Z\\s]{2,}$", upperLine) else { continue }
            let noSpace = upperLine.filter { !$0.isWhitespace }
            if abbreviations.contains(noSpace) { continue }
            let words = upperLine.split(whereSeparator: { !$0.isLetter }).map(String.init)
            if words.contains(where: { labelWords.contains($0) }) { continue }
            if Validators.issue(typeId: "bank_card", key: "holder_name",
                                value: upperLine) == nil {
                return OCRHit(value: upperLine,
                              confidence: lineConfidence(at: index))
            }
        }
        return nil
    }

    mutating func parseSocialSecurity() {
        set("name", findName())
        set("social_number", findIdNumber())
        set("authority", findAuthority(labels: ["发卡机构", "发卡单位", "制卡机构", "签发机关", "签发单位"]))

        var start: OCRHit?
        var end: OCRHit?
        if let hit = rawAfterLabel(["有效期限", "有效期"]) {
            let labelConf = lineConfidence(at: hit.lineIndex)
            // 年月区间：起始月 1 日 — 截止月最后一天
            if let groups = ocrRegexGroups(
                "(\\d{4})年(\\d{1,2})月\\s*(?:至|-|—|~)\\s*(\\d{4})年(\\d{1,2})月",
                in: hit.value).first,
               let startYear = Int(groups[1]), let startMonth = Int(groups[2]),
               let endYear = Int(groups[3]), let endMonth = Int(groups[4]),
               (1...12).contains(startMonth), (1...12).contains(endMonth) {
                start = OCRHit(value: ocrIsoDate(startYear, startMonth, 1),
                               confidence: labelConf)
                end = OCRHit(value: ocrIsoDate(endYear, endMonth,
                                               ocrDaysInMonth(year: endYear, month: endMonth)),
                             confidence: labelConf)
            } else if let groups = ocrRegexGroups("(\\d{4})年(\\d{1,2})月",
                                                  in: hit.value).first,
                      let year = Int(groups[1]), let month = Int(groups[2]),
                      (1...12).contains(month) {
                end = OCRHit(value: ocrIsoDate(year, month,
                                               ocrDaysInMonth(year: year, month: month)),
                             confidence: labelConf)
            } else if let date = extractDates(hit.value).first {
                end = OCRHit(value: date, confidence: labelConf)
            }
        }
        if end == nil { end = findDate(afterLabels: ["有效期", "有效期限"]) }
        if start == nil { start = findDate(afterLabels: ["发卡日期", "发卡"]) }
        set("valid_period", buildPeriod(start: start, end: end) ?? findPeriod())
    }

    mutating func parseHousehold() {
        var householdNumber: OCRHit?
        if let hit = rawAfterLabel(["户号"]),
           let groups = ocrRegexGroups("(?<!\\d)(\\d{6,18})(?!\\d)", in: hit.value).first {
            householdNumber = OCRHit(value: groups[1],
                                     confidence: lineConfidence(at: hit.lineIndex))
        }
        set("household_number", householdNumber)
        var holder = findName(labels: ["户主姓名", "户主"])
        if holder == nil, householdNumber != nil {
            holder = findName(labels: ["姓名"])
        }
        set("holder_name", holder)
        set("address", findAddress())
        set("authority", findAuthority(labels: ["签发机关", "签发单位", "发证机关", "发证单位"]))
        set("issue_date", findDate(afterLabels: ["签发日期"]))
        if let hit = rawAfterLabel(["户别"]),
           let groups = ocrRegexGroups("^[\\u4e00-\\u9fa5]{2,10}户?",
                                       in: hit.value.filter { !$0.isWhitespace }).first {
            setValue("household_type", groups[0],
                     lineConfidence(at: hit.lineIndex))
        }
        // 成员姓名仅内页（无户号）产出，首页不填成员
        if householdNumber == nil {
            set("member_name", findName(labels: ["姓名"]))
        }
        if let hit = rawAfterLabel(["与户主关系", "与户主的关系"]),
           let groups = ocrRegexGroups("^[\\u4e00-\\u9fa5]{1,6}",
                                       in: hit.value.filter { !$0.isWhitespace }).first {
            setValue("member_relation", groups[0],
                     lineConfidence(at: hit.lineIndex))
        }
    }

    mutating func parseInsurance() {
        // 条款行判定照 spec §9.7 全表（含「投保人」「义务」）
        let clauseWords = ["鉴于", "提出投保申请", "承担赔偿责任", "责任免除",
                           "投保人", "被保险人义务", "义务", "赔偿处理", "通用条款"]
        func isClause(_ line: String) -> Bool {
            clauseWords.contains { line.contains($0) }
        }
        let companySuffixes = ["股份有限公司", "有限责任公司", "有限公司",
                               "分公司", "支公司", "营业部", "保险公司"]
        let branchSuffixes = ["分公司", "支公司", "营业部"]
        let insurerCutLabels = ["证件号码", "证件类型", "联系方式", "住所",
                                "公司地址", "客服", "投诉热线", "邮政编码",
                                "签单日期", "电话", "传真", "网址", "保险期间",
                                "保险车辆", "号牌号码", "保险费", "保险金额"]
        func cleanCompanyCandidate(_ raw: String) -> String {
            ocrCleanFieldValue(ocrCutAtLabels(raw, insurerCutLabels))
                .filter { !$0.isWhitespace }
        }
        func looksLikeCompany(_ value: String) -> Bool {
            value.count >= 4 && value.contains("保险") && !isClause(value)
                && companySuffixes.contains { value.hasSuffix($0) }
        }

        // 保单名称：标签优先，否则标题行（≤40 字、含「保险单」、不含条款/合同/组成、
        // 以保险单/（电子保单）结尾），置信度取来源行
        if let hit = valueAfterLabel(["保单名称", "保险单名称", "产品名称",
                                      "险种名称", "保险名称"]) {
            set("policy_name", hit)
        } else {
            for (index, line) in lines.enumerated()
            where line.count <= 40 && line.contains("保险单")
                && !line.contains("条款") && !line.contains("合同")
                && !line.contains("组成") && !isClause(line) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasSuffix("保险单") || trimmed.hasSuffix("（电子保单）")
                    || trimmed.hasSuffix("(电子保单)") {
                    setValue("policy_name",
                             trimmed.replacingOccurrences(of: "(电子保单)",
                                                          with: "（电子保单）"),
                             lineConfidence(at: index))
                    break
                }
            }
        }

        // 保单号：标签后纯数字长串（spec §9.7；投保确认码/流水号等字母数字串不认）
        if let hit = rawAfterLabel(["保险单号", "保单号"]) {
            let noSpace = hit.value.filter { !$0.isWhitespace }
            if let groups = ocrRegexGroups("(?<!\\d)(\\d{10,})(?!\\d)",
                                           in: noSpace).first {
                setValue("policy_number", groups[1],
                         lineConfidence(at: hit.lineIndex))
            }
        }

        // 「公司名称」字段（insurer 第二级，spec §9.7）：同行余文 + 向后看 4 行、
        // 最多拼 2 次续行（分支机构后缀续接等），结果须像公司名才返回
        func companyNameField() -> OCRHit? {
            for (index, line) in lines.enumerated() {
                guard let range = line.range(of: "公司名称") else { continue }
                var rest = String(line[range.upperBound...])
                    .trimmingCharacters(in: .whitespaces)
                while let first = rest.first, ":：·•-".contains(first) {
                    rest = String(rest.dropFirst())
                        .trimmingCharacters(in: .whitespaces)
                }
                var value = cleanCompanyCandidate(rest)
                var conf = lineConfidence(at: index)
                var joins = 0
                var examined = 0
                var nextIndex = index + 1
                while examined < 4, joins < 2, nextIndex < lines.count {
                    let rawNext = lines[nextIndex]
                    nextIndex += 1
                    if rawNext.trimmingCharacters(in: .whitespaces).isEmpty {
                        continue   // 空行跳过不计次
                    }
                    examined += 1
                    let candidate = cleanCompanyCandidate(rawNext)
                    if candidate.isEmpty || isClause(candidate) { continue }
                    if value.isEmpty {
                        // 初值空：续行须像公司名或其前半段才作初值
                        let looksLikeHead = candidate.contains("保险")
                            && candidate.count >= 4
                            && !candidate.contains("章")
                            && !candidate.contains("签")
                        if looksLikeCompany(candidate) || looksLikeHead {
                            value = candidate
                            conf = min(conf, lineConfidence(at: nextIndex - 1))
                        }
                        continue
                    }
                    if companySuffixes.contains(where: { value.hasSuffix($0) }),
                       !branchSuffixes.contains(where: {
                           candidate.hasSuffix($0)
                       }) {
                        break   // 已完整且续行非分支后缀，不再拼
                    }
                    guard (2...12).contains(candidate.count),
                          ocrMatchesEntirely("^[\\u4e00-\\u9fa5]+$", candidate),
                          !candidate.contains("章") else { break }
                    value += candidate
                    conf = min(conf, lineConfidence(at: nextIndex - 1))
                    joins += 1
                }
                if looksLikeCompany(value) {
                    return OCRHit(value: value, confidence: conf)
                }
                return nil
            }
            return nil
        }

        // 保险方四级（spec §9.7）：标签 → 公司名称字段 → 「保险人」行 → 公司名正则兜底
        var insurer: OCRHit?
        if let hit = rawAfterLabel(["保险公司", "承保公司", "保险方"]),
           !isClause(hit.value) {
            let value = cleanCompanyCandidate(hit.value)
            if looksLikeCompany(value) {
                insurer = OCRHit(value: value,
                                 confidence: lineConfidence(at: hit.lineIndex))
            }
        }
        if insurer == nil { insurer = companyNameField() }
        if insurer == nil {
            for (index, line) in lines.enumerated()
            where line.contains("保险人") && !line.contains("被保险人")
                && !isClause(line) {
                guard let range = line.range(of: "保险人") else { continue }
                var rest = String(line[range.upperBound...])
                    .trimmingCharacters(in: .whitespaces)
                while let first = rest.first, ":：·•-".contains(first) {
                    rest = String(rest.dropFirst())
                        .trimmingCharacters(in: .whitespaces)
                }
                let value = cleanCompanyCandidate(rest)
                if looksLikeCompany(value) {
                    insurer = OCRHit(value: value,
                                     confidence: lineConfidence(at: index))
                    break
                }
            }
        }
        if insurer == nil {
            let pattern = "[\\u4e00-\\u9fa5]{2,}保险[\\u4e00-\\u9fa5]{0,12}"
                + "(?:股份有限公司|有限公司|分公司|支公司)"
            outer: for (index, line) in lines.enumerated() where !isClause(line) {
                let noSpace = line.filter { !$0.isWhitespace }
                for groups in ocrRegexGroups(pattern, in: noSpace) {
                    var value = groups[0]
                    for prefix in ["被保险人", "保险人"]
                    where value.hasPrefix(prefix) {
                        value = String(value.dropFirst(prefix.count))
                    }
                    if value.count >= 4 {
                        insurer = OCRHit(value: value,
                                         confidence: lineConfidence(at: index))
                        break outer
                    }
                }
            }
        }
        set("insurer", insurer)

        // 被保险方：同行余文首段 → 其后 3 行 → 其上 2 行子标签（findInsured）
        set("insured", findInsured(isClause: isClause))

        // 保险期四级（spec §9.7）：标签值两日期 → findPeriod → 跨行「至」正则
        // （固定 0.8）→ 标签单日期作截止。单日期不抢先定案，避免把起始日误作整段。
        var period: OCRHit?
        var singleDateHit: OCRHit?
        if let hit = rawAfterLabel(["保险期间", "保险期限", "保险期", "保险有效期"]) {
            let dates = extractDates(hit.value)
            let conf = lineConfidence(at: hit.lineIndex)
            if dates.count >= 2 {
                period = OCRHit(value: "\(dates[0]) 至 \(dates[1])",
                                confidence: conf)
            } else if let single = dates.first {
                singleDateHit = OCRHit(value: single, confidence: conf)
            }
        }
        if period == nil, let found = findPeriod() {
            let dates = extractDates(found.value)
            if dates.count >= 2 {
                period = OCRHit(value: "\(dates[0]) 至 \(dates[1])",
                                confidence: found.confidence)
            } else if found.value.contains("长期"),
                      !dates.isEmpty || singleDateHit == nil {
                // 「起始 至 长期」直接用；只有「长期」且标签已有单日期时不抢先，
                // 留给跨行正则/单日期兜底，免得丢掉起始日
                period = found
            }
        }
        if period == nil {
            let pattern = ocrDatePattern + "(?:\\d{1,2}时\\d{1,2}分)?[^0-9]{0,16}?至"
                + "[^0-9]{0,10}?(?:" + ocrDatePattern + "|长期)"
                + "(?:\\d{1,2}时\\d{1,2}分)?"
            if let groups = ocrRegexGroups(pattern, in: compact).first,
               let start = isoFromGroups(groups, offset: 1) {
                if groups[0].contains("长期") {
                    period = OCRHit(value: "\(start) 至 长期", confidence: 0.8)
                } else if let end = isoFromGroups(groups, offset: 4) {
                    period = OCRHit(value: "\(start) 至 \(end)", confidence: 0.8)
                }
            }
        }
        if period == nil { period = singleDateHit }
        set("insurance_period", period)

        set("premium", findPremium(isClause: isClause))

        // 车牌仅车险产出（全文含车险关键词，spec §4.6/§9.7）
        let vehicleWords = ["交强险", "商业险", "机动车", "车牌", "车牌号",
                            "号牌号码", "车架号", "发动机号", "车辆识别代号"]
        if vehicleWords.contains(where: { compact.contains($0) })
            || upperCompact.contains("VIN") {
            let platePattern = "[\\u4e00-\\u9fa5][A-Z][A-Z0-9]{5,6}"
            if let hit = rawAfterLabel(["车牌号", "车牌", "号牌号码"]),
               let groups = ocrRegexGroups(platePattern,
                                           in: hit.value.filter { !$0.isWhitespace }
                                               .uppercased()).first {
                setValue("plate_number", groups[0],
                         lineConfidence(at: hit.lineIndex))
            } else {
                for (index, line) in lines.enumerated() {
                    let noSpace = line.filter { !$0.isWhitespace }.uppercased()
                    if let groups = ocrRegexGroups(platePattern, in: noSpace).first {
                        setValue("plate_number", groups[0],
                                 lineConfidence(at: index))
                        break
                    }
                }
            }
        }
    }

    func findInsured(isClause: (String) -> Bool) -> OCRHit? {
        let guardWords: Set<String> = [
            "住所", "电话", "传真", "邮编", "邮政编码", "联系方式", "证件类型", "证件号码",
            "姓名", "名称", "姓名/名称", "性别", "民族", "出生日期", "车主", "行驶证车主",
            "被保险人", "被保险方", "投保人", "保险人", "号牌号码", "车牌号", "车牌",
            "发动机号", "保险费", "保险金额", "公司名称", "公司地址", "条款名称", "条款",
            "保险条款", "保障内容", "保险责任", "保障责任", "险种名称", "产品名称",
            "合同名称", "保单名称", "保险名称", "责任名称", "保险项目", "承保险种",
            "保险种类", "条款内容", "保障项目",
        ]
        func looksLikeInsured(_ raw: String) -> String? {
            var value = ocrCutAtLabels(raw, ["证件号码", "证件类型", "住所", "电话",
                                             "联系方式", "邮政编码", "保险费", "保险金额"])
            value = ocrCleanFieldValue(value)
            for prefix in ["姓名/名称", "姓名", "名称"] where value.hasPrefix(prefix) {
                value = ocrCleanFieldValue(String(value.dropFirst(prefix.count)))
            }
            let labelWords = ["条款", "名称", "保险", "保单", "合同", "责任", "保障",
                              "险种", "产品"]
            let unitSuffixes = ["局", "中心", "学校", "医院", "银行", "厂", "店"]
            func check(_ candidate: String) -> String? {
                guard candidate.count >= 2, !guardWords.contains(candidate),
                      !isClause(candidate) else { return nil }
                if ocrMatchesEntirely("^[\\u4e00-\\u9fa5·•]{2,4}$", candidate),
                   !labelWords.contains(where: { candidate.contains($0) }) {
                    return candidate
                }
                if candidate.count <= 30,
                   ocrMatchesEntirely("^[\\u4e00-\\u9fa5A-Za-z·•]+$", candidate),
                   candidate.contains("公司") || candidate.contains("单位")
                    || unitSuffixes.contains(where: { candidate.hasSuffix($0) }) {
                    return candidate
                }
                return nil
            }
            // 同行余文取首段；单位名被空格拆开时再试整段去空白
            let firstToken = value.split(whereSeparator: { $0.isWhitespace }).first
                .map(String.init) ?? ""
            if let hit = check(firstToken.filter { !$0.isWhitespace }) {
                return hit
            }
            return check(value.filter { !$0.isWhitespace })
        }
        func restAfter(_ label: String, in line: String) -> String? {
            guard let range = line.range(of: label) else { return nil }
            var rest = String(line[range.upperBound...])
                .trimmingCharacters(in: .whitespaces)
            while let first = rest.first, ":：·•-".contains(first) {
                rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            return rest.isEmpty ? nil : rest
        }

        let nextSectionWords = ["保险人", "保险期间", "保险车辆", "保险费", "特别约定",
                                "重要提示", "投保人", "保险金额", "承保险种", "保险合同",
                                "保险单号", "保单号"]
        for (index, line) in lines.enumerated()
        where (line.contains("被保险人") || line.contains("被保险方")) && !isClause(line) {
            // ① 同行余文首段
            for label in ["被保险人", "被保险方"] {
                if let rest = restAfter(label, in: line),
                   let value = looksLikeInsured(rest) {
                    return OCRHit(value: value,
                                  confidence: lineConfidence(at: index))
                }
            }
            // ② 其后 3 行：子标签行取其后首段，或裸姓名/单位行
            for offset in 1...3 where index + offset < lines.count {
                let next = lines[index + offset]
                if nextSectionWords.contains(where: { next.hasPrefix($0) }) { break }
                if next.isEmpty || isClause(next) { continue }
                if let value = looksLikeInsured(next) {
                    return OCRHit(value: value,
                                  confidence: lineConfidence(at: index + offset))
                }
            }
            // ③ 其上 2 行只认「姓名/名称」子标签行（表格首行在上、标签居中时）
            for offset in 1...2 where index - offset >= 0 {
                let above = lines[index - offset]
                if nextSectionWords.contains(where: { above.hasPrefix($0) }) { break }
                let trimmed = above.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("姓名") || trimmed.hasPrefix("名称")
                else { continue }
                if let value = looksLikeInsured(trimmed) {
                    return OCRHit(value: value,
                                  confidence: lineConfidence(at: index - offset))
                }
            }
        }
        return nil
    }

    func findPremium(isClause: (String) -> Bool) -> OCRHit? {
        let labels = ["总保险费", "保险费合计", "保费合计", "实收保费", "保险费", "保费"]
        let totalLabels = Array(labels.prefix(4))
        let nextSectionWords = ["保险人", "保险期间", "保险车辆", "特别约定",
                                "重要提示", "投保人", "保险金额", "承保险种",
                                "保险合同", "保险单号", "保单号"]
        func moneyAmount(_ text: String) -> String? {
            let head = text.components(separatedBy: "其中").first ?? text
            // 末组捕获紧跟的 %：百分比（如费率 0.5%）不是保费，跳过（spec §9.7）
            let pattern = "([¥￥])?\\s*([\\d,]+(?:\\.\\d{1,2})?)\\s*(元)?(\\s*%)?"
            for groups in ocrRegexGroups(pattern, in: head) {
                if !groups[4].isEmpty { continue }
                let hasSymbol = !groups[1].isEmpty
                let hasYuan = !groups[3].isEmpty
                let hasDecimal = groups[2].contains(".")
                guard hasSymbol || hasYuan || hasDecimal else { continue }
                let digits = groups[2].replacingOccurrences(of: ",", with: "")
                guard Double(digits) != nil else { continue }
                return hasYuan ? digits + "元" : digits
            }
            return nil
        }
        // 总额标签候选优先（文档序），其余按文档序；跳过条款行与「交付保险费」行
        var candidateIndices: [Int] = []
        for (index, line) in lines.enumerated()
        where totalLabels.contains(where: { line.contains($0) })
            && !isClause(line) && !line.contains("交付保险费") {
            candidateIndices.append(index)
        }
        for (index, line) in lines.enumerated()
        where labels.contains(where: { line.contains($0) })
            && !isClause(line) && !line.contains("交付保险费")
            && !candidateIndices.contains(index) {
            candidateIndices.append(index)
        }
        for index in candidateIndices {
            let line = lines[index]
            // 行内最早出现的标签（同位置取更长者，如「总保险费」压过「保险费」）
            var bestLabel: String?
            var bestRange: Range<String.Index>?
            for label in labels {
                guard let range = line.range(of: label) else { continue }
                if let current = bestRange {
                    if range.lowerBound < current.lowerBound
                        || (range.lowerBound == current.lowerBound
                            && label.count > (bestLabel?.count ?? 0)) {
                        bestLabel = label
                        bestRange = range
                    }
                } else {
                    bestLabel = label
                    bestRange = range
                }
            }
            guard let range = bestRange else { continue }
            _ = bestLabel
            if let amount = moneyAmount(String(line[range.upperBound...])) {
                return OCRHit(value: amount, confidence: lineConfidence(at: index))
            }
            // 向下找金额：跳空行，遇下一栏开头或另一保费标签行停
            var examined = 0
            var nextIndex = index + 1
            while examined < 2, nextIndex < lines.count {
                let next = lines[nextIndex]
                nextIndex += 1
                if next.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                examined += 1
                if nextSectionWords.contains(where: { next.hasPrefix($0) }) { break }
                if labels.contains(where: { next.contains($0) }) { break }
                if let amount = moneyAmount(next) {
                    return OCRHit(value: amount,
                                  confidence: lineConfidence(at: nextIndex - 1))
                }
            }
        }
        return nil
    }

    mutating func parseGeneric() {
        set("name", findName())
        if let idHit = findIdNumber() {
            set("number", idHit)
        } else if let cardHit = findBankCardNumber() {
            set("number", cardHit)
        } else if let hit = firstMatchInLines("(?<!\\d)\\d{6,}(?!\\d)") {
            set("number", hit)
        }
        set("date", findDate())
    }
}

// MARK: - Vision 识别 + 四方向选正 + 双路精认合并
//
// 性能取舍：四方向试认用长边 1600 的缩小图并行跑（中文 accurate 不能用 .fast，
// fast 不支持 zh-Hans，缩小图是等效的快速路）；选向后只对正向图跑精认：
// 原图（长边≤2800）+ 增强图 两路带语言纠正并行，再加一路增强图关语言纠正补号码。
// 合计 4 小 + 3 大，避免 4 方向 × 双路共 8 次全尺寸 accurate。

private struct OCRLine: Sendable, Equatable {
    var text: String
    var confidence: Double   // Vision observation 置信度（spec §1.1）
    var minX: Double
    var minY: Double
    var width: Double
    var height: Double
    var source: String = "raw"   // "raw" 原图 / "enhanced" 增强图胜出行（spec §5）
    var hasBox: Bool { width > 0 && height > 0 }
}

private struct OCROrientationTrial: Sendable {
    var angle: Int
    var lines: [OCRLine]
    var score: Double
    var charCount: Int
    var avgConfidence: Double
    var keywordHits: Int
    var horizontalRatio: Double
}

private struct OCRPassResult: Sendable {
    var index: Int
    var lines: [OCRLine]
}

enum OCRService {
    /// autoOrient=false 时不做四方向选向、不用 180° 重认转图：
    /// 手动裁剪/旋转后的方向即最终方向，识别只读字、不再转图
    /// （否则用户手动转正后会被自动调正再转回去）。
    static func recognize(image: UIImage, hintTypeId: String?,
                          autoOrient: Bool = true) async -> OCRResult {
        // EXIF 先烘焙进像素：此后 imageOrientation 恒为 .up，方向判定只看像素里的文字朝向。
        // normalizedImage/ocrBakeOrientation 用 image.size（已含 orientation 的宽高交换）
        // 作 renderer 尺寸、draw(in:) 按 orientation 绘制，本身不会把正图多转 90°；
        // 竖拍横向证件显示侧转的根因是旧选向阈值过高没把文字转正（见下方选向规则）。
        let base = ocrBakeOrientation(image)
        let trials = autoOrient
            ? await orientationTrials(base: base)
            : [ocrOrientationTrial(angle: 0, lines: [],
                                   imageSize: base.size)]

        // 选向：最佳方向只需以小边距胜过 0° 即旋转。旧规则要求 0° 有字时最佳分
        // ≥ 0°分×1.15+2，横拍证件在 0° 也能认出不少字（字符分不低），导致不转正。
        // 新打分含行宽高比几何项：正向文字行宽≫高、侧转行高≫宽，几何分差足够大，
        // 正图的其他方向分远低于 0°，小边距不会误转；边距只防稀疏文本的噪声翻转。
        let zero = trials.first { $0.angle == 0 } ?? trials[0]
        var best = zero
        let margin = max(2.0, abs(zero.score) * 0.01)
        for trial in trials where trial.angle != 0 {
            let keywordWin = trial.keywordHits > zero.keywordHits
                && trial.score > zero.score
            if trial.score > best.score,
               trial.score > zero.score + margin || keywordWin {
                best = trial
            }
        }

        // 保存图始终为转正后的全尺寸图（0° 时即 EXIF 烘焙图），不存缩小/增强图。
        // 180° 校验驱动重认采用时 corrected 再转 180°（见下方），故为 var。
        var corrected = best.angle == 0
            ? base : ocrRotateClockwise(base, degrees: best.angle)

        // 双路精认：原图 + 增强图（长边≤2000/灰度/对比度1.4/3×3锐化，spec §5）；
        // 第三路关语言纠正补号码类字段，
        // 语言纠正会把号码串「纠」成词，关掉后数字更原样。
        let ocrInput = ocrDownscaled(corrected, maxLongEdge: 2800)
        let enhanced = ocrEnhancedImage(ocrInput)
        var passImages: [UIImage] = [ocrInput]
        var passCorrection: [Bool] = [true]
        if let enhanced = enhanced {
            passImages.append(enhanced)
            passCorrection.append(true)
        }
        passImages.append(enhanced ?? ocrInput)
        passCorrection.append(false)

        let passResults = await withTaskGroup(of: OCRPassResult.self) { group in
            for (index, passImage) in passImages.enumerated() {
                let correction = passCorrection[index]
                group.addTask {
                    let lines = await ocrRecognizeLines(
                        passImage, usesLanguageCorrection: correction,
                        minimumTextHeight: 0.012)
                    return OCRPassResult(index: index, lines: lines)
                }
            }
            var collected: [OCRPassResult] = []
            for await result in group { collected.append(result) }
            return collected.sorted { $0.index < $1.index }
        }
        // 各路行保留 Vision 置信度：卡号纠错预算分层与识别原文逐行标注都要用
        let passLines: [[OCRLine]] = passResults.map { result in
            result.lines.compactMap { line in
                let text = ocrNormalizeLine(line.text)
                guard !text.isEmpty else { return nil }
                var normalized = line
                normalized.text = text
                return normalized
            }
        }
        let originalLines = passLines.first ?? []
        let enhancedLines = enhanced != nil && passLines.count > 1
            ? passLines[1] : []
        let noCorrectionLines = passLines.last ?? []
        var mergedLines = ocrMergedLines(originalLines, enhancedLines)

        let hint = hintTypeId?.trimmingCharacters(in: .whitespaces)
        var typeId = (hint != nil && !hint!.isEmpty)
            ? hint : ocrDetectType(lines: mergedLines)

        // 字段合并：各路分别解析后按 key 选最佳候选（校验通过 > 置信度 > 路序）；
        // EditView 侧多图再按置信度取优合并（手动改过 1.0 不覆盖）。
        // 合并文本再解析一路，补「标签在一路、值在另一路」的跨路缺口，优先级低于单路。
        let numberKeys: Set<String> = [
            "id_number", "license_number", "social_number", "passport_number",
            "card_number", "household_number", "policy_number", "plate_number",
            "security_code", "expiry_date", "valid_period", "insurance_period",
            "birth_date", "first_issue_date", "issue_date", "date", "number",
            "vehicle_class",
        ]
        var fieldPasses: [(lines: [OCRLine], allowedKeys: Set<String>?)] = [
            (originalLines, nil),
        ]
        if enhanced != nil { fieldPasses.append((enhancedLines, nil)) }
        fieldPasses.append((mergedLines, nil))
        fieldPasses.append((noCorrectionLines, numberKeys))
        var merged = ocrMergedFields(passes: fieldPasses, typeId: typeId)

        // 180° 校验驱动重认（spec §6.4 ocr_flow._parseWithUpsideDownRetry）：
        // 仅 bank_card 卡号 / id_card 身份证号已认出但校验失败时触发——倒置
        // 6/9 互换使 Luhn/校验码失败，是比方向分数可靠的信号。四方向试认
        // 已含 180°，此路是选向误判倒置图时的兜底。重认走普通识别不走增强，
        // 银行卡候选追加首认行（extraAttempts）；新关键号码存在且校验通过
        // 才采用（照片同步转正），否则保留原结果、原图不动。
        var upsideDownRetryAdopted = false
        let retryKey: String? = typeId == "id_card" ? "id_number"
            : (typeId == "bank_card" ? "card_number" : nil)
        if autoOrient, let retryKey = retryKey,
           let keyValue = merged.fields[retryKey],
           Validators.issue(typeId: typeId ?? "", key: retryKey,
                            value: keyValue) != nil {
            let flipped = ocrRotateClockwise(corrected, degrees: 180)
            let flippedInput = ocrDownscaled(flipped, maxLongEdge: 2800)
            let flippedRaw = await ocrRecognizeLines(
                flippedInput, usesLanguageCorrection: true,
                minimumTextHeight: 0.012)
            let flippedLines: [OCRLine] = flippedRaw.compactMap { line in
                let text = ocrNormalizeLine(line.text)
                guard !text.isEmpty else { return nil }
                var normalized = line
                normalized.text = text
                return normalized
            }
            if !flippedLines.isEmpty {
                // 自动型重认后重新判型（spec §6.5），判不出沿用原类型
                let retryTypeId = (hint != nil && !hint!.isEmpty)
                    ? hint : (ocrDetectType(lines: flippedLines) ?? typeId)
                let retryMerged = ocrMergedFields(
                    passes: [(flippedLines, nil),
                             (mergedLines, ["card_number"])],
                    typeId: retryTypeId)
                let adoptedKey: String? = retryTypeId == "id_card"
                    ? "id_number"
                    : (retryTypeId == "bank_card" ? "card_number" : retryKey)
                if let adoptedKey = adoptedKey,
                   let adoptedValue = retryMerged.fields[adoptedKey],
                   Validators.issue(typeId: retryTypeId ?? "",
                                    key: adoptedKey,
                                    value: adoptedValue) == nil {
                    typeId = retryTypeId
                    merged = retryMerged
                    mergedLines = flippedLines
                    corrected = flipped
                    upsideDownRetryAdopted = true
                }
            }
        }

        let scoreText = trials.map { trial in
            "\(trial.angle)°=\(String(format: "%.0f", trial.score))"
                + "(字\(trial.charCount)/词\(trial.keywordHits)"
                + "/横\(String(format: "%.2f", trial.horizontalRatio)))"
        }.joined(separator: "，")
        // 识别原文照 spec §12：标题 + 合并后逐行 [原图|增强 置信度] + 方向行。
        // 第三路无纠正不在 Flutter 形态内，但其号码可能被采用，附在后面标明来源，
        // 免得核对时找不到字段出处。
        var debugLines: [String]
        if upsideDownRetryAdopted {
            debugLines = ["180° 重认后采用（原识别关键号码校验失败）"]
        } else if enhanced == nil {
            debugLines = ["增强失败，未做合并"]
        } else if originalLines.isEmpty && enhancedLines.isEmpty {
            debugLines = ["识别未成功（empty），未做增强合并"]
        } else {
            debugLines = ["合并后 \(mergedLines.count) 行"
                + "（原图 \(originalLines.count) 行，增强图 \(enhancedLines.count) 行）"]
        }
        if mergedLines.isEmpty {
            debugLines.append("（无识别行）")
        } else {
            debugLines += mergedLines.map {
                "[\($0.source == "enhanced" ? "增强" : "原图") "
                    + "\(String(format: "%.2f", $0.confidence))] \($0.text)"
            }
        }
        if !upsideDownRetryAdopted, !noCorrectionLines.isEmpty {
            debugLines += noCorrectionLines.map {
                "[无纠正 \(String(format: "%.2f", $0.confidence))] \($0.text)"
            }
        }
        if autoOrient {
            debugLines.append(
                "方向：旋转 \(best.angle)° 后识别（各方向得分 \(scoreText)）"
                    + (upsideDownRetryAdopted ? "，后经 180° 重认采用" : ""))
        } else {
            debugLines.append("方向：手动裁剪方向，未自动转正")
        }

        return OCRResult(
            typeId: typeId,
            fields: merged.fields,
            confidence: merged.confidence,
            rawText: mergedLines.map { $0.text }.joined(separator: "\n"),
            debugText: debugLines.joined(separator: "\n"),
            correctedImage: corrected)
    }

    /// 四方向试认（长边 1600 缩小图并行），供选向与进裁剪前调正共用。
    private static func orientationTrials(
        base: UIImage) async -> [OCROrientationTrial] {
        let trialBase = ocrDownscaled(base, maxLongEdge: 1600)
        return await withTaskGroup(of: OCROrientationTrial.self) { group in
            for angle in [0, 90, 180, 270] {
                group.addTask {
                    let rotated = angle == 0
                        ? trialBase : ocrRotateClockwise(trialBase, degrees: angle)
                    let lines = await ocrRecognizeLines(
                        rotated, usesLanguageCorrection: true,
                        minimumTextHeight: 0.012)
                    return ocrOrientationTrial(angle: angle, lines: lines,
                                               imageSize: rotated.size)
                }
            }
            var collected: [OCROrientationTrial] = []
            for await trial in group { collected.append(trial) }
            return collected.sorted { $0.angle < $1.angle }
        }
    }

    /// 按文字方向把照片调正（拍照/选图后、进裁剪前调用）：
    /// 横拍/竖拍/倒置都转到文字正向，裁剪页里看到的就是正图；
    /// 判不出方向时原样返回（EXIF 已烘焙）。
    static func autoOrientedImage(_ image: UIImage) async -> UIImage {
        let base = ocrBakeOrientation(image)
        let trials = await orientationTrials(base: base)
        let zero = trials.first { $0.angle == 0 } ?? trials[0]
        var best = zero
        let margin = max(2.0, abs(zero.score) * 0.01)
        for trial in trials where trial.angle != 0 {
            let keywordWin = trial.keywordHits > zero.keywordHits
                && trial.score > zero.score
            if trial.score > best.score,
               trial.score > zero.score + margin || keywordWin {
                best = trial
            }
        }
        guard best.angle != 0 else { return base }
        return ocrRotateClockwise(base, degrees: best.angle)
    }
}

/// 方向打分：字符×置信度 + 关键词命中 + 号码校验通过 + 行几何（宽高比）。
/// 几何项是横拍转正的关键：正向行 width≫height，log2(宽高比) 为正；
/// 侧转行 height≫width，该项为负且按字符数累加，与正向拉开大分差。
/// 180° 倒置几何与正向相同，靠关键词/校验/置信度区分（倒置认字少、词命中低）。
private func ocrOrientationTrial(angle: Int, lines: [OCRLine],
                                 imageSize: CGSize) -> OCROrientationTrial {
    let charCounts = lines.map { $0.text.filter { !$0.isWhitespace }.count }
    let charCount = charCounts.reduce(0, +)
    let avgConfidence = lines.isEmpty ? 0
        : lines.reduce(0.0) { $0 + $1.confidence } / Double(lines.count)
    let normalized = lines.map { ocrNormalizeLine($0.text) }
    let compact = normalized.joined().filter { !$0.isWhitespace }
    let upper = compact.uppercased()

    let keywords = [
        "公民身份号码", "居民身份证", "姓名", "性别", "民族", "出生", "住址",
        "签发机关", "签发单位", "有效期限", "护照", "出生地点", "签发地点",
        "驾驶证", "准驾车型", "初次领证", "银行", "银联", "信用卡", "储蓄卡",
        "借记卡", "贷记卡", "持卡人", "社会保障", "发卡机构", "户口", "户号",
        "户主", "户别", "保单", "保险", "被保险人",
    ]
    let keywordHits = keywords.filter { compact.contains($0) }.count
    let englishHits = ["PASSPORT", "VISA", "MASTERCARD", "UNIONPAY", "DEBIT",
                       "CREDIT", "VALID", "CHINA"]
        .filter { upper.contains($0) }.count

    var geometryScore = 0.0
    var horizontalChars = 0
    var classifiedChars = 0
    for (index, line) in lines.enumerated() {
        let chars = charCounts[index]
        guard chars > 0, line.height > 0.0001, line.width > 0.0001 else { continue }
        // 包围盒为归一化坐标：乘图片尺寸还原物理宽高比，
        // 否则横图正向行被压低、竖图侧转行被抬高，选向失真。
        let aspect = (line.width * Double(imageSize.width))
            / (line.height * Double(imageSize.height))
        geometryScore += Double(chars) * min(3.0, max(-2.5, log2(aspect)))
        if aspect > 1.3 {
            horizontalChars += chars
            classifiedChars += chars
        } else if aspect < 0.77 {
            classifiedChars += chars
        }
    }
    let horizontalRatio = classifiedChars == 0 ? 0
        : Double(horizontalChars) / Double(classifiedChars)

    var score = Double(charCount) * (0.35 + avgConfidence)
    score += geometryScore
    score += Double(keywordHits) * 12
    score += Double(englishHits) * 8

    let parser = OCRParser(lines: normalized,
                           lineConfidences: lines.map { $0.confidence })
    if let idHit = parser.findIdNumber(),
       Validators.issue(typeId: "id_card", key: "id_number", value: idHit.value) == nil {
        score += 60
    }
    if let cardHit = parser.findBankCardNumber(), ocrLuhnValid(cardHit.value) {
        score += 60
    }
    if let passportHit = parser.findPassportNumber(),
       Validators.issue(typeId: "passport", key: "passport_number",
                        value: passportHit.value) == nil {
        score += 35
    }
    if parser.findPeriod() != nil { score += 15 }

    return OCROrientationTrial(
        angle: angle, lines: lines, score: score, charCount: charCount,
        avgConfidence: avgConfidence, keywordHits: keywordHits,
        horizontalRatio: horizontalRatio)
}

/// 双路行合并照 spec §5 mergeOcrLines：原图行是底线一行不少；逐增强行找
/// 位置最近的原图行（包围盒中心欧氏距离 < 0.04 算同一位置，任一无盒时按
/// normalize 文字相等算距离 0、否则 ∞）；同位置且增强置信度 > 原图 + 0.05
/// 才替换（source 标 enhanced），否则丢弃；无同位置的新行置信度 ≥ 0.5 才补入。
/// 合并后按 §1.2 规则重排（minY 差 > 0.02 从上到下，否则 minX 从左到右）。
private func ocrMergedLines(_ primary: [OCRLine], _ secondary: [OCRLine]) -> [OCRLine] {
    var result = primary
    func distance(_ a: OCRLine, _ b: OCRLine) -> Double {
        if a.hasBox, b.hasBox {
            let dx = (a.minX + a.width / 2) - (b.minX + b.width / 2)
            let dy = (a.minY + a.height / 2) - (b.minY + b.height / 2)
            return (dx * dx + dy * dy).squareRoot()
        }
        return ocrNormalizeLine(a.text) == ocrNormalizeLine(b.text)
            ? 0 : Double.infinity
    }
    for line in secondary {
        var nearestIndex: Int?
        var nearestDistance = Double.infinity
        for index in primary.indices {
            let d = distance(line, primary[index])
            if d < nearestDistance {
                nearestDistance = d
                nearestIndex = index
            }
        }
        if let index = nearestIndex, nearestDistance < 0.04 {
            if line.confidence > result[index].confidence + 0.05 {
                var replaced = line
                replaced.source = "enhanced"
                result[index] = replaced
            }
        } else if line.confidence >= 0.5 {
            var inserted = line
            inserted.source = "enhanced"
            result.append(inserted)
        }
    }
    result.sort {
        if abs($0.minY - $1.minY) > 0.02 { return $0.minY > $1.minY }
        return $0.minX < $1.minX
    }
    return result
}

private struct OCRFieldCandidate {
    var value: String
    var confidence: Double
    var passIndex: Int
}

/// 多路字段合并：每 key 收集各路候选，校验通过优先、其次解析置信度、其次路序
/// （原图 > 增强 > 合并文本 > 无纠正）；地址互为前缀时取更长者。合并后做
/// 号码类字段按值去重与跨路推导补空。
private func ocrMergedFields(
    passes: [(lines: [OCRLine], allowedKeys: Set<String>?)],
    typeId: String?
) -> (fields: [String: String], confidence: [String: Double]) {
    var candidates: [String: [OCRFieldCandidate]] = [:]
    for (passIndex, pass) in passes.enumerated() {
        var parser = OCRParser(lines: pass.lines.map { $0.text },
                               lineConfidences: pass.lines.map { $0.confidence })
        parser.parse(typeId: typeId)
        for (key, value) in parser.fields {
            if let allowed = pass.allowedKeys, !allowed.contains(key) { continue }
            candidates[key, default: []].append(OCRFieldCandidate(
                value: value,
                confidence: parser.confidence[key] ?? 0,
                passIndex: passIndex))
        }
    }

    var fields: [String: String] = [:]
    var confidence: [String: Double] = [:]
    for (key, list) in candidates {
        func rank(_ candidate: OCRFieldCandidate) -> (Int, Double, Int) {
            let valid = Validators.issue(typeId: typeId ?? "", key: key,
                                         value: candidate.value) == nil ? 1 : 0
            let complete = (key == "valid_period" || key == "insurance_period")
                && candidate.value.contains("至") ? 1 : 0
            return (valid, candidate.confidence, complete)
        }
        let best = list.sorted { lhs, rhs in
            let lhsRank = rank(lhs)
            let rhsRank = rank(rhs)
            if lhsRank != rhsRank { return lhsRank > rhsRank }
            if key == "address", lhs.value != rhs.value,
               lhs.value.hasPrefix(rhs.value) || rhs.value.hasPrefix(lhs.value) {
                return lhs.value.count > rhs.value.count
            }
            return lhs.passIndex < rhs.passIndex
        }.first
        guard let best = best else { continue }
        fields[key] = best.value
        confidence[key] = best.confidence
    }

    // 号码类字段按值去重：同值（忽略空格/大小写）只留置信度高者，
    // 平局优先留更具体的类型号码键（通用 number 最后）。
    let numberFieldKeys = ["id_number", "passport_number", "license_number",
                           "card_number", "social_number", "household_number",
                           "policy_number", "number"]
    var keptByValue: [String: String] = [:]
    for key in numberFieldKeys {
        guard let value = fields[key] else { continue }
        let normalized = value.filter { !$0.isWhitespace }.uppercased()
        guard !normalized.isEmpty else { continue }
        if let kept = keptByValue[normalized] {
            if (confidence[key] ?? 0) > (confidence[kept] ?? 0) {
                fields.removeValue(forKey: kept)
                confidence.removeValue(forKey: kept)
                keptByValue[normalized] = key
            } else {
                fields.removeValue(forKey: key)
                confidence.removeValue(forKey: key)
            }
        } else {
            keptByValue[normalized] = key
        }
    }

    // 跨路推导补空：号码只在无纠正路认出时，卡组织/发卡银行/出生/性别仍可推导，
    // 置信度取号码字段置信度（BIN 路口径，spec §11）
    if typeId == "bank_card", let cardNumber = fields["card_number"] {
        let cardConf = confidence["card_number"] ?? 0
        if fields["card_scheme"] == nil,
           let scheme = cardSchemeFromBin(cardNumber) {
            fields["card_scheme"] = scheme
            confidence["card_scheme"] = cardConf
        }
        if fields["bank_name"] == nil,
           let bank = ocrBankBin6[String(cardNumber.prefix(6))] {
            fields["bank_name"] = bank
            confidence["bank_name"] = cardConf
        }
    }
    if typeId == "id_card" || typeId == "driver_license" {
        let numberKey = fields["id_number"] != nil ? "id_number" : "license_number"
        if let number = fields[numberKey] {
            let numberConf = confidence[numberKey] ?? 0
            if fields["birth_date"] == nil,
               let birth = ocrBirthDateFromId(number) {
                fields["birth_date"] = birth
                confidence["birth_date"] = numberConf
            }
            if fields["gender"] == nil, let gender = ocrGenderFromId(number) {
                fields["gender"] = gender
                confidence["gender"] = numberConf
            }
        }
    }
    return (fields, confidence)
}

/// 证件标签词表，供 Vision customWords 提升标签命中（仅语言纠正开启时生效）。
private let ocrCustomWords: [String] = {
    var words = ocrFieldLabels
    words += [
        "居民身份证", "中华人民共和国", "公安局", "有效起始日期", "准驾车型",
        "社会保障卡", "居民户口簿", "保险单", "被保险人", "投保人", "保险期间",
        "保险费", "车牌号", "持卡人", "安全码", "借记卡", "贷记卡", "信用卡",
        "储蓄卡", "银联", "万事达", "美国运通", "护照号码", "出生地点", "签发地点",
        "机动车驾驶证", "户口本", "户主姓名", "与户主关系", "发卡机构", "开户行",
        "有效期至", "初次领证日期", "姓名拼音", "中国工商银行", "中国农业银行",
        "中国建设银行", "中国银行", "招商银行", "中国邮政储蓄银行", "交通银行",
    ]
    var seen = Set<String>()
    return words.filter { seen.insert($0).inserted }
}()

/// Vision 单图识别：accurate + zh-Hans/en-US + customWords + 调小 minimumTextHeight
/// （默认 1/32 会漏身份证小字，如签发机关/有效期限）；行按上→下、同行左→右排序。
private func ocrRecognizeLines(_ image: UIImage,
                               usesLanguageCorrection: Bool,
                               minimumTextHeight: Float) async -> [OCRLine] {
    guard let cgImage = image.cgImage else { return [] }
    return await withCheckedContinuation { continuation in
        // perform 抛错时 completion 可能已回调，守卫防 continuation 重复 resume
        let resumeLock = NSLock()
        var resumed = false
        func resumeOnce(_ lines: [OCRLine]) {
            resumeLock.lock()
            let shouldResume = !resumed
            resumed = true
            resumeLock.unlock()
            if shouldResume { continuation.resume(returning: lines) }
        }
        let request = VNRecognizeTextRequest { request, _ in
            let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
            var lines: [OCRLine] = []
            for observation in observations {
                guard let candidate = observation.topCandidates(1).first else { continue }
                let text = candidate.string.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                let box = observation.boundingBox
                lines.append(OCRLine(
                    text: candidate.string,
                    // spec §1.1：置信度用 observation 级，不是 candidate 的
                    confidence: Double(observation.confidence),
                    minX: Double(box.minX), minY: Double(box.minY),
                    width: Double(box.width), height: Double(box.height)))
            }
            // 行排序照 spec §1.2：minY 差 > 0.02 从上到下，否则 minX 从左到右
            lines.sort {
                if abs($0.minY - $1.minY) > 0.02 { return $0.minY > $1.minY }
                return $0.minX < $1.minX
            }
            resumeOnce(lines)
        }
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = usesLanguageCorrection
        request.minimumTextHeight = minimumTextHeight
        if usesLanguageCorrection {
            request.customWords = ocrCustomWords
        }
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try handler.perform([request])
            } catch {
                resumeOnce([])
            }
        }
    }
}

/// 按像素长边缩小（OCR 输入用，不影响保存图）；已小于上限则原样返回。
private func ocrDownscaled(_ image: UIImage, maxLongEdge: CGFloat) -> UIImage {
    guard let cgImage = image.cgImage else { return image }
    let pixelWidth = CGFloat(cgImage.width)
    let pixelHeight = CGFloat(cgImage.height)
    let longEdge = max(pixelWidth, pixelHeight)
    guard longEdge > maxLongEdge, longEdge > 0 else { return image }
    let ratio = maxLongEdge / longEdge
    let newSize = CGSize(width: (pixelWidth * ratio).rounded(),
                         height: (pixelHeight * ratio).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = false
    return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
        image.draw(in: CGRect(origin: .zero, size: newSize))
    }
}

private let ocrCIContext = CIContext(options: [.useSoftwareRenderer: false])

/// 增强图照 spec §5 image_enhance：长边 > 2000 缩到 2000 → 转灰度 →
/// 对比度 ×1.4 → 3×3 锐化卷积 [0,-1,0,-1,5,-1,0,-1,0]（内存图等价实现，
/// 省去 Flutter 的 JPEG quality 90 落盘）。失败返回 nil（只跑原图路）。
/// 增强可能伤彩色卡面/浅色字，所以只作第二路按 §5 规则合并，不替代原图。
private func ocrEnhancedImage(_ image: UIImage) -> UIImage? {
    guard let cgImage = image.cgImage else { return nil }
    var ciImage = CIImage(cgImage: cgImage)
    let longEdge = max(ciImage.extent.width, ciImage.extent.height)
    if longEdge > 2000, let filter = CIFilter(name: "CILanczosScaleTransform") {
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(2000 / longEdge, forKey: "inputScale")
        filter.setValue(1.0, forKey: "inputAspectRatio")
        if let output = filter.outputImage { ciImage = output }
    }
    if let filter = CIFilter(name: "CIColorControls") {
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(0.0, forKey: "inputSaturation")
        filter.setValue(0.0, forKey: "inputBrightness")
        filter.setValue(1.4, forKey: "inputContrast")
        if let output = filter.outputImage { ciImage = output }
    }
    if let filter = CIFilter(name: "CIConvolution3X3") {
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(
            CIVector(values: [0, -1, 0, -1, 5, -1, 0, -1, 0], count: 9),
            forKey: "inputWeights")
        filter.setValue(0.0, forKey: "inputBias")
        if let output = filter.outputImage { ciImage = output }
    }
    let extent = ciImage.extent.integral
    guard extent.width > 0, extent.height > 0,
          let output = ocrCIContext.createCGImage(ciImage, from: extent)
    else { return nil }
    return UIImage(cgImage: output, scale: 1, orientation: .up)
}

/// 把 EXIF 方向烘焙进像素（得到 .up 图片），后续四方向试认只看像素。
/// image.size 已按 orientation 交换宽高，draw(in:) 按 orientation 绘制，
/// 故 renderer 尺寸用 image.size 正确，不会二次旋转。
private func ocrBakeOrientation(_ image: UIImage) -> UIImage {
    guard image.imageOrientation != .up else { return image }
    let format = UIGraphicsImageRendererFormat()
    format.scale = image.scale
    format.opaque = false
    return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
        image.draw(in: CGRect(origin: .zero, size: image.size))
    }
}

/// UIGraphics 顺时针旋转 90/180/270（不用 CIImage.oriented）。
/// 四方向都试认且保存的正是试认胜出的那张图，旋转方向命名不影响转正正确性。
private func ocrRotateClockwise(_ image: UIImage, degrees: Int) -> UIImage {
    let swap = degrees == 90 || degrees == 270
    let newSize = swap
        ? CGSize(width: image.size.height, height: image.size.width)
        : image.size
    let format = UIGraphicsImageRendererFormat()
    format.scale = image.scale
    format.opaque = false
    return UIGraphicsImageRenderer(size: newSize, format: format).image { context in
        let cgContext = context.cgContext
        cgContext.translateBy(x: newSize.width / 2, y: newSize.height / 2)
        cgContext.rotate(by: CGFloat(degrees) * CGFloat.pi / 180)
        image.draw(in: CGRect(x: -image.size.width / 2, y: -image.size.height / 2,
                              width: image.size.width, height: image.size.height))
    }
}
