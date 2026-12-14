import SwiftUI

/// 新建 / 编辑订单表单（传 nil = 新建）。
///
/// 界面层已换成 `FormSheet`（系统导航栏 + 内嵌分组列表），字段、校验与保存流程的口径没变。
/// 字段与校验口径对应 Web 版 `src/app/order-forms.js`：
///   - 金额用字符串输入，保存时只收非负整数（定金 ≤ 总价）。用户 2026-12-12 定：金额不要小数，
///     这一点和 Web 版的「最多两位小数」不同。编辑时没改动的金额沿用原值，历史数据里带小数的照样能存；
///   - 预约时间用 DatePicker，保存成 'YYYY-MM-DDTHH:mm'；
///   - 排期重叠只提示不拦截（与 Web 一致）。
///   - 多账号时新建可一次选中多个账号，每个账号各生成一笔编号连续的独立订单（对应 Web 版 saveOrder 的拆单）；
///     编辑时账号仍是单选。
struct OrderFormView: View {
    let order: Order?
    var presetAppt: String?
    var onSaved: (() -> Void)?

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var nav: NavigationState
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
    /// 编辑时选中的账号（单选）。
    @State private var accountId: Int?
    /// 新建时选中的账号（可多选：每个账号各生成一笔独立订单）。
    /// nil = 还没点过，沿用默认选中；空集合 = 连默认的那个也点掉了，保存时会被「请至少选择一个账号」拦下。
    @State private var pickedAccountIds: Set<Int>?
    @State private var note = ""
    @State private var reviewResult = ""
    /// 表单里的弹窗：校验 / 落盘失败提示、撤销收款（订单 id + 类型）/ 放弃未保存的修改。
    /// 同一视图只挂一个 alert，所以统一成一个枚举。
    @State private var formAlert: FormAlert?
    /// 正在落盘：提交按钮点了之后到弹层关掉之前，不再接受第二次点击。
    @State private var saving = false
    /// 新建订单首次提交时分配的那批 id（多账号拆单时每个账号一个）：写盘失败后内存里已经有这几张单，
    /// 重试必须沿用同一批 id，否则每点一次重试就多出几张单。
    @State private var pendingCreatedIds: [Int] = []
    /// 新建保存后的跳页任务：等表单收起再切到行程页；再存一笔时把上一条取消掉。
    @State private var tripJumpTask: Task<Void, Never>?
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
                FormFieldRow("品名 / 商家 *") {
                    TextField("如：澄川咖啡 · 滨江店", text: $store)
                        .multilineTextAlignment(.trailing)
                        .font(Theme.body(17))
                        .foregroundStyle(Theme.ink)
                        .accessibilityIdentifier("order.field.store")
                }
                FormFieldRow("总价（¥）*") {
                    TextField(model.privacyHidden ? "¥✱✱✱" : "0", text: priceBinding)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .font(Theme.body(17))
                        .foregroundStyle(Theme.ink)
                        .disabled(moneyLocked)
                        .accessibilityIdentifier("order.field.price")
                        .focused($moneyField, equals: .price)
                }
                FormFieldRow("定金（¥）") {
                    TextField(model.privacyHidden ? "¥✱✱✱" : "0", text: depositBinding)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .font(Theme.body(17))
                        .foregroundStyle(Theme.ink)
                        .disabled(moneyLocked)
                        .focused($moneyField, equals: .deposit)
                }
                appointmentRow
                conflictRow
            } footer: {
                if let moneyHelpText {
                    Text(moneyHelpText)
                        .listRowBackground(Color.clear)
                }
            }

            Section {
                FormFieldRow("地点") {
                    TextField("如：万象城 3 层", text: $location)
                        .multilineTextAlignment(.trailing)
                        .font(Theme.body(17))
                        .foregroundStyle(Theme.ink)
                        .accessibilityIdentifier("order.field.location")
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
                settleViaBlock
                providerBlock
                TextField("输入自定义服务商…保存后自动记入预设", text: $providerCustom)
                    .font(Theme.body(17))
                    .foregroundStyle(Theme.ink)
                    .onChange(of: providerCustom) { _, newValue in
                        if !newValue.isEmpty { provider = "" }
                    }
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
                // 备注会写好几行：标签对齐第一行文字，输入框占满剩余宽度，文字从左往右读。
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("备注")
                        .font(Theme.body(17))
                        .foregroundStyle(Theme.ink)
                    TextField("拍摄要点、机位、交付要求…", text: $note, axis: .vertical)
                        .font(Theme.body(17))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(3...6)
                        .accessibilityIdentifier("order.field.note")
                }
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

    /// 账号归属：直接摆出来点选，不用先点开菜单；选项只有已有账号，没有「未指定」。
    /// 新建时可多选，每个选中的账号各生成一笔独立订单；编辑时单选（一张单只属于一个账号）。
    @ViewBuilder
    private var accountRow: some View {
        if isEditing {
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
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("账号归属")
                        .font(Theme.body(17))
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    Text("可多选")
                        .font(Theme.body(15))
                        .foregroundStyle(Theme.sub)
                }
                WrapLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(model.accounts) { account in
                        AccountPickChip(account: account,
                                        selected: newOrderAccountIds.contains(account.id),
                                        multiSelect: true) {
                            toggleAccount(account.id)
                        }
                    }
                }
                if newOrderAccountIds.count >= 2 {
                    Text("保存后给这 \(newOrderAccountIds.count) 个账号各建一笔订单")
                        .font(Theme.body(13))
                        .foregroundStyle(Theme.sub)
                        .accessibilityIdentifier("order.account.multiHint")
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

    /// 金额区的页脚：只在总价、定金被锁住时解释原因；平时不占位。
    /// 「定金不能超过总价」是摆明的规则，由保存时的校验在真超了的时候再提示（用户 2026-12-12 定）。
    private var moneyHelpText: String? {
        if isEditing && model.privacyHidden {
            return "隐私模式已隐藏金额：总价与定金暂不可查看、不可修改，关掉隐私模式后再编辑。"
        }
        if isEditing && currentOrder.map({ Logic.hasAnyReceipt($0, payments: model.payments) }) == true {
            return "已有收款记录或已收标记，不能修改总价和定金；请先撤销错误收款再改。"
        }
        return nil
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
                                  accountId: accountId,
                                  pickedAccountKey: pickedAccountKey)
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
        let priceCents = OrderFormView.moneyCents(text: priceSource,
                                                  existing: isEditing ? currentOrder?.price : nil,
                                                  blankZero: false)
        let depositCents = OrderFormView.moneyCents(text: depositSource,
                                                    existing: isEditing ? currentOrder?.deposit : nil,
                                                    blankZero: true)
        guard let priceCents else {
            fail("总价请填整数")
            return
        }
        guard let depositCents else {
            fail("定金请填整数")
            return
        }
        guard depositCents <= priceCents else {
            fail("定金不能超过总价")
            return
        }

        let needMainValue = needMain
        let needSubValue = needSub
        guard needMainValue || needSubValue else {
            fail("出片要求至少要勾选正片或副片")
            return
        }

        // 新建：多账号下给每个选中的账号各建一笔独立订单（与 Web 版 saveOrder 的拆单一致），一个都没选就拦下。
        let newAccountIds = newOrderTargets
        if !isEditing && model.isMultiAccount && newAccountIds.isEmpty {
            fail("请至少选择一个账号")
            return
        }
        // 一个账号都没建过时也要能建单：这笔不归属任何账号。（新建分支和保存成功的提示条都要用）
        let accountsForOrders: [Int?] = newAccountIds.isEmpty ? [nil] : newAccountIds.map { $0 }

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
            let samePrice = Logic.moneyCents(existing.price) == priceCents
            let sameDeposit = Logic.moneyCents(existing.deposit) == depositCents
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
                // 这批 id 只在第一次提交时分配；之后账号选多了就往后接着分。
                // nextOrderId() 读的是内存，这次要追加的几个得连着算，不能循环里反复调它。
                if pendingCreatedIds.count < accountsForOrders.count {
                    var next = model.nextOrderId()
                    while pendingCreatedIds.count < accountsForOrders.count {
                        pendingCreatedIds.append(next)
                        next += 1
                    }
                }
                let created = zip(pendingCreatedIds, accountsForOrders).map { id, accountId in
                    Order(id: id,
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
                          accountId: accountId,
                          note: note.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                saved = await model.saveOrders(created, discarding: pendingCreatedIds)
            }
            guard saved else {
                saving = false
                fail("保存失败，修改仍保留在当前页面，请勿关闭并重试。")
                return
            }

            if !channel.isEmpty && !model.providerList.contains(channel) {
                await model.rememberProvider(channel)
            }
            if isEditing {
                model.showToast("已保存修改")
                dismiss()
                onSaved?()
            } else {
                let toastText = accountsForOrders.count > 1 ? "已添加 \(accountsForOrders.count) 笔独立预约:\(trimmedStore)"
                    : "已添加预约:\(trimmedStore)"
                dismiss()
                onSaved?()
                // 新建保存后跳到那天的行程页（与 Web 版一致）。等表单收起再切页；
                // 提示条也等落到行程页再弹，免得在表单里一闪而过。
                let tabAtSave = nav.selectedTab
                tripJumpTask?.cancel()
                tripJumpTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    guard !Task.isCancelled else { return }
                    // 这半秒里用户已经自己切到别的标签：别把人拉回行程页，只把提示弹出来。
                    if nav.selectedTab == tabAtSave {
                        model.selectTripDay(String(appt.prefix(10)))
                        nav.selectedTab = .trip
                    }
                    model.showToast(toastText)
                }
            }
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

    /// 编辑时这张单要挂到哪个账号：表单里只能在已有账号里单选。
    /// 沿用订单原来的账号（那个账号已被删除时回落到当前账号筛选，其次首个账号）；
    /// 单账号时不显示选择行，自动归属唯一的账号；没有账号则不归属。
    /// 多账号下新建走 `newOrderTargets`。
    private var resolvedAccountId: Int? {
        if model.isMultiAccount {
            if let accountId, model.account(accountId) != nil { return accountId }
            if let filter = model.accountFilter, model.account(filter) != nil { return filter }
            return model.accounts.first?.id
        }
        return model.accounts.first?.id
    }

    /// 新建表单还没点过账号时的默认选中：当前账号筛选上的账号，没有筛选则是首个账号（与 Web 版 openNew 一致）。
    private var defaultAccountIds: Set<Int> {
        Set([model.accountFilter ?? model.accounts.first?.id].compactMap { $0 })
    }

    /// 新建表单当前选中的账号（按账号列表的顺序排列）。
    private var newOrderAccountIds: [Int] {
        let picked = pickedAccountIds ?? defaultAccountIds
        return model.accounts.map(\.id).filter { picked.contains($0) }
    }

    /// 指纹里新建时多选的账号。没点过、或者点过又点回默认选中，都不算改过。
    private var pickedAccountKey: String {
        guard let pickedAccountIds, pickedAccountIds != defaultAccountIds else { return "-" }
        return pickedAccountIds.sorted().map(String.init).joined(separator: ",")
    }

    /// 新建时要落到哪些账号上（按账号列表顺序）。多账号下是表单里选中的那些，由 `save()` 校验至少选一个；
    /// 单账号不显示选择行，自动归属唯一的账号；一个账号都没有就返回空，这笔单不归属任何账号。
    private var newOrderTargets: [Int] {
        if model.isMultiAccount { return newOrderAccountIds }
        return model.accounts.first.map { [$0.id] } ?? []
    }

    /// 新建时点一下账号药丸：选中 / 取消选中，其它已选的不受影响。
    private func toggleAccount(_ id: Int) {
        var selection = Set(newOrderAccountIds)
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        pickedAccountIds = selection
    }

    // MARK: - 静态工具

    /// 表单内容指纹（用于「有未保存的修改」判定）。
    /// pickedAccountKey：新建时多选的账号（nil 记成 "-"），编辑时不用。
    static func fingerprint(store: String, cat: String, contact: String, settleVia: String,
                            priceText: String, depositText: String, appt: String,
                            provider: String, providerCustom: String, partner: String,
                            location: String, note: String, reviewResult: String,
                            needMain: Bool, needSub: Bool, accountId: Int?,
                            pickedAccountKey: String = "-") -> String {
        [store, cat, contact, settleVia, priceText, depositText, appt,
         provider, providerCustom, partner, location, note, reviewResult,
         needMain ? "1" : "0", needSub ? "1" : "0",
         accountId.map(String.init) ?? "-", pickedAccountKey].joined(separator: "\u{1}")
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

    /// 金额解析：只收非负整数（用户 2026-12-12 定：金额不要小数）。空串按 `blankZero` 决定是 0 还是非法。
    static func parseMoney(_ text: String, blankZero: Bool = false) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return blankZero ? 0 : nil }
        guard trimmed.range(of: #"^\d+$"#, options: .regularExpression) != nil else { return nil }
        guard let value = Double(trimmed) else { return nil }
        return Logic.moneyCents(value)
    }

    /// 表单里一格金额是多少分。
    ///
    /// 输入框里的文字和这张单原来的金额一模一样，就按原值算、不过整数校验：历史数据（导入的旧备份）里
    /// 可能有带小数的金额，有收款记录的单金额是锁着改不了的，按整数校验的话这些单连备注都存不了。
    /// 新建（`existing` 为 nil）或文字变了，仍按整数解析。
    static func moneyCents(text: String, existing: Double?, blankZero: Bool) -> Int? {
        if let existing, text == plainNumber(existing) { return Logic.moneyCents(existing) }
        return parseMoney(text, blankZero: blankZero)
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

// MARK: - 账号选择药丸

/// 账号选择药丸：头像 + 昵称，系统按钮样式，和服务商预设的 `FormChoiceChip` 同一套口径。
/// `multiSelect` 用在新建表单：选中的那个带一个对勾，和编辑表单的单选区分开。
private struct AccountPickChip: View {
    let account: Account
    let selected: Bool
    var multiSelect: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if multiSelect, selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                }
                AccountMark(account: account, side: 20, fontSize: 11)
                // 昵称设上限：流式布局按理想宽度排，名字太长会把这一行撑出去。
                Text(account.name)
                    .font(Theme.body(15, weight: .semibold))
                    .foregroundStyle(selected ? Theme.onAccent : Theme.ink)
                    .lineLimit(1)
                    .frame(maxWidth: 132)
            }
            .frame(minHeight: FormChoiceChip.labelMinHeight)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(selected ? Theme.ink : Theme.paperDeep, in: Capsule())
            .overlay(Capsule().stroke(selected ? .clear : Theme.line, lineWidth: 1))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("账号 \(account.name)")
        .accessibilityIdentifier("order.account.\(account.id)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
