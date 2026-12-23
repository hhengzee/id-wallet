import SwiftUI
import UIKit

/// 与 Flutter 版对齐的尺寸：卡高 200、圆角 24（kWalletCardRadius）、
/// 实验室下部大色块 78、细色带 6、月光白顶带 5、白底大色块左块 84。
enum CardMetrics {
    static let height: CGFloat = 200
    static let cornerRadius: CGFloat = 24
    static let peekHeight: CGFloat = 56
    static let expandedEdgeHeight: CGFloat = 48
    static let bottomBlockHeight: CGFloat = 78
    static let stripeHeight: CGFloat = 6
    static let moonwhiteStripeHeight: CGFloat = 5
    static let colorblockWidth: CGFloat = 84
    static let horizontalInset: CGFloat = 16
}

/// 证件卡面：8 套配色主题的版式与分层材质逐项对齐 Flutter
/// lib/widgets/document_card.dart（WalletCard）：
/// - 整卡渐变（真实卡面/月光白/白底大色块/纯色/徽章/深色/浅色）：
///   top→mid→bottom 左上→右下对角，stops 0 / 0.55 / 1；
/// - 实验室配色：上部浅灰纯色底，下部 78px 大色块 accent→bottom
///   竖向渐变，色块顶沿一条 6px 细色带（stripe）；
/// - 月光白：顶部一条 5px 点缀色带；白底大色块：左侧 84px 通高色块，
///   内容左移至 104 起；
/// - 质感层顺序与参数按主题走（光源/斜光/底部暗角/顶部高光边/
///   真实卡面颗粒/徽章小碎片），数值见下方注释；
/// - 文案口径：标题恒为类型名（20pt w700、字距 0.5），副标题同行
///   基线对齐（13pt、前景 0.85，不带成员名前缀，故传 memberName: nil），
///   右上只留 20pt 类型图标（有点缀色用点缀色，否则前景 0.9），
///   到期徽标在图标下方（前景 0.18 底 + 警告图标 + 11pt w600，
///   已过期/即将到期含今天，即 isExpiringSoon）；
/// - 底部左号码打码（空为「未填写」，15pt、字距 1.2、下部前景 0.85），
///   右「有效期至 yyyy年M月d日」（12pt，无有效期不显示）。
/// 主题读取与设置页同一来源 CardThemeStore.shared，本视图自己观察，
/// 设置页一切换立即换色（Flutter ValueListenableBuilder 同口径）。
struct DocumentCardView: View {
    let document: DocumentRecord
    let typeName: String
    var isDragging: Bool = false
    /// 号码明文开关（详情页眼睛联动）；默认打码，首页恒打码。
    var showNumber: Bool = false

    @ObservedObject private var themeStore = CardThemeStore.shared

    private var palette: CardPalette {
        Palettes.palette(for: document.typeId, theme: themeStore.theme)
    }

    private var theme: CardColorTheme { palette.theme }

    /// 分层材质强度分组（Flutter 同名口径）。
    private var richTexture: Bool { theme == .vivid }
    private var walletTexture: Bool { theme == .wallet }
    private var moonwhiteTexture: Bool { theme == .moonwhite }
    private var colorblockTexture: Bool { theme == .colorblock }
    private var colorlabTexture: Bool { theme == .colorlab }
    private var badgeTexture: Bool { theme == .badge }
    /// 浅底四套共用轻质感（注意浅色 light 不在此列，走默认档）。
    private var lightTexture: Bool {
        moonwhiteTexture || colorblockTexture || colorlabTexture || badgeTexture
    }

    private var subtitle: String {
        cardSubtitle(for: document, memberName: nil)
    }

    private var numberText: String {
        if showNumber, !document.number.isEmpty { return document.number }
        return maskNumber(document.number)
    }

    var body: some View {
        ZStack {
            baseLayer
            textureLayers
            decorativeIcon
            contentLayer
        }
        .frame(height: CardMetrics.height)
        .clipShape(RoundedRectangle(cornerRadius: CardMetrics.cornerRadius, style: .continuous))
        .overlay {
            // 细边：前景色低透明度描边；月光白/白底大色块再淡一档 0.12，
            // 其余 0.28（Flutter Border.all 口径）。拖拽中加深是 SwiftUI
            // 排序交互的既有 affordance，Flutter 无此状态。
            RoundedRectangle(cornerRadius: CardMetrics.cornerRadius, style: .continuous)
                .strokeBorder(
                    palette.foreground.opacity(
                        isDragging ? 0.45
                            : (moonwhiteTexture || colorblockTexture ? 0.12 : 0.28)),
                    lineWidth: isDragging ? 1.5 : 1
                )
        }
        .scaleEffect(isDragging ? 1.02 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    // MARK: - 底色层

    @ViewBuilder
    private var baseLayer: some View {
        if colorlabTexture {
            // 上部浅灰纯色底；下部大色块 accent→bottom 竖向渐变（高 78），
            // 其顶沿一条 6px 细色带。画在质感层下面。
            ZStack {
                palette.top
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if let stripe = palette.stripeColor {
                        Rectangle()
                            .fill(stripe)
                            .frame(height: CardMetrics.stripeHeight)
                    }
                    LinearGradient(
                        colors: [palette.accent, palette.bottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: CardMetrics.bottomBlockHeight)
                }
            }
        } else {
            // 整卡对角渐变 top→mid→bottom，左上→右下，stops 0/0.55/1。
            LinearGradient(
                gradient: Gradient(stops: [
                    Gradient.Stop(color: palette.top, location: 0),
                    Gradient.Stop(color: palette.mid, location: 0.55),
                    Gradient.Stop(color: palette.bottom, location: 1),
                ]),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    // MARK: - 分层材质（顺序与 Flutter ①–⑪ 一致）

    @ViewBuilder
    private var textureLayers: some View {
        // ① 左上柔和光源；真实卡面改顶部微光（竖向，stops 0/0.45）。
        if walletTexture {
            LinearGradient(
                gradient: Gradient(stops: [
                    Gradient.Stop(color: Color.white.opacity(0.10), location: 0),
                    Gradient.Stop(color: Color.white.opacity(0), location: 0.45),
                ]),
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            // Flutter RadialGradient center Alignment(-0.7,-0.9)
            // 即 UnitPoint(0.15, 0.05)，radius vivid 1.3、其余 1.1
            // （相对短边）；SwiftUI 用点数半径近似换算。
            RadialGradient(
                gradient: Gradient(stops: [
                    Gradient.Stop(
                        color: Color.white.opacity(
                            richTexture ? 0.26 : lightTexture ? 0.10 : 0.16),
                        location: 0),
                    Gradient.Stop(color: Color.white.opacity(0), location: 1),
                ]),
                center: UnitPoint(x: 0.15, y: 0.05),
                startRadius: 0,
                endRadius: (richTexture ? 1.3 : 1.1) * CardMetrics.height
                    * (richTexture ? 0.65 : 0.70)
            )
        }

        // ② 斜向微光左上→右下；真实卡面不要（alpha 0）。
        LinearGradient(
            gradient: Gradient(stops: [
                Gradient.Stop(
                    color: Color.white.opacity(
                        walletTexture ? 0
                            : richTexture ? 0.30 : lightTexture ? 0.08 : 0.18),
                    location: 0),
                Gradient.Stop(color: Color.white.opacity(0), location: 1),
            ]),
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .mask(
            // stops 第二档：vivid 0.6、其余 0.55 之后全透明。
            LinearGradient(
                gradient: Gradient(stops: [
                    Gradient.Stop(color: .white, location: 0),
                    Gradient.Stop(color: .white, location: richTexture ? 0.6 : 0.55),
                    Gradient.Stop(color: .clear, location: richTexture ? 0.6 : 0.55),
                ]),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )

        // ③ 底部暗角；真实卡面为底部内阴影（只压最下面一段）。
        LinearGradient(
            gradient: Gradient(stops: [
                Gradient.Stop(color: Color.black.opacity(0), location: 0),
                Gradient.Stop(
                    color: Color.black.opacity(
                        walletTexture ? 0.14
                            : richTexture ? 0.06 : lightTexture ? 0.04 : 0.10),
                    location: 1),
            ]),
            startPoint: .top,
            endPoint: .bottom
        )
        .mask(
            LinearGradient(
                gradient: Gradient(stops: [
                    Gradient.Stop(color: .clear, location: 0),
                    Gradient.Stop(
                        color: .clear,
                        location: walletTexture ? 0.82
                            : richTexture ? 0.62 : lightTexture ? 0.70 : 0.55),
                    Gradient.Stop(color: .white, location: 1),
                ]),
                startPoint: .top,
                endPoint: .bottom
            )
        )

        // ④ 顶部 1px 高光边（vivid 1.5px）；月光白/白底大色块/
        // 实验室配色不要。
        if !moonwhiteTexture && !colorblockTexture && !colorlabTexture {
            VStack(spacing: 0) {
                LinearGradient(
                    gradient: Gradient(stops: [
                        Gradient.Stop(color: Color.white.opacity(0), location: 0),
                        Gradient.Stop(
                            color: Color.white.opacity(
                                walletTexture ? 0.5 : richTexture ? 0.55 : 0.35),
                            location: 0.5),
                        Gradient.Stop(color: Color.white.opacity(0), location: 1),
                    ]),
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(height: richTexture ? 1.5 : 1)
                .padding(.horizontal, 16)
                Spacer(minLength: 0)
            }
        }

        // ⑤ 细腻颗粒（只真实卡面）：360 点、白黑各半、alpha 0.04。
        // Flutter 用 Random(0x2A5E6E) 固定种子；Dart 随机序列无法在
        // Swift 逐点复刻，这里同种子确定性生成，密度/透明度一致。
        if walletTexture {
            Canvas { context, canvasSize in
                var state: UInt64 = 0x2A5E6E
                func nextUnit() -> Double {
                    state = state &* 6364136223846793005 &+ 1442695040888963407
                    return Double(state >> 11) / Double(1 << 53)
                }
                for i in 0..<360 {
                    let point = CGPoint(
                        x: nextUnit() * canvasSize.width,
                        y: nextUnit() * canvasSize.height)
                    let color = i % 2 == 0
                        ? Color.white.opacity(0.04)
                        : Color.black.opacity(0.04)
                    context.fill(
                        Path(CGRect(x: point.x, y: point.y, width: 1, height: 1)),
                        with: .color(color))
                }
            }
            .allowsHitTesting(false)
        }

        // ⑦ 月光白专属：顶部一条 5px 点缀色细带。
        if moonwhiteTexture, let accent = palette.accentColor {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(accent)
                    .frame(height: CardMetrics.moonwhiteStripeHeight)
                Spacer(minLength: 0)
            }
        }

        // ⑧ 白底大色块专属：左侧一条 84px 通高饱和色块。
        if colorblockTexture, let accent = palette.accentColor {
            HStack(spacing: 0) {
                Rectangle()
                    .fill(accent)
                    .frame(width: CardMetrics.colorblockWidth)
                Spacer(minLength: 0)
            }
        }

        // ⑪ 徽章亮色专属：小碎片散布全卡，质感层之上、文字之下；
        // 与底色对比度 < 1.10 的碎片跳过（Flutter 同口径）。
        if badgeTexture {
            Canvas { context, canvasSize in
                for piece in Palettes.badgeConfetti(for: document.typeId) {
                    if contrastRatio(piece.color, palette.top) < 1.10 { continue }
                    var ctx = context
                    ctx.translateBy(
                        x: piece.x * canvasSize.width,
                        y: piece.y * canvasSize.height)
                    ctx.rotate(by: Angle(degrees: piece.angleDegrees))
                    switch piece.shape {
                    case .dot:
                        ctx.fill(
                            Path(ellipseIn: CGRect(
                                x: -piece.size / 2, y: -piece.size / 2,
                                width: piece.size, height: piece.size)),
                            with: .color(piece.color))
                    case .tile:
                        ctx.fill(
                            Path(CGRect(
                                x: -piece.size / 2, y: -piece.size / 2,
                                width: piece.size, height: piece.size)),
                            with: .color(piece.color))
                    case .wave:
                        ctx.stroke(
                            Path { path in
                                let points = Self.confettiWaveCenterline(height: piece.size)
                                path.move(to: points[0])
                                for point in points.dropFirst() {
                                    path.addLine(to: point)
                                }
                            },
                            with: .color(piece.color),
                            style: StrokeStyle(
                                lineWidth: 4.5, lineCap: .butt, lineJoin: .miter))
                    case .loop:
                        ctx.stroke(
                            Path { path in
                                let points = Self.confettiLoopCenterline(size: piece.size)
                                path.move(to: points[0])
                                for point in points.dropFirst() {
                                    path.addLine(to: point)
                                }
                            },
                            with: .color(piece.color),
                            style: StrokeStyle(
                                lineWidth: 4.0, lineCap: .butt, lineJoin: .miter))
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    /// 竖向波浪中心线（Flutter confettiWaveCenterline 原式）：
    /// 17 点，x = 0.18h·sin(2πi/16)，y 从 -h/2 到 h/2。
    private static func confettiWaveCenterline(height: Double) -> [CGPoint] {
        (0...16).map { i in
            CGPoint(
                x: 0.18 * height * sin(2 * Double.pi * Double(i) / 16),
                y: -height / 2 + height * Double(i) / 16)
        }
    }

    /// 圈形弯钩中心线（Flutter confettiLoopCenterline 原式）：
    /// 半径 0.30·size 扫 300°（-90° 起顺时针，21 点），再沿切线
    /// 向外卷尾巴 5 步、每步 0.12·size、方向每步转 18°。
    private static func confettiLoopCenterline(size: Double) -> [CGPoint] {
        let r = 0.30 * size
        var points: [CGPoint] = (0...20).map { i in
            let a = (-90 + 300 * Double(i) / 20) * Double.pi / 180
            return CGPoint(x: r * cos(a), y: r * sin(a))
        }
        var tailAngle = 300.0 * Double.pi / 180
        var p = points[points.count - 1]
        for _ in 0..<5 {
            p = CGPoint(
                x: p.x + cos(tailAngle) * 0.12 * size,
                y: p.y + sin(tailAngle) * 0.12 * size)
            points.append(p)
            tailAngle += 18 * Double.pi / 180
        }
        return points
    }

    /// WCAG 对比度（Flutter _BadgeConfettiPainter._contrast 同式）。
    private func contrastRatio(_ a: Color, _ b: Color) -> Double {
        func luminance(_ color: Color) -> Double {
            var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0, alpha: CGFloat = 0
            UIColor(color).getRed(&r, green: &g, blue: &bl, alpha: &alpha)
            func linear(_ v: CGFloat) -> Double {
                let x = Double(v)
                return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(bl)
        }
        let l1 = luminance(a)
        let l2 = luminance(b)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    // MARK: - 装饰大图标与文字层

    /// 右下角淡淡的大图标（120pt、下部前景 0.07、右 -12 底 -18）。
    private var decorativeIcon: some View {
        Image(systemName: Schemas.symbolName(for: document.typeId))
            .font(.system(size: 120, weight: .regular))
            .foregroundStyle(palette.bottomForeground.opacity(0.07))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .offset(x: 12, y: 18)
            .allowsHitTesting(false)
    }

    private var contentLayer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(typeName)
                        .font(.system(size: 20, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(palette.foreground.opacity(0.85))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 6) {
                    Image(systemName: Schemas.symbolName(for: document.typeId))
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(palette.accentColor ?? palette.foreground.opacity(0.9))
                    if document.isExpiringSoon {
                        HStack(spacing: 3) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 13, weight: .regular))
                            Text(document.isExpired ? "已过期" : "即将到期")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(palette.foreground)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.foreground.opacity(0.18), in: Capsule())
                        .fixedSize()
                    }
                }
            }

            Spacer(minLength: 0)

            HStack(alignment: .bottom, spacing: 12) {
                Text(numberText)
                    .font(.system(size: 15))
                    .tracking(1.2)
                    .foregroundStyle(palette.bottomForeground.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if let expiry = document.expiryDate {
                    Text("有效期至 \(formatDateCN(expiry))")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.bottomForeground.opacity(0.85))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        // 白底大色块内容左移 104（84 色块 + 20 间距），其余左 20。
        .padding(.leading, colorblockTexture ? 104 : 20)
        .padding(.trailing, 20)
        .padding(.top, 18)
        .padding(.bottom, 16)
    }

    private var accessibilityText: String {
        var parts = [typeName]
        if !subtitle.isEmpty { parts.append(subtitle) }
        if document.isExpiringSoon {
            parts.append(document.isExpired ? "已过期" : "即将到期")
        }
        parts.append(numberText)
        if let expiry = document.expiryDate {
            parts.append("有效期至 \(formatDateCN(expiry))")
        }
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
