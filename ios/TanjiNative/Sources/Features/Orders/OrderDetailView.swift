import SwiftUI

/// 订单详情工作台。
///
/// 结构与 Web 版 `src/app/detail.js` 的 `openDetail` 对齐：
///   商家抬头 → 状态标签 → 交付里程碑 → 行内动作 → 送审结果 → 收款 → 催收跟进 → 平台到账 → 预约与店铺 → 备注 → 删除。
struct OrderDetailView: View {
    @State var order: Order
    var onChanged: (() -> Void)?

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var showPayment: OrderPaymentTarget?
    @State private var showRemindLog = false
    @State private var showExpectPay = false
    @State private var showEdit = false
    @State private var showAccountPicker = false
    /// 正在复制：复制要先落库，连点两下会建出两张副本。
    @State private var duplicating = false
    @State private var alertState: DetailAlert?
    /// 待清除的里程碑（单独存一份：alert 的按钮动作执行时 alertState 可能已被置空）。
    @State private var pendingClear: MilestoneClear?
    /// 清除没落盘时留下的原始订单：用于「放弃」把内存里的清除撤回去。
    @State private var unsavedClearOriginal: Order?

    /// 始终从模型取最新数据（详情内部自行刷新）。
    private var current: Order { model.order(order.id) ?? order }

    /// 详情内的确认弹层（同一视图只能挂一个 alert，故统一成一个枚举）。
    private enum DetailAlert {
        case deleteOrder
        case clearMilestone(MilestoneClear)
        /// 撤销收款会删掉该类全部流水、无法恢复，先确认。参数是「定金」/「尾款」。
        case undoReceipt(String)
        /// 删除单笔流水（比整期撤销更精确）。
        case deletePayment(Payment)
        /// 清除里程碑没落盘：内存已清、磁盘未清，给出「重试 / 放弃」。
        case retryClear
    }

    private var alertBinding: Binding<Bool> {
        Binding(get: { alertState != nil }, set: { if !$0 { alertState = nil } })
    }

    private var alertTitle: String {
        switch alertState {
        case .deleteOrder: return "删除订单"
        case .clearMilestone(let target): return "清除「\(target.label)」？"
        case .undoReceipt(let kind): return "撤销\(kind)记录？"
        case .deletePayment: return "删除这笔流水？"
        case .retryClear: return "清除没有保存成功"
        case nil: return ""
        }
    }

    private var alertMessage: String {
        switch alertState {
        case .deleteOrder:
            return "删除「\(current.store)」？该单的收款流水会一起删除，操作不可撤销。"
        case .clearMilestone(let target):
            var message = target.downstreamLabels.isEmpty
                ? "清除「\(target.label)」记录？"
                : "其后的「\(target.downstreamLabels.joined(separator: "」「"))」」也将一并清除。"
            // 清「拍摄」会连带删掉随手拍（见 clearMilestone），文案得说清楚。
            if target.key == "shotAt", !(current.photoThumb ?? "").isEmpty {
                message += "随手拍的照片也会一起删除。"
            }
            return message
        case .undoReceipt(let kind):
            return "会删除「\(current.store)」的全部\(kind)收款流水，这笔钱回到「待收」，无法恢复。记错金额的话，撤销后重新收款。"
        case .deletePayment(let payment):
            return "删除「\(current.store)」的这笔\(payment.kind)（\(Format.fmtDT(payment.at))）"
                + "\(Format.fmtMoney(payment.amount, masked: model.privacyHidden))？"
                + "删除后这笔钱会重新回到「待收」，可在提示条里撤销。"
        case .retryClear:
            return "标记只在这台设备的当前页面清掉了，还没有存进本机数据。重试会重新保存；放弃会把标记恢复成原来的时间。"
        case nil:
            return ""
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ScreenBackground()
                PageScroll {
                    VStack(alignment: .leading, spacing: 0) {
                        hero
                        statusChips
                        overdueBanner
                        milestoneSection
                        nextActions
                        if !(current.submittedAt ?? "").isEmpty {
                            reviewSection
                        }
                        paymentSection
                        paymentHistorySection
                        remindSection
                        if current.settleVia == "douyin" { expectSection }
                        infoSection
                        if !current.note.isEmpty { noteSection }
                        deleteButton
                    }

                    .padding(.horizontal, 20)
                    .padding(.bottom, 34)
                }
            }
            // 提示条宿主挂在导航栈内容里：它落在导航栏下方而不是压住导航栏。
            .toastHost()
            // 存储异常横幅挂在导航栏下方、所有内容上方。
            .storageAlertBar()
            .navigationTitle("订单 #\(current.id)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 系统标准的关闭按钮：和设置页一致，用叉号而不是写着「关闭」的文字。
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("关闭")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // 复制在编辑左边，和 Web 版详情页的工具按钮顺序一致。
                    Button {
                        duplicateOrder()
                    } label: {
                        Image(systemName: "plus.square.on.square")
                    }
                    .accessibilityLabel("复制订单")
                    .accessibilityIdentifier("order.duplicate")
                    Button {
                        showEdit = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("编辑订单")
                }
            }
        }
        .sheet(item: $showPayment) { target in
            PaymentFormView(order: current, kind: target.kind) {
                changed()
            }
        }
        .sheet(isPresented: $showRemindLog) {
            RemindLogView(order: current) {
                changed()
            }
        }
        .sheet(isPresented: $showExpectPay) {
            ExpectPayView(order: current) {
                changed()
            }
        }
        .sheet(isPresented: $showEdit) {
            OrderFormView(order: current) {
                changed()
            }
        }
        .sheet(isPresented: $showAccountPicker) {
            OrderAccountPickerSheet(currentAccountId: current.accountId) { picked in
                Task {
                    await model.setOrderAccount(orderId: current.id, accountId: picked)
                    changed()
                }
            }
        }
        .alert(alertTitle, isPresented: alertBinding) {
            switch alertState {
            case .deleteOrder:
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    Task {
                        // 没存住就不提示「已删除」、也不关弹层：横幅会说明原因，留在这里可以导出备份或重试。
                        guard await model.deleteOrder(current.id) else { return }
                        model.showToast("已删除订单")
                        dismiss()
                    }
                }
            case .undoReceipt(let kind):
                Button("取消", role: .cancel) {}
                Button("撤销", role: .destructive) {
                    undoReceipt(kind)
                }
            case .deletePayment(let payment):
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    deletePayment(payment)
                }
            case .retryClear:
                Button("放弃", role: .cancel) {
                    if let original = unsavedClearOriginal {
                        Task { await revertUnsavedClear(original) }
                    }
                }
                Button("重试", role: .none) {
                    Task { await retryUnsavedClear() }
                }
            default:
                Button("取消", role: .cancel) {}
                Button("清除", role: .destructive) {
                    if let target = pendingClear {
                        Task { await clearMilestone(target) }
                    }
                }
            }
        } message: {
            Text(alertMessage)
        }
    }

    // MARK: - 抬头

    /// 抬头：商家名 + 「类型 · 联系方式」。关闭和编辑在系统导航栏上，店名占满整行，
    /// 长店名不再被两个按钮挤得折行；往下滚的时候关闭和编辑也一直在手边。
    private var hero: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(current.store)
                .font(Theme.display(26))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(heroSubtitle)
                .font(Theme.body(11))
                .foregroundStyle(Theme.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 12)
        .padding(.bottom, 12)
        // 抬头高度上报给提示条：提示条落在商家名下方。
        .toastTopAnchor()
    }

    /// 抬头副标题「类型 · 联系方式」：联系方式里的电话可以点一下拨号（系统会先确认再拨）。
    private var heroSubtitle: AttributedString {
        var text = AttributedString([current.cat, current.contact].filter { !$0.isEmpty }.joined(separator: " · "))
        for number in Format.phoneNumbers(in: current.contact) {
            guard let url = Format.dialURL(for: number), let range = text.range(of: number) else { continue }
            text[range].link = url
        }
        return text
    }

    // MARK: - 状态标签

    private var statusChips: some View {
        let overdueDays = Logic.overdueDays(current, payments: model.payments)
        let expectLate = Logic.expectOverdue(current, payments: model.payments)
        return OrderFlowLayout(spacing: 6) {
            Chip.work(Logic.workOf(current))
            Chip.pay(payLabel)
            if !current.reviewResult.isEmpty {
                Chip(text: reviewLabel,
                     ink: current.reviewResult == "pass" ? Theme.green : Theme.red,
                     background: current.reviewResult == "pass" ? Theme.greenSoft : Theme.redSoft)
            }
            if Logic.deliverLate(current) {
                Chip(text: "超 24h 未出片", ink: Theme.red, background: Theme.redSoft)
            }
            if Logic.isOver(current, payments: model.payments, threshold: model.threshold) {
                Chip(text: "欠款 \(overdueDays) 天", ink: Theme.red, background: Theme.redSoft)
            }
            if current.settleVia == "douyin", let expect = current.expectPayAt, Logic.unFin(current, payments: model.payments) > 0 {
                Chip(text: expectLate > 0
                     ? "预计 \(Format.fmtD(expect)) 到账 · 超期 \(expectLate) 天"
                     : "预计 \(Format.fmtD(expect)) 到账",
                     ink: expectLate > 0 ? Theme.red : Theme.blue,
                     background: expectLate > 0 ? Theme.redSoft : Theme.blueSoft)
                    .accessibilityIdentifier("order.expected-payment-status")
            }
            if Logic.snoozed(current) {
                Chip(text: "已设提醒")
            }
        }
        .padding(.bottom, 4)
    }

    /// 收款状态标签（与 Web 的 payChip 同口径：待尾款且逾期才算「已逾期」）。
    private var payLabel: String {
        let state = Logic.payOf(current, payments: model.payments)
        if state == "待尾款" && Logic.isOver(current, payments: model.payments, threshold: model.threshold) {
            return "已逾期"
        }
        return state
    }

    private var reviewLabel: String {
        current.reviewResult == "pass" ? "送审合格" : "送审不合格"
    }

    // MARK: - 逾期提示

    @ViewBuilder
    private var overdueBanner: some View {
        let days = Logic.overdueDays(current, payments: model.payments)
        if Logic.isOver(current, payments: model.payments, threshold: model.threshold) {
            Text("尾款自拍摄日（\(Format.fmtD(current.shotAt))）起已欠 \(days) 天，达到 \(model.threshold) 天催收阈值，建议电话跟进。"
                 + (Logic.snoozed(current) ? "已备忘：\(Format.fmtD(current.remindAt)) 再提醒。" : ""))
                .font(Theme.body(11.5, weight: .semibold))
                .foregroundStyle(Theme.red)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.redSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Theme.red.opacity(0.12), lineWidth: 1))
                .padding(.top, 12)
        }
    }

    // MARK: - 交付里程碑

    struct Milestone: Identifiable {
        let id: String
        let title: String
        let time: String?
        let ink: Color
        let big: Bool
    }

    private var milestones: [Milestone] {
        var list: [Milestone] = [
            Milestone(id: "shotAt", title: "拍摄", time: current.shotAt, ink: Theme.brandInk, big: false),
            Milestone(id: "submittedAt", title: "提审", time: current.submittedAt, ink: Theme.blue, big: false)
        ]
        if Logic.needSub(current) {
            list.append(Milestone(id: "shortAt", title: "副片发出", time: current.shortAt, ink: Theme.purple, big: true))
        }
        if Logic.needMain(current) {
            list.append(Milestone(id: "longAt", title: "正片发出", time: current.longAt, ink: Theme.green, big: true))
        }
        list.append(Milestone(id: "publishedAt", title: "发布", time: current.publishedAt, ink: Theme.ink2, big: false))
        return list
    }

    private var milestoneSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("交付轨道 / DELIVERY TRACK")
                .font(Theme.body(10, weight: .heavy))
                .tracking(1.2)
                .foregroundStyle(Theme.sub)
            MilestoneTrack(milestones: milestones, mark: mark)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).stroke(Theme.line, lineWidth: 1))
        .padding(.top, 14)
    }

    struct MilestoneTrack: View {
        let milestones: [Milestone]
        let mark: (String) -> Void

        var body: some View {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(milestones.enumerated()), id: \.element.id) { index, step in
                        if index > 0 {
                            Rectangle()
                                .fill(isDone(milestones[index - 1]) ? Theme.brand : Theme.line)
                                .frame(height: 2)
                                .padding(.top, step.big ? 21 : 17)
                                .frame(minWidth: 8, maxWidth: .infinity)
                                .accessibilityHidden(true)
                        }
                        milestoneCell(step, vertical: false)
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(milestones) { step in
                        milestoneCell(step, vertical: true)
                    }
                }
            }
        }

        private func milestoneCell(_ step: Milestone, vertical: Bool) -> some View {
            let done = isDone(step)
            let isNext = milestones.first { !isDone($0) }?.id == step.id
            let layout = vertical
                ? AnyLayout(HStackLayout(alignment: .center, spacing: 12))
                : AnyLayout(VStackLayout(spacing: 5))
            return Button {
                mark(step.id)
            } label: {
                layout {
                    ZStack {
                        Circle()
                            .fill(done ? step.ink : Theme.paperDeep)
                            .frame(width: step.big ? 34 : 26, height: step.big ? 34 : 26)
                            .overlay {
                                Circle()
                                    .stroke(done ? .clear : (isNext ? step.ink : Theme.line), lineWidth: 2)
                            }
                        if done {
                            Image(systemName: "checkmark")
                                .font(.system(size: step.big ? 13 : 10, weight: .heavy))
                                .foregroundStyle(Theme.onHero)
                        } else if isNext {
                            Circle()
                                .fill(step.ink)
                                .frame(width: 7, height: 7)
                        }
                    }
                    .frame(width: vertical ? 36 : nil, height: 36)
                    .accessibilityHidden(true)
                    VStack(alignment: vertical ? .leading : .center, spacing: 5) {
                        Text(step.title)
                            .font(Theme.body(10, weight: .bold))
                            .foregroundStyle(done ? step.ink : Theme.ink2)
                        Text(done ? Format.fmtDT(step.time) : (isNext ? "点击标记" : ""))
                            .font(Theme.body(9.5))
                            .foregroundStyle(Theme.sub)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: vertical ? .leading : .center)
                .contentShape(Rectangle())
            }
            .frame(minHeight: 44)
            .buttonStyle(.pressable)
            .fixedSize(horizontal: !vertical, vertical: true)
            .accessibilityLabel(step.title)
            .accessibilityValue(done ? "\(Format.fmtDT(step.time))，已完成"
                                       : (isNext ? "下一步，点两下标记" : "未标记"))
            .accessibilityHint(done ? "清除这个标记" : "")
            .accessibilityIdentifier("order.milestone.\(step.id)")
            .opacity(isNext || done ? 1 : 0.5)
        }

        private func isDone(_ step: Milestone) -> Bool {
            !(step.time ?? "").isEmpty
        }
    }

    /// 里程碑是否已打点。
    private func isStamped(_ key: String, _ order: Order) -> Bool {
        switch key {
        case "shotAt": return !(order.shotAt ?? "").isEmpty
        case "submittedAt": return !(order.submittedAt ?? "").isEmpty
        case "shortAt": return !(order.shortAt ?? "").isEmpty
        case "longAt": return !(order.longAt ?? "").isEmpty
        case "publishedAt": return !(order.publishedAt ?? "").isEmpty
        default: return false
        }
    }

    /// 时间线全序（与 Web 版 MILE_ORDER 同序）。
    private static let milestoneOrder = ["shotAt", "submittedAt", "shortAt", "longAt", "publishedAt"]

    /// 清除某节点时，其后已打点的节点也会一并截断（与 Web 版 mile 动作同口径）。
    private func downstreamKeys(after key: String) -> [String] {
        guard let index = Self.milestoneOrder.firstIndex(of: key) else { return [] }
        return Self.milestoneOrder[(index + 1)...].filter { isStamped($0, current) }
    }

    /// 执行清除：清掉目标节点与所有下游节点。
    private func clearMilestone(_ target: MilestoneClear) async {
        let original = current
        var updated = original
        for key in [target.key] + target.downstream {
            switch key {
            case "shotAt":
                updated.shotAt = nil
                // 门口的随手照是「到过店」的凭据：清了拍摄时间就一并删（与 Web 版同口径）。
                updated.photoThumb = nil
            case "submittedAt": updated.submittedAt = nil
            case "shortAt": updated.shortAt = nil
            case "longAt": updated.longAt = nil
            case "publishedAt": updated.publishedAt = nil
            default: break
            }
        }
        guard await model.saveOrder(updated) else {
            // 内存已清、磁盘未清：不能提示成功。留一份原始订单，让用户选重试还是放弃。
            unsavedClearOriginal = original
            alertState = .retryClear
            changed()
            return
        }
        unsavedClearOriginal = nil
        model.showToast("已清除，可重新标记")
        changed()
    }

    /// 清除没落盘后重试：内存里已经是清除后的状态，只需要重新落盘。
    private func retryUnsavedClear() async {
        guard await model.save() else {
            alertState = .retryClear
            return
        }
        unsavedClearOriginal = nil
        model.showToast("已清除，可重新标记")
        changed()
    }

    /// 放弃没落盘的清除：把内存恢复成磁盘上的原始标记。
    private func revertUnsavedClear(_ original: Order) async {
        unsavedClearOriginal = nil
        _ = await model.saveOrder(original)
        changed()
    }

    /// 标记里程碑（前置条件与 Web 版 MILE_PRE 同口径）。
    ///
    /// 已打点的里程碑点一下是「清除」：Web 版会连同其后的节点一起截断，
    /// 这里同口径，但先弹确认，避免误触。
    private func mark(_ key: String) {
        let order = current
        // 已打过点的里程碑 → 走清除流程（与 Web 版 mile 动作一致）。
        if isStamped(key, order) {
            let target = MilestoneClear(key: key, downstream: downstreamKeys(after: key))
            pendingClear = target
            alertState = .clearMilestone(target)
            return
        }

        Task {
            switch key {
            case "shotAt":
                if await model.advance(order, field: .shot) {
                    model.showToast("已标记拍摄")
                }
            case "submittedAt":
                guard !(order.shotAt ?? "").isEmpty else {
                    model.showToast("请先完成「拍摄」再标记「提审」")
                    return
                }
                if await model.advance(order, field: .submitted) {
                    model.showToast("已标记提审")
                }
            case "shortAt":
                guard !(order.submittedAt ?? "").isEmpty else {
                    model.showToast("请先完成「提审」再标记「副片发出」")
                    return
                }
                if await model.advance(order, field: .short) {
                    model.showToast("副片已发出")
                }
            case "longAt":
                guard !(order.submittedAt ?? "").isEmpty else {
                    model.showToast("请先完成「提审」再标记「正片发出」")
                    return
                }
                if await model.advance(order, field: .long) {
                    model.showToast("正片已发出")
                }
            case "publishedAt":
                guard !(order.submittedAt ?? "").isEmpty else {
                    model.showToast("请先完成「提审」再标记「发布」")
                    return
                }
                guard Logic.deliveredAll(order) else {
                    model.showToast("正片/副片出齐后才能标记发布")
                    return
                }
                if await model.setPublishedAt(orderId: order.id, value: Logic.nowString()) {
                    model.showToast("已标记发布")
                }
            default:
                break
            }
            changed()
        }
    }

    // MARK: - 行内动作

    @ViewBuilder
    private var nextActions: some View {
        if (current.shotAt ?? "").isEmpty {
            PrimaryButton(title: "标记已拍摄", systemImage: "camera") {
                mark("shotAt")
            }
            .padding(.top, 14)
        } else if (current.submittedAt ?? "").isEmpty {
            PrimaryButton(title: "已选完，标记提审", systemImage: "paperplane") {
                mark("submittedAt")
            }
            .padding(.top, 14)
        } else if hasPendingDelivery {
            // 只列还没做的动作：发完的片原先会留一个置灰的「副片已发」占位，
            // 和「待办」混在一起，反而看不出下一步该点哪个。
            VStack(spacing: 9) {
                if pendingShort {
                    GhostButton(title: "标记发副片", systemImage: "film", tint: Theme.ink) {
                        mark("shortAt")
                    }
                }
                if pendingLong {
                    GhostButton(title: "标记发正片", systemImage: "photo", tint: Theme.ink) {
                        mark("longAt")
                    }
                }
                if Logic.deliveredAll(current) && (current.publishedAt ?? "").isEmpty {
                    PrimaryButton(title: "标记已发布", systemImage: "megaphone") {
                        mark("publishedAt")
                    }
                }
            }
            .padding(.top, 14)
        }
    }

    private var pendingShort: Bool {
        Logic.needSub(current) && (current.shortAt ?? "").isEmpty
    }

    private var pendingLong: Bool {
        Logic.needMain(current) && (current.longAt ?? "").isEmpty
    }

    /// 还有没做完的交付动作；全做完（或本来就不出片）时这一段整段不占位。
    private var hasPendingDelivery: Bool {
        pendingShort || pendingLong
            || (Logic.deliveredAll(current) && (current.publishedAt ?? "").isEmpty)
    }

    // MARK: - 送审结果

    private var reviewSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionTitle("送审结果")
            HStack(spacing: 9) {
                GhostButton(title: current.reviewResult == "pass" ? "✓ 合格" : "合格",
                           tint: current.reviewResult == "pass" ? Theme.green : Theme.ink) {
                    setReview("pass")
                }
                GhostButton(title: current.reviewResult == "fail" ? "✗ 不合格" : "不合格",
                           tint: current.reviewResult == "fail" ? Theme.red : Theme.ink) {
                    setReview("fail")
                }
            }
        }
    }

    /// 点「合格 / 不合格」：和当前结果不同就标记；点到的正是当前结果就清掉（与 Web 版 set-review 一致）。
    private func setReview(_ value: String) {
        // 要写进去的值在 Task 外先定：落盘后 current 会跟着变，到时再比就分不出点的是不是原来的那个。
        let target = current.reviewResult == value ? "" : value
        Task {
            if await model.setReviewResult(orderId: current.id, value: target) {
                switch target {
                case "pass": model.showToast("已标记合格")
                case "fail": model.showToast("已标记不合格")
                default: model.showToast("已清除送审结果")
                }
            }
            changed()
        }
    }

    /// 复制订单（对应 Web 版 duplicateOrder）：先落库一笔新单，详情页切到这笔副本并打开它的编辑表单；
    /// 不保存直接关掉，副本也留在列表里（与 Web 版一致）。
    private func duplicateOrder() {
        // 落库期间不再接受第二次点击：两次点击会各建一张副本，用户得自己回去删一张。
        guard !duplicating else { return }
        duplicating = true
        Task {
            defer { duplicating = false }
            guard let copy = await model.duplicateOrder(id: current.id) else { return }
            order = copy
            model.showToast("已复制订单，正在编辑副本")
            showEdit = true
        }
    }

    /// 用 Apple 地图打开这笔订单的地点（对应 Web 版 geo.js 的 open）。打不开时提示「打不开地图，请手动搜索该地址」。
    private func navigate() {
        guard let url = GeoStore.mapURL(for: current.location) else {
            model.showToast("打不开地图，请手动搜索该地址")
            return
        }
        Task {
            let opened = await UIApplication.shared.open(url)
            if !opened { model.showToast("打不开地图，请手动搜索该地址") }
        }
    }

    // MARK: - 收款

    private var paymentSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionTitle("收款")
            CardBox {
                VStack(spacing: 0) {
                    infoGrid([
                        ("订单总价", .money(current.price)),
                        ("定金", .money(current.deposit)),
                        ("尾款", .money(finalAmount)),
                        ("已收合计", .received(receivedTotal)),
                        ("当前待收", .owed(Logic.owedOf(current, payments: model.payments))),
                        ("结算方式", .text(current.settleVia == "douyin" ? "抖音商单" : "私收"))
                    ])
                    paymentButtons
                }
            }
        }
    }

    @ViewBuilder
    private var paymentButtons: some View {
        let depositDue = Logic.unDep(current, payments: model.payments)
        let finalDue = Logic.unFin(current, payments: model.payments)
        VStack(spacing: 9) {
            if depositDue > 0 || finalDue > 0 {
                // 定金、尾款并排各占一半，和下面「补记 / 撤销」那一行对齐，不再一颗占一整行。
                // 字号放大到并排放不下时，退回竖着叠、各占整行。
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 9) {
                        collectButtons(depositDue: depositDue, finalDue: finalDue, sideBySide: true)
                    }
                    VStack(spacing: 9) {
                        collectButtons(depositDue: depositDue, finalDue: finalDue, sideBySide: false)
                    }
                }
            } else {
                Text("款项已全部结清")
                    .font(Theme.body(14, weight: .bold))
                    .foregroundStyle(Theme.green)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            receiptToggles
        }
        .padding(.top, 10)
    }

    /// 按缺口生成「收定金 / 收尾款」：定金在前、尾款在后。并排时缺的那颗留空位，另一颗不会被拉成整行。
    @ViewBuilder
    private func collectButtons(depositDue: Double, finalDue: Double, sideBySide: Bool) -> some View {
        if depositDue > 0 {
            OrderPaymentActionButton(title: "收定金", amount: depositDue, tint: Theme.blue, singleLine: sideBySide) {
                showPayment = OrderPaymentTarget(kind: "定金")
            }
        }
        if finalDue > 0 {
            OrderPaymentActionButton(title: "收尾款", amount: finalDue, tint: Theme.green, singleLine: sideBySide) {
                showPayment = OrderPaymentTarget(kind: "尾款")
            }
        }
        if sideBySide && (depositDue > 0) != (finalDue > 0) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(minHeight: 42)
                .accessibilityHidden(true)
        }
    }

    /// 撤销 / 补记（对应 Web 编辑表单的收款记录按钮）。
    @ViewBuilder
    private var receiptToggles: some View {
        let depositReceived = Logic.hasReceipt(current, kind: "定金", payments: model.payments)
        let finalReceived = Logic.hasReceipt(current, kind: "尾款", payments: model.payments)
        // 没收回齐但已有流水（分两次收的尾款记了第一笔）也要能撤销，否则记错了改不回来。
        let depositRevocable = depositReceived || Logic.hasAnyReceiptOfKind(current, kind: "定金", payments: model.payments)
        let finalRevocable = finalReceived || Logic.hasAnyReceiptOfKind(current, kind: "尾款", payments: model.payments)
        let depositDue = Logic.unDep(current, payments: model.payments)
        let finalDue = Logic.unFin(current, payments: model.payments)
        if (depositRevocable || depositDue > 0) || (finalRevocable || finalDue > 0) {
            HStack(spacing: 9) {
                // 没约定定金的单没有「补记 / 撤销定金」可言：点了只会提示成功、数据没变化。
                if current.deposit > 0 || depositRevocable {
                    receiptToggle(kind: "定金", revocable: depositRevocable)
                }
                receiptToggle(kind: "尾款", revocable: finalRevocable)
            }
            Text("撤销仅用于纠正错误收款，会同时移除对应流水。")
                .font(Theme.body(10.5))
                .foregroundStyle(Theme.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func receiptToggle(kind: String, revocable: Bool) -> some View {
        Button {
            if revocable {
                // 撤销会删流水、无法恢复：先确认。补记是补一笔，直接执行。
                alertState = .undoReceipt(kind)
            } else {
                Task {
                    if let payment = await model.markReceiptPaid(orderId: current.id, kind: kind) {
                        // 提示条带「撤销」：只回滚刚补记的这一笔（与 Web 版一致）。
                        model.showToast("已补记\(kind)", action: model.undoAction(for: payment))
                    }
                    changed()
                }
            }
        } label: {
            Text(revocable ? "撤销\(kind)记录" : "补记\(kind)已收")
                .font(Theme.body(12, weight: .bold))
                .foregroundStyle(revocable ? Theme.sub : Theme.ink2)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 42)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous).stroke(Theme.line, lineWidth: 1))
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
    }

    private func undoReceipt(_ kind: String) {
        Task {
            // 用撤销而不是取反：部分收款没收回齐时「是否已收」是 false，取反会变成再补记一次。
            if await model.revokeReceipt(orderId: current.id, kind: kind) {
                model.showToast("已撤销\(kind)记录")
            }
            changed()
        }
    }

    /// 这张单的每一笔流水，最新的在前。
    private var paymentHistory: [Payment] {
        model.payments(of: current.id).sorted { $0.at > $1.at }
    }

    @ViewBuilder
    private var paymentHistorySection: some View {
        let history = paymentHistory
        if !history.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle(text: "流水明细") {
                    Text("\(history.count) 笔")
                        .font(Theme.body(11, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                }
                CardBox(padding: 2) {
                    VStack(spacing: 0) {
                        ForEach(Array(history.enumerated()), id: \.offset) { index, payment in
                            PaymentRecordRow(payment: payment,
                                             masked: model.privacyHidden,
                                             onDelete: { alertState = .deletePayment(payment) })
                                .padding(.horizontal, 12)
                            if index < history.count - 1 {
                                Rectangle()
                                    .fill(Theme.line)
                                    .frame(height: 0.5)
                                    .padding(.leading, 12)
                            }
                        }
                    }
                }
            }
        }
    }

    private func deletePayment(_ payment: Payment) {
        Task {
            if await model.deletePayment(payment) {
                model.showToast("已删除这笔流水", action: model.restoreDeletedPaymentAction(for: payment))
            }
            changed()
        }
    }

    // MARK: - 催收跟进

    @ViewBuilder
    private var remindSection: some View {
        let log = Logic.remindLogOf(current)
        let last = Logic.lastRemind(current)
        let recent = Array(log.suffix(4).reversed())
        // 与 Web 同口径：只有「待尾款」才需要催收跟进区块。
        if Logic.payOf(current, payments: model.payments) == "待尾款" {
            VStack(alignment: .leading, spacing: 9) {
                SectionTitle(text: "催收跟进") {
                    Button("记录这次跟进 ›") {
                        showRemindLog = true
                    }
                    .font(Theme.body(10.5, weight: .bold))
                    .foregroundStyle(Theme.brandInk)
                    .frame(minHeight: 44)
                    .buttonStyle(.pressable)
                }
                CardBox {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(log.isEmpty
                             ? "还没催过；第一次跟进也记一笔，对方怎么答下次不用重新问"
                             : "已催 \(log.count >= 50 ? "50+" : "\(log.count)") 次 · 最近 \(Format.fmtDT(last?.at))")
                            .font(Theme.body(11.5))
                            .foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, recent.isEmpty ? 0 : 8)
                        ForEach(recent) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                Text("\(Format.fmtD(entry.at)) \(Format.fmtHM(entry.at))")
                                    .font(Theme.body(11.5))
                                    .foregroundStyle(Theme.sub)
                                    .frame(width: 82, alignment: .leading)
                                Text(entry.note.isEmpty ? "已催" : entry.note)
                                    .font(Theme.body(11.5))
                                    .foregroundStyle(Theme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 6)
                            .overlay(alignment: .top) {
                                Rectangle().fill(Theme.line).frame(height: 1)
                            }
                        }
                        if log.count > recent.count {
                            Text("另有 \(log.count - recent.count) 次更早的跟进")
                                .font(Theme.body(11.5))
                                .foregroundStyle(Theme.sub)
                                .padding(.top, 6)
                        }
                    }
                }
                Text("下次提醒（到点由系统通知提醒）")
                    .font(Theme.body(11.5))
                    .foregroundStyle(Theme.sub)
                    .padding(.horizontal, 2)
                    .padding(.top, 2)
                HStack(spacing: 9) {
                    ForEach([1, 3, 7], id: \.self) { days in
                        GhostButton(title: "\(days) 天后", tint: Theme.ink) {
                            Task {
                                if await model.setRemind(orderId: current.id, days: days) {
                                    model.showToast("已设 \(days) 天后提醒")
                                }
                                changed()
                            }
                        }
                    }
                }
                if Logic.snoozed(current) {
                    HStack(spacing: 6) {
                        Text("已设提醒：\(Format.fmtD(current.remindAt)) 再催收")
                            .font(Theme.body(11.5))
                            .foregroundStyle(Theme.sub)
                        Button("清除") {
                            Task {
                                if await model.clearRemind(orderId: current.id) {
                                    model.showToast("已清除提醒")
                                }
                                changed()
                            }
                        }
                        .font(Theme.body(11.5, weight: .bold))
                        .foregroundStyle(Theme.sub)
                        .frame(minHeight: 44)
                        .buttonStyle(.pressable)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - 平台到账

    private var expectSection: some View {
        let late = Logic.expectOverdue(current, payments: model.payments)
        return VStack(alignment: .leading, spacing: 9) {
            SectionTitle("平台到账")
            CardBox {
                Text(current.expectPayAt.map { expect in
                    late > 0
                    ? "预计 \(Format.fmtD(expect)) 到账 · 已超期 \(late) 天，去平台后台看结算状态"
                    : "预计 \(Format.fmtD(expect)) 到账"
                } ?? "还没填预计到账日。填上之后，首页与收款页会提示「预计哪天到账」。")
                    .font(Theme.body(11.5))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 9) {
                GhostButton(title: current.expectPayAt == nil ? "设置预计到账日" : "修改预计到账日", tint: Theme.ink) {
                    showExpectPay = true
                }
                if current.expectPayAt != nil {
                    GhostButton(title: "清除", tint: Theme.sub) {
                        Task {
                            if await model.setExpectPayAt(orderId: current.id, value: nil) {
                                model.showToast("已清除预计到账日")
                            }
                            changed()
                        }
                    }
                }
            }
        }
    }

    // MARK: - 预约与店铺

    private var infoSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionTitle("预约与店铺")
            CardBox {
                VStack(spacing: 0) {
                    infoGrid([
                        ("预约时间", .text("\(Format.fmtD(current.appt)) \(Format.fmtHM(current.appt))")),
                        ("实际拍摄", .text(Format.fmtDT(current.shotAt))),
                        ("地点", .place(current.location)),
                        ("到店定位", .text(gpsText.isEmpty ? "—" : gpsText)),
                        ("发布时间", .text(Format.fmtDT(current.publishedAt))),
                        ("服务商", .text(current.channel.isEmpty ? "直客" : current.channel)),
                        ("组队 / 出镜", .text(current.partner.isEmpty
                            ? (current.note.contains("不组队") ? "不组队" : "—")
                            : current.partner)),
                        ("定金到账", .text(current.depositPaidAt.map { Format.fmtD($0) } ?? "—")),
                        ("尾款到账", .text(current.finalPaidAt.map { Format.fmtD($0) } ?? "—"))
                    ])
                    if model.isMultiAccount {
                        accountRow
                    }
                }
            }
        }
    }

    private var gpsText: String {
        GeoStore.label(current.gpsPlace)
    }

    private var accountRow: some View {
        Button {
            showAccountPicker = true
        } label: {
            HStack(spacing: 8) {
                Text("账号")
                    .font(Theme.body(9.5))
                    .foregroundStyle(Theme.sub)
                    .frame(width: 62, alignment: .leading)
                AccountBadge(account: model.account(current.accountId))
                Spacer(minLength: 0)
                Text("改挂")
                    .font(Theme.body(11.5, weight: .bold))
                    .foregroundStyle(Theme.brandInk)
            }
            .padding(.top, 12)
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
    }

    // MARK: - 备注

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionTitle("备注")
            CardBox {
                Text(current.note)
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 删除

    private var deleteButton: some View {
        Button {
            alertState = .deleteOrder
        } label: {
            Text("删除订单")
                .font(Theme.body(13, weight: .semibold))
                .foregroundStyle(Theme.red)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                    .stroke(Theme.red.opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(.pressable)
        .padding(.top, 18)
    }

    // MARK: - 通用区块

    /// 信息格子的取值类型。
    private enum InfoValue {
        /// 地点：有值时右侧带「导航」。
        case place(String)
        case text(String)
        case money(Double)
        case owed(Double)
        /// 已收合计：0 显示「—」，否则绿字金额（与 Web 一致）。
        case received(Double)
    }

    private func infoGrid(_ items: [(String, InfoValue)]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 1), GridItem(.flexible(), spacing: 1)],
                  spacing: 1) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.0)
                        .font(Theme.body(10.5))
                        .foregroundStyle(Theme.sub)
                    switch item.1 {
                    case .place(let place):
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(place.isEmpty ? "—" : place)
                                .font(Theme.body(12.5, weight: .bold))
                                .foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            if !place.isEmpty {
                                // 和下面账号行的「改挂」同一种文字链接样式。
                                Button {
                                    navigate()
                                } label: {
                                    Text("导航")
                                        .font(Theme.body(11.5, weight: .bold))
                                        .foregroundStyle(Theme.brandInk)
                                        .padding(.vertical, 4)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.pressable)
                                .accessibilityIdentifier("order.navigate")
                            }
                        }
                    case .text(let value):
                        Text(value)
                            .font(Theme.body(12.5, weight: .bold))
                            .foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    case .money(let value):
                        MoneyText(value: value, masked: model.privacyHidden, font: Theme.body(12.5, weight: .bold))
                    case .owed(let value):
                        if value > 0 {
                            MoneyText(value: value, masked: model.privacyHidden,
                                      font: Theme.body(12.5, weight: .bold),
                                      color: Logic.isOver(current, payments: model.payments, threshold: model.threshold)
                                      ? Theme.red : Theme.orange)
                        } else {
                            Text("已结清")
                                .font(Theme.body(12.5, weight: .bold))
                                .foregroundStyle(Theme.green)
                        }
                    case .received(let value):
                        if value > 0 {
                            MoneyText(value: value, masked: model.privacyHidden,
                                      font: Theme.body(12.5, weight: .bold),
                                      color: Theme.green)
                        } else {
                            Text("—")
                                .font(Theme.body(12.5, weight: .bold))
                                .foregroundStyle(Theme.green)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Theme.card)
            }
        }
        .background(Theme.line)
    }

    private var finalAmount: Double {
        guard let money = Logic.orderMoney(current) else { return 0 }
        return Double(money.final) / 100
    }

    private var receivedTotal: Double { Logic.receivedOf(current, payments: model.payments) }

    private func changed() {
        onChanged?()
    }
}

// MARK: - 辅助类型

/// 里程碑清除载荷（目标节点 + 其后要一并清除的节点）。
private struct MilestoneClear: Identifiable {
    let key: String
    let downstream: [String]
    var id: String { key }

    var label: String {
        switch key {
        case "shotAt": return "拍摄"
        case "submittedAt": return "提审"
        case "shortAt": return "副片发出"
        case "longAt": return "正片发出"
        case "publishedAt": return "发布"
        default: return key
        }
    }

    var downstreamLabels: [String] {
        downstream.map { key in
            switch key {
            case "shotAt": return "拍摄"
            case "submittedAt": return "提审"
            case "shortAt": return "副片发出"
            case "longAt": return "正片发出"
            case "publishedAt": return "发布"
            default: return key
            }
        }
    }
}

/// 收款弹层载荷（kind = 定金 / 尾款）。
private struct OrderPaymentTarget: Identifiable {
    let kind: String
    var id: String { kind }
}

/// 收款动作按钮（对应 Web 版 .btn.pay / .tint-blue）。
private struct OrderPaymentActionButton: View {
    let title: String
    let amount: Double
    let tint: Color
    /// 和另一颗并排时标签只许一行：放不下就略微缩字，不折行把按钮撑高。
    var singleLine = false
    let action: () -> Void

    @EnvironmentObject private var model: AppModel

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(Theme.body(14, weight: .bold))
                    .lineLimit(singleLine ? 1 : nil)
                    .minimumScaleFactor(singleLine ? 0.8 : 1)
                MoneyText(value: amount, masked: model.privacyHidden,
                          font: Theme.body(15, weight: .heavy), color: Theme.onHero)
            }
            .foregroundStyle(Theme.onHero)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 42)
            .background(tint, in: RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
    }
}

/// 改挂账号选择弹层。
private struct OrderAccountPickerSheet: View {
    let currentAccountId: Int?
    let onPick: (Int?) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel

    var body: some View {
        // 只是点选一项：没有主操作，点中哪行就改挂并关掉弹层。
        FormSheet(title: "改挂账号", onCancel: { dismiss() }, confirmTitle: nil) {
            Section {
                Button {
                    onPick(nil)
                    dismiss()
                } label: {
                    pickerRow(account: nil)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("未指定")
                .accessibilityAddTraits(currentAccountId == nil ? .isSelected : [])
                ForEach(model.accounts) { account in
                    Button {
                        onPick(account.id)
                        dismiss()
                    } label: {
                        pickerRow(account: account)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(account.name)
                    .accessibilityAddTraits(currentAccountId == account.id ? .isSelected : [])
                }
            }
        }
        .presentationDetents([.large])
    }

    /// 一行一个选项，行尾给当前挂着的账号打勾。行底色、分隔线由 FormSheet 负责。
    private func pickerRow(account: Account?) -> some View {
        HStack(spacing: 10) {
            AccountBadge(account: account)
            Spacer(minLength: 0)
            if currentAccountId == account?.id {
                Image(systemName: "checkmark")
                    .font(Theme.body(13, weight: .semibold))
                    .foregroundStyle(Theme.brand)
            }
        }
    }
}

/// 流式布局：标签按顺序换行排列（对应 Web 版 .chiprow）。
struct OrderFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let childProposal = ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(childProposal)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let childProposal = ProposedViewSize(width: bounds.width, height: nil)
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(childProposal)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: childProposal)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
