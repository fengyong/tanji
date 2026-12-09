import SwiftUI

/// 平台单（抖音商单）预计到账日。
///
/// 对应 Web 版 `src/app/order-actions.js` 的 `openExpect` / `saveExpect` / `clearExpect`
/// 与 `www/index.html` 的 `#sheet-expect`：
///   说明行 → 到账日期 → 说明文案 →「保存预计到账日」（可清除）。
///
/// 与 Web 版同口径：保存成 'YYYY-MM-DDT10:00'（当天上午 10 点），
/// 这样 `Logic.expectOverdue` 的超期天数判定与 Web 完全一致。
struct ExpectPayView: View {
    let order: Order
    var onSaved: (() -> Void)?

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var day: Date
    @State private var errorText: String?

    init(order: Order, onSaved: (() -> Void)? = nil) {
        self.order = order
        self.onSaved = onSaved
        let parsed = order.expectPayAt.flatMap { Format.parseLocal($0) ?? Format.parseDay($0) }
        _day = State(initialValue: parsed ?? Format.businessCalendar.startOfDay(for: Date()))
        _errorText = State(initialValue: nil)
    }

    var body: some View {
        FormSheet(title: "平台预计到账日",
                  onCancel: { dismiss() },
                  confirmTitle: "保存",
                  onConfirm: { save() }) {
            summarySection
            dateSection
            if order.expectPayAt != nil {
                clearSection
            }
        }
        // 弹层自己的提示条宿主：由 FormSheet 挂在 List 上，这里不再重复挂。
        .storageAlertBar()
        .alert("请检查一下", isPresented: errorAlert) {
            Button("好") {}
        } message: {
            Text(errorText ?? "")
        }
    }

    /// 页内红字换成了系统弹窗：保存按钮在导航栏上，用户可能停在表单顶部，页内红字看不见。
    private var errorAlert: Binding<Bool> {
        Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })
    }

    // MARK: - 分组

    /// 「哪一单」说明行。
    private var summarySection: some View {
        Section {
            summary
                .padding(.vertical, 4)
        }
    }

    /// 到账日期 + 快捷选择；口径说明放分组页脚，不另写小标题。
    private var dateSection: some View {
        Section {
            FormFieldRow("到账日期") {
                DatePicker("到账日期", selection: $day, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("快捷选择")
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
                WrapLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(Self.quickOffsets, id: \.self) { offset in
                        FormChoiceChip(title: Self.quickTitle(offset),
                                       selected: matchesQuickOffset(offset)) {
                            day = Format.businessCalendar.date(byAdding: .day, value: offset, to: Date()) ?? Date()
                        }
                    }
                }
            }
        } footer: {
            Text("把约定日期落下来。到期还未到账时，详情和收款页会标红提醒你查看平台结算状态。")
                .listRowBackground(Color.clear)
        }
    }

    /// 清除入口只在已设过预计到账日时出现。
    private var clearSection: some View {
        Section {
            Button(role: .destructive) {
                clear()
            } label: {
                Text("清除预计到账日")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// 快捷项的选中态：到账日期与「今天 + offset 天」是同一个日历日才算选中。
    private func matchesQuickOffset(_ offset: Int) -> Bool {
        guard let target = Format.businessCalendar.date(byAdding: .day, value: offset, to: Date()) else { return false }
        return Format.businessCalendar.isDate(day, inSameDayAs: target)
    }

    // MARK: - 说明行

    private var summary: some View {
        RowItem(title: order.store,
                subtitle: "抖音商单，尾款 \(Format.fmtMoney(Logic.unFin(order, payments: model.payments), masked: model.privacyHidden)) 由平台结算",
                titleColor: Theme.ink,
                leading: {
                    Chip(text: "平台结算", ink: Theme.blue, background: Theme.blueSoft)
                },
                trailing: {
                    EmptyView()
                })
    }

    private static let quickOffsets = [0, 1, 3, 7]

    private static func quickTitle(_ offset: Int) -> String {
        switch offset {
        case 0: return "今天"
        case 1: return "明天"
        default: return "\(offset) 天后"
        }
    }

    // MARK: - 保存 / 清除

    private func save() {
        let value = "\(Format.dayString(day))T10:00"
        guard Logic.validDateTime(value) else {
            errorText = "先选一个有效的到账日期"
            return
        }
        Task {
            // 没存住就不提示成功、也不关弹层（横幅会说明原因）。
            guard await model.setExpectPayAt(orderId: order.id, value: value) else { return }
            model.showToast("已记下预计 \(Format.fmtD(value)) 到账")
            dismiss()
            onSaved?()
        }
    }

    private func clear() {
        Task {
            guard await model.setExpectPayAt(orderId: order.id, value: nil) else { return }
            model.showToast("已清除预计到账日")
            dismiss()
            onSaved?()
        }
    }
}
