import SwiftUI

/// 记一次催收跟进（不含金额的沟通痕迹）。
///
/// 对应 Web 版 `src/app/order-actions.js` 的 `openRemind` / `saveRemind`
/// 与 `www/index.html` 的 `#sheet-remind`：
///   说明行 → 快速记录 chips → 对方答复输入框 → 说明文案 →「记下这次跟进」。
///
/// 与 Web 版口径一致：只记「什么时候问的、对方怎么答」，不带金额；
/// 跟进痕迹上限 50 条（超出时最早一条被挤出），时间自动取现在。
struct RemindLogView: View {
    let order: Order
    var onSaved: (() -> Void)?

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var note = ""
    /// 正在落盘：提交按钮点了之后到弹层关掉之前，不再接受第二次点击。
    @State private var saving = false
    @StateObject private var submission = RemindLogSubmission()

    /// Web 版的快捷回复文案（`REMIND_QUICK`）。
    private static let quickReplies = ["说这周给", "说月底统一结", "财务走流程", "没回复/不接", "已转对公", "说拍完再结"]

    var body: some View {
        FormSheet(title: "记一次催收跟进",
                  onCancel: { dismiss() },
                  confirmTitle: "记下",
                  confirmDisabled: saving,
                  confirmIdentifier: "remind.save",
                  onConfirm: { save() }) {
            summarySection
            inputSection
        }
        // 弹层自己的提示条宿主：由 FormSheet 挂在 List 上，这里不再重复挂。
        .storageAlertBar()
    }

    // MARK: - 分组

    /// 「哪一单」说明行。
    private var summarySection: some View {
        Section {
            summary
                .padding(.vertical, 4)
        }
    }

    /// 快速记录 + 对方答复；口径说明放分组页脚，不另写小标题。
    private var inputSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("快速记录")
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
                WrapLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(Self.quickReplies, id: \.self) { item in
                        FormChoiceChip(title: item, selected: note == item) {
                            note = item
                        }
                    }
                }
            }
            .disabled(saving || submission.hasSubmitted)
            TextField("如：财务走流程，15 号打款", text: $note, axis: .vertical)
                .lineLimit(2...4)
                .font(Theme.body(17))
                .foregroundStyle(Theme.ink)
                .accessibilityIdentifier("remind.note")
                .disabled(saving || submission.hasSubmitted)
                .onChange(of: note) { _, newValue in
                    if newValue.count > 200 {
                        note = String(newValue.prefix(200))
                    }
                }
        } footer: {
            Text("只记「什么时候问的、对方怎么答」，不含金额。想几天后再提醒，记完可用详情页的 1 / 3 / 7 天按钮。")
                .listRowBackground(Color.clear)
        }
    }

    // MARK: - 说明行

    private var summary: some View {
        RowItem(title: order.store,
                subtitle: summaryText,
                titleColor: Theme.ink,
                leading: {
                    Chip(text: "催收", ink: Theme.brandInk, background: Theme.brandSoft)
                },
                trailing: {
                    EmptyView()
                })
    }

    /// 「哪一单」+ 当前欠款天数 + 已催次数（Web 口径：只显示单子与天数，不显示金额）。
    private var summaryText: String {
        var parts: [String] = [daysText]
        let log = Logic.remindLogOf(order)
        if log.isEmpty {
            parts.append("还没催过")
        } else {
            let count = log.count >= 50 ? "50+" : "\(log.count)"
            parts.append("已催 \(count) 次，最近 \(Format.fmtDT(Logic.lastRemind(order)?.at))")
        }
        parts.append("记录时间自动取现在")
        return parts.joined(separator: " · ")
    }

    /// 欠款天数：私收单从拍摄日起算；平台单不催收。
    private var daysText: String {
        let shot = order.shotAt ?? ""
        if shot.isEmpty { return "未拍摄 · 尚未起算账期" }
        let days = Logic.overdueDays(order, payments: model.payments)
        return "欠款 \(days) 天"
    }

    // MARK: - 保存

    private func save() {
        // Web 版允许留空：留空就记一条「已催」，详情页按「已催」显示。
        // 双击保护：连点两下会记成两次跟进。
        guard !saving else { return }
        let trimmed = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        // 追加前先取条数：封顶 50 条之后 length 不再增长，事后读会把「第 51 次」报成「第 50 次」。
        let seq = Logic.remindLogOf(order).count
        let capped = seq >= 50

        saving = true
        Task {
            guard await submission.save(model: model, orderID: order.id, note: trimmed) else {
                // 没存住：不提示「已记录」，留在本页（横幅会说明原因），按钮恢复可点。
                saving = false
                return
            }
            model.showToast(capped
                            ? "已记录 · 最早一条已被挤出，只保留最近 50 次 · \(trimmed)"
                            : "已记录第 \(seq + 1) 次催收 · \(trimmed)")
            dismiss()
            onSaved?()
        }
    }
}

@MainActor
final class RemindLogSubmission: ObservableObject {
    @Published private(set) var hasSubmitted = false

    func save(model: AppModel, orderID: Int, note: String) async -> Bool {
        if hasSubmitted {
            return await model.save()
        }
        // 写盘失败也会保留追加结果，重试不能再次挤掉历史记录。
        hasSubmitted = true
        return await model.addRemindEntry(orderId: orderID, note: note)
    }
}
