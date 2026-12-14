import XCTest
@testable import TanjiNative

final class AppModelTests: XCTestCase {
    private var tempFolder: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var notificationCenter: TestNotificationCenter!
    private var originalNotificationCenter: (any NotificationManaging)!

    override func setUp() {
        super.setUp()
        tempFolder = FileManager.default.temporaryDirectory.appendingPathComponent("tanji-model-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempFolder, withIntermediateDirectories: true)
        suiteName = "tanji.model.test.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        notificationCenter = TestNotificationCenter()
        originalNotificationCenter = Notifications.center
        Notifications.center = notificationCenter
    }

    override func tearDown() {
        Notifications.center = originalNotificationCenter
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tempFolder)
        notificationCenter = nil
        originalNotificationCenter = nil
        super.tearDown()
    }

    private func makeStore() -> DataStore {
        DataStore(defaults: defaults, databaseURL: tempFolder.appendingPathComponent("tanji.sqlite"))
    }

    @MainActor
    private func loadedModel(_ store: DataStore) async -> AppModel {
        store.rememberMode(.work)
        let model = AppModel(store: store)
        await model.load()
        return model
    }

    /// 等提示条变成某句话：提示条上的动作、后台导出都是异步落地的。
    @MainActor
    private func waitForToast(_ text: String, model: AppModel) async throws {
        let deadline = Date().addingTimeInterval(3)
        while model.toastMessage != text && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    @MainActor
    func testCorruptSnapshotsLoadReadOnlyAndNeverOverwriteRecoveredRows() async throws {
        let store = makeStore()
        let order = SampleOrder.make(id: 1, store: "恢复行")
        try store.persist(Snapshot(content: SnapshotContent(data: AppData(orders: [order])), revision: 1,
                                   savedAt: Format.isoString(), mode: DataSpace.work.rawValue), mode: .work)
        let db = try SQLiteDatabase(path: store.databaseURL.path)
        try db.execute("UPDATE settings SET value='{broken' WHERE scope='work' AND key='json'")
        defaults.set("{broken", forKey: "tanji_v3_work_json")

        let model = await loadedModel(store)
        XCTAssertTrue(model.ready)
        XCTAssertTrue(model.writeProtected)
        XCTAssertEqual(model.orders.map(\.store), ["恢复行"])
        let saved = await model.saveOrder(SampleOrder.make(id: 2, store: "禁止写入"))
        XCTAssertFalse(saved)
        XCTAssertEqual(model.orders.map(\.store), ["恢复行", "禁止写入"], "失败时内存修改仍保留")
        let rows = try db.query("SELECT COUNT(*) AS c FROM orders WHERE mode='work'")
        XCTAssertEqual(rows.first?["c"]?.intValue, 1)
    }

    @MainActor
    func testFailedSaveBlocksModeSwitchAndRetryPreservesChanges() async throws {
        let store = makeStore()
        try store.persist(Snapshot(content: SnapshotContent(data: AppData(orders: [SampleOrder.make(id: 1, store: "已落盘")])),
                                   revision: 1, savedAt: Format.isoString(), mode: DataSpace.work.rawValue), mode: .work)
        let model = await loadedModel(store)
        let db = try SQLiteDatabase(path: store.databaseURL.path)
        try db.execute("""
        CREATE TRIGGER fail_work_delete BEFORE DELETE ON orders
        WHEN OLD.mode='work' BEGIN SELECT RAISE(ABORT, 'forced save failure'); END
        """)

        let added = SampleOrder.make(id: 2, store: "未落盘")
        let failedSave = await model.saveOrder(added)
        XCTAssertFalse(failedSave)
        XCTAssertEqual(model.orders.map(\.store), ["已落盘", "未落盘"])
        let failedSwitch = await model.switchMode(.demo)
        XCTAssertFalse(failedSwitch)
        XCTAssertEqual(model.mode, .work)
        XCTAssertEqual(model.orders.map(\.store), ["已落盘", "未落盘"])

        try db.execute("DROP TRIGGER fail_work_delete")
        let retriedSave = await model.saveOrder(added)
        XCTAssertTrue(retriedSave)
        let switchedToDemo = await model.switchMode(.demo)
        XCTAssertTrue(switchedToDemo)
        XCTAssertEqual(model.mode, .demo)
        let switchedToWork = await model.switchMode(.work)
        XCTAssertTrue(switchedToWork)
        XCTAssertEqual(model.orders.map(\.store), ["已落盘", "未落盘"])
    }

    /// 多账号新建拆单：一批订单一次写入，编号连续，内存和库里都在。
    @MainActor
    func testSaveOrdersWritesWholeBatchInOneGo() async throws {
        let store = makeStore()
        let model = await loadedModel(store)
        let batch = [1, 2].map { id -> Order in
            var order = SampleOrder.make(id: id, store: "拆单\(id)")
            order.accountId = id
            return order
        }
        let saved = await model.saveOrders(batch)
        XCTAssertTrue(saved)
        XCTAssertEqual(model.orders.map(\.id), [1, 2])
        XCTAssertEqual(model.orders.map(\.accountId), [1, 2])
        let db = try SQLiteDatabase(path: store.databaseURL.path)
        let rows = try db.query("SELECT id FROM orders WHERE mode='work' ORDER BY id")
        XCTAssertEqual(rows.map { $0["id"]?.intValue }, [1, 2])
    }

    /// 拆单提交失败后改少了账号再重试：沿用已分配的 id，上次多出来的那张要摘掉，不能跟着写进去。
    @MainActor
    func testRetryWithFewerAccountsDropsStagedOrdersNoLongerNeeded() async throws {
        let store = makeStore()
        try store.persist(Snapshot(content: SnapshotContent(data: AppData(orders: [SampleOrder.make(id: 1, store: "已落盘")])),
                                   revision: 1, savedAt: Format.isoString(), mode: DataSpace.work.rawValue), mode: .work)
        let model = await loadedModel(store)
        let db = try SQLiteDatabase(path: store.databaseURL.path)
        try db.execute("""
        CREATE TRIGGER fail_work_delete BEFORE DELETE ON orders
        WHEN OLD.mode='work' BEGIN SELECT RAISE(ABORT, 'forced save failure'); END
        """)

        // 第一次给两个账号各建一笔：落盘失败，两张都留在内存里。
        let firstBatch = [2, 3].map { SampleOrder.make(id: $0, store: "拆单\($0)") }
        let failedSave = await model.saveOrders(firstBatch, discarding: [2, 3])
        XCTAssertFalse(failedSave)
        XCTAssertEqual(model.orders.map(\.id), [1, 2, 3], "失败时内存修改仍保留")

        // 重试时只剩一个账号：id 2 原地覆盖，id 3 那张要被摘掉。
        try db.execute("DROP TRIGGER fail_work_delete")
        let retriedSave = await model.saveOrders([SampleOrder.make(id: 2, store: "拆单2-改")], discarding: [2, 3])
        XCTAssertTrue(retriedSave)
        XCTAssertEqual(model.orders.map(\.id), [1, 2])
        let rows = try db.query("SELECT id FROM orders WHERE mode='work' ORDER BY id")
        XCTAssertEqual(rows.map { $0["id"]?.intValue }, [1, 2])
    }

    @MainActor
    func testPartialPaymentsOnlyClearFinalReceiptAndSnoozeWhenPaidInFull() async throws {
        let model = await loadedModel(makeStore())
        var order = SampleOrder.make(id: 1, store: "分次收款", price: 1000, deposit: 200,
                                     appt: Format.dayOffset(-20) + "T10:00",
                                     remindAt: Format.localOffset(1, hourMinute: "09:00"))
        let savedOrder = await model.saveOrder(order)
        XCTAssertTrue(savedOrder)
        let deposit = await model.addPayment(Payment(oid: 1, kind: "定金", amount: 200,
                                                     at: Format.localString(Date()), method: "微信", note: nil))
        XCTAssertTrue(deposit)
        let partialFinal = await model.addPayment(Payment(oid: 1, kind: "尾款", amount: 300,
                                                         at: Format.localString(Date()), method: "微信", note: nil))
        XCTAssertTrue(partialFinal)
        order = try XCTUnwrap(model.order(1))
        XCTAssertNil(order.finalPaidAt)
        XCTAssertEqual(Logic.unFin(order, payments: model.payments), 500, accuracy: 0.001)
        XCTAssertNotNil(order.remindAt)
        XCTAssertNotNil(notificationCenter.requests["tanji.100001"])

        let finalPayment = await model.addPayment(Payment(oid: 1, kind: "尾款", amount: 500,
                                                         at: Format.localString(Date()), method: "微信", note: nil))
        XCTAssertTrue(finalPayment)
        order = try XCTUnwrap(model.order(1))
        XCTAssertNotNil(order.finalPaidAt)
        XCTAssertNil(order.remindAt)
        XCTAssertEqual(Logic.unFin(order, payments: model.payments), 0, accuracy: 0.001)
        XCTAssertNil(notificationCenter.requests["tanji.100001"])
        XCTAssertNil(notificationCenter.requests["tanji.1"])
    }

    /// 收款后的「撤销」只回滚刚记的那一笔：流水删掉、已收标记清掉，并提示「已撤销该笔收款」。
    @MainActor
    func testUndoPaymentRemovesOnlyTheJustRecordedReceipt() async throws {
        let model = await loadedModel(makeStore())
        let savedOrder = await model.saveOrder(SampleOrder.make(id: 1, store: "撤销这一笔", price: 1000, deposit: 200,
                                                                appt: Format.dayOffset(1) + "T10:00"))
        XCTAssertTrue(savedOrder)
        let deposit = Payment(oid: 1, kind: "定金", amount: 200,
                              at: Format.localString(Date()), method: "微信", note: nil)
        let added = await model.addPayment(deposit)
        XCTAssertTrue(added)
        let undo = model.undoAction(for: deposit)
        XCTAssertEqual(undo.title, "撤销")

        undo.handler()

        // 提示条里的动作是异步落的：等提示条变成「已撤销该笔收款」。
        let deadline = Date().addingTimeInterval(3)
        while model.toastMessage != "已撤销该笔收款" && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(model.toastMessage, "已撤销该笔收款")
        XCTAssertEqual(model.payments.count, 0, "刚记的那一笔流水应删掉")
        let order = try XCTUnwrap(model.order(1))
        XCTAssertNil(order.depositPaidAt, "已收标记应清掉")
        XCTAssertEqual(Logic.unDep(order, payments: model.payments), 200, accuracy: 0.001, "待收定金应回来")
    }

    /// 落盘后那一笔又被撤销掉了：这时再点提示条上的「撤销」不撤，提示「这笔收款已被改动，无法撤销」。
    @MainActor
    func testUndoPaymentRefusesWhenTheReceiptWasChangedMeanwhile() async throws {
        let model = await loadedModel(makeStore())
        let savedOrder = await model.saveOrder(SampleOrder.make(id: 1, store: "改过的收款", price: 1000, deposit: 200,
                                                                appt: Format.dayOffset(1) + "T10:00"))
        XCTAssertTrue(savedOrder)
        let deposit = Payment(oid: 1, kind: "定金", amount: 200,
                              at: Format.localString(Date()), method: "微信", note: nil)
        let added = await model.addPayment(deposit)
        XCTAssertTrue(added)
        let undo = model.undoAction(for: deposit)
        let revoked = await model.revokeReceipt(orderId: 1, kind: "定金")
        XCTAssertTrue(revoked)

        undo.handler()

        let deadline = Date().addingTimeInterval(3)
        while model.toastMessage != "这笔收款已被改动，无法撤销" && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(model.toastMessage, "这笔收款已被改动，无法撤销")
        XCTAssertEqual(model.payments.count, 0)
    }

    /// 复制订单：商家、金额、预约时间、联系方式、地点、备注照抄；
    /// 进度时间、收款痕迹、送审结果、照片、定位都不带，流水也不复制，编号是最大编号加 1。
    @MainActor
    func testDuplicateOrderCopiesFieldsAndClearsProgress() async throws {
        let model = await loadedModel(makeStore())
        var source = SampleOrder.make(id: 1, store: "要复制的店", price: 1000, deposit: 200,
                                      appt: "2026-12-20T10:00",
                                      remindAt: "2026-12-30T09:00",
                                      location: "中山路 1 号",
                                      gpsPlace: "31.230400,121.473700", note: "带灯")
        source.contact = "张店长"
        source.channel = "某服务商"
        source.partner = "小李"
        source.reviewResult = "pass"
        source.publishedAt = "2026-12-23T09:00"
        source.expectPayAt = "2027-01-05T00:00"
        source.photoThumb = "data:image/jpeg;base64,xxx"
        let savedOrder = await model.saveOrder(source)
        XCTAssertTrue(savedOrder)
        let deposit = await model.addPayment(Payment(oid: 1, kind: "定金", amount: 200,
                                                     at: Format.localString(Date()), method: "微信", note: nil))
        XCTAssertTrue(deposit)

        let copied = await model.duplicateOrder(id: 1)

        let copy = try XCTUnwrap(copied)
        XCTAssertEqual(copy.id, 2, "编号取最大编号加 1")
        XCTAssertEqual(copy.store, "要复制的店")
        XCTAssertEqual(copy.price, 1000)
        XCTAssertEqual(copy.deposit, 200)
        XCTAssertEqual(copy.appt, "2026-12-20T10:00", "预约时间照抄")
        XCTAssertEqual(copy.contact, "张店长")
        XCTAssertEqual(copy.channel, "某服务商")
        XCTAssertEqual(copy.partner, "小李")
        XCTAssertEqual(copy.location, "中山路 1 号")
        XCTAssertEqual(copy.note, "带灯")
        XCTAssertNil(copy.shotAt)
        XCTAssertNil(copy.submittedAt)
        XCTAssertNil(copy.depositPaidAt)
        XCTAssertNil(copy.finalPaidAt)
        XCTAssertNil(copy.remindAt)
        XCTAssertNil(copy.publishedAt)
        XCTAssertNil(copy.expectPayAt)
        XCTAssertNil(copy.gpsPlace)
        XCTAssertNil(copy.photoThumb)
        XCTAssertEqual(copy.reviewResult, "")
        XCTAssertEqual(model.payments.count, 1, "流水不复制")
        let stored = try XCTUnwrap(model.order(2))
        XCTAssertEqual(stored, copy, "副本应留在模型里")
    }

    /// 存储异常横幅上的两个按钮：「导出备份」把内存里的数据（包括恢复出来的行）导成 JSON；
    /// 存储还没修好时「重试」不会恢复写入，异常提示继续挂着。
    @MainActor
    func testStorageBannerExportAndRetryWhileStillBroken() async throws {
        let store = makeStore()
        let order = SampleOrder.make(id: 1, store: "恢复行")
        try store.persist(Snapshot(content: SnapshotContent(data: AppData(orders: [order])), revision: 1,
                                   savedAt: Format.isoString(), mode: DataSpace.work.rawValue), mode: .work)
        let db = try SQLiteDatabase(path: store.databaseURL.path)
        try db.execute("UPDATE settings SET value='{broken' WHERE scope='work' AND key='json'")
        defaults.set("{broken", forKey: "tanji_v3_work_json")
        let model = await loadedModel(store)
        XCTAssertTrue(model.writeProtected)

        let folder = tempFolder.appendingPathComponent("banner-export", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        model.exportBackupFromBanner(folder: folder)
        // 导出放到后台线程做：等提示条出来再查文件。
        try await waitForToast("已保存到「文件 › 探记」", model: model)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(files.count, 1)
        XCTAssertTrue(try XCTUnwrap(files.first).hasSuffix(".json"))

        let recovered = await model.retryStorage()
        XCTAssertFalse(recovered, "存储还没修好，重试不应恢复写入")
        XCTAssertTrue(model.writeProtected)
        XCTAssertNotNil(model.storageAlert, "异常提示应继续挂着")
    }

    /// 写入被暂停期间记的账只在内存里：点「重试」前必须先把它导出一份，不能跟着重新装载一起没了。
    @MainActor
    func testStorageBannerRetryExportsUnsavedChangesBeforeReloading() async throws {
        let store = makeStore()
        let order = SampleOrder.make(id: 1, store: "恢复行")
        try store.persist(Snapshot(content: SnapshotContent(data: AppData(orders: [order])), revision: 1,
                                   savedAt: Format.isoString(), mode: DataSpace.work.rawValue), mode: .work)
        let db = try SQLiteDatabase(path: store.databaseURL.path)
        try db.execute("UPDATE settings SET value='{broken' WHERE scope='work' AND key='json'")
        defaults.set("{broken", forKey: "tanji_v3_work_json")
        let model = await loadedModel(store)
        XCTAssertTrue(model.writeProtected)
        XCTAssertFalse(model.hasUnsavedChanges, "刚装载完，内存和磁盘一致")

        let added = await model.saveOrder(SampleOrder.make(id: 2, store: "暂停期间记的"))
        XCTAssertFalse(added, "写入被暂停，落盘应当失败")
        XCTAssertEqual(model.orders.map(\.store), ["恢复行", "暂停期间记的"])
        XCTAssertTrue(model.hasUnsavedChanges, "内存里多了一笔没落盘的改动")

        let folder = tempFolder.appendingPathComponent("retry-dirty", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = await model.retryStorage(folder: folder)

        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(files.count, 1, "重试前应先把未保存的改动导出一份")
        let text = try String(contentsOf: folder.appendingPathComponent(try XCTUnwrap(files.first)), encoding: .utf8)
        XCTAssertTrue(text.contains("暂停期间记的"), "导出的备份里应带着内存里那笔改动")
        XCTAssertEqual(model.toastMessage, "已先把未保存的改动导出到「文件 › 探记」，再重新读取本机数据")
    }

    /// 存储正常时点「重试」没有副作用：再落一次盘，返回成功。
    @MainActor
    func testStorageBannerRetryOnHealthyStoreSucceeds() async {
        let model = await loadedModel(makeStore())
        let healthy = await model.retryStorage()
        XCTAssertTrue(healthy)
        XCTAssertNil(model.storageAlert)
    }

    /// 订单页筛选条的五段各带笔数：待拍摄 / 后期中 / 发片中 / 已交付各数各的，总数是全部。
    @MainActor
    func testOrderFilterSegmentsCarryCounts() {
        let orders = [
            SampleOrder.make(id: 1, store: "待拍甲", shotAt: nil, submittedAt: nil),
            SampleOrder.make(id: 2, store: "待拍乙", shotAt: nil, submittedAt: nil),
            SampleOrder.make(id: 3, store: "后期", shotAt: "2026-11-01T11:00", submittedAt: nil),
            SampleOrder.make(id: 4, store: "发片中"),
            SampleOrder.make(id: 5, store: "交付", deliverMain: false, deliverSub: false)
        ]
        XCTAssertEqual(OrdersView.chipItems(for: orders).map(\.1),
                       ["全部 5", "待拍摄 2", "后期中 1", "发片中 1", "已交付 1"])
    }

    @MainActor
    func testPaymentSubmissionValidatesBeforeFreezingFirstPayment() async throws {
        let store = makeStore()
        let order = SampleOrder.make(id: 1, price: 1000, deposit: 200)
        try store.persist(Snapshot(content: SnapshotContent(data: AppData(orders: [order])), revision: 1,
                                   savedAt: Format.isoString(), mode: "work"), mode: .work)
        let model = await loadedModel(store)
        let paidAt = Date()

        for kind in ["定金", "尾款"] {
            let submission = PaymentSubmission()
            let tooMuch = kind == "定金" ? "200.01" : "800.01"
            for amountText in ["", "0", "-1", "不是金额", "1.001", "100.5", "99.99", tooMuch] {
                let saved = await submission.save(model: model, order: order, kind: kind,
                                                  amountText: amountText, paidAt: paidAt,
                                                  method: "微信", note: "")
                XCTAssertFalse(saved)
                XCTAssertNil(submission.submittedPayment, "校验失败不能冻结表单或占用首次提交")
                XCTAssertNotNil(submission.errorText)
                XCTAssertFalse(model.payments.contains { $0.kind == kind })
            }

            let saved = await submission.save(model: model, order: order, kind: kind,
                                              amountText: " 100 ", paidAt: paidAt,
                                              method: "支付宝", note: " \n ")
            XCTAssertTrue(saved, "修正金额后应能继续首次提交")
            XCTAssertNil(submission.errorText)
            XCTAssertEqual(submission.submittedPayment,
                           Payment(oid: 1, kind: kind, amount: 100,
                                   at: Format.localString(paidAt), method: "支付宝", note: nil))
        }
        let reloaded = await loadedModel(makeStore())
        XCTAssertEqual(reloaded.payments, model.payments)
    }

    /// 金额输入只收整数（用户 2026-12-12 定）：订单表单和收款表单两处解析都不再接受小数。
    @MainActor
    func testMoneyInputsAcceptIntegersOnly() {
        XCTAssertEqual(OrderFormView.parseMoney("800"), 80_000)
        XCTAssertEqual(OrderFormView.parseMoney(" 0 "), 0, "总价可以是 0")
        XCTAssertNil(OrderFormView.parseMoney(""))
        XCTAssertEqual(OrderFormView.parseMoney("", blankZero: true), 0, "定金留空表示没约定")
        for text in ["99.5", "99.50", "0.00", ".5", "-1", "abc"] {
            XCTAssertNil(OrderFormView.parseMoney(text), "「\(text)」应被拒")
        }

        XCTAssertEqual(PaymentFormView.parseAmount("500"), 50_000)
        for text in ["99.5", "0", "", "-1", "abc"] {
            XCTAssertNil(PaymentFormView.parseAmount(text), "「\(text)」应被拒")
        }
    }

    /// 编辑时金额没改就沿用原值：历史数据里带小数的金额（尤其是金额锁着的有收款的单）要能原样保存。
    @MainActor
    func testUnchangedDecimalAmountsKeepTheirValueWhenEditing() {
        XCTAssertEqual(OrderFormView.moneyCents(text: "199.50", existing: 199.5, blankZero: false), 19_950)
        XCTAssertEqual(OrderFormView.moneyCents(text: "200", existing: 199.5, blankZero: false), 20_000, "改过的按整数解析")
        XCTAssertNil(OrderFormView.moneyCents(text: "199.5", existing: 199.5, blankZero: false), "写法变了就算改过，仍按整数校验")
        XCTAssertEqual(OrderFormView.moneyCents(text: "", existing: 0, blankZero: true), 0)
        XCTAssertNil(OrderFormView.moneyCents(text: "199.50", existing: nil, blankZero: false), "新建没有原值可沿用")
    }

    /// 历史数据里待收额可能带小数：预填的待收额原样确认要能一次收清，不能被「只收整数」拦住。
    @MainActor
    func testPaymentSubmissionAcceptsUnchangedDecimalDueAmount() async throws {
        let store = makeStore()
        let order = SampleOrder.make(id: 1, price: 199.5, deposit: 0)
        try store.persist(Snapshot(content: SnapshotContent(data: AppData(orders: [order])), revision: 1,
                                   savedAt: Format.isoString(), mode: "work"), mode: .work)
        let model = await loadedModel(store)
        let submission = PaymentSubmission()
        let paidAt = Date()

        // 手输的小数仍然不行。
        let partial = await submission.save(model: model, order: order, kind: "尾款", amountText: "99.5",
                                            paidAt: paidAt, method: "微信", note: "")
        XCTAssertFalse(partial)
        XCTAssertNil(submission.submittedPayment)

        let saved = await submission.save(model: model, order: order, kind: "尾款",
                                          amountText: PaymentFormView.plainNumber(199.5), paidAt: paidAt,
                                          method: "微信", note: "")
        XCTAssertTrue(saved, "预填的待收额原样确认应能入账")
        XCTAssertEqual(submission.submittedPayment?.amount, 199.5)
        XCTAssertEqual(Logic.unFin(order, payments: model.payments), 0, accuracy: 0.001)
    }

    @MainActor
    func testPartialPaymentSubmissionRetriesAndNewFormCanRecordNextPayment() async throws {
        let (model, payment) = try await assertPaymentSubmissionRetries(amount: 300)
        let order = try XCTUnwrap(model.order(1))
        let nextSubmission = PaymentSubmission()
        XCTAssertNil(nextSubmission.submittedPayment)

        // 新表单主动记录同金额、同方式，甚至同时间的一笔收款，不应被全局去重。
        let saved = await nextSubmission.save(model: model, order: order, kind: payment.kind,
                                              amountText: "300", paidAt: try XCTUnwrap(Format.parseLocal(payment.at)),
                                              method: payment.method, note: payment.note ?? "")
        XCTAssertTrue(saved)
        XCTAssertEqual(model.payments, [payment, payment])
        XCTAssertEqual(Logic.unFin(order, payments: model.payments), 400, accuracy: 0.001)
        let reloaded = await loadedModel(makeStore())
        XCTAssertEqual(reloaded.payments, [payment, payment], "第二笔主动收款也应正常落盘")
    }

    @MainActor
    func testFullPaymentSubmissionRetriesEvenWhenCurrentDueIsZero() async throws {
        _ = try await assertPaymentSubmissionRetries(amount: 1000)
    }

    @MainActor
    private func assertPaymentSubmissionRetries(amount: Double) async throws -> (AppModel, Payment) {
        let store = makeStore()
        let order = SampleOrder.make(id: 1, price: 1000, deposit: 0)
        try store.persist(Snapshot(content: SnapshotContent(data: AppData(orders: [order])), revision: 1,
                                   savedAt: Format.isoString(), mode: "work"), mode: .work)
        let model = await loadedModel(store)
        let db = try SQLiteDatabase(path: store.databaseURL.path)
        try db.execute("""
        CREATE TRIGGER fail_payment_delete BEFORE DELETE ON orders
        WHEN OLD.mode='work' BEGIN SELECT RAISE(ABORT, 'forced payment save failure'); END
        """)
        let submission = PaymentSubmission()
        let paidAt = Date()
        let payment = Payment(oid: 1, kind: "尾款", amount: amount,
                              at: Format.localString(paidAt), method: "微信", note: "原收款备注")

        for attempt in 0..<3 {
            // 先原样重试，再模拟隐私切换清空绑定；同时改变其余输入，仍须保留首次提交。
            let clearedInput = attempt == 2
            let saved = await submission.save(model: model, order: order, kind: "尾款",
                                              amountText: clearedInput ? "" : PaymentFormView.plainNumber(amount),
                                              paidAt: clearedInput ? paidAt.addingTimeInterval(3600) : paidAt,
                                              method: clearedInput ? "银行卡" : "微信",
                                              note: clearedInput ? "改动后的备注" : " 原收款备注 ")
            XCTAssertFalse(saved)
            XCTAssertEqual(submission.submittedPayment, payment)
            XCTAssertEqual(submission.errorText, "保存失败，收款仍保留在当前页面，请勿关闭并重试。",
                           "重试必须走落盘，不能被已扣减的待收额或空输入拦截")
            XCTAssertEqual(model.payments, [payment], "连续失败不能追加第二笔收款")
            XCTAssertEqual(Logic.unFin(order, payments: model.payments), 1000 - amount, accuracy: 0.001)
            XCTAssertNotNil(model.storageAlert)
            let disk = try XCTUnwrap(store.loadSnapshot(mode: .work).snapshot)
            XCTAssertTrue(disk.content.payments.isEmpty, "真实写盘失败后磁盘仍是原快照")
        }

        try db.execute("DROP TRIGGER fail_payment_delete")
        let saved = await submission.save(model: model, order: order, kind: "尾款",
                                          amountText: "2000", paidAt: paidAt.addingTimeInterval(3600),
                                          method: "银行卡", note: "不能覆盖原提交")
        XCTAssertTrue(saved)
        XCTAssertEqual(submission.submittedPayment, payment)
        XCTAssertEqual(model.payments, [payment])
        XCTAssertNil(submission.errorText)
        XCTAssertNil(model.storageAlert)
        let disk = try XCTUnwrap(store.loadSnapshot(mode: .work).snapshot)
        XCTAssertEqual(disk.content.payments, [payment])
        let rows = try db.query("SELECT COUNT(*) AS c FROM payments WHERE mode='work'")
        XCTAssertEqual(rows.first?["c"]?.intValue, 1)
        let reloaded = await loadedModel(makeStore())
        XCTAssertEqual(reloaded.payments, [payment], "恢复落盘后重新加载也只有原来的一笔")
        XCTAssertEqual(Logic.unFin(try XCTUnwrap(reloaded.order(1)), payments: reloaded.payments),
                       1000 - amount, accuracy: 0.001)
        return (reloaded, payment)
    }

    @MainActor
    func testRevokeReceiptClearsPartialFinalPaymentsOnlyForThatPhase() async throws {
        let store = makeStore()
        let order = SampleOrder.make(id: 1, price: 1000, deposit: 200, depositPaidAt: "2026-11-01T10:00")
        try store.persist(Snapshot(content: SnapshotContent(data: AppData(orders: [order])), revision: 1,
                                   savedAt: Format.isoString(), mode: "work"), mode: .work)
        let model = await loadedModel(store)
        // 尾款分两次收，第一笔之后没收齐：旧的「是否已收」口径下撤销入口根本不存在。
        let added = await model.addPayment(Payment(oid: 1, kind: "尾款", amount: 300,
                                                    at: "2026-11-02T10:00", method: "微信", note: nil))
        XCTAssertTrue(added)
        let partial = try XCTUnwrap(model.order(1))
        XCTAssertFalse(Logic.hasReceipt(partial, kind: "尾款", payments: model.payments), "只收 300 → 尾款未收齐")
        XCTAssertTrue(Logic.hasAnyReceiptOfKind(partial, kind: "尾款", payments: model.payments))

        let revokedFinal = await model.revokeReceipt(orderId: 1, kind: "尾款")
        XCTAssertTrue(revokedFinal)
        let revoked = try XCTUnwrap(model.order(1))
        XCTAssertTrue(model.payments.isEmpty, "撤销要清掉这一期的全部流水")
        XCTAssertNil(revoked.finalPaidAt)
        XCTAssertEqual(Logic.unFin(revoked, payments: model.payments), 800, accuracy: 0.001)
        XCTAssertEqual(revoked.depositPaidAt, "2026-11-01T10:00", "撤销尾款不能动定金")
        XCTAssertEqual(try XCTUnwrap(store.loadSnapshot(mode: .work).snapshot).content.payments.count, 0, "撤销要落盘")

        let again = await model.revokeReceipt(orderId: 1, kind: "尾款")
        XCTAssertFalse(again, "没有痕迹时撤销是空操作")
    }

    @MainActor
    func testRevokeReceiptClearsLegacyEnglishKindFlowsAndMarkers() async throws {
        let store = makeStore()
        let order = SampleOrder.make(id: 1, price: 1000, deposit: 200, depositPaidAt: "2026-11-01T10:00")
        // 旧 JSON 备份里的流水 kind 是英文（deposit / final），标记也早已写好。
        let legacy = Payment(oid: 1, kind: "deposit", amount: 200,
                             at: "2026-11-01T10:00", method: "微信", note: nil)
        let data = AppData(orders: [order], payments: [legacy])
        try store.persist(Snapshot(content: SnapshotContent(data: data), revision: 1,
                                   savedAt: Format.isoString(), mode: "work"), mode: .work)
        let model = await loadedModel(store)

        let revokedDeposit = await model.revokeReceipt(orderId: 1, kind: "定金")
        XCTAssertTrue(revokedDeposit)
        XCTAssertTrue(model.payments.isEmpty, "英文 kind 的旧流水也要一起撤销")
        XCTAssertNil(model.order(1)?.depositPaidAt)
        XCTAssertFalse(Logic.hasAnyReceiptOfKind(try XCTUnwrap(model.order(1)), kind: "尾款", payments: model.payments))
        let disk = try XCTUnwrap(store.loadSnapshot(mode: .work).snapshot)
        XCTAssertTrue(disk.content.orders.first?.depositPaidAt == nil, "撤销后的标记要落盘")
    }

    @MainActor
    func testRevokeReceiptFailureKeepsMemoryAndFlagsStorage() async throws {
        let store = makeStore()
        let order = SampleOrder.make(id: 1, price: 1000, deposit: 200)
        let data = AppData(orders: [order],
                           payments: [Payment(oid: 1, kind: "尾款", amount: 300,
                                              at: "2026-11-02T10:00", method: "微信", note: nil)])
        try store.persist(Snapshot(content: SnapshotContent(data: data), revision: 1,
                                   savedAt: Format.isoString(), mode: "work"), mode: .work)
        let model = await loadedModel(store)
        let db = try SQLiteDatabase(path: store.databaseURL.path)
        try db.execute("""
        CREATE TRIGGER fail_revoke_delete BEFORE DELETE ON orders
        WHEN OLD.mode='work' BEGIN SELECT RAISE(ABORT, 'forced revoke save failure'); END
        """)

        let failedRevoke = await model.revokeReceipt(orderId: 1, kind: "尾款")
        XCTAssertFalse(failedRevoke)
        XCTAssertTrue(model.payments.isEmpty, "撤销已生效于内存，落盘失败不回滚")
        XCTAssertNotNil(model.storageAlert, "落盘失败必须留下可见的存储告警")
        let disk = try XCTUnwrap(store.loadSnapshot(mode: .work).snapshot)
        XCTAssertEqual(disk.content.payments.count, 1, "磁盘仍是撤销前的快照")

        try db.execute("DROP TRIGGER fail_revoke_delete")
        let retried = await model.save()
        XCTAssertTrue(retried)
        let reloaded = await loadedModel(store)
        XCTAssertTrue(reloaded.payments.isEmpty, "后续落盘要带走撤销结果")
    }

    @MainActor
    func testImportHonorsExplicitNotificationFlagAndOnlyPreservesWhenMissing() async {
        let model = await loadedModel(makeStore())
        XCTAssertTrue(model.data.notifyEnabled)
        let disabledImport = await model.replaceData(AppData(notifyEnabled: false))
        XCTAssertTrue(disabledImport)
        XCTAssertFalse(model.data.notifyEnabled)
        let preservedImport = await model.replaceData(AppData(notifyEnabled: true), keepNotifyEnabled: true)
        XCTAssertTrue(preservedImport)
        XCTAssertFalse(model.data.notifyEnabled)
    }

    @MainActor
    func testDeletingAnotherAccountKeepsAllFilterReachable() async throws {
        let store = makeStore()
        var orderA = SampleOrder.make(id: 1)
        orderA.accountId = 1
        var orderB = SampleOrder.make(id: 2)
        orderB.accountId = 2
        let data = AppData(orders: [orderA, orderB],
                           accounts: [Account(id: 1, name: "甲"), Account(id: 2, name: "乙")])
        try store.persist(Snapshot(content: SnapshotContent(data: data), revision: 1,
                                   savedAt: Format.isoString(), mode: DataSpace.work.rawValue), mode: .work)
        let model = await loadedModel(store)
        model.accountFilter = 1
        let deleted = await model.deleteAccount(2)
        XCTAssertTrue(deleted)
        XCTAssertEqual(model.accountFilter, 1)
        XCTAssertTrue(model.isMultiAccount, "只剩一个账号也必须保留切回全部的入口")
        XCTAssertNil(model.order(2)?.accountId)
    }

    @MainActor
    func testAssignOrdersOnlyMovesSelectedUnassignedOrders() async throws {
        let store = makeStore()
        let data = AppData(orders: [SampleOrder.make(id: 1), SampleOrder.make(id: 2), SampleOrder.make(id: 3)],
                           accounts: [Account(id: 1, name: "甲")])
        try store.persist(Snapshot(content: SnapshotContent(data: data), revision: 1,
                                   savedAt: Format.isoString(), mode: DataSpace.work.rawValue), mode: .work)
        let model = await loadedModel(store)

        let saved = await model.assignOrders(ids: [2, 3], to: 1)

        XCTAssertTrue(saved)
        XCTAssertNil(model.order(1)?.accountId, "没勾选的订单不能被改挂")
        XCTAssertEqual(model.order(2)?.accountId, 1)
        XCTAssertEqual(model.order(3)?.accountId, 1)

        let reloaded = await loadedModel(store)
        XCTAssertEqual(reloaded.order(2)?.accountId, 1, "改挂结果要落盘")
    }

    @MainActor
    private func modelWithOneOrder() async throws -> AppModel {
        let store = makeStore()
        let data = AppData(orders: [SampleOrder.make(id: 1)], accounts: [])
        try store.persist(Snapshot(content: SnapshotContent(data: data), revision: 1,
                                   savedAt: Format.isoString(), mode: DataSpace.work.rawValue), mode: .work)
        return await loadedModel(store)
    }

    /// 双击「提审」：第二下落在原地替换出来的「发副片」上，不能连跳两步。
    @MainActor
    func testRapidDoubleAdvanceDoesNotSkipAStep() async throws {
        let model = try await modelWithOneOrder()
        let order = try XCTUnwrap(model.order(1))

        let first = await model.advance(order, field: .submitted)
        let second = await model.advance(try XCTUnwrap(model.order(1)), field: .short)

        XCTAssertTrue(first)
        XCTAssertFalse(second, "双击保护窗口内的第二次推进要被忽略")
        XCTAssertNotNil(model.order(1)?.submittedAt)
        XCTAssertNil(model.order(1)?.shortAt, "不能因为双击就连跳两步")
    }

    /// 保护窗口只挡连击：过了窗口再推进下一步照常生效。
    @MainActor
    func testAdvanceWorksAgainAfterDebounceWindow() async throws {
        let previous = AppModel.advanceDebounce
        AppModel.advanceDebounce = 0
        defer { AppModel.advanceDebounce = previous }
        let model = try await modelWithOneOrder()
        let order = try XCTUnwrap(model.order(1))

        let first = await model.advance(order, field: .submitted)
        let second = await model.advance(order, field: .short)

        XCTAssertTrue(first)
        XCTAssertTrue(second)
        XCTAssertNotNil(model.order(1)?.submittedAt)
        XCTAssertNotNil(model.order(1)?.shortAt)
    }

    @MainActor
    func testRemindSubmissionRetriesWithoutAppendingAgain() async throws {
        let store = makeStore()
        let data = AppData(orders: [SampleOrder.make(id: 1)])
        try store.persist(Snapshot(content: SnapshotContent(data: data), revision: 1,
                                   savedAt: Format.isoString(), mode: "work"), mode: .work)
        let model = await loadedModel(store)
        let db = try SQLiteDatabase(path: store.databaseURL.path)
        try db.execute("""
        CREATE TRIGGER fail_remind_delete BEFORE DELETE ON orders
        WHEN OLD.mode='work' BEGIN SELECT RAISE(ABORT, 'forced save failure'); END
        """)
        let submission = RemindLogSubmission()

        for _ in 0..<2 {
            let saved = await submission.save(model: model, orderID: 1, note: "说月底统一结")
            XCTAssertFalse(saved)
            XCTAssertTrue(submission.hasSubmitted)
            XCTAssertEqual(model.order(1)?.remindEntries.count, 1)
            let disk = try XCTUnwrap(store.loadSnapshot(mode: .work).snapshot)
            XCTAssertEqual(disk.content.orders[0].remindEntries.count, 0)
        }

        try db.execute("DROP TRIGGER fail_remind_delete")
        let saved = await submission.save(model: model, orderID: 1, note: "说月底统一结")
        XCTAssertTrue(saved)
        XCTAssertNil(model.storageAlert)
        let disk = try XCTUnwrap(store.loadSnapshot(mode: .work).snapshot)
        XCTAssertEqual(disk.content.orders[0].remindEntries.count, 1)
        XCTAssertEqual(disk.content.orders[0].remindEntries[0].note, "说月底统一结")

        let nextSubmission = RemindLogSubmission()
        let nextSaved = await nextSubmission.save(model: model, orderID: 1, note: "说月底统一结")
        XCTAssertTrue(nextSaved)
        let nextDisk = try XCTUnwrap(store.loadSnapshot(mode: .work).snapshot)
        XCTAssertEqual(nextDisk.content.orders[0].remindEntries.count, 2,
                       "另一次主动跟进即使备注相同，也应允许记录")
    }

    @MainActor
    func testRemindSubmissionRetryOnlyEvictsOneEntryAtCapacity() async throws {
        let store = makeStore()
        var order = SampleOrder.make(id: 1)
        let original = (0..<50).map { RemindEntry(at: "2026-12-01T10:00", note: "原记录-\($0)") }
        order.remindLog = original
        try store.persist(Snapshot(content: SnapshotContent(data: AppData(orders: [order])), revision: 1,
                                   savedAt: Format.isoString(), mode: "work"), mode: .work)
        let model = await loadedModel(store)
        let db = try SQLiteDatabase(path: store.databaseURL.path)
        try db.execute("""
        CREATE TRIGGER fail_remind_delete BEFORE DELETE ON orders
        WHEN OLD.mode='work' BEGIN SELECT RAISE(ABORT, 'forced save failure'); END
        """)
        let submission = RemindLogSubmission()

        for _ in 0..<2 {
            let saved = await submission.save(model: model, orderID: 1, note: "这次跟进")
            XCTAssertFalse(saved)
            let entries = try XCTUnwrap(model.order(1)).remindEntries
            XCTAssertEqual(entries.count, 50)
            XCTAssertEqual(Array(entries.dropLast()), Array(original.dropFirst()))
        }
        let beforeRetry = try XCTUnwrap(store.loadSnapshot(mode: .work).snapshot)
        XCTAssertEqual(beforeRetry.content.orders[0].remindEntries, original)

        try db.execute("DROP TRIGGER fail_remind_delete")
        let saved = await submission.save(model: model, orderID: 1, note: "这次跟进")
        XCTAssertTrue(saved)
        let disk = try XCTUnwrap(store.loadSnapshot(mode: .work).snapshot)
        let entries = disk.content.orders[0].remindEntries
        XCTAssertEqual(entries.count, 50)
        XCTAssertEqual(Array(entries.dropLast()), Array(original.dropFirst()))
        XCTAssertEqual(entries.last?.note, "这次跟进")
    }

    /// 落盘失败时每个写接口都要返回 false（界面据此不弹成功提示），并把原因挂到横幅上。
    @MainActor
    func testWritesReportFailureWhenDiskSaveFails() async throws {
        let previous = AppModel.advanceDebounce
        AppModel.advanceDebounce = 0
        defer { AppModel.advanceDebounce = previous }
        let store = makeStore()
        let data = AppData(orders: [SampleOrder.make(id: 1), SampleOrder.make(id: 2)], accounts: [])
        try store.persist(Snapshot(content: SnapshotContent(data: data), revision: 1,
                                   savedAt: Format.isoString(), mode: DataSpace.work.rawValue), mode: .work)
        let model = await loadedModel(store)
        let db = try SQLiteDatabase(path: store.databaseURL.path)
        try db.execute("""
        CREATE TRIGGER fail_work_delete BEFORE DELETE ON orders
        WHEN OLD.mode='work' BEGIN SELECT RAISE(ABORT, 'forced save failure'); END
        """)

        let order = try XCTUnwrap(model.order(1))
        var results: [(String, Bool)] = []
        results.append(("advance", await model.advance(order, field: .short)))
        results.append(("setPublishedAt", await model.setPublishedAt(orderId: 1, value: Logic.nowString())))
        results.append(("setReviewResult", await model.setReviewResult(orderId: 1, value: "pass")))
        results.append(("setRemind", await model.setRemind(orderId: 1, days: 3)))
        results.append(("clearRemind", await model.clearRemind(orderId: 1)))
        results.append(("toggleReceipt", await model.toggleReceipt(orderId: 1, kind: "定金")))
        results.append(("addRemindEntry", await model.addRemindEntry(orderId: 1, note: "催了一次")))
        results.append(("deleteOrder", await model.deleteOrder(2)))

        for (name, saved) in results {
            XCTAssertFalse(saved, "落盘失败时 \(name) 应返回 false")
        }
        XCTAssertNotNil(model.storageAlert, "落盘失败要把原因挂到横幅上")

        try db.execute("DROP TRIGGER fail_work_delete")
        let retried = await model.addRemindEntry(orderId: 1, note: "又催了一次")
        XCTAssertTrue(retried, "故障排除后应恢复为成功")
        XCTAssertNil(model.storageAlert, "保存成功后横幅应消失")
    }

    /// 全新安装还没有任何数据空间记录时，必须先让用户明确选一次空间。
    @MainActor
    func testFreshInstallRequiresInitialDataSpaceChoice() async {
        let store = makeStore()
        let model = AppModel(store: store)
        await model.load()

        XCTAssertTrue(model.needsDataSpaceChoice)
        XCTAssertEqual(model.mode, .demo, "未选择前沿用旧版的演示种子预览")

        let completed = await model.completeInitialSpaceChoice(.work)
        XCTAssertTrue(completed)
        XCTAssertFalse(model.needsDataSpaceChoice)
        XCTAssertEqual(model.mode, .work)
        XCTAssertEqual(store.rememberedMode(), .work)
        XCTAssertTrue(model.orders.isEmpty)
    }

    /// 跨日/回前台时，“今天”要翻篇，原来选中的今天也要跟着进入新一天。
    @MainActor
    func testDayRolloverMovesSelectedTodayAndCalendarMonth() async throws {
        let model = await loadedModel(makeStore())
        let calendar = Format.businessCalendar
        let target = try XCTUnwrap(calendar.date(byAdding: .month, value: 2, to: Date()))
        let targetDay = Format.dayString(target)

        model.selectedDay = model.today
        model.tripMonth = Date()
        model.refreshDayContext(now: target)

        XCTAssertEqual(model.today, targetDay)
        XCTAssertEqual(model.selectedDay, targetDay)
        let shown = calendar.dateComponents([.year, .month], from: model.tripMonth)
        let wanted = calendar.dateComponents([.year, .month], from: target)
        XCTAssertEqual(shown.year, wanted.year)
        XCTAssertEqual(shown.month, wanted.month)
    }

    /// 同单同分钟同额的两笔收款 id 相同，删除一笔时不能把另一笔一起删掉。
    @MainActor
    func testDeletingOneDuplicatePaymentOnlyRemovesThatRow() async throws {
        let model = await loadedModel(makeStore())
        let order = SampleOrder.make(id: 1, store: "分次收款", price: 1000, deposit: 0)
        let savedOrder = await model.saveOrder(order)
        XCTAssertTrue(savedOrder)
        let payment = Payment(oid: 1, kind: "尾款", amount: 300,
                              at: Format.localString(Date()), method: "微信", note: nil)
        let first = await model.addPayment(payment)
        let second = await model.addPayment(payment)
        XCTAssertTrue(first)
        XCTAssertTrue(second)
        XCTAssertEqual(model.payments.count, 2)

        let deleted = await model.deletePayment(payment)
        XCTAssertTrue(deleted)
        XCTAssertEqual(model.payments.count, 1)
        XCTAssertEqual(model.payments.first, payment)
    }

    /// 到账时间不能是未来：否则 App 内会先显示“已结清”，但统计窗口里又找不到这笔收款。
    @MainActor
    func testPaymentSubmissionRejectsFuturePaidAt() async throws {
        let store = makeStore()
        let order = SampleOrder.make(id: 1, price: 1000, deposit: 200)
        try store.persist(Snapshot(content: SnapshotContent(data: AppData(orders: [order])), revision: 1,
                                   savedAt: Format.isoString(), mode: "work"), mode: .work)
        let model = await loadedModel(store)
        let submission = PaymentSubmission()
        let future = Date().addingTimeInterval(3600)

        let saved = await submission.save(model: model, order: order, kind: "定金",
                                          amountText: "100", paidAt: future,
                                          method: "微信", note: "")

        XCTAssertFalse(saved)
        XCTAssertEqual(submission.errorText, "到账时间不能晚于现在")
        XCTAssertNil(submission.submittedPayment)
        XCTAssertTrue(model.payments.isEmpty)
    }
}
