import SwiftUI

// MARK: - 全局字号缩放

/// 全局字号缩放器：把品牌固定字号接到系统「文字大小」设置上。
///
/// 为什么是全局单例而不是 Environment 注入：
/// 品牌字号散布在 17 个文件、256 处调用，其中 `Chip.font`、`MoneyText.font`
/// 是**默认参数值**（构造时求值，拿不到 Environment）。
/// 走全局单例，所有调用点一行都不用改，只在一处读取当前字号档。
///
/// 为什么是 `ObservableObject`：
/// 字号档是 `@Published`，`RootView` 持有并订阅它。
/// 系统「文字大小」变化 → `RootView` 把新档位写进来 → 发布变更 →
/// `RootView` 重绘 → 子视图重新求值 → 字号随之更新。
/// 普通属性不会触发重绘，改完字号会「看起来没反应」。
final class ThemeScale: ObservableObject {
    static let shared = ThemeScale()

    /// 当前系统字号档。由 `RootView` 从 `@Environment(\.sizeCategory)` 写入。
    @Published var sizeCategory: ContentSizeCategory = .large

    private let metrics = UIFontMetrics(forTextStyle: .body)

    /// `.body` 的基准字号。`.body` 在 `.large` 档恰好是 17pt，
    /// 所以缩放倍率在默认档是 1.0 —— 品牌字号一个像素都不动。
    private let baseBodySize: CGFloat = 17

    /// 品牌字号 → 随系统字号缩放的字体。
    func font(size: CGFloat, weight: Font.Weight, design: Font.Design?) -> Font {
        Font(uiFont(size: size, weight: weight, design: design))
    }

    /// 大号展示字（时间、总额）：放大倍率有上限。
    ///
    /// 正文按系统倍率一路放大到 AX5（2.82 倍）；展示字是「一眼看个大概」的版面元素，
    /// 跟着放到 2.8 倍会把时间、金额挤成两行。这里把展示字封顶在 2 倍，
    /// 仍满足 HIG 对「至少放大 200%」的要求。
    func displayFont(size: CGFloat, weight: Font.Weight) -> Font {
        Font(uiFont(size: size, weight: weight, design: .serif, maxScale: 2.0))
    }

    /// 内部暴露 UIKit 字体，便于单元测试直接断言实际点值。
    func uiFont(size: CGFloat, weight: Font.Weight, design: Font.Design?) -> UIFont {
        uiFont(size: size, weight: weight, design: design, maxScale: .greatestFiniteMagnitude)
    }

    /// 带放大倍率上限的版本。
    func uiFont(size: CGFloat,
                weight: Font.Weight,
                design: Font.Design?,
                maxScale: CGFloat) -> UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(sizeCategory))
        let scaled = size * min(scaleFactor(traits), maxScale)
        var base = UIFont.systemFont(ofSize: scaled, weight: weight.uiWeight)
        if let design, let descriptor = base.fontDescriptor.withDesign(design.systemDesign) {
            base = UIFont(descriptor: descriptor, size: scaled)
        }
        return base
    }

    /// 系统字号倍率：以 `.body` 为基准等比缩放。
    ///
    /// 不直接用 `UIFontMetrics.scaledFont(for:)`：它会把 9.5pt 向上取整成 10pt，
    /// 默认档下就改动了品牌的小字字号。这里的倍率法在默认档严格是 1.0，
    /// 小数字号原样保留；用户调大文字时所有字号按同一倍率放大，层级关系不变。
    private func scaleFactor(_ traits: UITraitCollection) -> CGFloat {
        metrics.scaledValue(for: baseBodySize, compatibleWith: traits) / baseBodySize
    }
}

extension Font.Weight {
    /// SwiftUI 字重 → UIKit 字重（两者一一对应）。
    var uiWeight: UIFont.Weight {        switch self {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }
}

extension Font.Design {
    /// SwiftUI 字型 → UIKit 系统字型。
    var systemDesign: UIFontDescriptor.SystemDesign {
        switch self {
        case .serif: return .serif
        case .rounded: return .rounded
        case .monospaced: return .monospaced
        default: return .default
        }
    }
}

// MARK: - 视觉规范

/// 视觉规范：暖纸色 + 墨绿 + 橘色。
///
/// 品牌色保留，但每支颜色都有浅色 / 深色两套取值：
/// 深色不是把浅色调暗，而是重新配的一套（墨绿提亮、橘色加饱和、
/// 纸面压成暖墨），保证正文对比度仍然过 4.5:1。
enum Theme {
    // 表面
    static let paper = Color.dynamic(light: "#F4F1E8", dark: "#14181A")
    static let paperDeep = Color.dynamic(light: "#ECE8DD", dark: "#1E2426")
    static let card = Color.dynamic(light: "#FFFCF6", dark: "#232A2C")

    // 文字
    static let ink = Color.dynamic(light: "#17352F", dark: "#ECF2EA")
    static let ink2 = Color.dynamic(light: "#35564E", dark: "#B9C9C0")
    static let sub = Color.dynamic(light: "#626D65", dark: "#96A198")

    // 分隔线
    static let line = Color.dynamic(light: "#17352F", dark: "#ECF2EA").opacity(0.14)
    static let lineStrong = Color.dynamic(light: "#17352F", dark: "#ECF2EA").opacity(0.26)

    // 品牌橘
    static let brand = Color.dynamic(light: "#E9683C", dark: "#FF8B5E")
    static let brandInk = Color.dynamic(light: "#A94326", dark: "#FFB08C")
    /// 主操作按钮底色：**两种外观下都是同一个深橘**。
    /// 深色外观里若把橘提亮，近白文字就压不到 4.5:1；保持深橘才守得住对比度。
    static let brandAction = Color(hex: "#C54E2C")
    static let brandSoft = Color.dynamic(light: "#FBE5D9", dark: "#3B241B")
    /// 品牌橘的提亮端：柱状图这类「上亮下深」的渐变用。
    /// 两种外观都要比 `brand` 更亮，否则深色外观下渐变会反向、柱子整体发灰。
    static let brandTop = Color.dynamic(light: "#E9A07D", dark: "#FFB08C")

    // 品牌深色卡面
    //
    // 「下一站」「待收款总额」这类大卡是**品牌资产**，不是语义表面：
    // 两种外观下都保持深墨绿，否则深色模式里会变成一块发白的大板。
    static let heroSurface = Color(hex: "#17352F")
    /// 深色/饱和卡面上的文字色（固定近白，不随外观翻转）。
    static let onHero = Color(hex: "#FFFCF6")
    /// 彩色小色块上的文字色：浅色外观下色块深、用白字；
    /// 深色外观下色块本身变浅，改用深字。
    static let onAccent = Color.dynamic(light: "#FFFFFF", dark: "#14181A")

    // 页面柔光
    static let glowTop = Color.dynamic(light: "#FFFFFFB3", dark: "#20302E66")
    static let glowBottom = Color.dynamic(light: "#B6C5B052", dark: "#1A2A2455")

    // 状态色
    static let green = Color.dynamic(light: "#2F6F58", dark: "#6FC5A2")
    static let greenSoft = Color.dynamic(light: "#E5F0E8", dark: "#1C3229")
    static let orange = Color.dynamic(light: "#8A5B16", dark: "#E0AC5E")
    static let orangeSoft = Color.dynamic(light: "#F6ECD9", dark: "#332614")
    static let red = Color.dynamic(light: "#A63D37", dark: "#F0857E")
    static let redSoft = Color.dynamic(light: "#F9E5E1", dark: "#38201E")
    static let blue = Color.dynamic(light: "#406482", dark: "#8CBBDD")
    static let blueSoft = Color.dynamic(light: "#E6EEF5", dark: "#1D2B36")
    static let purple = Color.dynamic(light: "#6C507F", dark: "#C0A6D6")
    static let purpleSoft = Color.dynamic(light: "#EEE8F4", dark: "#2C2438")

    // 状态实底色：横幅这类「实底 + 近白文字」的容器用这一组，
    // 两种外观下保持同一深浅；否则深色模式下浅底配白字会看不清。
    static let redSolid = Color(hex: "#A63D37")
    static let orangeSolid = Color(hex: "#8A5B16")
    static let greenSolid = Color(hex: "#2F6F58")

    static let radius: CGFloat = 22
    static let radiusSmall: CGFloat = 14
    static let shadow = Color.black.opacity(0.06)

    /// 标题用的衬线体（与 Web 版 --display 同源）。
    ///
    /// 用系统衬线（`.serif`）而不是 `Font.custom("Songti SC")`：
    /// 自定义字体一旦再套 `.weight()`，SwiftUI 会退回可随动态字号放大的字体，
    /// 在「超大」字号下标题会被撑到两倍并逐字换行。系统衬线在中文上会自动回落到宋体。
    ///
    /// 放大倍率封顶在 2 倍：标题是版面元素，一路放到 AX5 会把卡片撑破。
    static func display(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        ThemeScale.shared.displayFont(size: size, weight: weight)
    }

    static func body(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        ThemeScale.shared.font(size: size, weight: weight, design: nil)
    }
}

extension Color {
    /// 支持 `#RRGGBB` 与 `#RRGGBBAA` 两种写法。
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let hasAlpha = cleaned.count == 8
        let r = Double((value >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let g = Double((value >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let b = Double((value >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let a = hasAlpha ? Double(value & 0xFF) / 255 : 1
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    /// 浅色 / 深色两套取值，按当前外观自动切换。
    static func dynamic(light: String, dark: String) -> Color {
        Color(UIColor { trait in
            UIColor(Color(hex: trait.userInterfaceStyle == .dark ? dark : light))
        })
    }
}

// MARK: - 状态色映射

/// 状态色映射（工作线 / 资金线 / 收款方式）。
enum Palette {
    static func workTint(_ work: String) -> (Color, Color) {
        switch work {
        case "待拍摄": return (Theme.blue, Theme.blueSoft)
        case "后期中": return (Theme.purple, Theme.purpleSoft)
        case "发片中": return (Theme.orange, Theme.orangeSoft)
        case "已交付": return (Theme.green, Theme.greenSoft)
        default: return (Theme.sub, Theme.paperDeep)
        }
    }

    static func payTint(_ pay: String) -> (Color, Color) {
        switch pay {
        case "待定金": return (Theme.ink2, Theme.paperDeep)
        case "待尾款": return (Theme.orange, Theme.orangeSoft)
        case "平台结算": return (Theme.blue, Theme.blueSoft)
        case "已逾期": return (Theme.red, Theme.redSoft)
        case "已结清": return (Theme.green, Theme.greenSoft)
        default: return (Theme.sub, Theme.paperDeep)
        }
    }

    static func methodTint(_ method: String) -> (Color, Color) {
        switch method {
        case "微信": return (Theme.green, Theme.greenSoft)
        case "支付宝": return (Theme.blue, Theme.blueSoft)
        case "银行卡": return (Theme.orange, Theme.orangeSoft)
        case "抖音商单": return (Theme.ink, Theme.paperDeep)
        default: return (Theme.sub, Theme.paperDeep)
        }
    }
}

// MARK: - Liquid Glass

extension View {
    /// 浮层玻璃：iOS 26+ 用 Liquid Glass，iOS 17–25 回退到材质模糊。
    ///
    /// 按 HIG 的口径，玻璃只用在**浮动功能层**（工具栏、标签栏、悬浮按钮、
    /// 浮出的面板），内容层保持不透明实体色——否则正文会被背景透过来干扰可读性。
    @ViewBuilder
    func glassSurface<S: Shape>(_ shape: S,
                                 interactive: Bool = false,
                                 tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }

    /// 浮层玻璃 + 品牌色着色（用于「预约」这类主操作）。
    @ViewBuilder
    func tintedGlassSurface<S: Shape>(_ shape: S,
                                      interactive: Bool = true,
                                      tint: Color) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            self.background(tint, in: shape)
        }
    }
}
