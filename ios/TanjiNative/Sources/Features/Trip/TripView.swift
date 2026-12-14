import SwiftUI

/// 行程：整月档期 · 未来 7 天 · 当日安排 · 本月全部档期。
///
/// 信息结构与文案逐句对齐 Web 版 `src/app/views/trip.js`：
///   顶栏 → 账号筛选条 → 月历网格 → 未来 7 天 → 当日行程 → 本月全部档期。
///
/// 与 Web 版的一处差别：
///   - Web 的「分享当日」是 canvas 生成 PNG 再弹分享面板，原生用 `ImageRenderer` 画同一张版面
///     （`ScheduleShareSheet`），同样先预览再分享，不含金额。
///
/// 状态：`model.tripMonth`（当前月份）与 `model.selectedDay`（当前选中日）由本页读写，
/// 与 Web 版 `ui.vMon` / `ui.selDay` 一一对应。
struct TripView: View {
    @EnvironmentObject private var model: AppModel

    /// 单一 sheet 载荷：避免同一视图上挂多个 sheet 修饰符。
    private enum Sheet: Identifiable {
        case detail(Order)
        case edit(Order)
        case newOrder
        case share

        var id: String {
            switch self {
            case .detail(let order): return "detail-\(order.id)"
            case .edit(let order): return "edit-\(order.id)"
            case .newOrder: return "new"
            case .share: return "share"
            }
        }
    }

    @State private var sheet: Sheet?
    /// 左右滑的起点（位置 + 时间）：DragGesture.Value 不带起点时间，得在 onChanged 里记下，onEnded 才算得出滑了多久。
    /// 用起点位置认「是不是同一次拖动」：手势被系统取消时 onEnded 不会触发，只认时间的话旧起点会一直留着，
    /// 下一次滑动就会拿它算时长、被判成「滑得太慢」而吞掉。
    @State private var swipeStart: (location: CGPoint, time: Date)?

    var body: some View {
        ZStack {
            ScreenBackground()
            PageScroll {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    AccountFilterBar()
                    monthCard
                        .simultaneousGesture(DragGesture(minimumDistance: 40)
                            .onChanged(swipeChanged).onEnded(shiftBySwipe))
                    weekSection
                    daySection
                        .simultaneousGesture(DragGesture(minimumDistance: 40)
                            .onChanged(swipeChanged).onEnded(shiftBySwipe))
                    monthAllSection
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 28)
            }
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .detail(let order):
                OrderDetailView(order: order)
            case .edit(let order):
                OrderFormView(order: order)
            case .newOrder:
                // 带上行程页选中的日期：在日历上挑了别的日子再点「+」，存下来的还是今天就错了。
                OrderFormView(order: nil, presetAppt: OrderFormView.presetAppt(onDay: model.selectedDay))
            case .share:
                ScheduleShareSheet(day: model.selectedDay, orders: scopedOrders)
            }
        }
        .navigationTitle("行程")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    sheet = .share
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("分享行程")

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
        ScreenIntro(subtitle: "左右滑动切日 · 点日期查看当天安排")
    }

    // MARK: - 月历网格

    private var monthCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .center, spacing: 12) {
                        // verbatim：普通插值会把年份按数字格式化成「2,026 年」。
                        Text(verbatim: "\(year)年 \(month)月")
                            .font(Theme.display(20, weight: .bold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            // 大字号下右侧三个按钮把宽度吃掉，标题不缩字号就会被截成「2026…」。
                            .minimumScaleFactor(0.5)
                        Spacer(minLength: 0)
                        monthNav
                    }
                    // 摘要独占一行：挤在标题右侧会在窄屏断成两行，把末尾的徽标数甩到孤立的一行。
                    Text(monthSummary)
                        .font(Theme.body(9.5, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 12)
            HStack(spacing: 3) {
                ForEach(Self.dowHeaders, id: \.self) { text in
                    Text(text)
                        .font(Theme.body(9.5, weight: .bold))
                        .foregroundStyle(Theme.sub)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 8)
            monthGrid
            // 图例：小圆点和角标都是纯图形，不说明的话看不出是什么意思。
            Text("小圆点 ＝ 当天预约数　角标 ＝ 单日勋章（门槛见「设置 › 勋章门槛」）")
                .font(Theme.body(9.5))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .padding(.top, 10)
                .accessibilityLabel("图例：日期下方的小圆点表示当天预约数；右上角的角标表示当天达成的勋章，门槛在设置的勋章门槛里")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .stroke(Theme.line, lineWidth: 1))
        .shadow(color: Theme.shadow, radius: 14, x: 0, y: 8)
        .padding(.top, 14)
    }

    private var monthNav: some View {
        HStack(spacing: 5) {
            navButton(systemName: "chevron.left", label: "上个月") { shiftMonth(-1) }
            Button {
                jumpToday()
            } label: {
                Text("今天")
                    .font(Theme.body(10.5, weight: .bold))
                    .foregroundStyle(Theme.ink2)
                    .frame(minWidth: 40, minHeight: 40)
                    .background(.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Theme.line, lineWidth: 1))
            }
            .frame(minHeight: 44)
            .buttonStyle(.pressable)
            navButton(systemName: "chevron.right", label: "下个月") { shiftMonth(1) }
        }
    }

    private func navButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(Theme.body(14, weight: .bold))
                .foregroundStyle(Theme.ink2)
                .frame(minWidth: 40, minHeight: 40)
                .background(.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Theme.line, lineWidth: 1))
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
    }

    private var monthGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
            ForEach(0..<leadingBlanks, id: \.self) { _ in
                Color.clear.frame(minHeight: 46)
            }
            ForEach(1...daysInMonth, id: \.self) { day in
                let iso = isoDay(day)
                let list = ordersOfDay(iso)
                TripDayCell(day: day,
                            count: list.count,
                            badge: Logic.dayBadge(count: list.count, sum: list.reduce(0) { $0 + $1.price }, rules: model.medalRules),
                            isSelected: iso == model.selectedDay,
                            isToday: iso == model.today) {
                    selectDay(iso)
                }
            }
        }
    }

    // MARK: - 未来 7 天

    private var weekSection: some View {
        let summary = week
        let totalCount = summary.reduce(0) { $0 + $1.count }
        let totalSum = summary.reduce(0) { $0 + $1.sum }
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(totalCount > 0 ? "未来 7 天 · \(totalCount) 单" : "未来 7 天 · 暂无档期")
                    .font(Theme.body(12, weight: .heavy))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                if totalSum > 0 {
                    MoneyText(value: totalSum, masked: model.privacyHidden, font: Theme.body(12, weight: .bold))
                }
            }
            .padding(.top, 18)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(summary.enumerated()), id: \.element.day) { index, item in
                        weekCell(item, index: index)
                    }
                }
                .padding(.vertical, 2)
                .padding(.bottom, 5)
            }
            .scrollClipDisabled()
        }
    }

    private func weekCell(_ item: Logic.DaySummary, index: Int) -> some View {
        let on = item.day == model.selectedDay
        let weekday = index == 0 ? "今天" : (index == 1 ? "明天" : "周\(Format.dowOf(item.day))")
        return Button {
            selectDay(item.day)
        } label: {
            VStack(spacing: 0) {
                Text(weekday)
                    .font(Theme.body(9.5, weight: .bold))
                    .foregroundStyle(on ? Theme.card.opacity(0.62) : Theme.sub)
                Text(String(item.day.dropFirst(5)))
                    .font(Theme.body(13, weight: .heavy))
                    .foregroundStyle(on ? Theme.card : Theme.ink)
                    .padding(.top, 3)
                Text(item.count > 0 ? "\(item.count) 单" : "空")
                    .font(Theme.body(10))
                    .foregroundStyle(on ? Theme.card.opacity(0.62) : Theme.sub)
                    .padding(.top, 4)
            }
            .frame(width: 68)
            .padding(.vertical, 10)
            .background(on ? Theme.ink : Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(on ? .clear : Theme.line, lineWidth: 1))
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
        .accessibilityLabel("\(weekday) \(item.day.dropFirst(5))，"
            + (item.count > 0 ? "\(item.count) 单" : "没有预约"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: - 当日行程

    private var daySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(daySectionTitle)
                    .font(Theme.body(12, weight: .heavy))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    sheet = .share
                } label: {
                    Text("分享当日 ›")
                        .font(Theme.body(11, weight: .bold))
                        .foregroundStyle(Theme.brandInk)
                        .frame(minHeight: 44)
                }
            }
            .padding(.top, 20)
            .padding(.bottom, 10)
            .padding(.horizontal, 2)
            CardBox {
                if dayOrders.isEmpty {
                    EmptyState(title: "这一天暂无拍摄安排",
                               subtitle: "点右上角预约，把下一趟记下来",
                               systemImage: "camera")
                } else {
                    VStack(spacing: 0) {
                        ForEach(dayOrders) { order in
                            TripOrderRow(order: order,
                                         account: model.isMultiAccount ? model.account(order.accountId) : nil,
                                         work: Logic.workOf(order),
                                         pay: payLabel(order),
                                         depositDue: Logic.unDep(order, payments: model.payments),
                                         owed: Logic.owedOf(order, payments: model.payments),
                                         masked: model.privacyHidden,
                                         onTap: { sheet = .detail(order) },
                                         onEdit: { sheet = .edit(order) })
                            if order.id != dayOrders.last?.id {
                                TripHairLine()
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 本月全部档期

    private var monthAllSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("\(month) 月全部档期")
                    .font(Theme.body(12, weight: .heavy))
                    .foregroundStyle(Theme.ink)
                Text("往下滚看整月")
                    .font(Theme.body(11, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
            }
            .padding(.top, 22)
            .padding(.bottom, 10)
            .padding(.horizontal, 2)
            if monthDays.isEmpty {
                Text("\(month) 月暂无档期 · 点右上角「+」新增")
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.sub)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 35)
            } else {
                ForEach(monthDays, id: \.self) { day in
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(dayParts(day).month)月\(dayParts(day).day)日 · 周\(Format.dowOf(day))\(relativeTag(day))")
                            .font(Theme.body(12, weight: .heavy))
                            .foregroundStyle(Theme.ink)
                            .padding(.top, 18)
                            .padding(.bottom, 10)
                            .padding(.horizontal, 2)
                        CardBox {
                            VStack(spacing: 0) {
                                ForEach(ordersOfDay(day)) { order in
                                    TripOrderRow(order: order,
                                                 account: model.isMultiAccount ? model.account(order.accountId) : nil,
                                                 work: Logic.workOf(order),
                                                 pay: payLabel(order),
                                                 depositDue: Logic.unDep(order, payments: model.payments),
                                                 owed: Logic.owedOf(order, payments: model.payments),
                                                 masked: model.privacyHidden,
                                                 onTap: { sheet = .detail(order) },
                                                 onEdit: { sheet = .edit(order) })
                                    if order.id != ordersOfDay(day).last?.id {
                                        TripHairLine()
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 数据

    /// 账号筛选后的订单（与 Web 的 accMatch 同口径）。
    private var scopedOrders: [Order] { model.filteredOrders }

    private var year: Int { Format.businessCalendar.component(.year, from: model.tripMonth) }
    private var month: Int { Format.businessCalendar.component(.month, from: model.tripMonth) }

    private static let dowHeaders = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    /// 本月第一天是周几（周一为 0），用于补齐月历空位。
    private var leadingBlanks: Int {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = 1
        guard let first = Format.businessCalendar.date(from: components) else { return 0 }
        let weekday = Format.businessCalendar.component(.weekday, from: first)
        return (weekday + 5) % 7
    }

    private var daysInMonth: Int {
        Format.businessCalendar.range(of: .day, in: .month, for: model.tripMonth)?.count ?? 30
    }

    /// 本月的预约（按预约时间归月）。
    private var monthOrders: [Order] {
        scopedOrders.filter { $0.appt.hasPrefix(monthPrefix) }
    }

    private var monthPrefix: String {
        String(format: "%04d-%02d", year, month)
    }

    /// 本月有档期的日期（升序）。
    private var monthDays: [String] {
        Array(Set(monthOrders.map { String($0.appt.prefix(10)) })).sorted()
    }

    /// 某天的订单（按预约时间升序）。
    private func ordersOfDay(_ day: String) -> [Order] {
        scopedOrders
            .filter { $0.appt.hasPrefix(day) }
            .sorted { $0.appt < $1.appt }
    }

    /// 当前选中日的订单。
    private var dayOrders: [Order] { ordersOfDay(model.selectedDay) }

    /// 月份摘要文案（对应 Web 的 mtitle + msum）。
    private var monthSummary: String {
        var text = "\(monthOrders.count) 个档期 · 成交 \(Format.fmtMoney(monthSum, masked: model.privacyHidden))"
            + " · 实收 \(Format.fmtMoney(monthPaidSum, masked: model.privacyHidden))"
        text += monthBadgeSummary
        return text
    }

    private var monthSum: Double {
        monthOrders.reduce(0) { $0 + $1.price }
    }

    /// 本月实收：账号范围内的流水里落在本月的金额（对应 Web 的 mPaidSum）。
    private var monthPaidSum: Double {
        let ids = Set(scopedOrders.map(\.id))
        return model.payments
            .filter { ids.contains($0.oid) && $0.at.hasPrefix(monthPrefix) }
            .reduce(0) { $0 + $1.amount }
    }

    /// 本月的 🔥 / 💰 日数量（对应 Web 的 mBadges）。
    private var monthBadgeSummary: String {
        var fire = 0
        var money = 0
        for day in monthDays {
            let list = ordersOfDay(day)
            guard let badge = Logic.dayBadge(count: list.count, sum: list.reduce(0) { $0 + $1.price }, rules: model.medalRules) else { continue }
            if badge.emoji == "🔥" { fire += 1 }
            if badge.emoji == "💰" { money += 1 }
        }
        var parts: [String] = []
        if fire > 0 { parts.append("🔥\(fire)") }
        if money > 0 { parts.append("💰\(money)") }
        return parts.isEmpty ? "" : " · " + parts.joined(separator: " · ")
    }

    /// 未来 7 天（对应 Web 的 upcoming7）。
    private var week: [Logic.DaySummary] {
        Logic.upcomingByDay(orders: scopedOrders, fromISO: model.today, days: 7)
    }

    /// 当日分区标题（对应 Web 的 sec-title）。
    private var daySectionTitle: String {
        var title = model.selectedDay == model.today
            ? "今日行程"
            : "\(dayParts(model.selectedDay).month)月\(dayParts(model.selectedDay).day)日 · 周\(Format.dowOf(model.selectedDay))"
        let sum = dayOrders.reduce(0) { $0 + $1.price }
        if let badge = Logic.dayBadge(count: dayOrders.count, sum: sum, rules: model.medalRules) {
            title += " · \(badge.emoji) \(badge.title)"
        }
        return title
    }

    /// 日期拆分（'YYYY-MM-DD' → 年月日）。
    private func dayParts(_ day: String) -> (year: Int, month: Int, day: Int) {
        (Int(day.prefix(4)) ?? 0,
         Int(day.dropFirst(5).prefix(2)) ?? 0,
         Int(day.dropFirst(8).prefix(2)) ?? 0)
    }

    /// 「今天 / 明天」后缀（对应 Web 的 tag）。
    private func relativeTag(_ day: String) -> String {
        let label = Format.relativeDayLabel(day, baseDay: model.today)
        guard let range = label.range(of: " · ") else { return "" }
        let tag = String(label[range.upperBound...])
        return (tag == "今天" || tag == "明天") ? " · \(tag)" : ""
    }

    /// 收款状态标签：逾期优先显示「已逾期」（Web 的 payChip 口径）。
    private func payLabel(_ order: Order) -> String {
        if Logic.isOver(order, payments: model.payments, threshold: model.threshold) {
            return "已逾期"
        }
        return Logic.payOf(order, payments: model.payments)
    }

    // MARK: - 动作

    /// 选中某一天；若不在当前显示的月份则同步翻月（对应 Web 的 day 动作）。
    private func selectDay(_ day: String) {
        model.selectedDay = day
        guard let date = Format.parseDay(day) else { return }
        let parts = Format.businessCalendar.dateComponents([.year, .month], from: date)
        if parts.year != year || parts.month != month {
            model.tripMonth = date
        }
    }

    /// 左右滑切到前一天 / 后一天（对应 Web 版的 tripSwipeStep + shiftTripDay）：横向位移 ≥ 56、纵向 ≤ 48、
    /// 横向 ≥ 纵向 × 1.35、0.8 秒内滑完才算；左滑去后一天，右滑回前一天，跨月自动翻页。
    /// 只挂在月历和当日行程两块上：从「未来 7 天」横条、账号筛选条上起手的滑动是它们自己的滚动，不切日。
    private func swipeChanged(_ value: DragGesture.Value) {
        // 同一次拖动里 startLocation 不变；位置变了就是新的一次拖动，起点时间重新记。
        if let start = swipeStart, start.location == value.startLocation { return }
        swipeStart = (value.startLocation, value.time)
    }

    private func shiftBySwipe(_ value: DragGesture.Value) {
        let dx = value.translation.width
        let dy = value.translation.height
        let started = swipeStart?.time ?? value.time
        swipeStart = nil
        guard value.time.timeIntervalSince(started) <= 0.8,
              abs(dx) >= 56, abs(dy) <= 48, abs(dx) >= abs(dy) * 1.35 else { return }
        shiftDay(dx < 0 ? 1 : -1)
    }

    private func shiftDay(_ step: Int) {
        guard let date = Format.parseDay(model.selectedDay),
              let shifted = Format.businessCalendar.date(byAdding: .day, value: step, to: date) else { return }
        selectDay(Format.dayString(shifted))
    }

    /// 上月 / 下月；选中日尽量保持在同一个「几号」（对应 Web 的 mnav 动作）。
    private func shiftMonth(_ delta: Int) {
        let calendar = Format.businessCalendar
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = 1
        guard let base = calendar.date(from: components),
              let shifted = calendar.date(byAdding: .month, value: delta, to: base) else { return }
        model.tripMonth = shifted
        let shiftedParts = calendar.dateComponents([.year, .month], from: shifted)
        let dim = calendar.range(of: .day, in: .month, for: shifted)?.count ?? 30
        let day = max(1, min(dayParts(model.selectedDay).day, dim))
        model.selectedDay = String(format: "%04d-%02d-%02d",
                                    shiftedParts.year ?? year,
                                    shiftedParts.month ?? month,
                                    day)
    }

    /// 回到今天（对应 Web 的 mtoday 动作）。
    private func jumpToday() {
        model.tripMonth = Date()
        model.selectedDay = model.today
    }

    /// 月历格子里的 'YYYY-MM-DD'。
    private func isoDay(_ day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }
}

// MARK: - 月历格子

/// 月历格子：日期 + 预约小圆点 + 单日勋章。
private struct TripDayCell: View {
    let day: Int
    let count: Int
    let badge: Logic.Badge?
    let isSelected: Bool
    let isToday: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text("\(day)")
                    .font(Theme.body(12.5, weight: .bold))
                    .foregroundStyle(numberColor)
                    .lineLimit(1)
                HStack(spacing: 2) {
                    ForEach(0..<min(count, 6), id: \.self) { _ in
                        Circle()
                            .fill(Theme.brand)
                            .frame(width: 3, height: 3)
                    }
                }
                .frame(height: 4)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 46)
            .background(background, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(border, lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                if let badge {
                    // 角标不跟字号放大：格子宽度不放大，AX5 下放大的 emoji 会盖住日期数字。
                    Text(badge.emoji)
                        .font(.system(size: 9))
                        .padding(.trailing, 2)
                        .padding(.top, 1)
                }
            }
            .contentShape(Rectangle())
        }
        .frame(minHeight: 44)
        .buttonStyle(.pressable)
        .accessibilityLabel("\(day) 日\(isToday ? "，今天" : "")，\(count) 个预约"
            + (badge.map { "，\($0.title)" } ?? ""))
        .accessibilityValue(isSelected ? "已选中" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var background: Color {
        if isSelected { return Theme.ink }
        if isToday { return Theme.brandSoft }
        return .clear
    }

    private var border: Color {
        if isSelected { return Theme.ink }
        if isToday { return Theme.brand }
        return .clear
    }

    private var numberColor: Color {
        if isSelected { return Theme.card }
        if isToday { return Theme.brandInk }
        return Theme.ink2
    }
}

// MARK: - 行程行

/// 行程里的单条预约（对应 Web 的 orderRowTrip）：时间 + 商家 + 金额 + 状态标签 + 编辑入口。
private struct TripOrderRow: View {
    let order: Order
    let account: Account?
    let work: String
    let pay: String
    let depositDue: Double
    let owed: Double
    let masked: Bool
    let onTap: () -> Void
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 11) {
                Button(action: onTap) {
                    HStack(alignment: .top, spacing: 11) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(Format.fmtHM(order.appt))
                                .font(Theme.display(21))
                                .foregroundStyle(Theme.brandInk)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            Text(order.cat)
                                .font(Theme.body(10.5))
                                .foregroundStyle(Theme.sub)
                                .lineLimit(1)
                        }
                        .frame(minWidth: 64, alignment: .leading)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(order.store)
                                .font(Theme.body(15, weight: .bold))
                                .foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            if !order.location.isEmpty {
                                Text(order.location)
                                    .font(Theme.body(11.5))
                                    .foregroundStyle(Theme.sub)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 3) {
                            MoneyText(value: order.price, masked: masked, font: Theme.body(15, weight: .heavy))
                            Text(owed > 0 ? "待收 \(Format.fmtMoney(owed, masked: masked))" : "已结清")
                                .font(Theme.body(10.5))
                                .foregroundStyle(owed > 0 ? Theme.red : Theme.sub)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .frame(minHeight: 44)
                .buttonStyle(.pressable)
                // 编辑是每行都有的次要入口：用中性浅底，不跟左边的橙色时间、金额抢注意力。
                // 外框 44×44 只撑点击区，再用负内边距把图标挪回原来的位置。
                Button(action: onEdit) {
                    Image(systemName: "square.and.pencil")
                        .font(Theme.body(13, weight: .semibold))
                        .foregroundStyle(Theme.ink2)
                        .frame(width: 34, height: 34)
                        .background(Theme.paperDeep, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .padding(.top, -5)
                .padding(.trailing, -5)
                .buttonStyle(.pressable)
                .accessibilityLabel("编辑 \(order.store)")
            }
            WrapLayout(spacing: 6, lineSpacing: 6) {
                if let account {
                    AccountBadge(account: account, compact: true)
                }
                Chip.work(work)
                if depositDue > 0 {
                    Chip(text: "待定金 \(Format.fmtMoney(depositDue, masked: masked))",
                         ink: Theme.red,
                         background: Theme.redSoft)
                } else {
                    Chip.pay(pay)
                }
                if !order.channel.isEmpty && order.channel != "直客" {
                    Chip(text: order.channel)
                }
            }
            .padding(.leading, 75)
        }
        .padding(.vertical, 15)
    }
}

// MARK: - 小控件

/// 卡片内行间细线（对应 Web 版 .row 的 border-bottom）。
private struct TripHairLine: View {
    var body: some View {
        Rectangle()
            .fill(Theme.line)
            .frame(height: 0.5)
    }
}
