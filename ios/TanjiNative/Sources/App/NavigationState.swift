import Foundation
import Combine

/// 标签页选择与提示条宿主栈。
///
/// 从 `AppModel` 拆出来单独发通知：切 Tab、登记/注销提示条宿主只让订阅这里的视图失效，
/// 不再连带把五个标签页里所有读 `model` 的页面全部重算一遍。
@MainActor
final class NavigationState: ObservableObject {

    /// 当前标签页。跨标签跳转统一改这里（`nav.selectedTab = .trip`）。
    @Published var selectedTab: AppTab = .home

    /// 提示条宿主栈（后进先出）。
    ///
    /// 设置页、订单详情这些都是 `.sheet`，盖在根页面之上；
    /// 若每层都渲染提示条，同一句话会在两层各画一次。
    /// 这里登记「当前最上层的宿主」，只有它渲染提示条。
    /// 标签页自己的宿主不进栈：它靠 `selectedTab` 判定，栈空时才渲染。
    @Published private(set) var toastHostStack: [UUID] = []

    /// 当前该显示提示条的宿主（栈顶）。
    var activeToastHostID: UUID? { toastHostStack.last }

    func registerToastHost(_ id: UUID) {
        guard !toastHostStack.contains(id) else { return }
        toastHostStack.append(id)
    }

    func unregisterToastHost(_ id: UUID) {
        toastHostStack.removeAll { $0 == id }
    }

    init() {
        #if DEBUG
        // 调试启动参数 `-tanji-tab N`：直接落到第 N 个标签页（截图 / UI 验收）。
        if let raw = DebugSelfCheck.tab, let tab = AppTab(rawValue: raw) {
            selectedTab = tab
        }
        #endif
    }
}

/// 页面用来“切到另一个标签页”的窄接口。
///
/// 页面只需要写 `selectedTab`，不需要订阅它；如果页面直接持有 `NavigationState`，
/// 每次切 Tab 都会把该页面（比如首页）一起重算，造成一次无谓的大面积布局。
/// 这个对象没有任何 `@Published`，因此持有它不会因为切页而触发重绘。
@MainActor
final class TabSwitcher: ObservableObject {
    weak var navigation: NavigationState?

    func open(_ tab: AppTab) {
        navigation?.selectedTab = tab
    }
}
