import SwiftUI

/// 一笔流水的展示行：订单详情和「全部流水」共用，读屏和隐私打码的口径只写一处。
struct PaymentRecordRow: View {
    let payment: Payment
    var store: String?
    let masked: Bool
    /// nil = 不提供删除入口；财务记录默认都从确认弹层里删，不直接滑动误删。
    var onDelete: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(payment.kind)
                        .font(Theme.body(13, weight: .bold))
                        .foregroundStyle(Theme.ink)
                    Chip.method(payment.method)
                }
                if let store, !store.isEmpty {
                    Text(store)
                        .font(Theme.body(11.5, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                }
                Text(Format.fmtDT(payment.at))
                    .font(Theme.body(11.5))
                    .foregroundStyle(Theme.sub)
                if let note = payment.note, !note.isEmpty {
                    Text("备注：\(note)")
                        .font(Theme.body(11.5))
                        .foregroundStyle(Theme.sub)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                MoneyText(value: payment.amount,
                          masked: masked,
                          font: Theme.body(13, weight: .bold),
                          color: Theme.green)
                if let onDelete {
                    Menu {
                        Button(role: .destructive, action: onDelete) {
                            Label("删除这笔流水", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(Theme.body(16, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("流水操作")
                }
            }
        }
        .padding(.vertical, 10)
    }
}

/// 全部流水：解决「最近收款只给 8 笔、看不到完整记录、无法单笔修正」。
struct PaymentLedgerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var pendingDelete: Payment?

    private var payments: [Payment] {
        model.filteredPayments
            .sorted { $0.at > $1.at }
    }

    private var scopeText: String {
        if let id = model.accountFilter, let account = model.account(id) {
            return "当前只显示账号「\(account.name)」的流水"
        }
        return "当前显示全部账号的流水"
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    var body: some View {
        FormSheet(title: "全部流水",
                  cancelTitle: "关闭",
                  cancelSystemImage: "xmark",
                  onCancel: { dismiss() },
                  confirmTitle: nil) {
            Section {
                if payments.isEmpty {
                    EmptyState(title: "还没有流水",
                               subtitle: "收录首笔收款后，每一笔都会记在这里",
                               systemImage: "banknote")
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(Array(payments.enumerated()), id: \.offset) { index, payment in
                        PaymentRecordRow(payment: payment,
                                         store: model.order(payment.oid)?.store ?? "订单已删除",
                                         masked: model.privacyHidden,
                                         onDelete: { pendingDelete = payment })
                        .overlay(alignment: .bottom) {
                            if index < payments.count - 1 {
                                Rectangle().fill(Theme.line).frame(height: 0.5)
                            }
                        }
                    }
                }
            } header: {
                Text("\(model.mode.title)数据 · \(payments.count) 笔")
            } footer: {
                Text("\(scopeText)。点流水右侧的「…」可以删除单笔；删除后可由提示条撤销。")
                    .listRowBackground(Color.clear)
            }
        }
        .storageAlertBar()
        .alert("删除这笔流水？", isPresented: deleteBinding) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                guard let payment = pendingDelete else { return }
                pendingDelete = nil
                Task {
                    if await model.deletePayment(payment) {
                        model.showToast("已删除这笔流水",
                                        action: model.restoreDeletedPaymentAction(for: payment))
                    }
                }
            }
        } message: {
            if let payment = pendingDelete {
                Text("「\(payment.kind)」\(Format.fmtDT(payment.at)) · \(Format.fmtMoney(payment.amount, masked: model.privacyHidden))。删除后金额会重新回到待收。")
            }
        }
    }
}
