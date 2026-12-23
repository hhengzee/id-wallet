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
struct DocumentCardView: View {
    let document: DocumentRecord
    let typeName: String
    var memberName: String? = nil
    var isDragging: Bool = false

    private var palette: CardPalette {
        Palettes.palette(for: document.typeId)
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
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(document.label.isEmpty ? typeName : document.label)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                    Text(cardSubtitle(for: document, memberName: memberName))
                        .font(.system(size: 13))
                        .foregroundStyle(palette.foreground.opacity(0.72))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    HStack(spacing: 4) {
                        Image(systemName: Schemas.symbolName(for: document.typeId))
                            .font(.system(size: 12, weight: .medium))
                        Text(typeName)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(palette.foreground.opacity(0.78))
                }

                Spacer(minLength: 0)

                HStack(alignment: .lastTextBaseline) {
                    Text(document.number.isEmpty ? "—" : maskNumber(document.number))
                        .font(.system(size: 15, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.bottomForeground.opacity(0.92))
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    Text(expiryText(for: document))
                        .font(.system(size: 12))
                        .foregroundStyle(palette.bottomForeground.opacity(0.85))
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
        .accessibilityLabel("\(typeName)，\(document.label)")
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
