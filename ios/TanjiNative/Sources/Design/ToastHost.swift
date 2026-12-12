import SwiftUI

/// 全局轻提示宿主：把「已保存 / 已复制 / 出错了」这类短提示挂在页面最上层。
///
/// 为什么不用 RootView 里的普通 overlay：
/// 设置页、订单详情、收款表单都是 `.sheet` 呈现的，sheet 盖在 RootView 之上，
/// 挂在 RootView 的提示条会被整块遮住（实测导出后只能看见状态栏下方露出的半截）。
/// 所以每个能弹提示的页面层级都自己挂一个宿主，由 `NavigationState` 的宿主栈仲裁，
/// 保证同一时刻只有最上面那层显示提示条。
struct ToastHost: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var nav: NavigationState

    /// 本宿主的标识：入栈时登记，出栈时注销。
    @State private var hostID = UUID()

    /// 顶栏高度：提示条落到顶栏下方，不压标题。
    var topInset: CGFloat = 0

    /// 标签页宿主：不进宿主栈，靠 `selectedTab` 判定是否渲染。
    var tab: AppTab?

    private var isActive: Bool {
        if let tab { return nav.selectedTab == tab && nav.activeToastHostID == nil }
        return nav.activeToastHostID == hostID
    }

    var body: some View {
        ZStack {
            if let toast = model.toastMessage, isActive {
                ToastOverlay(message: toast,
                             actionTitle: model.toastAction?.title,
                             // 点一下先把按钮收掉再执行：动作要落盘、是异步的，
                             // 不收掉的话连点两下会执行两次，第二次撞上「已被改动」的误报。
                             action: model.toastAction == nil ? nil : { model.performToastAction() })
                    .padding(.top, 8 + topInset)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // 带动作按钮（如「撤销」）的提示条要能点：这时由当前这一层宿主接收点击。
        // 普通提示和其它宿主照旧不拦截点击。
        .allowsHitTesting(model.toastAction != nil && isActive)
        .onAppear { if tab == nil { nav.registerToastHost(hostID) } }
        .onDisappear { if tab == nil { nav.unregisterToastHost(hostID) } }
        .animation(.easeInOut(duration: 0.2), value: model.toastMessage)
    }
}

/// 顶部提示条（对应 Web 版 `.toast`）。
///
/// 它是浮在内容之上的**瞬时功能层**元素，按 HIG 的分层口径属于玻璃该出现的地方：
/// 内容层（卡片、列表行）保持实体色，只有浮层用材质。
/// 玻璃用品牌墨绿着色，是为了在任意内容上都保住白字的对比度。
struct ToastOverlay: View {
    let message: String
    /// 右侧的动作按钮（如收款后的「撤销」）；nil = 只有文字。
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    /// 玻璃对照模式：不加品牌墨绿着色，露出系统玻璃原色（仅 Debug 调试入口）。
    private var isPlainGlass: Bool {
        #if DEBUG
        return DebugSelfCheck.showPlainGlassToast
        #else
        return false
        #endif
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(message)
                .font(Theme.body(13, weight: .semibold))
                .foregroundStyle(isPlainGlass ? Theme.ink : Theme.onHero)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                // 字色照 Web 版的 .toast-act（#F3B493）；带按钮时上下内边距收窄，整条高度基本不变。
                Button(action: action) {
                    Text(actionTitle)
                        .font(Theme.body(13, weight: .bold))
                        .foregroundStyle(Color(hex: "#F3B493"))
                        .padding(.vertical, 4)
                        .padding(.horizontal, 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("toast.action")
                .accessibilityLabel("撤销这笔收款")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, action == nil ? 11 : 7)
        .frame(maxWidth: 340)
        .toastSurface(plainGlass: isPlainGlass)
        .padding(.horizontal, 24)
    }
}

private extension View {
    /// iOS 26+ 用 Liquid Glass（品牌墨绿着色，白字始终可读）；
    /// iOS 17–25 没有玻璃，回退到近乎不透明的实色胶囊。
    ///
    /// `plainGlass` 只给调试对照用：不着色，露出玻璃原色。
    @ViewBuilder
    func toastSurface(plainGlass: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if plainGlass {
                self.glassEffect(Glass.regular, in: .capsule)
            } else {
                self.glassEffect(Glass.regular.tint(Theme.heroSurface.opacity(0.88)), in: .capsule)
            }
        } else {
            self.background(Theme.heroSurface.opacity(0.97), in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
        }
    }
}

// MARK: - 顶栏避让

/// 顶栏高度偏好键：页面顶栏上报自己的高度，提示条据此避让。
private struct ToastTopInsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        // 嵌套顶栏取更高的那个（外层顶栏 + 内层顶栏）
        value = max(value, nextValue())
    }
}

extension View {
    /// 标记这是页面的顶栏：提示条会自动落到它下方。
    ///
    /// 用测量而不是写死像素值：顶栏高度会随标题文案、动态字号变化，
    /// 写死的数值迟早会压住标题。
    func toastTopAnchor() -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: ToastTopInsetKey.self, value: proxy.size.height)
            }
        }
    }

    /// 在视图最上层挂一条全局提示条。
    ///
    /// 根页面（`RootView`）与每个 sheet 的内容视图都要调用，
    /// 这样无论提示是在标签页里触发、还是在设置页 / 详情页里触发，都能看见。
    /// 顶栏标了 `toastTopAnchor()` 的话，提示条会自动避让。
    func toastHost() -> some View {
        modifier(ToastHostModifier(tab: nil))
    }

    /// 标签页用的宿主：始终挂在页面里，只靠 `selectedTab` 决定渲染哪一个。
    ///
    /// 标签页里提示条要落在**导航栏下方**，所以宿主不能挂在标签页外面
    /// （那样会盖住导航栏）。原来只有当前标签页才挂宿主，切 Tab 时 if/else 分支一翻转，
    /// SwiftUI 认定视图身份变了，旧页销毁、新页从零重建；宿主栈的登记/注销还会让全 app 重算。
    /// 现在五个标签页各挂一个常驻宿主，谁可见由 `selectedTab` 判定，切换不再重建页面。
    func toastHost(tab: AppTab) -> some View {
        modifier(ToastHostModifier(tab: tab))
    }
}

/// 提示条宿主修饰器：读顶栏高度 → 渲染提示条。
private struct ToastHostModifier: ViewModifier {
    @State private var topInset: CGFloat = 0
    var tab: AppTab?

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(ToastTopInsetKey.self) { topInset = $0 }
            .overlay {
                ToastHost(topInset: topInset, tab: tab)
            }
    }
}
