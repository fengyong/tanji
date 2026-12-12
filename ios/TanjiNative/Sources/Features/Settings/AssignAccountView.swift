import SwiftUI

/// 批量把未指定账号的订单改挂到某个账号。
///
/// 界面层已换成 `FormSheet`（系统导航栏 + 内嵌分组列表，行尾打勾表示选中），
/// 勾选与改挂的口径没变。
///
/// 订单逐条勾选（默认全选，可全选 / 全不选），再选目标账号，点底部的「改挂选中的 N 笔」。
/// 改完如果还有没指定的，留在本页接着改下一批；全部挂完才关闭。
struct AssignAccountView: View {
    var onSaved: (() -> Void)?

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedAccountId: Int?
    @State private var selectedOrderIds: Set<Int> = []
    @State private var running = false

    private var unassigned: [Order] {
        model.orders
            .filter { $0.accountId == nil }
            .sorted { ($0.appt, $0.id) < ($1.appt, $1.id) }
    }

    private var allSelected: Bool {
        !unassigned.isEmpty && selectedOrderIds.count == unassigned.count
    }

    private var canRun: Bool {
        !running && !selectedOrderIds.isEmpty && selectedAccountId != nil
    }

    private var actionTitle: String {
        selectedOrderIds.isEmpty ? "改挂选中的订单" : "改挂选中的 \(selectedOrderIds.count) 笔"
    }

    var body: some View {
        FormSheet(title: "批量改挂订单", onCancel: { dismiss() }, confirmTitle: nil) {
            Section {
                if model.accounts.isEmpty {
                    Text("还没有账号。先回到「我的账号」新建一个，再来改挂。")
                        .font(Theme.body(15))
                        .foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(model.accounts) { account in
                        accountOption(account)
                    }
                }
            } header: {
                Text("挂到哪个账号")
            }

            Section {
                if unassigned.isEmpty {
                    EmptyState(title: "没有未指定的订单",
                               subtitle: "所有订单都已经挂上账号了",
                               systemImage: "checkmark.circle")
                } else {
                    Button(allSelected ? "全不选" : "全选") {
                        allSelected ? selectedOrderIds.removeAll() : seedSelection()
                    }
                    .font(Theme.body(15, weight: .semibold))
                    .foregroundStyle(Theme.brandInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .buttonStyle(.pressable)
                    ForEach(unassigned) { order in
                        orderRow(order)
                    }
                }
            } header: {
                HStack(spacing: 8) {
                    Text("选订单")
                    Spacer(minLength: 0)
                    Text(selectedOrderIds.isEmpty ? "还没勾选" : "已选 \(selectedOrderIds.count) / \(unassigned.count) 笔")
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.sub)
                        .monospacedDigit()
                }
            } footer: {
                Text("先选账号，再勾选要改挂的订单。个别挂错的，之后可在订单编辑里单独修改。")
            }
        }
        // 按钮钉在底部：订单多的时候不用滚到最后才够得着。
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PrimaryButton(title: actionTitle) {
                run()
            }
            .disabled(!canRun)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(.regularMaterial)
        }
        .storageAlertBar()
        .onAppear {
            seedSelection()
            // 默认选中第一个账号（与 Web 版 assign-open 同口径）。
            if selectedAccountId == nil {
                selectedAccountId = model.accounts.first?.id
            }
        }
        // 改挂一批后，剩下的订单重新默认全选，方便接着挂到另一个账号。
        .onChange(of: unassigned.map(\.id)) { _, _ in seedSelection() }
    }

    // MARK: - 订单（多选）

    private func orderRow(_ order: Order) -> some View {
        let on = selectedOrderIds.contains(order.id)
        return Button {
            if on {
                selectedOrderIds.remove(order.id)
            } else {
                selectedOrderIds.insert(order.id)
            }
        } label: {
            HStack(spacing: 10) {
                CheckBox(isOn: on)
                VStack(alignment: .leading, spacing: 3) {
                    Text(order.store)
                        .font(Theme.body(15, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Text("\(order.cat) · 预约 \(Format.fmtDT(order.appt))")
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.sub)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                MoneyText(value: order.price, masked: model.privacyHidden,
                          font: Theme.body(13, weight: .semibold))
            }
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("\(order.store)，\(order.cat)，预约 \(Format.fmtDT(order.appt))")
        .accessibilityValue(on ? "已选中" : "未选中")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: - 目标账号（单选）

    /// 目标账号是单选：行尾打勾（系统列表的样式），不用自绘的圆形单选钮。
    private func accountOption(_ account: Account) -> some View {
        let selected = selectedAccountId == account.id
        let count = model.orders.filter { $0.accountId == account.id }.count
        return Button {
            // 再点一次不取消，避免出现「没选账号」的中间态。
            selectedAccountId = account.id
        } label: {
            HStack(spacing: 10) {
                AccountAvatar(account: account, size: 30)
                Text(account.name)
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(count) 单")
                    .font(Theme.body(15))
                    .foregroundStyle(Theme.sub)
                    .monospacedDigit()
                Image(systemName: "checkmark")
                    .font(Theme.body(13, weight: .semibold))
                    .foregroundStyle(Theme.brand)
                    .opacity(selected ? 1 : 0)
            }
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("\(account.name)，\(count) 单")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 执行

    private func seedSelection() {
        selectedOrderIds = Set(unassigned.map(\.id))
    }

    private func run() {
        guard let id = selectedAccountId, let account = model.account(id),
              !selectedOrderIds.isEmpty else { return }
        let ids = selectedOrderIds
        let count = ids.count
        running = true
        Task {
            let saved = await model.assignOrders(ids: ids, to: id)
            running = false
            if saved {
                model.showToast("已把 \(count) 笔订单改挂到「\(account.name)」")
                if unassigned.isEmpty {
                    dismiss()
                    onSaved?()
                }
            } else {
                model.showToast("没保存成功，改动只在内存里。请先到「数据与备份」导出 JSON，再重试。")
            }
        }
    }
}

/// 多选框：勾选后填品牌色并打勾。
private struct CheckBox: View {
    let isOn: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isOn ? Theme.brand : Color.clear)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isOn ? Theme.brand : Color(hex: "#B9BDB5"), lineWidth: 1.5)
            if isOn {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 21, height: 21)
    }
}
