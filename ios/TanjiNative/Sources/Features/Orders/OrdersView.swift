import SwiftUI

/// 订单列表：工作线分段 + 账号筛选条 + 搜索 + 订单卡片（行内推进）。
///
/// 口径对应 Web 版 `src/app/views/orders.js`：
///   - 搜索命中字段与 Web 一致（商家 / 地点 / 联系人 / 服务商 / 组队 / 备注 / 类型）；
///   - 排序按「拍摄时间，没有则预约时间」倒序；
///   - 行内推进按钮沿用 Web 的 nextStep 口径（提审 → 发副片 → 发正片 → 发布）。
struct OrdersView: View {
    @EnvironmentObject private var model: AppModel

    /// 单一 sheet 载荷：避免同一视图上挂两个 sheet 修饰符。
    private enum Sheet: Identifiable {
        case detail(Order)
        case newOrder

        var id: String {
            switch self {
            case .detail(let order): return "detail-\(order.id)"
            case .newOrder: return "new"
            }
        }
    }

    @State private var sheet: Sheet?

    /// 工作线筛选分段（全部 / 待拍摄 / 后期中 / 发片中 / 已交付），每段后面带笔数
    /// （用户 2026-12-12 定：保持五段，不恢复 Web 版的六段）。
    /// 值直接用工作线名，避免与 Web 版的 chip key（doing = 后期中+发片中）语义冲突；
    /// 同时兼容 Web key（wait / doing / unpaid / over / done），供其他页面设置 model.orderChip 时使用。
    /// 笔数在账号筛选后的全部订单里数，不受搜索词和当前选中段影响（与 Web 版同口径）。
    static func chipItems(for baseOrders: [Order]) -> [(String, String)] {
        func item(_ key: String, _ title: String, work: String? = nil) -> (String, String) {
            let count = work.map { line in baseOrders.filter { Logic.workOf($0) == line }.count } ?? baseOrders.count
            return (key, "\(title) \(count)")
        }
        return [
            item("all", "全部"),
            item("待拍摄", "待拍摄", work: "待拍摄"),
            item("后期中", "后期中", work: "后期中"),
            item("发片中", "发片中", work: "发片中"),
            item("已交付", "已交付", work: "已交付")
        ]
    }

    private var chipItems: [(String, String)] { Self.chipItems(for: baseOrders) }

    var body: some View {
        ZStack {
            ScreenBackground()
            PageScroll {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    AccountFilterBar()
                    SegmentedTabs(items: chipItems, selection: chipSelection)
                    inheritedFilterNotice
                    listContent
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .detail(let order):
                OrderDetailView(order: order)
            case .newOrder:
                OrderFormView(order: nil)
            }
        }
        .navigationTitle("订单")
        .navigationBarTitleDisplayMode(.large)
        // 搜索交给系统：它在导航栏里有固定位置，也自带深浅色与动态字号适配。
        .searchable(text: $model.orderQuery,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "搜索商家 / 地点 / 联系人 / 备注")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                PrivacyToggleButton()

                Button {
                    sheet = .newOrder
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新建预约")
            }
        }
    }

    // MARK: - 顶栏

    /// 导航大标题由系统导航栏承担，这里只放标题说不完的那句话。
    private var header: some View {
        // 一笔订单都没有时没有「一行」可点，下半句就不写了；怎么新建由空状态那句话交代。
        ScreenIntro(subtitle: baseOrders.isEmpty
            ? "\(baseOrders.count) 笔订单"
            : "\(baseOrders.count) 笔订单 · 点一行看详情")
    }

    // MARK: - 列表

    /// 别处跳过来时带的筛选（待发片 / 待收款 / 已逾期）在工作线分段里没有对应项。
    /// 不显出来的话，列表被筛过、分段却一个都没亮，看不出为什么少了单。
    private static let inheritedChipNames = [
        "doing": "待发片（后期中 + 发片中）",
        "unpaid": "待收款",
        "over": "已逾期"
    ]

    @ViewBuilder
    private var inheritedFilterNotice: some View {
        if let name = Self.inheritedChipNames[model.orderChip] {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal.decrease.circle.fill")
                    .font(Theme.body(13, weight: .semibold))
                    .foregroundStyle(Theme.brandInk)
                Text("只看：\(name)")
                    .font(Theme.body(12, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                Button {
                    model.orderChip = "all"
                } label: {
                    Text("清除")
                        .font(Theme.body(12, weight: .bold))
                        .foregroundStyle(Theme.brandInk)
                        .frame(minHeight: 44)
                }
                .accessibilityLabel("清除筛选，看全部订单")
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 2)
            .background(Theme.brandSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .accessibilityElement(children: .contain)
        }
    }

    /// 分段选中值：写入时用工作线名；读取时把别处写入的 Web key 映射到对应分段，
    /// 这样别的页面把 model.orderChip 设成「wait / done」时，分段仍能高亮。
    private var chipSelection: Binding<String> {
        Binding(
            get: {
                switch model.orderChip {
                case "wait": return "待拍摄"
                case "done": return "已交付"
                default: return model.orderChip
                }
            },
            set: { model.orderChip = $0 }
        )
    }

    @ViewBuilder
    private var listContent: some View {
        if visibleOrders.isEmpty {
            let searching = !model.orderQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            EmptyState(title: searching ? "没有找到匹配的订单" : "这个分类暂时没有订单",
                       subtitle: searching ? nil : "点右上角「+」新建一笔",
                       systemImage: searching ? "magnifyingglass" : "list.clipboard")
                .padding(.top, 18)
        } else {
            VStack(spacing: 12) {
                ForEach(visibleOrders) { order in
                    OrderCard(order: order,
                              account: model.isMultiAccount ? model.account(order.accountId) : nil,
                              work: Logic.workOf(order),
                              pay: payLabel(order),
                              price: order.price,
                              masked: model.privacyHidden,
                              footnote: footnote(order),
                              onTap: { sheet = .detail(order) },
                              onAdvance: { step in advance(order, step) })
                }
            }
        }
    }

    // MARK: - 数据

    /// 账号筛选后的订单（与 Web 的 accMatch 同口径）。
    private var baseOrders: [Order] { model.filteredOrders }

    private var visibleOrders: [Order] {
        let query = model.orderQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return baseOrders
            .filter { chipMatch($0) }
            .filter { query.isEmpty || searchMatch($0, query) }
            .sorted { sortKey($0) > sortKey($1) }
    }

    /// 工作线筛选：按需求口径用工作线四态；另兼容 Web 版的资金线 key（unpaid / over）。
    private func chipMatch(_ order: Order) -> Bool {
        let work = Logic.workOf(order)
        switch model.orderChip {
        case "待拍摄", "wait": return work == "待拍摄"
        case "后期中": return work == "后期中"
        case "发片中": return work == "发片中"
        case "已交付", "done": return work == "已交付"
        case "doing": return work == "后期中" || work == "发片中"
        case "unpaid": return Logic.owedOf(order, payments: model.payments) > 0
        case "over": return Logic.isOver(order, payments: model.payments, threshold: model.threshold)
        default: return true
        }
    }

    /// 搜索命中：商家 / 地点 / 联系人 / 服务商 / 组队 / 备注 / 类型（与 Web 版一致）。
    private func searchMatch(_ order: Order, _ query: String) -> Bool {
        let fields = [order.store, order.location, order.contact, order.channel,
                      order.partner, order.note, order.cat]
        return fields.contains { $0.lowercased().contains(query) }
    }

    /// 排序键：拍摄时间优先，没有则用预约时间（Web 版 shotAt || appt）。
    private func sortKey(_ order: Order) -> String {
        let shot = order.shotAt ?? ""
        return shot.isEmpty ? order.appt : shot
    }

    /// 收款状态标签（与 Web 版 payChip 同口径：待尾款且逾期才算「已逾期」）。
    private func payLabel(_ order: Order) -> String {
        let state = Logic.payOf(order, payments: model.payments)
        if state == "待尾款" && Logic.isOver(order, payments: model.payments, threshold: model.threshold) {
            return "已逾期"
        }
        return state
    }

    /// 行内副标题：拍摄 / 预约时间 + 出镜搭档。
    private func footnote(_ order: Order) -> String {
        var parts: [String] = []
        if let shot = order.shotAt, !shot.isEmpty {
            parts.append("拍摄 \(Format.fmtD(shot))")
        } else {
            parts.append("预约 \(Format.fmtD(order.appt)) \(Format.fmtHM(order.appt))")
        }
        if !order.partner.isEmpty {
            parts.append("出镜 \(order.partner)")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - 动作

    /// 行内推进：与 Web 版 stepBtn 的 nextStep 口径一致。
    private func advance(_ order: Order, _ step: OrderStep) {
        Task {
            switch step {
            case .shot:
                if await model.advance(order, field: .shot) {
                    model.showToast("已标记拍摄")
                }
            case .submitted:
                if await model.advance(order, field: .submitted) {
                    model.showToast("已标记提审")
                }
            case .short:
                if await model.advance(order, field: .short) {
                    model.showToast("副片已发出")
                }
            case .long:
                if await model.advance(order, field: .long) {
                    model.showToast("正片已发出")
                }
            case .published:
                if await model.setPublishedAt(orderId: order.id, value: Logic.nowString()) {
                    model.showToast("已标记发布")
                }
            }
        }
    }
}

// MARK: - 订单卡片

/// 订单卡片：订单行（状态标签 + 带收款摘要的脚注行）+ 可选的行内推进按钮。
private struct OrderCard: View {
    let order: Order
    let account: Account?
    let work: String
    let pay: String
    let price: Double
    let masked: Bool
    let footnote: String
    let onTap: () -> Void
    let onAdvance: (OrderStep) -> Void

    @EnvironmentObject private var model: AppModel

    var body: some View {
        let step = OrderStep.next(for: order)
        let owed = Logic.owedOf(order, payments: model.payments)
        let owedText = owed > 0 ? "待收 \(Format.fmtMoney(owed, masked: masked))" : "已结清"
        let owedColor = owed > 0 ? Theme.red : Theme.sub
        CardBox {
            VStack(alignment: .leading, spacing: 10) {
                OrderRow(order: order,
                         account: account,
                         work: work,
                         pay: pay,
                         price: price,
                         masked: masked,
                         footnote: footnote,
                         // 没有推进按钮时，「待收」收进脚注行，卡片不再为它单空出一行；
                         // 有推进按钮时它陪按钮站在最后一行。
                         owedText: step == nil ? owedText : nil,
                         owedColor: owedColor,
                         // 有推进按钮时行底再收一点：外层 10pt 间距 + 按钮行自带高度已经够了，
                         // 默认 14pt 会让「待收 + 按钮」那一行上方空出一大截；按钮仍独立成行，点击区不重叠。
                         bottomPadding: step == nil ? 14 : 4,
                         extraChips: {
                             if !order.channel.isEmpty && order.channel != "直客" {
                                 Chip(text: order.channel)
                             }
                             // Web 版列表只在「达到催收阈值」时挂「欠 N 天」红标。
                             if Logic.isOver(order, payments: model.payments, threshold: model.threshold) {
                                 Chip(text: "欠 \(Logic.overdueDays(order, payments: model.payments)) 天",
                                      ink: Theme.red, background: Theme.redSoft)
                             }
                             if Logic.snoozed(order) {
                                 Chip(text: "已设提醒")
                             }
                         },
                         onTap: onTap)
                if let step {
                    // 推进按钮是独立动作，不能嵌进行点击区：有它时单独占最后一行。
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            Spacer(minLength: 0)
                            owedLabel(owedText, color: owedColor)
                            OrderStepButton(title: step.title,
                                            accessibilityAction: step.accessibilityAction,
                                            store: order.store) { onAdvance(step) }
                        }
                        VStack(alignment: .trailing, spacing: 6) {
                            owedLabel(owedText, color: owedColor)
                            OrderStepButton(title: step.title,
                                            accessibilityAction: step.accessibilityAction,
                                            store: order.store) { onAdvance(step) }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func owedLabel(_ text: String, color: Color) -> some View {
        Text(text)
            .font(Theme.body(11.5, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

// MARK: - 行内推进步骤

/// 下一步推进动作（对应 Web 版 detail.js 的 nextStep）。
private enum OrderStep {
    case shot
    case submitted
    case short
    case long
    case published

    var title: String {
        switch self {
        case .shot: return "标记已拍摄"
        case .submitted: return "提审"
        case .short: return "发副片"
        case .long: return "发正片"
        case .published: return "发布"
        }
    }

    /// 读屏用的动作名；拍摄这一项的标题已经带「标记」，不能再拼一次。
    var accessibilityAction: String {
        switch self {
        case .shot: return "标记已拍摄"
        default: return "标记\(title)"
        }
    }

    /// Web 版口径：已拍摄之后，按提审 → 副片 → 正片 → 发布 的顺序推进。
    /// 订单页是完整工作线，这里额外把「标记已拍摄」也做成行内动作，和首页/详情保持一致。
    static func next(for order: Order) -> OrderStep? {
        if (order.shotAt ?? "").isEmpty { return .shot }
        if (order.submittedAt ?? "").isEmpty { return .submitted }
        if Logic.needSub(order) && (order.shortAt ?? "").isEmpty { return .short }
        if Logic.needMain(order) && (order.longAt ?? "").isEmpty { return .long }
        if Logic.deliveredAll(order) && (order.publishedAt ?? "").isEmpty { return .published }
        return nil
    }
}

// MARK: - 小控件

/// 行内推进按钮（对应 Web 版 .mini-btn）。
private struct OrderStepButton: View {
    let title: String
    let accessibilityAction: String
    /// 读屏标签带上商家名：列表里每张卡都有一个「提审」，光念「提审」分不清是哪家。
    let store: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.body(11.5, weight: .bold))
                .foregroundStyle(Theme.brandInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Theme.brandSoft, in: Capsule())
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
        .accessibilityLabel("\(accessibilityAction)：\(store)")
    }
}
