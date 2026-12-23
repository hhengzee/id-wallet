// OCR.swift — 证件夹夹 SwiftUI 完整版：Vision 识别 + 方向判定 + 类型判定 + 字段解析 + 校验
// 规格来源：swiftui-full-spec/spec-ocr.md、spec-data-backup.md §2（字段 key 与 Schemas 一致）
// 约定：认不到留空不编造；period 单字段存「yyyy-MM-dd 至 yyyy-MM-dd」或「长期」；
//       置信度分档：标签/正则命中 0.9、推导 0.85、兜底 0.55（纠错卡号 0.8）。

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
    return halfWidth.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
}

private let ocrFieldLabels: [String] = [
    "公民身份号码", "社会保障号码", "初次领证日期", "与户主的关系", "与户主关系",
    "出生日期", "签发机关", "发证机关", "签发地点", "出生地点", "有效期限", "有效期至",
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
    let compact: String          // 全文去空白拼接（跨行匹配）
    let upperCompact: String
    var fields: [String: String] = [:]
    var confidence: [String: Double] = [:]

    init(lines: [String]) {
        self.lines = lines
        self.compact = lines.joined().filter { !$0.isWhitespace }
        self.upperCompact = compact.uppercased()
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

    func valueAfterLabel(_ labels: [String], conf: Double = 0.9) -> OCRHit? {
        guard let hit = rawAfterLabel(labels) else { return nil }
        let value = ocrCleanFieldValue(hit.value)
        return value.isEmpty ? nil : OCRHit(value: value, confidence: conf)
    }

    func firstMatchInLines(_ pattern: String, conf: Double = 0.9,
                           caseInsensitive: Bool = false) -> OCRHit? {
        for line in lines {
            if let groups = ocrRegexGroups(pattern, in: line,
                                           caseInsensitive: caseInsensitive).first {
                return OCRHit(value: groups[0], confidence: conf)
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
                return OCRHit(value: date, confidence: 0.9)
            }
            for label in labels {
                guard let range = compact.range(of: label) else { continue }
                let tail = String(compact[range.upperBound...].prefix(48))
                if let date = extractDates(tail).first {
                    return OCRHit(value: date, confidence: 0.85)
                }
            }
            return nil
        }
        for line in lines {
            if let date = extractDates(line).first {
                return OCRHit(value: date, confidence: 0.55)
            }
        }
        if let date = extractDates(compact).first {
            return OCRHit(value: date, confidence: 0.55)
        }
        return nil
    }

    /// 找有效期限：日期—日期 / 日期—长期 / 有效期限标签值 / 单独「长期」。
    func findPeriod() -> OCRHit? {
        let pattern = ocrDatePattern + "\\s*(?:-|—|–|至|~)\\s*(?:"
            + ocrDatePattern + "|长期)"
        for text in lines + [compact] {
            guard let groups = ocrRegexGroups(pattern, in: text).first,
                  let start = isoFromGroups(groups, offset: 1) else { continue }
            if groups[0].contains("长期") {
                return OCRHit(value: "\(start) 至 长期", confidence: 0.9)
            }
            if let end = isoFromGroups(groups, offset: 4) {
                return OCRHit(value: "\(start) 至 \(end)", confidence: 0.9)
            }
        }
        if let hit = rawAfterLabel(["有效期限", "有效期"]) {
            if hit.value.contains("长期") {
                let dates = extractDates(hit.value)
                if let start = dates.first {
                    return OCRHit(value: "\(start) 至 长期", confidence: 0.9)
                }
                return OCRHit(value: "长期", confidence: 0.9)
            }
            let dates = extractDates(hit.value)
            if dates.count >= 2 {
                return OCRHit(value: "\(dates[0]) 至 \(dates[1])", confidence: 0.9)
            }
            if let single = dates.first {
                return OCRHit(value: single, confidence: 0.85)
            }
        }
        for line in lines where line.contains("长期") && line.count <= 24 {
            return OCRHit(value: "长期", confidence: 0.55)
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
            return OCRHit(value: name, confidence: 0.9)
        }
        for label in labels {
            guard let range = compact.range(of: label) else { continue }
            let tail = String(compact[range.upperBound...].prefix(12))
            if let name = nameFromText(tail) {
                return OCRHit(value: name, confidence: 0.85)
            }
        }
        for (index, line) in lines.enumerated() {
            let isLabelOnly = labels.contains { label in
                line == label || (line.hasPrefix(label)
                    && ocrCleanFieldValue(String(line.dropFirst(label.count))).isEmpty)
            }
            if isLabelOnly {
                for next in lines.dropFirst(index + 1).prefix(2) {
                    if let name = bareName(next) {
                        return OCRHit(value: name, confidence: 0.85)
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
                return OCRHit(value: name, confidence: 0.55)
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
            return OCRHit(value: groups[0], confidence: 0.9)
        }
        if let groups = ocrRegexGroups("性别\\s*[男女]", in: compact).first,
           let gender = groups[0].last {
            return OCRHit(value: String(gender), confidence: 0.85)
        }
        // 护照英文 Sex/M/F 兜底
        for line in lines where line.lowercased().contains("sex") {
            if let groups = ocrRegexGroups("\\b([MF])\\b", in: line.uppercased()).first {
                return OCRHit(value: groups[1] == "M" ? "男" : "女", confidence: 0.55)
            }
        }
        return nil
    }

    func findEthnicity() -> OCRHit? {
        guard let hit = rawAfterLabel(["民族"]),
              let groups = ocrRegexGroups("^[\\u4e00-\\u9fa5]{1,4}",
                                          in: hit.value.filter { !$0.isWhitespace }).first
        else { return nil }
        var value = groups[0]
        if value.count >= 2, value.hasSuffix("族") { value = String(value.dropLast()) }
        return OCRHit(value: value, confidence: 0.9)
    }

    func findAuthority(labels: [String]) -> OCRHit? {
        guard let hit = rawAfterLabel(labels) else { return nil }
        var value = ocrCutAtLabels(hit.value,
                                   ["有效期限", "有效期", "签发日期", "发卡日期", "出生"])
        value = ocrCleanFieldValue(value)
        return value.isEmpty ? nil : OCRHit(value: value, confidence: 0.9)
    }

    func findPlace(labels: [String]) -> OCRHit? {
        guard let hit = rawAfterLabel(labels) else { return nil }
        var value = ocrCutAtLabels(hit.value,
                                   ["签发地点", "签发地", "出生地点", "出生地",
                                    "有效期", "签发日期", "出生日期"])
        value = ocrCleanFieldValue(value)
        return value.isEmpty ? nil : OCRHit(value: value, confidence: 0.9)
    }

    // 住址：标签行余文 + 向后续行（最多 3 行、总长 80、遇下一字段标签/号码行停），删全部空白
    func findAddress() -> OCRHit? {
        for label in ["现住址", "住址", "地址"] {
            guard let hit = rawAfterLabel([label]) else { continue }
            var value = ocrCutAtLabels(hit.value,
                                       ["签发机关", "发证机关", "有效期限", "公民身份号码"])
                .filter { !$0.isWhitespace }
            var continued = 0
            var index = hit.lineIndex + 1
            while continued < 3, index < lines.count, value.count < 80 {
                let next = lines[index]
                let noSpace = next.filter { !$0.isWhitespace }
                if noSpace.isEmpty { break }
                if ocrFieldLabels.contains(where: { noSpace.hasPrefix($0) }) { break }
                if ocrMatchesEntirely("^\\d{15,}$", noSpace) { break }
                guard let first = noSpace.first,
                      first.isNumber || ocrMatchesEntirely("^[\\u4e00-\\u9fa5]$", String(first))
                else { break }
                value += noSpace
                continued += 1
                index += 1
            }
            if value.count > 80 { value = String(value.prefix(80)) }
            if !value.isEmpty { return OCRHit(value: value, confidence: 0.9) }
        }
        return nil
    }

    func findIdNumber() -> OCRHit? {
        let pattern = "(?<!\\d)(\\d{17}[\\dXx])(?![\\dXx])|(?<!\\d)(\\d{15})(?!\\d)"
        for text in lines + [compact] {
            guard let groups = ocrRegexGroups(pattern, in: text).first else { continue }
            let value = groups[1].isEmpty ? groups[2] : groups[1]
            if !value.isEmpty {
                return OCRHit(value: value.uppercased(), confidence: 0.9)
            }
        }
        return nil
    }

    func findPassportNumber() -> OCRHit? {
        let pattern = "(?<![A-Z0-9])([A-Z]{1,2}\\d{7,8})(?![A-Z0-9])"
        for text in lines.map({ $0.uppercased() }) + [upperCompact] {
            if let groups = ocrRegexGroups(pattern, in: text).first {
                return OCRHit(value: groups[1], confidence: 0.9)
            }
        }
        return nil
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

private func ocrCardCandidate(_ raw: String, baseConfidence: Double) -> OCRCardCandidate? {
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
    guard corrections <= 3 else { return nil }
    let luhn = ocrLuhnValid(corrected)
    if corrections > 0 && !luhn { return nil }   // 纠错串必须过 Luhn 才产出
    let knownBin = cardSchemeFromBin(corrected) != nil
    let tier = knownBin && luhn ? 0 : (luhn ? 1 : (knownBin ? 2 : 3))
    let conf = corrections > 0 ? 0.8 : (tier <= 1 ? baseConfidence : 0.55)
    return OCRCardCandidate(value: corrected, confidence: conf, tier: tier)
}

extension OCRParser {
    var hasBankCardContext: Bool {
        let words = ["银行", "银联", "万事达", "美国运通", "大来", "借记卡", "贷记卡",
                     "信用卡", "储蓄卡"]
        if words.contains(where: { compact.contains($0) }) { return true }
        let english = ["VISA", "MASTERCARD", "UNIONPAY", "JCB", "AMEX", "DISCOVER",
                       "DINERS", "DEBIT", "CREDIT"]
        return english.contains { upperCompact.contains($0) }
    }

    func bankCardCandidates() -> [OCRCardCandidate] {
        var candidates: [OCRCardCandidate] = []
        let strippedLines = lines.map { $0.filter { !$0.isWhitespace && $0 != "-" } }
        // 单行：纯数字串与易混字母串
        for line in strippedLines {
            for groups in ocrRegexGroups("(?<!\\d)\\d{16,19}(?!\\d)", in: line) {
                if let candidate = ocrCardCandidate(groups[0], baseConfidence: 0.9) {
                    candidates.append(candidate)
                }
            }
            let pattern = "(?<![0-9A-Za-z])[\(ocrConfusionCharset)]{16,19}(?![0-9A-Za-z])"
            for groups in ocrRegexGroups(pattern, in: line)
            where groups[0].contains(where: { !$0.isNumber }) {
                let digitCount = groups[0].filter { $0.isNumber }.count
                guard digitCount >= 12,
                      let candidate = ocrCardCandidate(groups[0], baseConfidence: 0.9)
                else { continue }
                candidates.append(candidate)
            }
        }
        // 相邻多行分组拼接（2–5 行纯片段，非末段 4/8/12 位）
        let fragmentPattern = "^[\(ocrConfusionCharset)]+$"
        for start in strippedLines.indices {
            var joined = ""
            for end in start..<min(start + 5, strippedLines.count) {
                let fragment = strippedLines[end]
                guard ocrMatchesEntirely(fragmentPattern, fragment) else { break }
                if end > start, ![4, 8, 12].contains(strippedLines[end - 1].count) { break }
                joined += fragment
                if end > start, [16, 18, 19].contains(joined.count),
                   let candidate = ocrCardCandidate(joined, baseConfidence: 0.85) {
                    candidates.append(candidate)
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

private func ocrDetectType(lines: [String]) -> String? {
    let parser = OCRParser(lines: lines)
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
    where line.contains("有效") || line.uppercased().contains("VALID") {
        let window = line + " " + (index + 1 < lines.count ? lines[index + 1] : "")
        if !ocrRegexGroups("\\b(0[1-9]|1[0-2])[/\\-](\\d{2})\\b", in: window).isEmpty {
            hasMonthYearExpiry = true
        }
    }
    let hasMrz = lines.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("P<CHN") }

    var scores: [String: Int] = [:]
    var idScore = 0
    if hasValidId { idScore += 50 }
    if has("公民身份号码") { idScore += 20 }
    if has("民族") { idScore += 10 }
    if has("住址") && has("签发机关") { idScore += 10 }
    if has("有效期限") { idScore += 5 }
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

    /// 身份证号推导出生/性别（仅缺失时填，置信度 0.85；已有识别值不覆盖、只靠校验标橙）
    mutating func deriveFromIdNumber(_ idHit: OCRHit?) {
        guard let idHit = idHit else { return }
        if fields["birth_date"] == nil, let birth = ocrBirthDateFromId(idHit.value) {
            setValue("birth_date", birth, 0.85)
        }
        if fields["gender"] == nil, let gender = ocrGenderFromId(idHit.value) {
            setValue("gender", gender, 0.85)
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
        set("authority", findAuthority(labels: ["签发机关"]))
        set("valid_period", findPeriod())
    }

    mutating func parsePassport() {
        set("name", findName(labels: ["姓名", "Name"]))
        // 姓名拼音：整行大写字母+空格，排除 CHINA/PASSPORT 等卡面词
        for line in lines {
            let upperLine = line.uppercased()
            guard ocrMatchesEntirely("^[A-Z][A-Z\\s]{3,}$", upperLine),
                  !upperLine.contains("CHINA"), !upperLine.contains("PASSPORT"),
                  !upperLine.contains("REPUBLIC") else { continue }
            setValue("name_pinyin", upperLine, 0.85)
            break
        }
        set("passport_number", findPassportNumber())
        set("gender", findGender())
        set("birth_date", findDate(afterLabels: ["出生日期", "出生"]) ?? findDate())
        set("birth_place", findPlace(labels: ["出生地点", "出生地", "Place of birth"]))
        set("issue_place", findPlace(labels: ["签发地点", "签发地", "Place of issue"]))
        let start = findDate(afterLabels: ["签发日期"])
        let end = findDate(afterLabels: ["有效期至", "有效期"])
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
            setValue("vehicle_class", groups[0], 0.9)
        } else if let groups = ocrRegexGroups("准驾车型([A-Z][0-9]?)", in: upperCompact).first {
            setValue("vehicle_class", groups[1], 0.85)
        }
        set("first_issue_date", findDate(afterLabels: ["初次领证日期", "初次领证"]))
        set("valid_period", findPeriod())
        set("authority", findAuthority(labels: ["签发机关", "发证机关"]))
    }

    mutating func parseBankCard() {
        let cardHit = findBankCardNumber()
        set("card_number", cardHit)

        // 卡组织：BIN 优先，对不上看卡面文字
        if let cardHit = cardHit, let scheme = cardSchemeFromBin(cardHit.value) {
            setValue("card_scheme", scheme, 0.85)
        } else {
            let schemeWords: [(String, String)] = [
                ("银联", "银联"), ("UNIONPAY", "银联"), ("VISA", "Visa"),
                ("MASTERCARD", "万事达"), ("万事达", "万事达"), ("JCB", "JCB"),
                ("AMERICAN EXPRESS", "美国运通"), ("AMEX", "美国运通"),
                ("美国运通", "美国运通"), ("DISCOVER", "Discover"),
                ("DINERS", "大来"), ("大来", "大来"),
            ]
            outer: for line in lines {
                let upperLine = line.uppercased()
                for (word, scheme) in schemeWords
                where upperLine.contains(word) || line.contains(word) {
                    setValue("card_scheme", scheme, 0.9)
                    break outer
                }
            }
        }

        // 卡类：只看卡面文字，不猜
        for line in lines {
            let upperLine = line.uppercased()
            if line.contains("借记卡") || line.contains("储蓄卡")
                || upperLine.contains("DEBIT") {
                setValue("card_type", "储蓄卡", 0.9)
                break
            }
            if line.contains("贷记卡") || line.contains("信用卡")
                || upperLine.contains("CREDIT") {
                setValue("card_type", "信用卡", 0.9)
                break
            }
        }

        // 发卡银行：全称 → 短名映射 → BIN 前 6 位
        var bankName: String?
        for name in ocrBankFullNames where compact.contains(name) {
            bankName = name
            break
        }
        if bankName == nil {
            for (short, full) in ocrBankShortNames where compact.contains(short) {
                bankName = full
                break
            }
        }
        if let bankName = bankName {
            setValue("bank_name", bankName, 0.9)
        } else if let cardHit = cardHit,
                  let name = ocrBankBin6[String(cardHit.value.prefix(6))] {
            setValue("bank_name", name, 0.85)
        }

        // 有效期 MM/YY（或含「有效」行的 yyyy年M月 → MM/YY）
        for line in lines {
            if let groups = ocrRegexGroups("\\b(0[1-9]|1[0-2])[/\\-](\\d{2})\\b",
                                           in: line).first {
                setValue("expiry_date", "\(groups[1])/\(groups[2])", 0.9)
                break
            }
            if line.contains("有效"),
               let groups = ocrRegexGroups("(\\d{4})年(\\d{1,2})月", in: line).first,
               let year = Int(groups[1]), let month = Int(groups[2]),
               (1...12).contains(month) {
                setValue("expiry_date",
                         String(format: "%02d/%02d", month, year % 100), 0.85)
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
                    return OCRHit(value: last[1], confidence: 0.9)
                }
            }
        }
        // 无标签兜底仅在没认出卡号时启用，防正面 3 位数误认
        guard allowUnlabeled else { return nil }
        for line in lines {
            let stripped = line.filter { !$0.isWhitespace && $0 != "-" }
            if ocrMatchesEntirely("^\\d{7}$", stripped) {
                return OCRHit(value: String(stripped.suffix(3)), confidence: 0.55)
            }
        }
        for line in lines {
            let stripped = line.filter { !$0.isWhitespace && $0 != "-" }
            if ocrMatchesEntirely("^\\d{3}$", stripped) {
                return OCRHit(value: stripped, confidence: 0.55)
            }
        }
        return nil
    }

    func findHolderName() -> OCRHit? {
        if let hit = rawAfterLabel(["持卡人"]) {
            if let name = nameFromText(hit.value) {
                return OCRHit(value: name, confidence: 0.9)
            }
            let pinyin = hit.value.uppercased()
                .trimmingCharacters(in: .whitespaces)
            if ocrMatchesEntirely("^[A-Z][A-Z\\s]{1,19}$", pinyin) {
                return OCRHit(value: pinyin, confidence: 0.9)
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
        for line in lines {
            let upperLine = line.uppercased().trimmingCharacters(in: .whitespaces)
            guard ocrMatchesEntirely("^[A-Z]+ [A-Z\\s]{2,}$", upperLine) else { continue }
            let noSpace = upperLine.filter { !$0.isWhitespace }
            if abbreviations.contains(noSpace) { continue }
            let words = upperLine.split(whereSeparator: { !$0.isLetter }).map(String.init)
            if words.contains(where: { labelWords.contains($0) }) { continue }
            if Validators.issue(typeId: "bank_card", key: "holder_name",
                                value: upperLine) == nil {
                return OCRHit(value: upperLine, confidence: 0.85)
            }
        }
        return nil
    }

    mutating func parseSocialSecurity() {
        set("name", findName())
        set("social_number", findIdNumber())
        set("authority", findAuthority(labels: ["发卡机构", "发卡单位", "签发机关"]))

        var start: OCRHit?
        var end: OCRHit?
        if let hit = rawAfterLabel(["有效期限", "有效期"]) {
            // 年月区间：起始月 1 日 — 截止月最后一天
            if let groups = ocrRegexGroups(
                "(\\d{4})年(\\d{1,2})月\\s*(?:至|-|—|~)\\s*(\\d{4})年(\\d{1,2})月",
                in: hit.value).first,
               let startYear = Int(groups[1]), let startMonth = Int(groups[2]),
               let endYear = Int(groups[3]), let endMonth = Int(groups[4]),
               (1...12).contains(startMonth), (1...12).contains(endMonth) {
                start = OCRHit(value: ocrIsoDate(startYear, startMonth, 1), confidence: 0.9)
                end = OCRHit(value: ocrIsoDate(endYear, endMonth,
                                               ocrDaysInMonth(year: endYear, month: endMonth)),
                             confidence: 0.9)
            } else if let groups = ocrRegexGroups("(\\d{4})年(\\d{1,2})月",
                                                  in: hit.value).first,
                      let year = Int(groups[1]), let month = Int(groups[2]),
                      (1...12).contains(month) {
                end = OCRHit(value: ocrIsoDate(year, month,
                                               ocrDaysInMonth(year: year, month: month)),
                             confidence: 0.9)
            } else if let date = extractDates(hit.value).first {
                end = OCRHit(value: date, confidence: 0.9)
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
            householdNumber = OCRHit(value: groups[1], confidence: 0.9)
        }
        set("household_number", householdNumber)
        var holder = findName(labels: ["户主姓名", "户主"])
        if holder == nil, householdNumber != nil {
            holder = findName(labels: ["姓名"])
        }
        set("holder_name", holder)
        set("address", findAddress())
        set("authority", findAuthority(labels: ["签发机关", "发证机关"]))
        set("issue_date", findDate(afterLabels: ["签发日期"]))
        if let hit = rawAfterLabel(["户别"]),
           let groups = ocrRegexGroups("^[\\u4e00-\\u9fa5]{2,10}户?",
                                       in: hit.value.filter { !$0.isWhitespace }).first {
            setValue("household_type", groups[0], 0.9)
        }
        // 成员姓名仅内页（无户号）产出，首页不填成员
        if householdNumber == nil {
            set("member_name", findName(labels: ["姓名"]))
        }
        if let hit = rawAfterLabel(["与户主关系", "与户主的关系"]),
           let groups = ocrRegexGroups("^[\\u4e00-\\u9fa5]{1,6}",
                                       in: hit.value.filter { !$0.isWhitespace }).first {
            setValue("member_relation", groups[0], 0.9)
        }
    }

    mutating func parseInsurance() {
        let clauseWords = ["鉴于", "提出投保申请", "承担赔偿责任", "责任免除",
                           "被保险人义务", "赔偿处理", "通用条款"]
        func isClause(_ line: String) -> Bool {
            clauseWords.contains { line.contains($0) }
        }

        // 保单名称：标签优先，否则标题行（≤40 字、含「保险单」、以保险单/（电子保单）结尾）
        if let hit = valueAfterLabel(["保单名称", "保险单名称", "产品名称",
                                      "险种名称", "保险名称"]) {
            set("policy_name", hit)
        } else {
            for line in lines where line.count <= 40 && line.contains("保险单")
                && !line.contains("条款") && !line.contains("合同") && !isClause(line) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasSuffix("保险单") || trimmed.hasSuffix("（电子保单）")
                    || trimmed.hasSuffix("(电子保单)") {
                    setValue("policy_name",
                             trimmed.replacingOccurrences(of: "(电子保单)",
                                                          with: "（电子保单）"), 0.85)
                    break
                }
            }
        }

        // 保单号：标签后纯数字长串优先，字母数字串兜底
        if let hit = rawAfterLabel(["保险单号", "保单号"]) {
            let noSpace = hit.value.filter { !$0.isWhitespace }
            if let groups = ocrRegexGroups("(?<!\\d)(\\d{10,})(?!\\d)",
                                           in: noSpace).first {
                setValue("policy_number", groups[1], 0.9)
            } else if let groups = ocrRegexGroups("[A-Za-z0-9]{10,}",
                                                  in: noSpace).first {
                setValue("policy_number", groups[0], 0.55)
            }
        }

        // 保险方：标签 → 公司名称字段 → 公司名正则兜底（条款行不作候选）
        var insurer: OCRHit?
        if let hit = rawAfterLabel(["保险公司", "承保公司", "保险方"]),
           !isClause(hit.value) {
            let value = ocrCleanFieldValue(
                ocrCutAtLabels(hit.value, ["证件号码", "联系方式", "公司地址", "客服", "电话"]))
            if value.contains("保险") { insurer = OCRHit(value: value, confidence: 0.9) }
        }
        if insurer == nil, let hit = rawAfterLabel(["公司名称"]), !isClause(hit.value) {
            let value = ocrCleanFieldValue(
                ocrCutAtLabels(hit.value, ["证件号码", "联系方式", "公司地址", "客服", "电话"]))
            if value.contains("保险") { insurer = OCRHit(value: value, confidence: 0.85) }
        }
        if insurer == nil {
            let pattern = "[\\u4e00-\\u9fa5]{2,}保险[\\u4e00-\\u9fa5]{0,12}"
                + "(?:股份有限公司|有限公司|分公司|支公司)"
            if let groups = ocrRegexGroups(pattern, in: compact).first {
                var value = groups[0]
                for prefix in ["被保险人", "保险人"] where value.hasPrefix(prefix) {
                    value = String(value.dropFirst(prefix.count))
                }
                if value.count >= 4 {
                    insurer = OCRHit(value: value, confidence: 0.55)
                }
            }
        }
        set("insurer", insurer)

        // 被保险方：同行余文首段 → 其后 3 行裸姓名/姓名子标签
        set("insured", findInsured(isClause: isClause))

        // 保险期：标签值两日期 → findPeriod → 跨行「日期…至…日期/长期」
        var period: OCRHit?
        if let hit = rawAfterLabel(["保险期间", "保险期限", "保险期", "保险有效期"]) {
            let dates = extractDates(hit.value)
            if dates.count >= 2 {
                period = OCRHit(value: "\(dates[0]) 至 \(dates[1])", confidence: 0.9)
            } else if hit.value.contains("长期"), let start = dates.first {
                period = OCRHit(value: "\(start) 至 长期", confidence: 0.9)
            } else if let single = dates.first {
                period = OCRHit(value: single, confidence: 0.85)
            }
        }
        if period == nil { period = findPeriod() }
        if period == nil {
            let pattern = ocrDatePattern + "(?:\\d{1,2}时\\d{1,2}分)?[^0-9]{0,16}?至"
                + "[^0-9]{0,10}?(?:" + ocrDatePattern + "|长期)"
            if let groups = ocrRegexGroups(pattern, in: compact).first,
               let start = isoFromGroups(groups, offset: 1) {
                if groups[0].contains("长期") {
                    period = OCRHit(value: "\(start) 至 长期", confidence: 0.85)
                } else if let end = isoFromGroups(groups, offset: 4) {
                    period = OCRHit(value: "\(start) 至 \(end)", confidence: 0.85)
                }
            }
        }
        set("insurance_period", period)

        set("premium", findPremium(isClause: isClause))

        // 车牌仅车险产出（全文含车险关键词或有车牌标签）
        let vehicleWords = ["交强险", "商业险", "机动车", "车牌", "号牌号码",
                            "车架号", "发动机号", "车辆识别代号"]
        if vehicleWords.contains(where: { compact.contains($0) })
            || upperCompact.contains("VIN") {
            let platePattern = "[\\u4e00-\\u9fa5][A-Z][A-Z0-9]{5,6}"
            if let hit = rawAfterLabel(["车牌号", "车牌", "号牌号码"]),
               let groups = ocrRegexGroups(platePattern,
                                           in: hit.value.filter { !$0.isWhitespace }
                                               .uppercased()).first {
                setValue("plate_number", groups[0], 0.9)
            } else if let groups = ocrRegexGroups(platePattern, in: upperCompact).first {
                setValue("plate_number", groups[0], 0.55)
            }
        }
    }

    func findInsured(isClause: (String) -> Bool) -> OCRHit? {
        let guardWords: Set<String> = [
            "住所", "电话", "传真", "邮编", "邮政编码", "联系方式", "证件类型", "证件号码",
            "姓名", "名称", "性别", "民族", "出生日期", "车主", "行驶证车主", "被保险人",
            "被保险方", "投保人", "保险人", "号牌号码", "车牌号", "车牌", "发动机号",
            "保险费", "保险金额", "公司名称", "公司地址", "条款名称", "条款", "保险条款",
        ]
        func looksLikeInsured(_ raw: String) -> String? {
            var value = ocrCutAtLabels(raw, ["证件号码", "证件类型", "住所", "电话",
                                             "联系方式", "邮政编码", "保险费", "保险金额"])
            value = ocrCleanFieldValue(value)
            for prefix in ["姓名/名称", "姓名", "名称"] where value.hasPrefix(prefix) {
                value = ocrCleanFieldValue(String(value.dropFirst(prefix.count)))
            }
            let firstToken = value.split(whereSeparator: { $0.isWhitespace }).first
                .map(String.init) ?? ""
            let noSpace = firstToken.filter { !$0.isWhitespace }
            guard noSpace.count >= 2, !guardWords.contains(noSpace),
                  !isClause(noSpace) else { return nil }
            let labelWords = ["条款", "名称", "保险", "保单", "合同", "责任", "保障",
                              "险种", "产品"]
            if ocrMatchesEntirely("^[\\u4e00-\\u9fa5·•]{2,4}$", noSpace),
               !labelWords.contains(where: { noSpace.contains($0) }) {
                return noSpace
            }
            let unitSuffixes = ["局", "中心", "学校", "医院", "银行", "厂", "店"]
            if noSpace.count <= 30,
               ocrMatchesEntirely("^[\\u4e00-\\u9fa5A-Za-z·•]+$", noSpace),
               noSpace.contains("公司") || noSpace.contains("单位")
                || unitSuffixes.contains(where: { noSpace.hasSuffix($0) }) {
                return noSpace
            }
            return nil
        }

        let nextSectionWords = ["保险人", "保险期间", "保险车辆", "保险费", "特别约定",
                                "重要提示", "投保人", "保险金额", "承保险种", "保险合同",
                                "保险单号", "保单号"]
        for (index, line) in lines.enumerated()
        where (line.contains("被保险人") || line.contains("被保险方")) && !isClause(line) {
            if let hit = rawAfterLabel(["被保险人", "被保险方"]),
               hit.lineIndex == index, let value = looksLikeInsured(hit.value) {
                return OCRHit(value: value, confidence: 0.9)
            }
            for next in lines.dropFirst(index + 1).prefix(3) {
                if nextSectionWords.contains(where: { next.hasPrefix($0) }) { break }
                if next.isEmpty || isClause(next) { continue }
                if let value = looksLikeInsured(next) {
                    return OCRHit(value: value, confidence: 0.85)
                }
            }
        }
        return nil
    }

    func findPremium(isClause: (String) -> Bool) -> OCRHit? {
        let labels = ["总保险费", "保险费合计", "保费合计", "实收保费", "保险费", "保费"]
        func moneyAmount(_ text: String) -> String? {
            let head = text.components(separatedBy: "其中").first ?? text
            let pattern = "([¥￥])?\\s*([\\d,]+(?:\\.\\d{1,2})?)\\s*(元)?"
            for groups in ocrRegexGroups(pattern, in: head) {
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
        // 总额标签候选优先，其余按文档序
        var candidateIndices: [Int] = []
        for label in labels {
            for (index, line) in lines.enumerated()
            where line.contains(label) && !isClause(line)
                && !line.contains("交付保险费") && !candidateIndices.contains(index) {
                candidateIndices.append(index)
            }
        }
        for index in candidateIndices {
            let line = lines[index]
            guard let label = labels.first(where: { line.contains($0) }),
                  let range = line.range(of: label) else { continue }
            if let amount = moneyAmount(String(line[range.upperBound...])) {
                return OCRHit(value: amount, confidence: 0.9)
            }
            for next in lines.dropFirst(index + 1).prefix(2) where !next.isEmpty {
                if labels.contains(where: { next.contains($0) }) { break }
                if let amount = moneyAmount(next) {
                    return OCRHit(value: amount, confidence: 0.85)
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
        } else if let hit = firstMatchInLines("(?<!\\d)\\d{6,}(?!\\d)", conf: 0.55) {
            set("number", hit)
        }
        set("date", findDate())
    }
}

// MARK: - Vision 识别 + 四方向打分选正

private struct OCRLine {
    var text: String
    var confidence: Double
    var minX: Double
    var minY: Double
    var width: Double
    var height: Double
}

enum OCRService {
    static func recognize(image: UIImage, hintTypeId: String?) async -> OCRResult {
        let base = ocrBakeOrientation(image)
        let angles = [0, 90, 180, 270]
        var trials: [(angle: Int, image: UIImage, lines: [OCRLine], score: Double)] = []
        for angle in angles {
            let rotated = angle == 0 ? base : ocrRotateClockwise(base, degrees: angle)
            let lines = await ocrRecognizeLines(rotated)
            trials.append((angle, rotated, lines, ocrOrientationScore(lines)))
        }
        // 选最佳方向；0° 已有足够文字时要求试认明显胜出才旋转，防误转正图
        var best = trials[0]
        for trial in trials.dropFirst() where trial.score > best.score {
            best = trial
        }
        let zeroScore = trials[0].score
        let zeroChars = trials[0].lines.reduce(0) {
            $0 + $1.text.filter { !$0.isWhitespace }.count
        }
        if best.angle != 0, zeroChars >= 8, best.score < zeroScore * 1.15 + 2 {
            best = trials[0]
        }

        let normalizedLines = best.lines
            .map { ocrNormalizeLine($0.text) }
            .filter { !$0.isEmpty }
        let hint = hintTypeId?.trimmingCharacters(in: .whitespaces)
        let typeId = (hint != nil && !hint!.isEmpty)
            ? hint : ocrDetectType(lines: normalizedLines)

        var parser = OCRParser(lines: normalizedLines)
        parser.parse(typeId: typeId)

        let scoreText = trials.map {
            "\($0.angle)°=\(String(format: "%.1f", $0.score))"
        }.joined(separator: "，")
        var debugLines = ["方向：旋转 \(best.angle)° 后识别（各方向得分 \(scoreText)）"]
        if normalizedLines.isEmpty {
            debugLines.append("[识别] （无识别行）")
        } else {
            debugLines += normalizedLines.map { "[识别] \($0)" }
        }

        return OCRResult(
            typeId: typeId,
            fields: parser.fields,
            confidence: parser.confidence,
            rawText: normalizedLines.joined(separator: "\n"),
            debugText: debugLines.joined(separator: "\n"),
            correctedImage: best.image)
    }
}

/// 方向打分：字符数×平均置信度 + 关键词命中×6 + 号码校验加分（身份证/银行卡 40、护照 25）。
private func ocrOrientationScore(_ lines: [OCRLine]) -> Double {
    guard !lines.isEmpty else { return 0 }
    let charCount = lines.reduce(0) { $0 + $1.text.filter { !$0.isWhitespace }.count }
    let avgConfidence = lines.reduce(0.0) { $0 + $1.confidence } / Double(lines.count)
    let normalized = lines.map { ocrNormalizeLine($0.text) }
    let compact = normalized.joined().filter { !$0.isWhitespace }
    let upper = compact.uppercased()
    let keywords = [
        "公民身份号码", "姓名", "性别", "民族", "住址", "签发机关", "有效期限", "护照",
        "出生地点", "签发地点", "驾驶证", "准驾车型", "初次领证", "银行", "银联",
        "信用卡", "储蓄卡", "社会保障", "发卡机构", "户口", "户号", "户主", "户别",
        "保单", "保险", "被保险人",
    ]
    var score = Double(charCount) * avgConfidence
    score += Double(keywords.filter { compact.contains($0) }.count) * 6
    if ["PASSPORT", "VISA", "MASTERCARD", "UNIONPAY", "DEBIT", "CREDIT"]
        .contains(where: { upper.contains($0) }) {
        score += 6
    }
    let parser = OCRParser(lines: normalized)
    if let idHit = parser.findIdNumber(),
       Validators.issue(typeId: "id_card", key: "id_number", value: idHit.value) == nil {
        score += 40
    }
    if let cardHit = parser.findBankCardNumber(), ocrLuhnValid(cardHit.value) {
        score += 40
    }
    if let passportHit = parser.findPassportNumber(),
       Validators.issue(typeId: "passport", key: "passport_number",
                        value: passportHit.value) == nil {
        score += 25
    }
    return score
}

/// Vision 单图识别：accurate + zh-Hans/en-US + 语言纠正；行按 y 排序（上→下、同行左→右）。
private func ocrRecognizeLines(_ image: UIImage) async -> [OCRLine] {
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
                    confidence: Double(observation.confidence),
                    minX: Double(box.minX), minY: Double(box.minY),
                    width: Double(box.width), height: Double(box.height)))
            }
            lines.sort {
                if abs($0.minY - $1.minY) > 0.02 { return $0.minY > $1.minY }
                return $0.minX < $1.minX
            }
            resumeOnce(lines)
        }
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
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

/// 把 EXIF 方向烘焙进像素（得到 .up 图片），后续四方向试认只看像素。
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
