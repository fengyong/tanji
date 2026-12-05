import XCTest

/// 动态字号横向溢出探针（诊断用，默认不做断言）。
///
/// 背景：AX4（accessibility-extra-extra-large）下，自绘的卡片行会把内容撑到屏幕宽度之外，
/// ScrollView 的内容因此被居中，左右两侧同时被裁掉——肉眼看截图只能看到「字被切了」，
/// 说不清是哪一行撑的。
///
/// 这个探针把五个标签页上的每个可访问元素都量一遍，列出**横向越界**的元素
/// （minX < 0 或 maxX > 屏宽），并把结果写进测试日志和附件，用来定位是谁把版面撑宽的。
///
/// 单独跑（AX4 档位）：
///   xcrun simctl ui booted content_size accessibility-extra-extra-large
///   xcodebuild test -only-testing:TanjiNativeUITests/TanjiAXOverflowProbe \
///     -destination 'platform=iOS Simulator,name=iPhone 13 mini'
///
/// 断言开关：把 `TANJI_AX_OVERFLOW_STRICT` 环境变量设为 1 时，越界元素会让测试失败。
final class TanjiAXOverflowProbe: XCTestCase {

    /// 允许的越界余量（pt）。系统导航栏/标签栏的装饰层偶尔会贴边，留一点容差。
    private let tolerance: CGFloat = 1.0

    func testReportHorizontalOverflow() {
        let app = XCUIApplication()
        app.launchArguments = ["-tanji-reset"]
        app.launch()
        sleep(UInt32(3))

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 5), "拿不到主窗口")
        let screenWidth = window.frame.width

        var sections: [String] = []

        func describe(_ element: XCUIElement) -> String {
            let label = element.label.isEmpty ? "" : "「\(element.label)」"
            return "\(element.elementType.rawValue)\(label)"
        }

        func offenders(in root: XCUIElement) -> [String] {
            var found: [String] = []

            /// 横向滚动容器里的内容超出视口是**正常**的（行程页的星期条就是横滚的），
            /// 不能当成版面越界。判据：滚动容器自己的视口在屏内，而内容比视口还宽。
            func isHorizontalScroller(_ element: XCUIElement) -> Bool {
                guard element.elementType == .scrollView else { return false }
                let viewport = element.frame
                guard viewport.width > 0, viewport.width <= screenWidth + tolerance else { return false }
                let kids = element.children(matching: .any).allElementsBoundByIndex
                return kids.contains { $0.frame.maxX > viewport.maxX + tolerance }
            }

            func scan(_ element: XCUIElement, path: String, inHorizontalScroller: Bool) {
                let here = path.isEmpty ? describe(element) : path + " > " + describe(element)
                let children = element.children(matching: .any).allElementsBoundByIndex
                let skip = inHorizontalScroller || isHorizontalScroller(element)

                let frame = element.frame
                if !skip, frame.width > 0, frame.height > 0 {
                    let overLeft = -frame.minX
                    let overRight = frame.maxX - screenWidth
                    if overLeft > tolerance || overRight > tolerance {
                        let kind = children.isEmpty ? "叶子" : "容器"
                        found.append(String(
                            format: "[%@] 宽=%.0f 越左=%.1f 越右=%.1f frame=%@  ← %@",
                            kind,
                            frame.width,
                            overLeft,
                            overRight,
                            "\(frame)",
                            here
                        ))
                    }
                }

                for child in children { scan(child, path: here, inHorizontalScroller: skip) }
            }

            scan(root, path: "", inHorizontalScroller: false)
            return found
        }

        for tab in ["首页", "行程", "订单", "收款", "统计"] {
            let button = app.tabBars.buttons[tab]
            if button.waitForExistence(timeout: 5) {
                button.tap()
                sleep(UInt32(1.2))
            }
            let found = offenders(in: window)
            sections.append("── \(tab)页：\(found.isEmpty ? "无横向越界" : "\(found.count) 处越界")\n"
                            + found.joined(separator: "\n"))
        }

        let report = "屏宽 \(screenWidth)pt\n" + sections.joined(separator: "\n")
        print("===== AX 横向溢出报告 =====\n\(report)\n============================")

        let attachment = XCTAttachment(string: report)
        attachment.name = "AX横向溢出报告"
        attachment.lifetime = .keepAlways
        add(attachment)

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "AX溢出现场"
        shot.lifetime = .keepAlways
        add(shot)

        if ProcessInfo.processInfo.environment["TANJI_AX_OVERFLOW_STRICT"] == "1" {
            XCTAssertTrue(sections.allSatisfy { $0.contains("无横向越界") },
                          "有元素横向越界：\n" + report)
        }
    }
}
