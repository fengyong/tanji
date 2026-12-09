import SwiftUI

/// 新建 / 编辑订单表单（传 nil = 新建）。
///
/// 界面层已换成 `FormSheet`（系统导航栏 + 内嵌分组列表），字段、校验与保存流程的口径没变。
/// 字段与校验口径对应 Web 版 `src/app/order-forms.js`：
///   - 金额用字符串输入，保存时按 Web 的 `moneyCents` 规则校验（最多两位小数、定金 ≤ 总价）；
///   - 预约时间用 DatePicker，保存成 'YYYY-MM-DDTHH:mm'；
///   - 排期重叠只提示不拦截（与 Web 一致）。
struct OrderFormView: View {
    let order: Order?
    var presetAppt: String?
    var onSaved: (() -> Void)?

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var store = ""
    @State private var cat = "餐饮"
    @State private var contact = ""
    @State private var settleVia = "private"
    @State private var priceText = ""
    @State private var depositText = ""
    @State private var apptDay = Date()
    @State private var apptTime = Date()
    @State private var needMain = true
    @State private var needSub = false
    @State private var provider = ""
    @State private var providerCustom = ""
    @State private var partner = ""
    @State private var location = ""
    @State private var accountId: Int?
    @State private var note = ""
    @State private var reviewResult = ""
    /// 表单里的弹窗：校验 / 落盘失败提示、撤销收款（订单 id + 类型）/ 放弃未保存的修改。
    /// 同一视图只挂一个 alert，所以统一成一个枚举。
    @State private var formAlert: FormAlert?
    /// 正在落盘：提交按钮点了之后到弹层关掉之前，不再接受第二次点击。
    @State private var saving = false
    /// 新建订单首次提交时分配的 id：写盘失败后内存里已经有这张单，重试必须沿用同一个 id，
    /// 否则每点一次重试就多一张单。
    @State private var pendingCreatedId: Int?
    /// 正在编辑的金额输入框：数字键盘没有回车键，靠键盘上方的「完成」浮钮收起。
    @FocusState private var moneyField: MoneyField?

    private enum FormAlert {
        case revokeReceipt(id: Int, kind: String)
        case discardChanges
        /// 校验 / 落盘失败的提示文字：保存按钮在导航栏上，用户可能停在表单顶部，
        /// 页内红字根本看不见，所以改用系统弹窗。
        case validation(String)
    }

    /// 两个金额输入框（焦点用）。
    private enum MoneyField {
        case price, deposit
    }
    /// 打开表单时的内容指纹（用于判断「有未保存的修改」）。
    @State private var initialFingerprint = ""

    private var isEditing: Bool { order != nil }
    private var currentOrder: Order? {
        order.map { model.order($0.id) ?? $0 }
    }

    init(order: Order?, presetAppt: String? = nil, onSaved: (() -> Void)? = nil) {
        self.order = order
        self.presetAppt = presetAppt
        self.onSaved = onSaved

        let appt = order?.appt ?? presetAppt ?? ""
        let parsed = Format.parseLocal(appt)
        _store = State(initialValue: order?.store ?? "")
        _cat = State(initialValue: order?.cat ?? "餐饮")
        _contact = State(initialValue: order?.contact ?? "")
        _settleVia = State(initialValue: order?.settleVia ?? "private")
        _priceText = State(initialValue: order.map { OrderFormView.plainNumber($0.price) } ?? "")
        _depositText = State(initialValue: order.map { OrderFormView.plainNumber($0.deposit) } ?? "")
        _apptDay = State(initialValue: parsed ?? OrderFormView.defaultDay())
        _apptTime = State(initialValue: parsed ?? OrderFormView.defaultTime())
        _needMain = State(initialValue: order?.deliverMain ?? true)
        _needSub = State(initialValue: order?.deliverSub ?? false)
        _provider = State(initialValue: order?.channel ?? "")
        _providerCustom = State(initialValue: "")
        _partner = State(initialValue: order?.partner ?? "")
        _location = State(initialValue: order?.location ?? "")
        _accountId = State(initialValue: order?.accountId)
        _note = State(initialValue: order?.note ?? "")
        _reviewResult = State(initialValue: order?.reviewResult ?? "")
        _initialFingerprint = State(initialValue: OrderFormView.fingerprint(
            store: order?.store ?? "",
            cat: order?.cat ?? "餐饮",
            contact: order?.contact ?? "",
            settleVia: order?.settleVia ?? "private",
            priceText: order.map { OrderFormView.plainNumber($0.price) } ?? "",
            depositText: order.map { OrderFormView.plainNumber($0.deposit) } ?? "",
            appt: Format.localString(OrderFormView.combine(day: parsed ?? OrderFormView.defaultDay(),
                                                            time: parsed ?? OrderFormView.defaultTime())),
            provider: order?.channel ?? "",
            providerCustom: "",
            partner: order?.partner ?? "",
            location: order?.location ?? "",
            note: order?.note ?? "",
            reviewResult: order?.reviewResult ?? "",
            needMain: order?.deliverMain ?? true,
            needSub: order?.deliverSub ?? false,
            accountId: order?.accountId))
    }

    var body: some View {
        FormSheet(title: isEditing ? "编辑订单" : "新建探店预约",
                  onCancel: { requestClose() },
                  confirmTitle: "保存",
                  confirmDisabled: saving,
                  confirmIdentifier: "order.save",
                  onConfirm: { save() }) {
            Section {
                FormFieldRow("品名 / 商家") {
                    TextField("如：澄川咖啡 · 滨江店", text: $store)
                        .multilineTextAlignment(.trailing)
                        .font(Theme.body(17))
                        .foregroundStyle(Theme.ink)
                        .accessibilityIdentifier("order.field.store")
                }
                FormFieldRow("地点") {
                    TextField("如：万象城 3 层", text: $location)
                        .multilineTextAlignment(.trailing)
                        .font(Theme.body(17))
                        .foregroundStyle(Theme.ink)
                }
                // 原生 Picker 自带「标签 + 当前值 + 箭头」的行样式，不用再包一层。
                Picker("类型", selection: $cat) {
                    ForEach(categoryOptions, id: \.self) { item in
                        Text(item).tag(item)
                    }
                }
                if model.isMultiAccount {
                    accountRow
                }
                appointmentRow
                settleViaBlock
                providerBlock
                TextField("输入自定义服务商…保存后自动记入预设", text: $providerCustom)
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
                    .onChange(of: providerCustom) { _, newValue in
                        if !newValue.isEmpty { provider = "" }
                    }
                FormFieldRow("总价（¥）") {
                    TextField(model.privacyHidden ? "¥✱✱✱" : "0", text: priceBinding)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .font(Theme.body(17))
                        .foregroundStyle(Theme.ink)
                        .disabled(moneyLocked)
                        .accessibilityIdentifier("order.field.price")
                        .focused($moneyField, equals: .price)
                }
                FormFieldRow("定金（¥）") {
                    TextField(model.privacyHidden ? "¥✱✱✱" : "0 表示未约定定金", text: depositBinding)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .font(Theme.body(17))
                        .foregroundStyle(Theme.ink)
                        .disabled(moneyLocked)
                        .focused($moneyField, equals: .deposit)
                }
                conflictRow
            } footer: {
                Text(moneyHelpText)
                    .listRowBackground(Color.clear)
            }

            Section {
                FormFieldRow("组队") {
                    TextField("出镜搭档；单人可空", text: $partner)
                        .multilineTextAlignment(.trailing)
                        .font(Theme.body(17))
                        .foregroundStyle(Theme.ink)
                }
                Toggle("正片", isOn: $needMain)
                Toggle("副片", isOn: $needSub)
                if isEditing {
                    reviewResultBlock
                }
                FormFieldRow("联系方式") {
                    TextField("店长 / 电话", text: $contact)
                        .multilineTextAlignment(.trailing)
                        .font(Theme.body(17))
                        .foregroundStyle(Theme.ink)
                }
                TextField("拍摄要点、机位、交付要求…", text: $note, axis: .vertical)
                    .lineLimit(3...6)
                    .accessibilityIdentifier("order.field.note")
            }

            if isEditing {
                receiptSection
            }
        }
        .keyboardDoneOverlay(focused: moneyField != nil)
        // 弹层自己的提示条宿主：这一层是 sheet，根层的提示条会被盖住；
        // 宿主由 FormSheet 挂在 List 上，这里不再重复挂。
        .storageAlertBar()
        // 有未保存的修改时不让下滑直接关掉：只能点左上角取消，并且会先确认。
        .interactiveDismissDisabled(hasUnsavedChanges)
        .alert(formAlertTitle, isPresented: formAlertBinding) {
            // 按钮动作执行时 formAlert 可能已被置空（弹窗先关），
            // 所以订单号和类型在这里就取出来，别留到动作里再读。
            switch formAlert {
            case .revokeReceipt(let id, let kind):
                Button("取消", role: .cancel) {}
                Button("撤销记录", role: .destructive) {
                    Task {
                        if await model.revokeReceipt(orderId: id, kind: kind) {
                            model.showToast("已撤销\(kind)记录")
                        }
                    }
                }
            case .discardChanges:
                Button("继续编辑", role: .cancel) {}
                Button("放弃修改", role: .destructive) { dismiss() }
            case .validation:
                Button("好") {}
            case nil:
                EmptyView()
            }
        } message: {
            switch formAlert {
            case .revokeReceipt(_, let kind):
                Text("撤销\(kind)记录并删除对应流水？仅用于纠正错误收款，不表示退款。")
            case .discardChanges:
                Text("已填的内容不会保存。")
            case .validation(let message):
                Text(message)
            case nil:
                EmptyView()
            }
        }
    }

    private var formAlertBinding: Binding<Bool> {
        Binding(get: { formAlert != nil }, set: { if !$0 { formAlert = nil } })
    }

    private var formAlertTitle: String {
        switch formAlert {
        case .revokeReceipt(_, let kind): return "撤销\(kind)记录"
        case .discardChanges: return "放弃未保存的修改？"
        case .validation: return "请检查一下"
        case nil: return ""
        }
    }

    /// 当前表单相对打开时有没有改动（与「有未保存的修改时不允许补记」同一口径）。
    private var hasUnsavedChanges: Bool { draftFingerprint != initialFingerprint }

    /// 关闭表单：有改动先确认，没改动直接关。
    private func requestClose() {
        if hasUnsavedChanges {
            formAlert = .discardChanges
        } else {
            dismiss()
        }
    }

    // MARK: - 行

    /// 结算方式：两个选项直接摆出来单选（文字长，塞进菜单行会被截断），点一下就选中。
    private var settleViaBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("结算方式")
                .font(Theme.body(17))
                .foregroundStyle(Theme.ink)
            WrapLayout(spacing: 8, lineSpacing: 8) {
                ForEach(OrderFormView.settleOptions, id: \.0) { option in
                    FormChoiceChip(title: option.1, selected: settleVia == option.0) {
                        settleVia = option.0
                    }
                }
            }
        }
    }

    private static let settleOptions: [(String, String)] = [
        ("private", "私收（微信 / 支付宝 / 银行卡）"),
        ("douyin", "抖音商单（平台结算）"),
    ]

    /// 预约时间：标签一行，日期 + 时间两个紧凑选择器一行。
    /// 「标签 + 两个选择器」塞不进一行（393pt 宽约超 19pt，整行会被居中溢出、和上下行对不齐），
    /// 所以标签单独一行；相对日期提示放标签行右端，只留「周几 · 几天后」（日期选择器上已有）。
    private var appointmentRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("预约时间")
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                if !appointmentHint.isEmpty {
                    Text(appointmentHint)
                        .font(Theme.body(13))
                        .foregroundStyle(Theme.sub)
                }
            }
            HStack(spacing: 10) {
                DatePicker("日期", selection: $apptDay, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                DatePicker("时间", selection: $apptTime, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .datePickerStyle(.compact)
            }
        }
    }

    /// `Format.relativeDayLabel` 给的是「2026-12-18 周五 · 9 天后」，去掉开头的日期，只留「周五 · 9 天后」。
    private var appointmentHint: String {
        let label = Format.relativeDayLabel(Format.dayString(apptDay))
        return label.split(separator: " ", maxSplits: 1).last.map(String.init) ?? ""
    }

    /// 送审结果：三个选项直接摆出来单选，顺序与文案与原菜单一致（仅编辑态显示）。
    private var reviewResultBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("送审结果")
                .font(Theme.body(17))
                .foregroundStyle(Theme.ink)
            WrapLayout(spacing: 8, lineSpacing: 8) {
                FormChoiceChip(title: "未送审 / 待审", selected: reviewResult == "") {
                    reviewResult = ""
                }
                FormChoiceChip(title: "合格", selected: reviewResult == "pass") {
                    reviewResult = "pass"
                }
                FormChoiceChip(title: "不合格", selected: reviewResult == "fail") {
                    reviewResult = "fail"
                }
            }
        }
    }

    /// 服务商：预设药丸直接摆出来点选，也可以在下一行输入自定义。
    private var providerBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("服务商")
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text("预设点选，或直接输入")
                    .font(Theme.body(15))
                    .foregroundStyle(Theme.sub)
            }
            WrapLayout(spacing: 8, lineSpacing: 8) {
                ForEach(model.providerList, id: \.self) { item in
                    // 用 resolvedProvider 对齐：新单的 provider 是空串，保存时会回落「直客」，
                    // 高亮也要跟保存口径一致，否则默认值看起来没选中。
                    FormChoiceChip(title: item, selected: resolvedProvider == item) {
                        provider = item
                        providerCustom = ""
                    }
                }
            }
        }
    }

    /// 账号归属：直接摆出来单选，点一下就选中，不用先点开菜单；选项只有已有账号，没有「未指定」。
    private var accountRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("账号归属")
                .font(Theme.body(17))
                .foregroundStyle(Theme.ink)
            WrapLayout(spacing: 8, lineSpacing: 8) {
                ForEach(model.accounts) { account in
                    AccountPickChip(account: account, selected: account.id == resolvedAccountId) {
                        accountId = account.id
                    }
                }
            }
        }
    }

    /// 隐私模式下不显示金额原文（与 Web 编辑表单一致：留空 + 占位符，取值回落到原值）。
    /// 新建单不受隐私模式影响（与 Web 的 openNew 一致：新建表单的金额输入始终可填）。
    private var priceBinding: Binding<String> {
        Binding(get: { (isEditing && model.privacyHidden) ? "" : priceText },
                set: { priceText = $0 })
    }

    private var depositBinding: Binding<String> {
        Binding(get: { (isEditing && model.privacyHidden) ? "" : depositText },
                set: { depositText = $0 })
    }

    /// 已有收款记录或隐私模式下，总价与定金不可改（与 Web 编辑表单同口径；新建单不受限制）。
    private var moneyLocked: Bool {
        guard let order = currentOrder else { return false }
        return model.privacyHidden || Logic.hasAnyReceipt(order, payments: model.payments)
    }

    private var moneyHelpText: String {
        if isEditing && model.privacyHidden {
            return "隐私模式已隐藏金额：总价与定金暂不可查看、不可修改，关掉隐私模式后再编辑。"
        }
        if isEditing && currentOrder.map({ Logic.hasAnyReceipt($0, payments: model.payments) }) == true {
            return "已有收款记录或已收标记，不能修改总价和定金；请先撤销错误收款再改。"
        }
        return "金额最多两位小数，定金不能超过总价；支持 0 元无定金。"
    }

    /// 收款记录：撤销 / 补记（对应 Web 编辑表单的 e-payments 区块）。
    private var receiptSection: some View {
        Section {
            if let order = currentOrder {
                receiptButton(kind: "定金", due: Logic.unDep(order, payments: model.payments))
                receiptButton(kind: "尾款", due: Logic.unFin(order, payments: model.payments))
            }
        } header: {
            Text("收款记录")
        } footer: {
            Text("补记前请先保存修改。撤销仅用于纠正错误收款，会同时移除对应流水。")
                .listRowBackground(Color.clear)
        }
    }

    /// 撤销某笔收款前二次确认（与 Web 版 confirm 同口径）。
    private func receiptButton(kind: String, due: Double) -> some View {
        // 没收齐也留有收款痕迹（分两次收的尾款记了第一笔）时同样要能撤销，否则记错了改不回来。
        let revocable = currentOrder.map { Logic.hasAnyReceiptOfKind($0, kind: kind, payments: model.payments) } ?? false
        let title = revocable ? "撤销\(kind)记录" : "补记\(kind)已收"
        let tint: Color = revocable ? Theme.red : Theme.ink
        return Button {
            guard let order = currentOrder else { return }
            if revocable {
                formAlert = .revokeReceipt(id: order.id, kind: kind)
            } else {
                // Web 版：有未保存的修改时不允许补记（先保存再补记）。
                if draftFingerprint != initialFingerprint {
                    fail("有未保存的修改，请先保存，再补记收款")
                    return
                }
                Task {
                    if await model.toggleReceipt(orderId: order.id, kind: kind) {
                        model.showToast("已补记\(kind)")
                    }
                }
            }
        } label: {
            // 撑满整行：列表行里的按钮整行都可点，跟系统表单的行口径一致。
            Text(title)
                .font(Theme.body(17))
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(due <= 0 && !revocable)
        .opacity(due <= 0 && !revocable ? 0.45 : 1)
    }

    /// 当前表单内容的指纹：用来判断「有未保存的修改」（与 Web 版 editDraft 同思路）。
    private var draftFingerprint: String {
        OrderFormView.fingerprint(store: store,
                                  cat: cat,
                                  contact: contact,
                                  settleVia: settleVia,
                                  priceText: priceText,
                                  depositText: depositText,
                                  appt: Format.localString(combinedAppointment),
                                  provider: provider,
                                  providerCustom: providerCustom,
                                  partner: partner,
                                  location: location,
                                  note: note,
                                  reviewResult: reviewResult,
                                  needMain: needMain,
                                  needSub: needSub,
                                  accountId: accountId)
    }

    // MARK: - 排期冲突（只提示，不拦截保存）

    /// 有冲突时占第一组最后一行（紧跟「定金」）：打开表单第一屏就能看到，
    /// 又紧挨着预约时间那一组；行底色用暖橙，和普通行区分开。
    @ViewBuilder
    private var conflictRow: some View {
        let overlap = Logic.apptOverlap(orders: model.orders,
                                        date: Format.dayString(apptDay),
                                        time: appointmentTimeText,
                                        excludeId: order?.id)
        let list = overlap.overlap.isEmpty ? overlap.same : overlap.overlap
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(overlap.overlap.isEmpty
                     ? "当天已有 \(overlap.same.count) 个排期:"
                     : "该时段已有排期(前后 2 小时内):")
                    .font(Theme.body(15, weight: .semibold))
                ForEach(list, id: \.id) { other in
                    Text("· \(Format.fmtHM(other.appt)) 「\(other.store)」" + conflictPlace(other))
                        .font(Theme.body(15))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !overlap.overlap.isEmpty {
                    Text("不影响保存——可找人代拍或错峰。")
                        .font(Theme.body(13, weight: .semibold))
                }
            }
            .foregroundStyle(Theme.orange)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowBackground(Theme.orangeSoft)
        }
    }

    private func conflictPlace(_ other: Order) -> String {
        let place = other.location.trimmingCharacters(in: .whitespaces)
        if !place.isEmpty { return " · \(place)" }
        let gps = GeoStore.label(other.gpsPlace)
        return gps.isEmpty ? "" : " · \(gps)"
    }

    // MARK: - 保存

    private func save() {
        // 双击保护：落盘期间再点一次会建出两张一样的单。
        guard !saving else { return }
        let trimmedStore = store.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedStore.isEmpty else {
            fail("请填写商家名称")
            return
        }

        let priceSource = (isEditing && model.privacyHidden)
            ? OrderFormView.plainNumber(currentOrder?.price ?? 0)
            : priceText
        let depositSource = (isEditing && model.privacyHidden)
            ? OrderFormView.plainNumber(currentOrder?.deposit ?? 0)
            : depositText
        let priceCents = OrderFormView.parseMoney(priceSource)
        let depositCents = OrderFormView.parseMoney(depositSource, blankZero: true)
        guard let priceCents, let depositCents, depositCents <= priceCents else {
            fail("总价和定金须为有效非负金额，最多两位小数，定金不能超过总价")
            return
        }

        let needMainValue = needMain
        let needSubValue = needSub
        guard needMainValue || needSubValue else {
            fail("出片要求至少要勾选正片或副片")
            return
        }

        guard ["private", "douyin"].contains(settleVia) else {
            fail("请选择有效的结算方式")
            return
        }

        let appt = Format.localString(combinedAppointment)
        guard Logic.validDateTime(appt) else {
            fail("请填写有效的预约日期和时间")
            return
        }

        let existing = currentOrder
        if let existing, Logic.hasAnyReceipt(existing, payments: model.payments) {
            let samePrice = OrderFormView.parseMoney(OrderFormView.plainNumber(existing.price)) == priceCents
            let sameDeposit = OrderFormView.parseMoney(OrderFormView.plainNumber(existing.deposit)) == depositCents
            if !samePrice || !sameDeposit {
                fail("已有收款记录，请先撤销错误收款，再修改总价或定金")
                return
            }
        }

        let channel = resolvedProvider
        let targetAccount = resolvedAccountId

        saving = true
        Task {
            let saved: Bool
            if let existing {
                var updated = existing
                updated.store = trimmedStore
                updated.cat = cat
                updated.contact = contact.trimmingCharacters(in: .whitespacesAndNewlines)
                updated.price = Double(priceCents) / 100
                updated.deposit = Double(depositCents) / 100
                updated.appt = appt
                updated.settleVia = settleVia
                updated.channel = channel
                updated.partner = partner.trimmingCharacters(in: .whitespacesAndNewlines)
                updated.location = location.trimmingCharacters(in: .whitespacesAndNewlines)
                updated.deliverMain = needMainValue
                updated.deliverSub = needSubValue
                updated.accountId = targetAccount
                updated.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
                updated.reviewResult = reviewResult
                // 改回私收时清掉平台预计到账日（与 Web 同口径）
                if settleVia != "douyin" { updated.expectPayAt = nil }
                // 平台单不催收；尾款已结清也不该再提醒
                if settleVia == "douyin" || Logic.unFin(updated, payments: model.payments) <= 0 {
                    updated.remindAt = nil
                }
                saved = await model.saveOrder(updated)
            } else {
                if pendingCreatedId == nil { pendingCreatedId = model.nextOrderId() }
                let created = Order(id: pendingCreatedId ?? model.nextOrderId(),
                                    store: trimmedStore,
                                    cat: cat,
                                    contact: contact.trimmingCharacters(in: .whitespacesAndNewlines),
                                    price: Double(priceCents) / 100,
                                    deposit: Double(depositCents) / 100,
                                    appt: appt,
                                    settleVia: settleVia,
                                    channel: channel,
                                    partner: partner.trimmingCharacters(in: .whitespacesAndNewlines),
                                    location: location.trimmingCharacters(in: .whitespacesAndNewlines),
                                    deliverMain: needMainValue,
                                    deliverSub: needSubValue,
                                    accountId: targetAccount,
                                    note: note.trimmingCharacters(in: .whitespacesAndNewlines))
                saved = await model.saveOrder(created)
            }
            guard saved else {
                saving = false
                fail("保存失败，修改仍保留在当前页面，请勿关闭并重试。")
                return
            }

            if !channel.isEmpty && !model.providerList.contains(channel) {
                await model.rememberProvider(channel)
            }
            model.showToast(isEditing ? "已保存修改" : "已添加预约:\(trimmedStore)")
            dismiss()
            onSaved?()
        }
    }

    private func fail(_ message: String) {
        formAlert = .validation(message)
    }

    // MARK: - 派生

    /// 日期 + 时间合并成一个 Date。
    private var combinedAppointment: Date {
        let calendar = Format.businessCalendar
        var components = calendar.dateComponents([.year, .month, .day], from: apptDay)
        let time = calendar.dateComponents([.hour, .minute], from: apptTime)
        components.hour = time.hour
        components.minute = time.minute
        return calendar.date(from: components) ?? apptDay
    }

    /// 'HH:mm'（排期重叠判定用）。
    private var appointmentTimeText: String {
        let parts = Format.businessCalendar.dateComponents([.hour, .minute], from: apptTime)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// 服务商：预设点选优先，其次自定义输入，空则回落「直客」。
    private var resolvedProvider: String {
        let custom = providerCustom.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { return custom }
        let picked = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        return picked.isEmpty ? "直客" : picked
    }

    /// 账号归属：表单里只能在已有账号里单选，保存时一定落在某个账号上。
    ///
    /// 编辑时沿用订单原来的账号（那个账号已被删除时回落到默认账号）；
    /// 新建单默认落在当前账号筛选上（与 Web 版 openNew 的默认口径一致），其次首个账号。
    /// 单账号时不显示选择行，自动归属唯一的账号；没有账号则不归属。
    private var resolvedAccountId: Int? {
        if model.isMultiAccount {
            if let accountId, model.account(accountId) != nil { return accountId }
            if let filter = model.accountFilter, model.account(filter) != nil { return filter }
            return model.accounts.first?.id
        }
        return model.accounts.first?.id
    }

    // MARK: - 静态工具

    /// 表单内容指纹（用于「有未保存的修改」判定）。
    static func fingerprint(store: String, cat: String, contact: String, settleVia: String,
                            priceText: String, depositText: String, appt: String,
                            provider: String, providerCustom: String, partner: String,
                            location: String, note: String, reviewResult: String,
                            needMain: Bool, needSub: Bool, accountId: Int?) -> String {
        [store, cat, contact, settleVia, priceText, depositText, appt,
         provider, providerCustom, partner, location, note, reviewResult,
         needMain ? "1" : "0", needSub ? "1" : "0",
         accountId.map(String.init) ?? "-"].joined(separator: "\u{1}")
    }

    /// 日期 + 时间合并成一个 Date（与 combinedAppointment 同口径）。
    static func combine(day: Date, time: Date) -> Date {
        let calendar = Format.businessCalendar
        var components = calendar.dateComponents([.year, .month, .day], from: day)
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        components.hour = parts.hour
        components.minute = parts.minute
        return calendar.date(from: components) ?? day
    }

    private static let categories = ["餐饮", "咖啡", "烧烤", "火锅", "茶饮", "甜品", "烘焙",
                                     "美发", "健身", "民宿", "零售", "体验馆", "露营", "服饰",
                                     "快餐", "其他"]

    /// 类型选项：预设列表 + 订单里已有的自定义类型（与 Web 编辑表单同口径）。
    private var categoryOptions: [String] {
        var list = OrderFormView.categories
        let current = cat.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty && !list.contains(current) {
            list.insert(current, at: 0)
        }
        return list
    }

    /// 金额字符串（不带千分位、不带多余小数位）。
    static func plainNumber(_ value: Double) -> String {
        if value == value.rounded() && abs(value) < 1e15 {
            return String(Int(value))
        }
        return String(format: "%.2f", value)
    }

    /// 金额解析：与 Web 版 `moneyCents` 同口径（只允许数字、最多两位小数）。
    static func parseMoney(_ text: String, blankZero: Bool = false) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return blankZero ? 0 : nil }
        guard trimmed.range(of: #"^\d+(\.\d{1,2})?$"#, options: .regularExpression) != nil else { return nil }
        guard let value = Double(trimmed) else { return nil }
        return Logic.moneyCents(value)
    }

    /// 给「在某一天新建」的入口用：把日期带进表单，时间取默认的 10:00。
    /// `day` 是 'YYYY-MM-DD'。
    static func presetAppt(onDay day: String) -> String {
        let parts = Format.businessCalendar.dateComponents([.hour, .minute], from: defaultTime())
        return String(format: "%@T%02d:%02d", day, parts.hour ?? 10, parts.minute ?? 0)
    }

    private static func defaultDay() -> Date {
        Format.businessCalendar.startOfDay(for: Date())
    }

    private static func defaultTime() -> Date {
        var components = Format.businessCalendar.dateComponents([.year, .month, .day], from: Date())
        components.hour = 10
        components.minute = 0
        return Format.businessCalendar.date(from: components) ?? Date()
    }
}

// MARK: - 账号单选药丸

/// 账号单选药丸：头像 + 昵称，系统按钮样式，和服务商预设的 `FormChoiceChip` 同一套口径。
private struct AccountPickChip: View {
    let account: Account
    let selected: Bool
    let action: () -> Void

    var body: some View {
        if selected {
            chip
                .buttonStyle(.borderedProminent)
                .tint(Theme.ink)
        } else {
            chip
                .buttonStyle(.bordered)
                .tint(Theme.ink2)
        }
    }

    private var chip: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                AccountMark(account: account, side: 20, fontSize: 11)
                // 昵称设上限：流式布局按理想宽度排，名字太长会把这一行撑出去。
                Text(account.name)
                    .font(Theme.body(15, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: 132)
            }
        }
        .accessibilityLabel("账号 \(account.name)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}