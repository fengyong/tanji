import SwiftUI

/// 确认收款（金额可改）。
///
/// 对应 Web 版 `src/app/order-actions.js` 的 `openPay` + `www/index.html` 的 `#sheet-pay`：
///   本次入账（大号金额输入）→ 隐私说明（金额隐藏时）→ 单据信息 → 收款方式。
///
/// 原生版在 Web 弹层之上补了三项（Web 那边没有，但收款本身需要）：
///   - 金额可改（默认填该单待收额，且不允许超过待收额）；
///   - 到账时间可选（默认现在）；
///   - 备注可选。
///   - 本次入账只收正整数（用户 2026-12-12 定：金额不要小数）；预填的待收额原样确认时不受此限。
///
/// 保存：`await model.addPayment(Payment(oid:kind:amount:at:method:note:))` → 关闭弹层 → `onSaved?()`。
struct PaymentFormView: View {
    let order: Order
    var kind: String
    var onSaved: (() -> Void)?

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var amountText: String
    @State private var method: String
    @State private var paidAt: Date
    @State private var note: String
    @StateObject private var submission = PaymentSubmission()
    /// 正在落盘：提交按钮点了之后到弹层关掉之前，不再接受第二次点击。
    /// 金额是在点击时算好的，连点两下会把同一笔钱记两遍。
    @State private var saving = false
    /// 页内红字换成了系统弹窗；`submission.errorText` 是 private(set) 清不掉，
    /// 弹窗只认 false→true，第二次失败文案相同时也得再弹，所以用这个标记记「已读过弹窗」。
    @State private var errorAlertDismissed = false
    /// 金额输入框是否正在编辑：数字键盘没有回车键，靠键盘上方的「完成」浮钮收起。
    @FocusState private var amountFocused: Bool

    init(order: Order, kind: String, onSaved: (() -> Void)? = nil) {
        self.order = order
        self.kind = kind
        self.onSaved = onSaved

        // 金额在页面出现后按实时待收额填入；隐私模式下始终保持空值，避免绑定文本泄露。
        _amountText = State(initialValue: "")
        _method = State(initialValue: order.settleVia == "douyin" ? "抖音商单" : "微信")
        _paidAt = State(initialValue: Date())
        _note = State(initialValue: "")
    }

    var body: some View {
        FormSheet(title: "\(kind)入账",
                  onCancel: { dismiss() },
                  confirmTitle: "确认收款",
                  confirmDisabled: model.privacyHidden || saving,
                  confirmIdentifier: "payment.save",
                  onConfirm: { save() }) {
            amountSection
            if model.privacyHidden {
                privacySection
            }
            detailSection
            methodSection
        }
        .keyboardDoneOverlay(focused: amountFocused)
        // 弹层自己的提示条宿主：由 FormSheet 挂在 List 上，这里不再重复挂。
        .storageAlertBar()
        .onAppear { fillAmountIfNeeded() }
        .onChange(of: model.privacyHidden) { hidden in
            if hidden {
                amountText = ""
            } else {
                fillAmountIfNeeded()
            }
        }
        .alert("请检查一下", isPresented: Binding(get: { submission.errorText != nil && !errorAlertDismissed },
                                              set: { if !$0 { errorAlertDismissed = true } })) {
            Button("好") {}
        } message: {
            Text(submission.errorText ?? "")
        }
    }

    // MARK: - 分组

    /// 本次入账：金额是这张表单的主角，做成第一格的大号输入。
    private var amountSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(kind) · 本次入账")
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.sub)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    // 隐藏时不画前缀：占位符本身就是「¥✱✱✱」，再画一个会变成「¥¥✱✱✱」。
                    if !model.privacyHidden {
                        Text("¥")
                            .font(Theme.body(22, weight: .heavy))
                            .foregroundStyle(Theme.green)
                    }
                    TextField(model.privacyHidden ? "¥✱✱✱" : "0", text: $amountText)
                        .keyboardType(.numberPad)
                        .font(Theme.body(40, weight: .heavy))
                        .foregroundStyle(Theme.green)
                        .disabled(model.privacyHidden)
                        .accessibilityIdentifier("payment.amount")
                        .focused($amountFocused)
                }
                Text("\(order.store) · \(order.settleVia == "douyin" ? "约定抖音商单结算" : "私收款项") · 仅作入账记录")
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.sub)
            }
            .padding(.vertical, 6)
            .disabled(locked)
        }
    }

    /// 隐私说明：只在金额隐藏时出现，讲清为什么不能收，并给出「验证」出路。
    private var privacySection: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "faceid")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.brandInk)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text("金额已隐藏，暂时不能收款")
                        .font(Theme.body(15, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Text(submission.submittedPayment == nil
                         ? "验证后恢复显示金额，待收金额会自动填回，就能接着收款。"
                         : "验证后恢复本次收款金额，可以重试保存，不会重复记账。")
                        .font(Theme.body(13))
                        .foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button {
                    Task { await model.toggleAmountPrivacy() }
                } label: {
                    Text("验证")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("验证并显示金额")
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("payment.privacyNotice")
        }
    }

    /// 单据信息：商家、待收额、到账时间、备注；口径说明放分组页脚。
    private var detailSection: some View {
        Section {
            FormFieldRow("订单商家") {
                Text(order.store)
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
            }
            .disabled(locked)
            FormFieldRow("待收金额") {
                MoneyText(value: dueAmount,
                          masked: model.privacyHidden,
                          font: Theme.body(17, weight: .semibold),
                          color: Theme.orange)
            }
            paidAtRow
            FormFieldRow("备注") {
                TextField("如：微信转账，已确认到账", text: $note)
                    .multilineTextAlignment(.trailing)
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
            }
            .disabled(locked)
        } footer: {
            Text("记一笔，不会自动转账；金额不能超过该单待收额。")
                .listRowBackground(Color.clear)
        }
    }

    /// 到账时间：标签一行，日期 + 时间两个紧凑选择器一行。
    /// 「标签 + 两个选择器」塞不进一行（同订单表单的 appointmentRow），硬塞会向右溢出。
    private var paidAtRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("到账时间")
                .font(Theme.body(17))
                .foregroundStyle(Theme.ink)
            HStack(spacing: 10) {
                DatePicker("日期", selection: $paidAt, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                DatePicker("时间", selection: $paidAt, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .datePickerStyle(.compact)
            }
        }
        .disabled(locked)
    }

    /// 收款方式：预设点选，点一下就选中。
    private var methodSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("收款方式")
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
                WrapLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(Payment.methods, id: \.self) { item in
                        FormChoiceChip(title: item, selected: method == item) {
                            method = item
                        }
                    }
                }
            }
            .disabled(locked)
        }
    }

    // MARK: - 派生

    /// 该笔（定金 / 尾款）当前待收金额。
    private var dueAmount: Double {
        kind == "定金"
            ? Logic.unDep(order, payments: model.payments)
            : Logic.unFin(order, payments: model.payments)
    }

    /// 已提交或正在落盘时锁住整张表单（重试要等落盘结果，金额已锁定不能改）。
    private var locked: Bool {
        saving || submission.submittedPayment != nil
    }

    // MARK: - 保存

    private func save() {
        // 在创建 Task 前锁住按钮，成功关闭弹层前一直保持，避免连点和重复回调。
        guard !saving, !model.privacyHidden else { return }
        saving = true
        amountFocused = false
        // 失败后重试：文案没变时弹窗只认 false→true，先把「已读过」的标记清掉才会再弹。
        errorAlertDismissed = false
        Task { [amountText, paidAt, method, note] in
            let saved = await submission.save(model: model, order: order, kind: kind,
                                              amountText: amountText, paidAt: paidAt,
                                              method: method, note: note)
            guard saved, let payment = submission.submittedPayment else {
                saving = false
                return
            }
            // 提示条带「撤销」：记错了渠道或金额，不用进详情去撤销。
            model.showToast("已收\(payment.kind) \(Format.fmtMoney(payment.amount, masked: model.privacyHidden)) · \(payment.method)",
                            action: model.undoAction(for: payment))
            dismiss()
            onSaved?()
        }
    }

    private func fillAmountIfNeeded() {
        guard !model.privacyHidden else { return }
        // 写盘失败后待收额已经扣减，隐私解锁不能拿剩余待收额覆盖本次金额。
        if let payment = submission.submittedPayment {
            amountText = PaymentFormView.plainNumber(payment.amount)
            return
        }
        guard amountText.isEmpty, dueAmount > 0 else { return }
        amountText = PaymentFormView.plainNumber(dueAmount)
    }

    // MARK: - 静态工具

    /// 金额字符串（不带千分位、不带多余小数位）。
    static func plainNumber(_ value: Double) -> String {
        if value == value.rounded() && abs(value) < 1e15 {
            return String(Int(value))
        }
        return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    /// 金额解析：只收正整数（用户 2026-12-12 定：金额不要小数）；非法或非正返回 nil。
    static func parseAmount(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.range(of: #"^\d+$"#, options: .regularExpression) != nil else { return nil }
        guard let value = Double(trimmed), value > 0 else { return nil }
        return Logic.moneyCents(value)
    }
}

/// 只在本次收款表单内复用提交结果；重新打开表单可以合法记录下一笔。
@MainActor
final class PaymentSubmission: ObservableObject {
    @Published private(set) var submittedPayment: Payment?
    @Published private(set) var errorText: String?

    func save(model: AppModel, order: Order, kind: String, amountText: String,
              paidAt: Date, method: String, note: String) async -> Bool {
        let saved: Bool
        if submittedPayment != nil {
            // 失败时内存已追加（全额收款后待收为 0），必须先重试，不能重新校验或追加。
            saved = await model.save()
        } else {
            let dueAmount = kind == "定金"
                ? Logic.unDep(order, payments: model.payments)
                : Logic.unFin(order, payments: model.payments)
            // 输入框里就是预填的待收额时，按待收额入账、不过整数校验：
            // 历史数据里的待收额可能带小数，按整数校验的话那点零头永远收不掉。
            let unchanged = amountText == PaymentFormView.plainNumber(dueAmount) ? Logic.moneyCents(dueAmount) : nil
            guard let cents = unchanged ?? PaymentFormView.parseAmount(amountText), cents > 0 else {
                errorText = "金额请填大于 0 的整数"
                return false
            }
            guard let dueCents = Logic.moneyCents(dueAmount), cents <= dueCents else {
                errorText = "金额不能超过该单待收 \(Format.fmtMoney(dueAmount, masked: model.privacyHidden))"
                return false
            }
            let at = Format.localString(paidAt)
            guard Logic.validDateTime(at) else {
                errorText = "请填写有效的到账时间"
                return false
            }
            guard at <= Logic.nowString() else {
                errorText = "到账时间不能晚于现在"
                return false
            }

            let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
            let payment = Payment(oid: order.id, kind: kind, amount: Double(cents) / 100,
                                  at: at, method: method,
                                  note: trimmedNote.isEmpty ? nil : trimmedNote)
            // 在第一次 await 前保留已校验的整笔收款，不受隐私切换清空输入等变化影响。
            submittedPayment = payment
            saved = await model.addPayment(payment)
        }
        errorText = saved ? nil : "保存失败，收款仍保留在当前页面，请勿关闭并重试。"
        return saved
    }
}
