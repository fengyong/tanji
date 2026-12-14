import SwiftUI

/// 表单弹层外壳：系统导航栏（左「取消」· 居中标题 · 右主操作）+ 内嵌分组列表。
///
/// 各表单（订单、收款、催收跟进、到账日、账号）共用这一套，只做外壳与行样式，
/// 校验与保存流程仍由各表单自己负责。
/// 没有主操作的弹层（只是浏览、或点中一行就结束）传 `confirmTitle: nil`。
/// 提示条宿主挂在 List 上而不是最外层：这样提示条落在导航栏下方，不压标题。
struct FormSheet<Content: View>: View {
    /// 导航栏标题。
    let title: String
    /// 左上角按钮文案（用图标时是它的可访问性标签）。
    var cancelTitle: String = "取消"
    /// 左上角按钮的图标；nil = 显示 cancelTitle 文字。信息类弹层用叉号，和设置页一致。
    var cancelSystemImage: String? = nil
    let onCancel: () -> Void
    /// 右上角主操作文案；nil = 这个弹层没有主操作（只是浏览，或点中一行就结束）。
    var confirmTitle: String? = "保存"
    var confirmDisabled: Bool = false
    /// 主操作的可访问性标识；空串时不加。
    var confirmIdentifier: String = ""
    /// 主操作左边的附加按钮（账号表单的隐私开关用）。
    var tools: AnyView? = nil
    /// 主操作；confirmTitle 为 nil 时不用。
    var onConfirm: (() -> Void)? = nil
    /// 列表内容：若干 Section。
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            List {
                content
                    // 行修饰符挂在整块内容上会透传给里面的 Section 和行，
                    // 各表单不必逐行重复；页脚要露底色的话在页脚上自己清掉。
                    .listRowBackground(Theme.card)
                    .listRowSeparatorTint(Theme.line)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(ScreenBackground())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            // toolbar 必须挂在导航栈里面的列表上：表单是 sheet，外层没有导航栏，
            // 挂在外面的话「取消」和主操作按钮根本画不出来。
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    cancelButton
                }
                if let tools {
                    ToolbarItem(placement: .topBarTrailing) { tools }
                    // 不放系统分隔的话，哪怕各占一个 ToolbarItem，系统还是会并进同一个玻璃胶囊。
                    if confirmTitle != nil, #available(iOS 26.0, *) {
                        ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    }
                }
                if let confirmTitle, let onConfirm {
                    ToolbarItem(placement: .topBarTrailing) {
                        confirmButton(title: confirmTitle, action: onConfirm)
                    }
                }
            }
            .toastHost()
        }
    }

    @ViewBuilder
    private var cancelButton: some View {
        if let cancelSystemImage {
            Button(action: onCancel) { Image(systemName: cancelSystemImage) }
                .accessibilityLabel(cancelTitle)
        } else {
            Button(cancelTitle, action: onCancel)
        }
    }

    @ViewBuilder
    private func confirmButton(title: String, action: @escaping () -> Void) -> some View {
        let button = Button(title, action: action)
            .bold()
            .disabled(confirmDisabled)
        if confirmIdentifier.isEmpty {
            button
        } else {
            button.accessibilityIdentifier(confirmIdentifier)
        }
    }
}

/// 表单行：左标签、右内容（对应 Web 版 .frow 的系统列表版）。
///
/// 行内边距与分隔线由 List 负责，这里只排版面：标签靠左，内容靠右收齐。
struct FormFieldRow<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .font(Theme.body(17))
                .foregroundStyle(Theme.ink)
            content
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

/// 表单里的单选药丸（服务商预设、收款方式、快速记录、账号单选共用）。
/// 文字药丸按 `labelMinHeight` 垫底，和带头像 / 对勾的账号药丸一样高，同一页几种药丸大小一致。
///
/// 用系统按钮样式而不是自绘胶囊：选中 / 未选的样式类型不同，
/// 只能用 `if` 分两个分支写，三目运算符没法在两种 ButtonStyle 之间选。
struct FormChoiceChip: View {
    let title: String
    let selected: Bool
    /// 可访问性标识；空串时不加（账号表单的等级药丸等需要精确定位的调用方传入）。
    var identifier: String = ""
    /// 可访问性标签；空串时不加。
    var accessibilityLabel: String = ""
    let action: () -> Void

    /// 药丸内容区的最小高度。系统按钮样式的高度跟着标签内容走：纯文字的比带头像 / 对勾的矮 2pt，
    /// 同一页里几种药丸摆在一起就大小不一。文字药丸和账号药丸都按它垫底，整页药丸一样高。
    /// 只垫底不写死：大字号下内容更高时照常长高。
    static let labelMinHeight: CGFloat = 20

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.body(15, weight: .semibold))
                .foregroundStyle(selected ? Theme.onAccent : Theme.ink)
                .frame(minHeight: FormChoiceChip.labelMinHeight)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(selected ? Theme.ink : Theme.paperDeep, in: Capsule())
                .overlay(Capsule().stroke(selected ? .clear : Theme.line, lineWidth: 1))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .modifier(ChipIdentifier(identifier: identifier))
        .modifier(ChipAccessibilityLabel(label: accessibilityLabel))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 标识 / 标签只在非空时挂：`if` 分支已经占掉了 body，这里用小 modifier 收拢，
/// 现有不传这两个参数的调用点不受影响。
private struct ChipIdentifier: ViewModifier {
    let identifier: String

    func body(content: Content) -> some View {
        if identifier.isEmpty {
            content
        } else {
            content.accessibilityIdentifier(identifier)
        }
    }
}

private struct ChipAccessibilityLabel: ViewModifier {
    let label: String

    func body(content: Content) -> some View {
        if label.isEmpty {
            content
        } else {
            content.accessibilityLabel(label)
        }
    }
}
