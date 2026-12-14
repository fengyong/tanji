#if DEBUG
import Foundation
import QuartzCore

/// 临时性能探针（仅 Debug，启动参数 `-tanji-tab-perf`）：
/// 自动切换五个标签页，并用 CADisplayLink 记录主线程帧间隔。
///
/// 目的不是精确复现手指点击，而是看“选中新标签页 → 新页面布局”是否让主线程整帧卡住。
/// 结果直接打印到 stdout，可用 simctl launch --console / devicectl process launch --console 收集。
@MainActor
final class TabSwitchPerfProbe {
    static let shared = TabSwitchPerfProbe()

    private var displayLink: CADisplayLink?
    private var collecting = false
    private var intervals: [Double] = []
    private var lastTimestamp: CFTimeInterval?
    private var phaseRows: [String] = []

    func run(nav: NavigationState) async {
        let link = CADisplayLink(target: self, selector: #selector(frame))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link

        // iOS 可能恢复上一次选中的 Tab；先固定到首页，再从首页开始跑固定的切换顺序。
        nav.selectedTab = .home
        // 等首屏、提示条和导航栏的入场动画结束。
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        await measure("idle_before") {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }

        for tab in AppTab.allForProbe {
            await measure("first_\(tab.probeName)") {
                nav.selectedTab = tab
                try? await Task.sleep(nanoseconds: 750_000_000)
            }
        }
        for round in 1...2 {
            for tab in AppTab.allForProbe {
                await measure("warm\(round)_\(tab.probeName)") {
                    nav.selectedTab = tab
                    try? await Task.sleep(nanoseconds: 750_000_000)
                }
            }
        }
        await measure("idle_after") {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }

        for row in phaseRows { print(row) }
        finish()
    }

    private func measure(_ name: String, _ body: () async -> Void) async {
        intervals = []
        lastTimestamp = nil
        collecting = true
        await body()
        collecting = false
        lastTimestamp = nil
        phaseRows.append(report(name: name))
    }

    @objc private func frame(_ link: CADisplayLink) {
        guard collecting else { return }
        if let last = lastTimestamp {
            intervals.append((link.timestamp - last) * 1000)
        }
        lastTimestamp = link.timestamp
    }

    private func report(name: String) -> String {
        let values = intervals.sorted()
        guard !values.isEmpty else { return "TAB_PERF phase=\(name) frames=0" }
        let median = values[values.count / 2]
        let p95 = values[min(values.count - 1, Int(Double(values.count) * 0.95))]
        let maxValue = values.last ?? 0
        let over15 = values.filter { $0 > median * 1.5 }.count
        let over20 = values.filter { $0 > median * 2.0 }.count
        let over33 = values.filter { $0 > 33.4 }.count
        return String(format: "TAB_PERF phase=%@ frames=%d median=%.1fms p95=%.1fms max=%.1fms >1.5x=%d >2x=%d >33ms=%d",
                      name, values.count, median, p95, maxValue, over15, over20, over33)
    }

    private func finish() {
        displayLink?.invalidate()
        displayLink = nil
        print("TAB_PERF_DONE")
        // 探针是 Debug-only 的一次性运行：退出，方便控制台命令收尾。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            exit(0)
        }
    }
}
#endif

private extension AppTab {
    static var allForProbe: [AppTab] { [.trip, .orders, .pay, .stats, .home] }
    var probeName: String {
        switch self {
        case .home: return "home"
        case .trip: return "trip"
        case .orders: return "orders"
        case .pay: return "pay"
        case .stats: return "stats"
        }
    }
}
