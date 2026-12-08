import SwiftUI

/// 确认收款（金额可改）。
///
/// 对应 Web 版 `src/app/order-actions.js` 的 `openPay` + `www/index.html` 的 `#sheet-pay`：
///   抬头金额 → 收款方式 → 确认收款。
///
/// 原生版在 Web 弹层之上补了三项（Web 那边没有，但收款本身需要）：
///   - 金额可改（默认填该单待收额，且不允许超过待收额）；
///   - 到账时间可选（默认现在）；
///   - 备注可选。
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
        ZStack {
            ScreenBackground()
            PageScroll {
                VStack(alignment: .leading, spacing: 0) {
                    PaySheetHeader(title: "确认收款") {
                        dismiss()
                    }

                    hero
                        .padding(.horizontal, 20)
                        .padding(.bottom, 18)

                    VStack(alignment: .leading, spacing: 0) {
                        PayFormRow(label: "订单商家") {
                            Text(order.store)
                                .font(Theme.body(14, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1)
                        }
                        PayFormRow(label: "待收金额") {
                            MoneyText(value: dueAmount,
                                      masked: model.privacyHidden,
                                      font: Theme.body(14, weight: .bold),
                                      color: Theme.orange)
                        }
                        PayFormRow(label: "本次金额") {
                            TextField(model.privacyHidden ? "¥✱✱✱" : "0.00", text: $amountText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .font(Theme.body(14))
                                .foregroundStyle(Theme.ink)
                                .disabled(model.privacyHidden)
                                .accessibilityIdentifier("payment.amount")
                                .focused($amountFocused)
                        }
                        PayFormRow(label: "到账时间") {
                            HStack(spacing: 10) {
                                DatePicker("日期", selection: $paidAt, displayedComponents: .date)
                                    .labelsHidden()
                                    .datePickerStyle(.compact)
                                    .tint(Theme.ink)
                                DatePicker("时间", selection: $paidAt, displayedComponents: .hourAndMinute)
                                    .labelsHidden()
                                    .datePickerStyle(.compact)
                                    .tint(Theme.ink)
                            }
                        }
                        PayFormRow(label: "备注") {
                            TextField("如：微信转账，已确认到账", text: $note)
                                .multilineTextAlignment(.trailing)
                                .font(Theme.body(13))
                                .foregroundStyle(Theme.ink)
                        }
                    }
                    .disabled(saving || submission.submittedPayment != nil)
                    .padding(.horizontal, 20)

                    methodSection
                        .disabled(saving || submission.submittedPayment != nil)
                        .padding(.horizontal, 20)

                    Text("记一笔，不会自动转账；金额不能超过该单待收额。")
                        .font(Theme.body(10.5))
                        .foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20)
                        .padding(.top, 11)

                    if let errorText = submission.errorText {
                        Text(errorText)
                            .font(Theme.body(11.5))
                            .foregroundStyle(Theme.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 20)
                            .padding(.top, 9)
                    }

                    if model.privacyHidden {
                        privacyNotice
                    }

                    PrimaryButton(title: "确认收款 \(Format.fmtMoney(displayAmount, masked: model.privacyHidden))",
                                 tint: Theme.green) {
                        save()
                    }
                    .disabled(model.privacyHidden || saving)
                    .accessibilityIdentifier("payment.save")

                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 30)
                }
            }
            .keyboardDoneOverlay(focused: amountFocused)
        }
        // 弹层自己的提示条宿主：这一层是 sheet，根层的提示条会被盖住。
        .storageAlertBar()
        .toastHost()
        .onAppear { fillAmountIfNeeded() }
        .onChange(of: model.privacyHidden) { hidden in
            if hidden {
                amountText = ""
            } else {
                fillAmountIfNeeded()
            }
        }
    }

    // MARK: - 抬头金额

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(kind) / 本次入账")
                .font(Theme.body(9.5, weight: .heavy))
                .tracking(1.5)
                .foregroundStyle(Theme.onHero.opacity(0.58))
            MoneyText(value: displayAmount,
                      masked: model.privacyHidden,
                      font: Theme.display(38),
                      color: Theme.onHero)
                .padding(.top, 9)
                .padding(.bottom, 8)
            Text("\(order.store) · \(order.settleVia == "douyin" ? "约定抖音商单结算" : "私收款项") · 仅作入账记录")
                .font(Theme.body(11))
                .foregroundStyle(Theme.onHero.opacity(0.66))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(19)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.heroSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Theme.heroSurface.opacity(0.16), radius: 16, y: 8)
    }

    // MARK: - 收款方式

    private var methodSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("收款方式")
                    .font(Theme.body(13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text("记一笔，不会自动转账")
                    .font(Theme.body(11))
                    .foregroundStyle(Theme.sub)
            }
            .padding(.top, 18)
            .padding(.bottom, 4)

            PayFlowLayout(spacing: 8) {
                ForEach(Payment.methods, id: \.self) { item in
                    Button {
                        method = item
                    } label: {
                        Text(item)
                            .font(Theme.body(12.5, weight: .bold))
                            .foregroundStyle(method == item ? Theme.card : Theme.ink2)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .background(method == item ? Theme.ink : Theme.card, in: Capsule())
                            .overlay(Capsule().stroke(method == item ? .clear : Theme.line, lineWidth: 1))
                    }
                    .frame(minHeight: 44)
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 派生

    /// 该笔（定金 / 尾款）当前待收金额。
    private var dueAmount: Double {
        kind == "定金"
            ? Logic.unDep(order, payments: model.payments)
            : Logic.unFin(order, payments: model.payments)
    }

    /// 提交后始终显示原金额；未提交时取输入金额（非法时回落到待收额）。
    private var displayAmount: Double {
        if let payment = submission.submittedPayment { return payment.amount }
        guard let cents = PaymentFormView.parseAmount(amountText), cents > 0 else { return dueAmount }
        return Double(cents) / 100
    }

    // MARK: - 隐私模式

    /// 金额隐藏时金额框和确认键都是灰的。原来没有任何说明，用户只看到一片点不动的
    /// 控件。这里讲清原因并给出路：验证后金额自动填回，可以接着收，不用关掉重来。
    private var privacyNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "faceid")
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.brandInk)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text("金额已隐藏，暂时不能收款")
                    .font(Theme.body(12.5, weight: .bold))
                    .foregroundStyle(Theme.ink)
                Text(submission.submittedPayment == nil
                     ? "验证后恢复显示金额，待收金额会自动填回，就能接着收款。"
                     : "验证后恢复本次收款金额，可以重试保存，不会重复记账。")
                    .font(Theme.body(11))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                Task { await model.toggleAmountPrivacy() }
            } label: {
                Text("验证")
                    .font(Theme.body(12.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 36)
                    .background(Theme.brandAction, in: Capsule())
            }
            .frame(minHeight: 44)
            .buttonStyle(.plain)
            .accessibilityLabel("验证并显示金额")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.brandSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("payment.privacyNotice")
    }

    // MARK: - 保存

    private func save() {
        // 在创建 Task 前锁住按钮，成功关闭弹层前一直保持，避免连点和重复回调。
        guard !saving, !model.privacyHidden else { return }
        saving = true
        amountFocused = false
        Task { [amountText, paidAt, method, note] in
            let saved = await submission.save(model: model, order: order, kind: kind,
                                              amountText: amountText, paidAt: paidAt,
                                              method: method, note: note)
            guard saved, let payment = submission.submittedPayment else {
                saving = false
                return
            }
            model.showToast("已收\(payment.kind) \(Format.fmtMoney(payment.amount, masked: model.privacyHidden)) · \(payment.method)")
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

    /// 金额解析：只允许数字、最多两位小数；非法或非正返回 nil。
    static func parseAmount(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.range(of: #"^\d+(\.\d{1,2})?$"#, options: .regularExpression) != nil else { return nil }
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
            guard let cents = PaymentFormView.parseAmount(amountText), cents > 0 else {
                errorText = "金额必须是大于 0 的数字，最多两位小数"
                return false
            }
            let dueAmount = kind == "定金"
                ? Logic.unDep(order, payments: model.payments)
                : Logic.unFin(order, payments: model.payments)
            guard let dueCents = Logic.moneyCents(dueAmount), cents <= dueCents else {
                errorText = "金额不能超过该单待收 \(Format.fmtMoney(dueAmount, masked: model.privacyHidden))"
                return false
            }
            let at = Format.localString(paidAt)
            guard Logic.validDateTime(at) else {
                errorText = "请填写有效的到账时间"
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
