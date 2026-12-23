import SwiftUI

/// 与 Flutter 版对齐的尺寸：卡高 200、圆角 24、下部大色块 78、细色带 6。
enum CardMetrics {
    static let height: CGFloat = 200
    static let cornerRadius: CGFloat = 24
    static let peekHeight: CGFloat = 56
    static let expandedEdgeHeight: CGFloat = 48
    static let bottomBlockHeight: CGFloat = 78
    static let stripeHeight: CGFloat = 6
    static let horizontalInset: CGFloat = 16
}

/// 证件卡面：实验室配色（浅灰上部 + 细色带 + 下部大色块），无阴影。
/// 与 Flutter 对齐的文案口径：
/// - 标题恒为类型名，label 不作标题；
/// - 副标题不带成员名前缀（银行卡=银行名+卡类、保险=保单名，其余沿用
///   cardSubtitle 的有效期/尾号兜底，故传 memberName: nil）；
/// - 右上只留类型图标，不重复类型名；到期徽标（已过期/即将到期）挨着图标；
/// - 底部左号码（空为「未填写号码」），右「有效期至 yyyy年M月d日」。
struct DocumentCardView: View {
    let document: DocumentRecord
    let typeName: String
    var isDragging: Bool = false

    private var palette: CardPalette {
        Palettes.palette(for: document.typeId)
    }

    private var subtitle: String {
        cardSubtitle(for: document, memberName: nil)
    }

    /// 已过期（<0 天）/ 即将到期（0...30 天，含今天）徽标；其余无徽标。
    private var expiryBadge: (text: String, color: Color)? {
        guard let days = document.daysUntilExpiry else { return nil }
        if days < 0 { return ("已过期", Color(hex: 0xDC2626)) }
        if days <= 30 { return ("即将到期", Color(hex: 0xD97706)) }
        return nil
    }

    private var numberText: String {
        document.number.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "未填写号码"
            : maskNumber(document.number)
    }

    private var bottomExpiryText: String {
        if let expiry = document.expiryDate {
            return "有效期至 \(formatDateCN(expiry))"
        }
        if let periodKey = Schemas.periodKey(for: document.typeId),
           let period = document.fields[periodKey], period.contains("长期") {
            return "长期有效"
        }
        return "无有效期"
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: CardMetrics.cornerRadius, style: .continuous)
                .fill(palette.top)

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Rectangle()
                    .fill(palette.stripe)
                    .frame(height: CardMetrics.stripeHeight)
                LinearGradient(
                    colors: [palette.bottom, palette.bottom.opacity(0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: CardMetrics.bottomBlockHeight)
            }

            RadialGradient(
                colors: [Color.white.opacity(0.10), Color.white.opacity(0)],
                center: UnitPoint(x: 0.15, y: 0.05),
                startRadius: 0,
                endRadius: 320
            )
            LinearGradient(
                colors: [Color.white.opacity(0.08), Color.white.opacity(0)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Image(systemName: Schemas.symbolName(for: document.typeId))
                .font(.system(size: 112, weight: .regular))
                .foregroundStyle(palette.bottomForeground.opacity(0.07))
                .offset(x: 118, y: 62)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 8) {
                    Text(typeName)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(palette.foreground.opacity(0.72))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 8)
                    if let badge = expiryBadge {
                        Text(badge.text)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(badge.color)
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .background(badge.color.opacity(0.14), in: Capsule())
                            .fixedSize()
                    }
                    Image(systemName: Schemas.symbolName(for: document.typeId))
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(palette.foreground.opacity(0.78))
                }

                Spacer(minLength: 0)

                HStack(alignment: .lastTextBaseline) {
                    Text(numberText)
                        .font(.system(size: 15, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.bottomForeground.opacity(0.92))
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    Text(bottomExpiryText)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.bottomForeground.opacity(0.85))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 16)
        }
        .frame(height: CardMetrics.height)
        .clipShape(RoundedRectangle(cornerRadius: CardMetrics.cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: CardMetrics.cornerRadius, style: .continuous)
                .strokeBorder(
                    palette.foreground.opacity(isDragging ? 0.45 : 0.20),
                    lineWidth: isDragging ? 1.5 : 1
                )
        }
        .scaleEffect(isDragging ? 1.02 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = [typeName]
        if !subtitle.isEmpty { parts.append(subtitle) }
        if let badge = expiryBadge { parts.append(badge.text) }
        parts.append(numberText)
        parts.append(bottomExpiryText)
        return parts.joined(separator: "，")
    }
}

/// 系统 material + 高光描边模拟液态玻璃，不依赖 iOS 26 专属 API。
struct GlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.85), Color.white.opacity(0.25)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }
            .overlay(alignment: .top) {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.35), Color.white.opacity(0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: 18)
                    .padding(.horizontal, 10)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func glassCapsule() -> some View {
        modifier(GlassCapsule())
    }
}
