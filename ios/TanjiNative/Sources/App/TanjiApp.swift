import SwiftUI
import UIKit

@main
struct TanjiApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var nav = NavigationState()
    @StateObject private var tabSwitcher = TabSwitcher()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(nav)
                .environmentObject(tabSwitcher)
                .tint(Theme.brand)
                .task {
                    await model.load()
                    #if DEBUG
                    // UI 测试用：重置成 Demo 种子，保证每次跑的初始状态一致。
                    if DebugSelfCheck.resetOnLaunch { await model.resetToDemoSeed() }
                    if DebugSelfCheck.openSettings { model.settingsPresented = true }
                    if DebugSelfCheck.exportOnLaunch {
                        _ = try? BackupService.exportJSON(model.data)
                        _ = try? BackupService.exportCSV(model.data)
                        _ = try? BackupService.exportSQLite()
                    }
                    // 两个参数同时给时以「隐藏」为准：先设可见，再设隐藏。
                    if DebugSelfCheck.forceAmountVisible { AmountPrivacy.setHidden(false) }
                    if DebugSelfCheck.forceAmountHidden { AmountPrivacy.setHidden(true) }
                    // `-tanji-toast-clear` 也要弹提示条，只是渲染成不着色的玻璃对照样式。
                    if DebugSelfCheck.showToastOnLaunch || DebugSelfCheck.showPlainGlassToast {
                        model.showToast("已保存到「文件 › 探记」")
                    }
                    if DebugSelfCheck.openOrderForm {
                        model.debugOpenOrderForm = true
                    }
                    // 要赶在下面的 syncNotifications 之前换掉通知中心。
                    if DebugSelfCheck.forceNotifyDenied {
                        Notifications.center = DebugDeniedNotificationCenter()
                    }
                    #endif
                    await model.restoreAmountPrivacy()
                    await model.syncNotifications()
                    model.refreshDayContext()
                    #if DEBUG
                    if DebugSelfCheck.tabSwitchPerfProbe {
                        await TabSwitchPerfProbe.shared.run(nav: nav)
                    }
                    #endif
                }
        }
    }
}

/// 五个主 Tab + 设置页 + 顶部提示。
struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var nav: NavigationState
    @EnvironmentObject private var tabSwitcher: TabSwitcher
    /// 系统「文字大小」档位。写进全局缩放器后，所有品牌字号跟着放大。
    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.scenePhase) private var scenePhase
    /// 持有全局缩放器并订阅它：字号档一变，这里重绘，子视图重新求值。
    @ObservedObject private var scale = ThemeScale.shared

    var body: some View {
        Group {
            if model.ready && model.privacyReady {
                loadedContent
            } else {
                ZStack {
                    ScreenBackground()
                    ProgressView("正在载入探记")
                        .foregroundStyle(Theme.sub)
                }
            }
        }
        .onAppear {
            ThemeScale.shared.sizeCategory = sizeCategory
            tabSwitcher.navigation = nav
        }
        .onChange(of: sizeCategory) { _, newValue in
            ThemeScale.shared.sizeCategory = newValue
        }
        // 跨日时“今天 / 今日行程 / 逾期天数”要自动翻篇。
        // 系统时间变更通知覆盖午夜、时区和手动改时间；scenePhase 覆盖后台过夜后回前台。
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.refreshDayContext() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            model.refreshDayContext()
        }
    }

    private var loadedContent: some View {
        ZStack(alignment: .top) {
            // 每个主标签页是独立的导航栈：层级导航手势、大标题折叠、
            // 返回按钮都由系统接管，不再自绘顶栏。
            //
            // 提示条宿主挂在**当前标签页**的内容里：这样它落在导航栏下方
            // 而不是压住导航栏；只挂当前页也保证宿主栈顶始终是可见的那一层。
            TabView(selection: $nav.selectedTab) {
                NavigationStack { HomeView().toastHost(tab: .home) }
                    .tabItem { Label("首页", systemImage: "house.fill") }
                    .tag(AppTab.home)
                NavigationStack { TripView().toastHost(tab: .trip) }
                    .tabItem { Label("行程", systemImage: "calendar") }
                    .tag(AppTab.trip)
                NavigationStack { OrdersView().toastHost(tab: .orders) }
                    .tabItem { Label("订单", systemImage: "list.bullet.rectangle.fill") }
                    .tag(AppTab.orders)
                NavigationStack { PayView().toastHost(tab: .pay) }
                    .tabItem { Label("收款", systemImage: "creditcard.fill") }
                    .tag(AppTab.pay)
                    .badge(model.overdueBadgeCount)
                NavigationStack { StatsView().toastHost(tab: .stats) }
                    .tabItem { Label("统计", systemImage: "chart.bar.xaxis") }
                    .tag(AppTab.stats)
            }
            .sheet(isPresented: $model.settingsPresented) {
                SettingsView()
            }
            .fullScreenCover(isPresented: $model.needsDataSpaceChoice) {
                DataSpaceChoiceView()
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.toastMessage)
        // 字号上限放到 AX5（相对默认档 2.82 倍，是 HIG 要求的最高档）。
        //
        // 下限仍然夹在 `.large`：品牌字号是按 `.large` 档定的基准，
        // 允许更小的话整套字号会缩到基准以下，等于悄悄改了版面。
        //
        // 之前这里封在 AX4，是因为 AX5 下订单行的三个并排状态标签会把整行撑宽、
        // 把内容顶出屏幕。现在内容宽度由 `PageScroll` 钉在可视区宽度上，
        // 标签行也改成了可折行布局，溢出根因已解；AX5 的横向越界情况
        // 由 `UITests/TanjiAXOverflowProbe.swift` 逐页量过。
        .dynamicTypeSize(.large ... .accessibility5)
        // 存储异常（读不出来 / 写不进去）要一直露在所有标签页上方。
        .storageAlertBar()
    }
}
