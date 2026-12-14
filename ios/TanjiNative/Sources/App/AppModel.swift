import Foundation
import Combine

/// 主标签页。
///
/// 放在状态中枢里而不是 `RootView` 的 `@State`：这样任何页面都能直接切换
/// （首页「整月行程 ›」「全部 ›」「统计 ›」「催收清单」都是跨标签跳转）。
enum AppTab: Int, Hashable {
    case home = 0
    case trip
    case orders
    case pay
    case stats
}

enum AppModelError: LocalizedError {
    case saveFailed

    var errorDescription: String? {
        "保存失败，请勿关闭当前页面并重试。"
    }
}

/// 全局状态中枢：数据装载、保存、替换、切换数据空间，以及各页筛选条件。
///
/// 数据流与 Web 版一致：任何改动先改内存，再整体落一份快照（SQLite + 第二副本）。
@MainActor
final class AppModel: ObservableObject {

    // MARK: - 数据

    @Published private(set) var data = AppData()
    @Published private(set) var mode: DataSpace = .work
    @Published private(set) var ready = false
    @Published private(set) var busy = false
    /// 快照损坏或存储读取失败时暂停写入，避免用空数据覆盖原行。
    @Published private(set) var writeProtected = false
    /// 存储状态横幅文案（为空表示一切正常）
    @Published var status: String?

    /// 需要一直挂在界面上的存储异常提示（见 `StorageAlertBanner`）。
    /// `status` 里的「正在保存…」是一闪而过的过程态，不挂横幅。
    var storageAlert: String? {
        guard let status, status != "正在保存…" else { return nil }
        return status
    }
    /// 顶部轻提示
    @Published var toastMessage: String?
    /// 提示条右侧的动作按钮；和 `toastMessage` 同生同灭。
    @Published private(set) var toastAction: ToastAction?

    /// 执行提示条右侧的动作按钮：先把按钮收掉，再执行动作。
    /// 动作多半要落盘、是异步的；不先收掉的话连点两下会执行两次，第二次会撞上「已被改动」的误报。
    func performToastAction() {
        guard let action = toastAction else { return }
        toastAction = nil
        action.handler()
    }

    /// 弹一条顶部轻提示。普通提示 2.4 秒后自动收起；带动作按钮（如「撤销」）的停 5 秒，
    /// 留出伸手去点的时间（与 Web 版一致：普通 1.9 秒，带撤销 5 秒）。
    func showToast(_ message: String, action: ToastAction? = nil) {
        toastMessage = message
        toastAction = action
        toastTask?.cancel()
        let lifetime: UInt64 = action == nil ? 2_400_000_000 : 5_000_000_000
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: lifetime)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
            self?.toastAction = nil
        }
    }

    private var toastTask: Task<Void, Never>?

    // MARK: - 偏好与筛选

    /// 金额隐私（原生端只能经 Face ID 切换）
    @Published var privacyHidden = true
    @Published private(set) var privacyReady = false

    func finishPrivacyRestore(hidden: Bool) {
        privacyHidden = hidden
        privacyReady = true
    }
    /// 全局账号筛选：nil = 全部
    @Published var accountFilter: Int?
    @Published var orderQuery = ""
    @Published var orderChip = "all"
    @Published var payBucket = "all"
    @Published var statsPeriod = "7"
    @Published var selectedDay = Format.today()
    @Published var tripMonth = Date()
    /// 当前自然日。跨日 / 回到前台时刷新；视图直接依赖它，避免页面停在昨天的“今日”。
    @Published private(set) var today = Format.today()
    /// 首次安装、还没有记住过数据空间时，让用户在「工作 / 演示」之间明确选一次。
    @Published var needsDataSpaceChoice = false

    /// 选中行程页的某一天；不在当前显示的月份就翻过去（与 `TripView.selectDay` 同口径）。
    func selectTripDay(_ day: String) {
        selectedDay = day
        guard let date = Format.parseDay(day) else { return }
        let calendar = Format.businessCalendar
        let wanted = calendar.dateComponents([.year, .month], from: date)
        let shown = calendar.dateComponents([.year, .month], from: tripMonth)
        if wanted.year != shown.year || wanted.month != shown.month {
            tripMonth = date
        }
    }
    @Published var settingsPresented = false

    /// 调试用：启动后自动弹出新建预约表单（截图自测深色输入控件）。
    /// 属性本身不进 `#if DEBUG`：HomeView 无条件引用它，
    /// 包起来会让 Release 编译失败（TestFlight 归档走 Release）。
    @Published var debugOpenOrderForm = false

    private let store: DataStore
    private var revision: Int64 = 0
    private var restorePoint: SnapshotContent?
    private var saveTask: Task<Bool, Never>?
    /// 最近一次成功装载或落盘的那份数据：用来判断内存里有没有还没存住的改动。
    private var lastSyncedData = AppData()

    /// 内存里有没有还没落盘的改动（写入被暂停期间记的账、改的单都算）。
    /// 只在点「重试」这类少见的路径上算一次，不挂 `@Published`，不会让界面跟着重算。
    var hasUnsavedChanges: Bool { data != lastSyncedData }

    init(store: DataStore = .shared) {
        self.store = store
    }

    // MARK: - 装载

    func load() async {
        do {
            try store.open()
        } catch {
            writeProtected = true
            status = "本机数据读取失败，已暂停写入以保护原数据。请重试，或先导出替换前备份留存。"
            ready = true
            return
        }
        let work: LoadedSnapshot
        let demo: LoadedSnapshot
        do {
            work = try store.loadSnapshot(mode: .work)
        } catch {
            work = LoadedSnapshot(snapshot: nil, uncertain: true)
        }
        do {
            demo = try store.loadSnapshot(mode: .demo)
        } catch {
            demo = LoadedSnapshot(snapshot: nil, uncertain: true)
        }
        let remembered = store.rememberedMode()
        let selected = remembered ?? (work.snapshot != nil ? .work : .demo)
        let loaded = selected == .work ? work : demo
        let snapshot = loaded.snapshot
        mode = selected
        if let snapshot {
            data = snapshot.payload.data
            revision = snapshot.revision
            restorePoint = snapshot.previous
        } else {
            data = selected == .work ? AppData() : DemoSeed.seed()
        }
        lastSyncedData = data
        writeProtected = loaded.uncertain
        // 全新安装（两个空间都没有快照、也没记住过空间）时先选空间，避免真实订单被记进演示数据。
        let noSnapshots = work.snapshot == nil && demo.snapshot == nil
        var skipChoice = false
        #if DEBUG
        // UI 测试 / 自动截图都靠 -tanji-reset 起步，演示种子当前就是它们的约定起点。
        if DebugSelfCheck.resetOnLaunch && noSnapshots && remembered == nil {
            skipChoice = true
            store.rememberMode(selected)
        }
        #endif
        needsDataSpaceChoice = remembered == nil && noSnapshots && !loaded.uncertain && !skipChoice
        ready = true
        if writeProtected {
            status = "本机快照读取异常，已暂停写入以保护原数据。若已显示恢复数据，请先导出 JSON 备份留存。"
        }
        if data.orders.isEmpty && data.payments.isEmpty && snapshot == nil && selected == .work && !writeProtected {
            await save()
        }
    }

    /// 首次启动选择数据空间：选演示时当前就是演示种子；选工作则切到工作空间。
    @discardableResult
    func completeInitialSpaceChoice(_ target: DataSpace) async -> Bool {
        if target != mode {
            guard await switchMode(target) else { return false }
        } else {
            store.rememberMode(target)
        }
        needsDataSpaceChoice = false
        return true
    }

    /// 跨过 00:00 或回到前台：刷新“今天”，如果用户原来选中的就是昨天（原今天），跟着推进到新一天。
    func refreshDayContext(now: Date = Date()) {
        let newDay = Format.dayString(now)
        guard newDay != today else { return }
        let previousDay = today
        let wasShowingToday = selectedDay == previousDay
        today = newDay
        guard wasShowingToday else { return }
        selectedDay = newDay
        guard let date = Format.parseDay(newDay) else { return }
        let wanted = Format.businessCalendar.dateComponents([.year, .month], from: date)
        let shown = Format.businessCalendar.dateComponents([.year, .month], from: tripMonth)
        if wanted.year != shown.year || wanted.month != shown.month {
            tripMonth = date
        }
    }

    // MARK: - 保存

    /// 落一份快照（SQLite 主副本 + UserDefaults 第二副本）。
    /// 并发保存会串行重试最新内存状态；失败时返回 false，调用方不得提示成功。
    @discardableResult
    func save() async -> Bool {
        guard ready, !writeProtected else { return false }
        while let task = saveTask {
            _ = await task.value
        }
        guard ready, !writeProtected, !busy else { return false }
        let task = Task { [weak self] in
            guard let self else { return false }
            defer { self.saveTask = nil }
            return await self.performSave()
        }
        saveTask = task
        return await task.value
    }

    private func performSave() async -> Bool {
        busy = true
        defer { busy = false }
        status = "正在保存…"
        revision = max(Int64(Date().timeIntervalSince1970 * 1000), revision + 1)
        let snapshot = Snapshot(content: SnapshotContent(data: data),
                                revision: revision,
                                savedAt: Format.isoString(),
                                mode: mode.rawValue,
                                previous: restorePoint)
        do {
            try store.persist(snapshot, mode: mode)
            lastSyncedData = snapshot.content.data
            status = nil
            await syncNotifications()
            return true
        } catch {
            status = "保存失败：改动仅在当前页面，请勿关闭，先导出 JSON 备份再重试。"
            return false
        }
    }

    func syncNotifications() async {
        await Notifications.reconcile(orders: orders, payments: payments, threshold: threshold,
                                      notifyEnabled: data.notifyEnabled, mode: mode)
    }

    /// 整体替换数据（导入、清空、恢复）。替换前自动留一份恢复点。
    @discardableResult
    func replaceData(_ newData: AppData, keepNotifyEnabled: Bool = false) async -> Bool {
        guard ready, !busy, !writeProtected else { return false }
        busy = true
        defer { busy = false }
        var payload = newData
        if keepNotifyEnabled { payload.notifyEnabled = data.notifyEnabled }

        let before = Snapshot(content: SnapshotContent(data: data),
                              revision: revision,
                              savedAt: Format.isoString(),
                              mode: mode.rawValue)
        revision = max(Int64(Date().timeIntervalSince1970 * 1000), revision + 1)
        let next = Snapshot(content: SnapshotContent(data: payload),
                            revision: revision,
                            savedAt: Format.isoString(),
                            mode: mode.rawValue,
                            previous: before.content)
        do {
            try store.persist(next, mode: mode)
            try? store.saveRestorePoint(before.content, mode: mode)
        } catch {
            status = "替换失败：数据未被改动。请重试；持续失败请先导出 JSON 备份。"
            return false
        }
        restorePoint = before.content
        data = payload
        lastSyncedData = payload
        status = nil
        resetFilters()
        await syncNotifications()
        return true
    }

    /// 恢复替换前的数据（当前数据会成为新的恢复点）。
    @discardableResult
    func restoreFromCheckpoint() async -> Bool {
        guard !busy else { return false }
        guard let point = restorePoint else { return false }
        return await replaceData(point.data, keepNotifyEnabled: true)
    }

    /// 导出替换前备份的内容（不改动原数据）。
    func checkpointPayload() -> AppData? { restorePoint?.data }

    /// 切换数据空间：两套数据独立保存，切换不会覆盖另一套。
    @discardableResult
    func switchMode(_ target: DataSpace) async -> Bool {
        guard target != mode else { return true }
        guard await save() else { return false }
        busy = true
        defer { busy = false }
        do {
            try store.open()
            let targetSnapshot = try store.loadSnapshot(mode: target)
            store.rememberMode(target)
            mode = target
            writeProtected = targetSnapshot.uncertain
            if let snapshot = targetSnapshot.snapshot {
                data = snapshot.payload.data
                revision = snapshot.revision
                restorePoint = snapshot.previous
            } else {
                data = target == .work ? AppData() : DemoSeed.seed()
                revision = 0
                restorePoint = nil
            }
            lastSyncedData = data
            resetFilters()
            status = writeProtected
                ? "目标空间快照读取异常，已暂停写入以保护原数据。请先导出 JSON 备份留存。"
                : nil
            await syncNotifications()
            return true
        } catch {
            status = "目标数据读取失败，未切换或覆盖数据。"
            return false
        }
    }

    func resetFilters() {
        orderQuery = ""
        orderChip = "all"
        payBucket = "all"
        accountFilter = nil
        selectedDay = today
        tripMonth = Date()
    }

    #if DEBUG
    /// 把当前数据空间重置成 Demo 种子（仅 Debug 构建，UI 测试用）。
    ///
    /// UI 测试会推进订单状态、打卡，改一次数据后面的用例起点就变了；
    /// 每次启动先重置成同一份种子，跑测才可重复。
    func resetToDemoSeed() async {
        await replaceData(DemoSeed.seed(), keepNotifyEnabled: true)
    }
    #endif

    // MARK: - 派生数据

    var accounts: [Account] { data.accounts }
    var orders: [Order] { data.orders }
    var payments: [Payment] { data.payments }
    var threshold: Int { data.threshold }
    /// 勋章门槛：全账号共用一套标准。
    var medalRules: MedalRules { data.medalRules }

    /// 账号筛选后的订单
    var filteredOrders: [Order] {
        guard let filter = accountFilter else { return data.orders }
        return data.orders.filter { $0.accountId == filter }
    }

    /// 账号筛选后的流水（按订单归属筛，不能直接取全部流水）
    var filteredPayments: [Payment] {
        guard let filter = accountFilter else { return data.payments }
        let ids = Set(data.orders.filter { $0.accountId == filter }.map(\.id))
        return data.payments.filter { ids.contains($0.oid) }
    }

    var isMultiAccount: Bool { data.accounts.count >= 2 || accountFilter != nil }

    func account(_ id: Int?) -> Account? {
        guard let id else { return nil }
        return data.accounts.first { $0.id == id }
    }

    func order(_ id: Int) -> Order? {
        data.orders.first { $0.id == id }
    }

    /// 逾期未收尾款、且没设提醒的单数（底栏角标）
    var overdueBadgeCount: Int {
        filteredOrders.filter { Logic.isOver($0, payments: data.payments, threshold: data.threshold) && !Logic.snoozed($0) }.count
    }

    func payments(of orderId: Int) -> [Payment] {
        data.payments.filter { $0.oid == orderId }
    }

    // MARK: - 账号

    /// 保存勋章门槛：全账号共用一套标准，改完历史日期立即按新门槛重判。
    func setMedalRules(_ rules: MedalRules) async throws {
        data.medalRules = try Logic.validateMedalRules(rules)
        guard await save() else { throw AppModelError.saveFailed }
    }

    @discardableResult
    func upsertAccount(_ account: Account) async -> Bool {
        if let index = data.accounts.firstIndex(where: { $0.id == account.id }) {
            data.accounts[index] = account
        } else {
            data.accounts.append(account)
        }
        return await save()
    }

    func nextAccountId() -> Int {
        (data.accounts.map(\.id).max() ?? 0) + 1
    }

    /// 删除账号：其名下订单变为「未指定」。
    @discardableResult
    func deleteAccount(_ id: Int) async -> Bool {
        data.accounts.removeAll { $0.id == id }
        for index in data.orders.indices where data.orders[index].accountId == id {
            data.orders[index].accountId = nil
        }
        if accountFilter == id { accountFilter = nil }
        return await save()
    }

    /// 批量改挂：把未指定账号的订单全部挂到某个账号。
    func assignUnassigned(to accountId: Int) async {
        let ids = Set(data.orders.filter { $0.accountId == nil }.map(\.id))
        await assignOrders(ids: ids, to: accountId)
    }

    /// 批量改挂：把勾选的订单挂到某个账号（账号归属页逐条勾选用）。
    /// 返回是否落盘成功；失败时调用方不得提示成功。
    @discardableResult
    func assignOrders(ids: Set<Int>, to accountId: Int) async -> Bool {
        guard !ids.isEmpty else { return false }
        for index in data.orders.indices where ids.contains(data.orders[index].id) {
            data.orders[index].accountId = accountId
        }
        return await save()
    }

    // MARK: - 订单

    // 约定:下面每个写接口都返回「是否落盘成功」。内存里的数据是先改的,落盘可能失败
    // (磁盘满、库读不出来等);失败时页面顶部会挂存储异常横幅,调用方**不得**再弹
    // 「已保存 / 已删除 / 已标记」这类成功提示——那会让人以为数据存住了。

    func nextOrderId() -> Int {
        (data.orders.map(\.id).max() ?? 0) + 1
    }

    @discardableResult
    func saveOrder(_ order: Order) async -> Bool {
        await saveOrders([order])
    }

    /// 一次写入多张订单（多账号新建：每个账号各一笔），只落一份快照。
    ///
    /// `discarding` 是调用方之前提交失败、留在内存里的那批订单 id：这次没再用到的先摘掉再落盘，
    /// 否则改少了账号后重试，上次多出来的那张会跟着写进去。失败时内存里留的就是这次的这批。
    @discardableResult
    func saveOrders(_ orders: [Order], discarding staleIds: [Int] = []) async -> Bool {
        let kept = Set(orders.map(\.id))
        if !staleIds.isEmpty {
            let stale = Set(staleIds)
            data.orders.removeAll { stale.contains($0.id) && !kept.contains($0.id) }
        }
        for order in orders {
            if let index = data.orders.firstIndex(where: { $0.id == order.id }) {
                data.orders[index] = order
            } else {
                data.orders.append(order)
            }
        }
        return await save()
    }

    /// 复制一笔订单（对应 Web 版 duplicateOrder）：新单沿用源单的商家、类型、联系方式、金额、预约时间、
    /// 结算方式、服务商、组队、地点、出片要求、账号和备注；拍摄 / 提审 / 发片 / 收款 / 发布等进度时间、
    /// 送审结果、催收记录、照片、定位都不带，流水也不复制。预约时间照抄，不顺延。
    /// 编号取当前最大编号加 1。落盘失败时副本仍留在内存里（存储异常横幅会提示），照样返回它，
    /// 让用户能在编辑表单里重试。
    func duplicateOrder(id: Int) async -> Order? {
        guard var copy = order(id) else { return nil }
        copy.id = nextOrderId()
        copy.shotAt = nil
        copy.submittedAt = nil
        copy.shortAt = nil
        copy.longAt = nil
        copy.depositPaidAt = nil
        copy.finalPaidAt = nil
        copy.remindAt = nil
        copy.expectPayAt = nil
        copy.publishedAt = nil
        copy.reviewResult = ""
        copy.remindLog = nil
        copy.photoThumb = nil
        copy.gpsPlace = nil
        await saveOrders([copy])
        return copy
    }

    /// 存储异常横幅上的「重试」（对应 Web 版的「重试保存 / 读取」）：
    /// 读取失败、写入被暂停时重新装载；只是保存失败时再落一次盘。成功后清掉异常提示。
    /// 返回是否恢复正常。
    ///
    /// 重新装载会用磁盘上的内容整体覆盖内存，而写入被暂停期间记的账、改的单只存在内存里。
    /// 所以内存里有未落盘的改动时，先原样导出一份 JSON（和「导出备份」同一份）再装载；
    /// 导不出去就不装载——宁可停在原地让用户先处理，也不把改动悄悄丢掉。
    @discardableResult
    func retryStorage(folder: URL? = nil) async -> Bool {
        guard writeProtected else { return await save() }
        if hasUnsavedChanges {
            if let reason = await BackupService.exportInBackground(data, folder: folder) {
                showToast("导出失败（\(reason)），已取消重试：改动仍保留在当前页面")
                return false
            }
            showToast("已先把未保存的改动导出到「文件 › 探记」，再重新读取本机数据")
        }
        await load()
        if !writeProtected { status = nil }
        return !writeProtected
    }

    /// 存储异常横幅上的「导出备份」：把当前内存里的数据导成 JSON 备份，和设置页「导出 JSON 备份」是同一份。
    /// 编码和写盘放到后台线程做（备份里带缩略图时数据量不小），完了再回主线程弹提示。
    func exportBackupFromBanner(folder: URL? = nil) {
        let snapshot = data
        Task { @MainActor [weak self] in
            let reason = await BackupService.exportInBackground(snapshot, folder: folder)
            guard let self else { return }
            if let reason {
                self.showToast("导出失败：\(reason)")
            } else {
                self.showToast("已保存到「文件 › 探记」")
            }
        }
    }

    /// 删除订单及其收款流水。返回是否落盘成功；失败时调用方不得提示「已删除」。
    @discardableResult
    func deleteOrder(_ id: Int) async -> Bool {
        data.orders.removeAll { $0.id == id }
        data.payments.removeAll { $0.oid == id }
        return await save()
    }

    /// 行内推进：标记已拍摄 / 提审 / 副片发出 / 正片发出。
    /// 返回这次推进是否生效并落盘。
    ///
    /// 「下一步」按钮是原地替换的（提审 → 发副片 → 发正片）：快速双击一下，第一下
    /// 生效后按钮立刻变成下一步，第二下就会连跳两步。所以同一张单在很短时间内的
    /// 再次推进直接忽略。
    @discardableResult
    func advance(_ order: Order, field: AdvanceField) async -> Bool {
        guard let index = data.orders.firstIndex(where: { $0.id == order.id }) else { return false }
        let now = Date()
        if let last = lastAdvanceAt[order.id], now.timeIntervalSince(last) < Self.advanceDebounce {
            return false
        }
        let stamp = Logic.nowString()
        switch field {
        case .shot: data.orders[index].shotAt = stamp
        case .submitted: data.orders[index].submittedAt = stamp
        case .short: data.orders[index].shortAt = stamp
        case .long: data.orders[index].longAt = stamp
        }
        // 去抖戳等落盘成功再打：打在前面的话，写盘失败后 0.8 秒内的重试会被当成连点静默吞掉。
        guard await save() else { return false }
        lastAdvanceAt[order.id] = now
        return true
    }

    /// 同一张单两次推进之间的最小间隔（秒）。
    static var advanceDebounce: TimeInterval = 0.8

    private var lastAdvanceAt: [Int: Date] = [:]

    enum AdvanceField {
        case shot, submitted, short, long
    }

    /// 收/退定金与尾款：写流水并同步已收状态字段。
    /// 返回是否落盘成功（没找到订单、或没有可补记的金额时什么都没做，也返回 false）。
    @discardableResult
    func toggleReceipt(orderId: Int, kind: String) async -> Bool {
        guard let order = self.order(orderId) else { return false }
        let received = Logic.hasReceipt(order, kind: kind, payments: data.payments)
        guard let index = data.orders.firstIndex(where: { $0.id == orderId }) else { return false }
        if received {
            data.payments.removeAll { $0.oid == orderId && $0.kind == kind }
            switch kind {
            case "定金": data.orders[index].depositPaidAt = nil
            default: data.orders[index].finalPaidAt = nil
            }
        } else {
            let amount = kind == "定金" ? Logic.unDep(order, payments: data.payments) : Logic.unFin(order, payments: data.payments)
            guard amount > 0 else { return false }
            let stamp = Logic.nowString()
            data.payments.append(Payment(oid: orderId,
                                         kind: kind,
                                         amount: amount,
                                         at: stamp,
                                         method: order.settleVia == "douyin" ? "抖音商单" : "微信",
                                         note: nil))
        }
        syncReceiptMarkers(orderId: orderId)
        return await save()
    }

    /// 撤销某一期的全部收款痕迹（流水 + 旧的已收标记），不管这一期是否收齐。
    /// 与 `toggleReceipt` 的撤销分支同口径，但部分收款也能撤：分两次收的尾款记错时用。
    /// 返回是否落盘成功。
    @discardableResult
    func revokeReceipt(orderId: Int, kind: String) async -> Bool {
        guard let index = data.orders.firstIndex(where: { $0.id == orderId }) else { return false }
        guard Logic.hasAnyReceiptOfKind(data.orders[index], kind: kind, payments: data.payments) else { return false }
        data.payments.removeAll { $0.oid == orderId && ($0.kind == kind || $0.kind == (kind == "定金" ? "deposit" : "final")) }
        switch kind {
        case "定金": data.orders[index].depositPaidAt = nil
        default: data.orders[index].finalPaidAt = nil
        }
        syncReceiptMarkers(orderId: orderId)
        return await save()
    }

    /// 记一笔收款（金额可与订单默认不同）。
    @discardableResult
    func addPayment(_ payment: Payment) async -> Bool {
        data.payments.append(payment)
        syncReceiptMarkers(orderId: payment.oid)
        if payment.kind == "尾款", let index = data.orders.firstIndex(where: { $0.id == payment.oid }),
           Logic.unFin(data.orders[index], payments: data.payments) <= 0 {
            data.orders[index].remindAt = nil
        }
        return await save()
    }

    @discardableResult
    func deletePayment(_ payment: Payment) async -> Bool {
        // 按具体那一条删，不能按 Payment.id 整批删：同单、同分钟、同额的两笔流水可能算出相同的 id。
        guard let index = data.payments.firstIndex(of: payment) else { return false }
        data.payments.remove(at: index)
        syncReceiptMarkers(orderId: payment.oid)
        return await save()
    }

    /// 删除单笔流水后的「撤销」：把同一条流水放回去；订单已删除时不恢复，避免留下孤儿流水。
    func restoreDeletedPaymentAction(for payment: Payment) -> ToastAction {
        ToastAction(title: "撤销") { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.order(payment.oid) != nil else {
                    self.showToast("订单已不存在，无法恢复这笔流水")
                    return
                }
                if await self.addPayment(payment) {
                    self.showToast("已恢复这笔流水")
                }
            }
        }
    }

    /// 补记某一期已收（不进收款表单）。成功时返回刚写的那一笔流水，给提示条上的「撤销」用；
    /// 没补成（没找到订单、没有可补记的金额、落盘失败）返回 nil。
    func markReceiptPaid(orderId: Int, kind: String) async -> Payment? {
        guard await toggleReceipt(orderId: orderId, kind: kind) else { return nil }
        // 走的是补记分支时，刚写的那笔是这一期最后一条流水。
        return data.payments.last { $0.oid == orderId && $0.kind == kind }
    }

    /// 给「刚记了一笔收款」的提示条配的撤销动作：只回滚这一笔（对应 Web 版 undoPay）。
    func undoAction(for payment: Payment) -> ToastAction {
        let snapshot = self.order(payment.oid)
        let marker = ReceiptMarker(depositPaidAt: snapshot?.depositPaidAt, finalPaidAt: snapshot?.finalPaidAt)
        return ToastAction(title: "撤销") { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if await self.undoPayment(payment, marker: marker) {
                    self.showToast("已撤销该笔收款")
                }
            }
        }
    }

    /// 回滚刚记的一笔收款：删掉这一条流水，再按剩下的流水重算已收标记。
    /// 流水已被改动或删除、或落盘后订单的已收标记又变过，就不撤，提示「这笔收款已被改动，无法撤销」；
    /// 订单已删时静默返回。收尾款时清掉的催收时间不恢复（与 Web 版一致）。返回是否真的撤了。
    @discardableResult
    func undoPayment(_ payment: Payment, marker: ReceiptMarker) async -> Bool {
        guard let current = self.order(payment.oid) else { return false }
        let receiptUntouched = data.payments.contains(payment)
        let markerUntouched = current.depositPaidAt == marker.depositPaidAt
            && current.finalPaidAt == marker.finalPaidAt
        guard receiptUntouched, markerUntouched else {
            showToast("这笔收款已被改动，无法撤销")
            return false
        }
        // 只删这一条：Payment 的相等是全字段比，at 只有分钟精度，
        // 同一单同一分钟里记的两笔同额同方式的收款会被判成同一条，removeAll 会把它们一起删掉。
        if let index = data.payments.firstIndex(of: payment) {
            data.payments.remove(at: index)
        }
        // 这一期已经没有流水的话，标记要显式摘掉：hasReceipt 在没有流水时会回落到订单上的
        // 旧已收标记（正是要撤的那个），光靠 syncReceiptMarkers 清不掉（同 toggleReceipt 的撤销分支）。
        if !data.payments.contains(where: { $0.oid == payment.oid && $0.kind == payment.kind }),
           let index = data.orders.firstIndex(where: { $0.id == payment.oid }) {
            if payment.kind == "定金" {
                data.orders[index].depositPaidAt = nil
            } else {
                data.orders[index].finalPaidAt = nil
            }
        }
        syncReceiptMarkers(orderId: payment.oid)
        return await save()
    }

    private func syncReceiptMarkers(orderId: Int) {
        guard let index = data.orders.firstIndex(where: { $0.id == orderId }) else { return }
        let order = data.orders[index]
        let depositAt = data.payments.filter { $0.oid == orderId && $0.kind == "定金" }.map(\.at).max()
        let finalAt = data.payments.filter { $0.oid == orderId && $0.kind == "尾款" }.map(\.at).max()
        data.orders[index].depositPaidAt = Logic.hasReceipt(order, kind: "定金", payments: data.payments)
            ? (depositAt ?? order.depositPaidAt) : nil
        data.orders[index].finalPaidAt = Logic.hasReceipt(order, kind: "尾款", payments: data.payments)
            ? (finalAt ?? order.finalPaidAt) : nil
    }

    /// 催收备忘：设几天后再提醒。
    @discardableResult
    func setRemind(orderId: Int, days: Int) async -> Bool {
        guard let index = data.orders.firstIndex(where: { $0.id == orderId }) else { return false }
        data.orders[index].remindAt = Format.localOffset(days, hourMinute: "09:00")
        return await save()
    }

    @discardableResult
    func clearRemind(orderId: Int) async -> Bool {
        guard let index = data.orders.firstIndex(where: { $0.id == orderId }) else { return false }
        data.orders[index].remindAt = nil
        return await save()
    }

    /// 记一次催收跟进。
    @discardableResult
    func addRemindEntry(orderId: Int, note: String) async -> Bool {
        guard let index = data.orders.firstIndex(where: { $0.id == orderId }) else { return false }
        var entries = data.orders[index].remindEntries
        entries.append(RemindEntry(at: Logic.nowString(), note: note))
        data.orders[index].remindLog = Array(entries.suffix(50))
        return await save()
    }

    /// 平台单预计到账日。
    @discardableResult
    func setExpectPayAt(orderId: Int, value: String?) async -> Bool {
        guard let index = data.orders.firstIndex(where: { $0.id == orderId }) else { return false }
        data.orders[index].expectPayAt = value
        return await save()
    }

    /// 送审结果 / 发布时间。
    @discardableResult
    func setReviewResult(orderId: Int, value: String) async -> Bool {
        guard let index = data.orders.firstIndex(where: { $0.id == orderId }) else { return false }
        data.orders[index].reviewResult = value
        return await save()
    }

    @discardableResult
    func setPublishedAt(orderId: Int, value: String?) async -> Bool {
        guard let index = data.orders.firstIndex(where: { $0.id == orderId }) else { return false }
        data.orders[index].publishedAt = value
        return await save()
    }

    /// 改挂单个订单的账号。
    @discardableResult
    func setOrderAccount(orderId: Int, accountId: Int?) async -> Bool {
        guard let index = data.orders.firstIndex(where: { $0.id == orderId }) else { return false }
        data.orders[index].accountId = accountId
        return await save()
    }

    // MARK: - 设置

    @discardableResult
    func changeThreshold(_ delta: Int) async -> Bool {
        let next = data.threshold + delta
        guard [7, 15, 30, 45].contains(next) else { return false }
        data.threshold = next
        return await save()
    }

    @discardableResult
    func setNotifyEnabled(_ enabled: Bool) async -> Bool {
        data.notifyEnabled = enabled
        return await save()
    }

    /// 新增服务商预设（去重）。
    func rememberProvider(_ name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !data.providers.contains(trimmed) else { return }
        data.providers.append(trimmed)
        await save()
    }

    var providerList: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for name in AccountPalette.presetProviders + data.providers where !seen.contains(name) {
            seen.insert(name)
            result.append(name)
        }
        return result
    }
}

/// 提示条右侧的动作按钮（对应 Web 版收款后的「撤销」）。
struct ToastAction {
    let title: String
    let handler: () -> Void
}

/// 「撤销收款」的凭据：记下落盘那一刻订单上的两个已收时间，撤销时对得上才撤。
struct ReceiptMarker: Equatable {
    var depositPaidAt: String?
    var finalPaidAt: String?
}
