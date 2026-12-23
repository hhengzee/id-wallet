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

struct DemoCardView: View {
    let card: DemoCard
    var isDragging: Bool = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: CardMetrics.cornerRadius, style: .continuous)
                .fill(card.palette.top)

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Rectangle()
                    .fill(card.palette.stripe)
                    .frame(height: CardMetrics.stripeHeight)
                LinearGradient(
                    colors: [card.palette.accent, card.palette.bottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: CardMetrics.bottomBlockHeight)
            }

            // 左上柔光 + 斜向微光，贴近 Flutter 版轻质感；无阴影。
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

            Image(systemName: card.symbolName)
                .font(.system(size: 112, weight: .regular))
                .foregroundStyle(card.palette.bottomForeground.opacity(0.07))
                .offset(x: 118, y: 62)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(card.title)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(card.palette.foreground)
                        .lineLimit(1)
                    Text(card.subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(card.palette.foreground.opacity(0.72))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    HStack(spacing: 4) {
                        Image(systemName: card.symbolName)
                            .font(.system(size: 12, weight: .medium))
                        Text(card.typeName)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(card.palette.foreground.opacity(0.78))
                }

                Spacer(minLength: 0)

                HStack(alignment: .lastTextBaseline) {
                    Text(card.numberText)
                        .font(.system(size: 15, weight: .medium, design: .monospaced))
                        .foregroundStyle(card.palette.bottomForeground.opacity(0.92))
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    Text(card.expiryText)
                        .font(.system(size: 12))
                        .foregroundStyle(card.palette.bottomForeground.opacity(0.85))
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
                    card.palette.foreground.opacity(isDragging ? 0.45 : 0.20),
                    lineWidth: isDragging ? 1.5 : 1
                )
        }
        .scaleEffect(isDragging ? 1.02 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(card.typeName)，\(card.title)")
    }
}
