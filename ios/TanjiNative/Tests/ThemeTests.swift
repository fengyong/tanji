import XCTest
import SwiftUI
import UIKit
@testable import TanjiNative

/// 主题层规格测试：动态字号与深色外观的行为必须可预期。
///
/// 这两条是「保留品牌版面 + 支持系统字号」的前提：
/// 默认字号下一个像素都不变，用户调大文字时才等比放大。
final class ThemeTests: XCTestCase {

    private func scaled(_ scale: ThemeScale, _ size: CGFloat, _ weight: Font.Weight = .regular) -> CGFloat {
        scale.uiFont(size: size, weight: weight, design: nil).pointSize
    }

    /// 默认字号（.large）下，品牌字号一字不变。
    /// 这条一旦破了，256 处调用点的版面与既有 UI 测试会一起漂。
    func testDefaultTextSizeKeepsBrandPointSizes() {
        let scale = ThemeScale()
        scale.sizeCategory = .large

        XCTAssertEqual(scaled(scale, 9.5, .heavy), 9.5, accuracy: 0.01, "最小字号不应被缩放")
        XCTAssertEqual(scaled(scale, 11.5, .semibold), 11.5, accuracy: 0.01, "次级字号不应被缩放")
        XCTAssertEqual(scaled(scale, 13, .semibold), 13, accuracy: 0.01, "正文字号不应被缩放")
        XCTAssertEqual(scaled(scale, 34, .semibold), 34, accuracy: 0.01, "标题字号不应被缩放")
    }

    /// 放大到 AX5 时，所有字号都必须等比放大（可访问性底线）。
    func testAccessibilitySizeScalesEverythingUp() {
        let scale = ThemeScale()
        scale.sizeCategory = .accessibilityExtraExtraExtraLarge

        let body = scaled(scale, 13)
        XCTAssertGreaterThan(body, 13, "AX5 下正文必须放大")
        XCTAssertGreaterThan(body, 30, "AX5 下正文应放大到 30pt 以上")

        // 放大倍率对所有字号一致，层级关系不能被拉歪。
        let small = scaled(scale, 10)
        let large = scaled(scale, 20)
        XCTAssertEqual(small / 10, large / 20, accuracy: 0.02, "放大倍率应对所有字号一致")
    }

    /// 衬线标题在放大后仍然是衬线（不能掉回黑体）。
    ///
    /// 系统衬线不暴露 `.family` 属性，真正的判据是字体名：
    /// iOS 的系统衬线是 New York，正文是 SF Pro。
    func testDisplayFontKeepsSerifDesignWhenScaled() {
        let scale = ThemeScale()
        scale.sizeCategory = .accessibilityLarge

        let serif = scale.uiFont(size: 34, weight: .semibold, design: .serif)
        let plain = scale.uiFont(size: 34, weight: .semibold, design: nil)

        XCTAssertNotEqual(serif.fontName, plain.fontName, "标题必须与正文用不同的字型")
        XCTAssertTrue(serif.fontName.contains("NewYork"),
                      "系统衬线应为 New York，实际：\(serif.fontName)")
    }

    /// 深色外观下，正文色必须与卡片底色拉开 4.5:1 以上。
    func testDarkModeTextContrastMeetsWCAGAA() {
        let traits = UITraitCollection(userInterfaceStyle: .dark)
        let card = UIColor(Theme.card).resolvedColor(with: traits)
        let paper = UIColor(Theme.paper).resolvedColor(with: traits)
        let ink = UIColor(Theme.ink).resolvedColor(with: traits)
        let sub = UIColor(Theme.sub).resolvedColor(with: traits)

        XCTAssertGreaterThan(ink.contrastRatio(with: card), 4.5, "深色下正文对比度必须过 4.5:1")
        XCTAssertGreaterThan(sub.contrastRatio(with: card), 4.5, "深色下次级文字对比度必须过 4.5:1")
        XCTAssertGreaterThan(ink.contrastRatio(with: paper), 4.5, "深色下正文在纸面上也要过 4.5:1")
        XCTAssertGreaterThan(sub.contrastRatio(with: paper), 4.5, "深色下次级文字在纸面上也要过 4.5:1")
    }

    /// 浅色外观同样守住对比度底线（改动深色时不能把浅色改坏）。
    func testLightModeTextContrastMeetsWCAGAA() {
        let traits = UITraitCollection(userInterfaceStyle: .light)
        let paper = UIColor(Theme.paper).resolvedColor(with: traits)
        let card = UIColor(Theme.card).resolvedColor(with: traits)
        let ink = UIColor(Theme.ink).resolvedColor(with: traits)
        let sub = UIColor(Theme.sub).resolvedColor(with: traits)

        XCTAssertGreaterThan(ink.contrastRatio(with: paper), 4.5, "浅色下正文对比度必须过 4.5:1")
        XCTAssertGreaterThan(sub.contrastRatio(with: paper), 4.5, "浅色下次级文字对比度必须过 4.5:1")
        XCTAssertGreaterThan(sub.contrastRatio(with: card), 4.5, "浅色下次级文字在卡片上也要过 4.5:1")
    }

    /// 账号筛选条/徽标和选中药丸都直接用主题色；颜色表自身必须守住 4.5:1。
    func testAccountSwatchAndSelectedChipContrastInBothAppearances() {
        for style in [UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let onAccent = UIColor(Theme.onAccent).resolvedColor(with: traits)
            for swatch in AccountPalette.swatches {
                let ink = UIColor(swatch.ink).resolvedColor(with: traits)
                let background = UIColor(swatch.background).resolvedColor(with: traits)
                XCTAssertGreaterThan(ink.contrastRatio(with: background), 4.5,
                                     "\(swatch.name) 字色/底色在 \(style == .dark ? "深色" : "浅色")下不足 4.5:1")
                XCTAssertGreaterThan(onAccent.contrastRatio(with: ink), 4.5,
                                     "\(swatch.name) 选中态文字/底色在 \(style == .dark ? "深色" : "浅色")下不足 4.5:1")
            }

            // 通用选项药丸（如结算方式、收款方式）：选中背景 Theme.ink + 文字 Theme.onAccent。
            let ink = UIColor(Theme.ink).resolvedColor(with: traits)
            XCTAssertGreaterThan(onAccent.contrastRatio(with: ink), 4.5,
                                 "选中药丸的墨绿/墨色对比度不足 4.5:1")
        }
    }

    /// 字号一路放到 AX5（不再封顶）。
    ///
    /// 之前封顶在 AX4 是为了绕开「订单行标签撑宽整行」的溢出，
    /// 现在溢出根因已修（`PageScroll` 宽度收口 + 标签行可折行），
    /// AX5 是 HIG 要求的最高档，必须真支持。
    func testScaleReachesAccessibilityFive() {
        let scale = ThemeScale()

        scale.sizeCategory = .accessibilityExtraExtraLarge
        let atAX4 = scaled(scale, 13)

        scale.sizeCategory = .accessibilityExtraExtraExtraLarge
        let atAX5 = scaled(scale, 13)

        XCTAssertGreaterThan(atAX5, atAX4, "AX5 必须比 AX4 更大，不能被映射回 AX4")
        XCTAssertGreaterThan(atAX5, 13 * 2.0, "AX5 需满足 HIG「至少放大 200%」")
    }

    /// 展示字（时间、总额）放大倍率封顶 2 倍：
    /// 正文一路放到 AX5 会把时间、金额挤成两行，展示字必须先收住。
    func testDisplayFontScaleIsCappedAtTwoTimes() {
        let scale = ThemeScale()
        scale.sizeCategory = .accessibilityExtraExtraExtraLarge

        let display = scale.uiFont(size: 42, weight: .semibold, design: .serif, maxScale: 2.0).pointSize
        XCTAssertLessThanOrEqual(display, 42 * 2.0 + 0.01, "展示字放大不得超过 2 倍")

        // 正文不受这个上限影响，必须一路放到 AX5。
        let body = scaled(scale, 13)
        XCTAssertGreaterThan(body, 13 * 2.0, "正文不受展示字上限约束")
    }

    @MainActor
    func testLongChipWrapsWithinDetailWidthAtAccessibilityFive() throws {
        let previous = ThemeScale.shared.sizeCategory
        ThemeScale.shared.sizeCategory = .accessibilityExtraExtraExtraLarge
        defer { ThemeScale.shared.sizeCategory = previous }

        let chip = Chip(text: "预计 12-05 到账 · 超期 2 天")
            .environment(\.dynamicTypeSize, .accessibility5)
        let singleLine = try renderedSize(chip)
        let wrapped = try renderedSize(chip, width: 353)

        XCTAssertGreaterThan(singleLine.width, 353)
        XCTAssertLessThanOrEqual(wrapped.width, 353)
        XCTAssertGreaterThan(wrapped.height, singleLine.height * 1.5)
    }

    @MainActor
    func testDefaultChipKeepsItsCompactIntrinsicSize() throws {
        let previous = ThemeScale.shared.sizeCategory
        ThemeScale.shared.sizeCategory = .large
        defer { ThemeScale.shared.sizeCategory = previous }

        let chip = Chip(text: "已交付")
        let intrinsic = try renderedSize(chip)
        let bounded = try renderedSize(chip, width: 353)

        XCTAssertEqual(bounded.width, intrinsic.width, accuracy: 0.5)
        XCTAssertEqual(bounded.height, intrinsic.height, accuracy: 0.5)
        XCTAssertLessThan(bounded.height, 30)
    }

    @MainActor
    func testOrderAndPayFlowsMeasureWrappedChipHeight() throws {
        let previous = ThemeScale.shared.sizeCategory
        ThemeScale.shared.sizeCategory = .accessibilityExtraExtraExtraLarge
        defer { ThemeScale.shared.sizeCategory = previous }

        let text = "预计 12-05 到账 · 超期 2 天"
        let shortHeight = try renderedSize(Chip(text: "已交付"), width: 353).height
        let wrappedHeight = try renderedSize(Chip(text: text), width: 353).height
        var placements: [(CGRect, ProposedViewSize)] = []
        let measuredChip = LayoutPlacementProbe(onPlace: { bounds, proposal in
            placements.append((bounds, proposal))
        }) {
            Chip(text: text)
        }
        let orderFlow = OrderFlowLayout(spacing: 6) {
            Chip(text: "已交付")
            measuredChip
            Chip(text: "已交付")
        }
        let payFlow = PayFlowLayout(spacing: 6) {
            Chip(text: "已交付")
            measuredChip
            Chip(text: "已交付")
        }

        for flow in [AnyView(orderFlow), AnyView(payFlow)] {
            placements.removeAll()
            let size = try renderedSize(flow, width: 353)
            XCTAssertEqual(size.width, 353, accuracy: 0.5)
            XCTAssertEqual(size.height, shortHeight * 2 + wrappedHeight + 12, accuracy: 1)
            let (bounds, proposal) = try XCTUnwrap(placements.last)
            XCTAssertEqual(proposal.width, 353)
            XCTAssertLessThanOrEqual(bounds.width, 353)
            XCTAssertEqual(bounds.height, wrappedHeight, accuracy: 1)
        }
    }

    @MainActor
    func testFiveMilestonesUseAvailableWidthRatherThanTypeSizeCategory() throws {
        let previous = ThemeScale.shared.sizeCategory
        defer { ThemeScale.shared.sizeCategory = previous }
        let steps: [OrderDetailView.Milestone] = [
            .init(id: "shotAt", title: "拍摄", time: "2026-12-05T10:00", ink: Theme.brandInk, big: false),
            .init(id: "submittedAt", title: "提审", time: "2026-12-05T11:00", ink: Theme.blue, big: false),
            .init(id: "shortAt", title: "副片发出", time: "2026-12-05T12:00", ink: Theme.purple, big: true),
            .init(id: "longAt", title: "正片发出", time: "2026-12-05T13:00", ink: Theme.green, big: true),
            .init(id: "publishedAt", title: "发布", time: "2026-12-05T14:00", ink: Theme.ink2, big: false)
        ]
        let sizes: [(ContentSizeCategory, DynamicTypeSize)] = [
            (.large, .large),
            (.extraExtraExtraLarge, .xxxLarge),
            (.accessibilityExtraExtraExtraLarge, .accessibility5)
        ]
        for (category, typeSize) in sizes {
            ThemeScale.shared.sizeCategory = category
            let track = OrderDetailView.MilestoneTrack(milestones: steps, mark: { _ in })
                .environment(\.dynamicTypeSize, typeSize)
            let detailWidth: CGFloat = 393 - 40 - 28
            let compact = try renderedSize(track, width: detailWidth)
            let wide = try renderedSize(track, width: 1400)

            XCTAssertLessThanOrEqual(compact.width, detailWidth, "\(category)")
            if category == .large {
                XCTAssertEqual(compact.height, wide.height, accuracy: 0.5)
                XCTAssertLessThan(compact.height, 100)
            } else {
                XCTAssertGreaterThan(compact.height, wide.height * 2, "\(category) 应逐行展示")
                XCTAssertGreaterThanOrEqual(compact.height, 5 * 44 + 4 * 12)
            }
        }
    }

    @MainActor
    private func renderedSize<V: View>(_ view: V, width: CGFloat? = nil) throws -> CGSize {
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        return try XCTUnwrap(renderer.uiImage).size
    }

    /// 品牌深色卡面在两种外观下都必须是深墨绿，
    /// 且上面的近白文字要过 4.5:1（否则深色模式下一片死白字）。
    func testHeroSurfaceStaysDarkInBothAppearances() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)

        let heroLight = UIColor(Theme.heroSurface).resolvedColor(with: light)
        let heroDark = UIColor(Theme.heroSurface).resolvedColor(with: dark)
        let onHero = UIColor(Theme.onHero).resolvedColor(with: light)

        XCTAssertEqual(heroLight, heroDark, "品牌深色卡面不随外观翻转")
        XCTAssertGreaterThan(onHero.contrastRatio(with: heroLight), 4.5,
                             "卡面文字对比度必须过 4.5:1")
    }
}

private struct LayoutPlacementProbe: Layout {
    let onPlace: (CGRect, ProposedViewSize) -> Void

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        subviews[0].sizeThatFits(proposal)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        onPlace(bounds, proposal)
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
    }
}

extension UIColor {
    /// WCAG 相对亮度对比度。
    func contrastRatio(with other: UIColor) -> CGFloat {
        let l1 = relativeLuminance
        let l2 = other.relativeLuminance
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    var relativeLuminance: CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        func channel(_ v: CGFloat) -> CGFloat {
            v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }
}
