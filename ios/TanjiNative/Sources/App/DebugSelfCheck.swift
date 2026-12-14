import Foundation
import UserNotifications

#if DEBUG
/// 调试自检钩子（仅 Debug 构建，Release 不含）：
///   -tanji-tab N      启动后直接落到第 N 个 Tab
///   -tanji-settings   启动后直接打开设置页
///   -tanji-export     启动后把三种导出各写一份到「探记」文件夹
///   -tanji-reset      启动后把当前数据空间重置成 Demo 种子（UI 测试用，保证每次跑的状态一样）
///   -tanji-privacy-hidden 启动后强制金额隐私（仅 UI 测试）
///   -tanji-privacy-visible 启动后强制金额可见（仅 UI 测试）。隐藏状态是跨启动保留的，
///                       上一轮用例留下的隐藏状态会影响下一轮；要「金额可见」开头的用例带上它。
///   -tanji-toast      启动后立刻弹一条提示条（截图自测玻璃浮层用）
///   -tanji-form       启动后直接弹出「新建预约」表单（截图自测深色下的输入控件用）
///   -tanji-import     启动后直接弹出「恢复 JSON 备份」确认弹层（内容取当前数据；仅截图自测，
///                       要和 -tanji-settings 一起给）
///   -tanji-notify-denied 把通知中心换成「系统权限已被拒」的假实现（仅 UI 测试：
///                       XCUITest 没法重置通知权限，真机上也没法稳定复现「被拒」）
enum DebugSelfCheck {
    static var arguments: [String] { ProcessInfo.processInfo.arguments }

    static var tab: Int? {
        guard let index = arguments.firstIndex(of: "-tanji-tab"), index + 1 < arguments.count,
              let value = Int(arguments[index + 1]), (0..<5).contains(value) else { return nil }
        return value
    }

    static var openSettings: Bool { arguments.contains("-tanji-settings") }

    static var exportOnLaunch: Bool { arguments.contains("-tanji-export") }

    static var resetOnLaunch: Bool { arguments.contains("-tanji-reset") }

    static var forceAmountHidden: Bool { arguments.contains("-tanji-privacy-hidden") }

    static var forceAmountVisible: Bool { arguments.contains("-tanji-privacy-visible") }

    /// 启动后立刻弹一条提示条：截图自测玻璃浮层用。
    static var showToastOnLaunch: Bool { arguments.contains("-tanji-toast") }

    /// 启动后弹一条**不着色**的提示条。
    ///
    /// 提示条正式样式是「品牌墨绿着色的玻璃」，墨绿 tint 不透明度 0.88，
    /// 静态截图里几乎看不出玻璃和实色胶囊的区别。这条开关去掉着色，
    /// 露出系统玻璃原色（透底 + 边缘折射），用来肉眼确认 `glassEffect` 真的在渲染。
    static var showPlainGlassToast: Bool { arguments.contains("-tanji-toast-clear") }

    /// 启动后直接弹出新建预约表单：截图自测深色下的输入控件用。
    static var openOrderForm: Bool { arguments.contains("-tanji-form") }

    /// 启动后直接弹出「恢复 JSON 备份」确认弹层（内容取当前数据；仅截图自测，
    /// 要和 -tanji-settings 一起给）：系统文件选择器自动化点不进去。
    static var showImportPreviewOnLaunch: Bool { arguments.contains("-tanji-import") }

    /// 把通知中心换成「系统权限已被拒」的假实现（仅 UI 测试）。
    static var forceNotifyDenied: Bool { arguments.contains("-tanji-notify-denied") }

    /// 自动在五个标签页之间切换并输出主线程帧间隔统计（仅 Debug 性能验证）。
    static var tabSwitchPerfProbe: Bool { arguments.contains("-tanji-tab-perf") }

}

/// 「系统通知权限已被拒」的假通知中心：不排任何通知，只如实回答权限状态。
struct DebugDeniedNotificationCenter: NotificationManaging {
    func authorizationStatus() async -> NotificationAuthorization { .denied }

    func requestAuthorization() async throws -> Bool { false }

    func pendingNotificationRequests() async -> [UNNotificationRequest] { [] }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {}

    func add(_ request: UNNotificationRequest) async throws {}
}
#endif
