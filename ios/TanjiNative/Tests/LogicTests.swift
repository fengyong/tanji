import XCTest
@testable import TanjiNative

/// 业务规则规格测试。
///
/// 对应 Web 版 `tests/logic.test.cjs`：那里是产品口径的可执行说明书，
/// 这里的 Swift 实现对不上就是实现错了。
final class LogicTests: XCTestCase {

    // MARK: - 工作线

    func testDeliveredAll() {
        XCTAssertFalse(Logic.deliveredAll(SampleOrder.make(longAt: "x")), "只发正片、要副片 → 未出齐")
        XCTAssertTrue(Logic.deliveredAll(SampleOrder.make(shortAt: "y", longAt: "x")), "两片都发 → 出齐")
        XCTAssertTrue(Logic.deliveredAll(SampleOrder.make(longAt: "x", deliverSub: false)), "只要正片 → 发正片即出齐")
        XCTAssertTrue(Logic.deliveredAll(SampleOrder.make(shortAt: "y", deliverMain: false)), "只要副片 → 发副片即出齐")
        XCTAssertTrue(Logic.deliveredAll(SampleOrder.make(deliverMain: false, deliverSub: false)), "两片都不要求 → 视为出齐")
    }

    func testWorkStates() {
        XCTAssertEqual(Logic.workOf(SampleOrder.make(shotAt: nil)), "待拍摄")
        XCTAssertEqual(Logic.workOf(SampleOrder.make(submittedAt: nil)), "后期中")
        XCTAssertEqual(Logic.workOf(SampleOrder.make(shortAt: "y")), "发片中")
        XCTAssertEqual(Logic.workOf(SampleOrder.make(shortAt: "y", longAt: "x")), "已交付")
        XCTAssertEqual(Logic.workOf(SampleOrder.make(shortAt: "y", deliverMain: false)), "已交付", "只要求副片时发完即已交付")
    }

    /// 切页热路径会反复解析同一批日期串 / 格式化同一批金额；缓存和复用格式化器不能改变结果。
    func testCachedDateParsingAndMoneyFormattingStayStable() {
        XCTAssertEqual(Format.parseLocal("2026-11-01T11:00"), Format.parseLocal("2026-11-01T11:00"))
        XCTAssertEqual(Format.parseDay("2026-11-01"), Format.parseDay("2026-11-01"))
        XCTAssertNil(Format.parseLocal("2026-11-01T25:00"), "非法时间不能被缓存成有效日期")
        XCTAssertEqual(Format.moneyText(1234.5), "1,234.5")
        XCTAssertEqual(Format.moneyText(1000), "1,000")
        XCTAssertEqual(Format.moneyText(12.34), "12.34")
    }

    func testDeliverLate() {
        let shot = Format.parseLocal("2026-11-01T11:00")!
        XCTAssertFalse(Logic.deliverLate(SampleOrder.make(), now: shot.addingTimeInterval(23 * 3600)))
        XCTAssertTrue(Logic.deliverLate(SampleOrder.make(), now: shot.addingTimeInterval(24 * 3600)))
        XCTAssertFalse(Logic.deliverLate(SampleOrder.make(shortAt: "y", longAt: "x"),
                                         now: shot.addingTimeInterval(48 * 3600)), "已出齐不再提醒")
    }

    // MARK: - 资金线

    func testPayStates() {
        XCTAssertEqual(Logic.payOf(SampleOrder.make(depositPaidAt: nil), payments: []), "待定金")
        XCTAssertEqual(Logic.payOf(SampleOrder.make(depositPaidAt: "2026-11-01T10:00"), payments: []), "待尾款")
        XCTAssertEqual(Logic.payOf(SampleOrder.make(depositPaidAt: "2026-11-01T10:00",
                                                    finalPaidAt: "2026-11-02T10:00"), payments: []), "已结清")
        XCTAssertEqual(Logic.payOf(SampleOrder.make(depositPaidAt: "2026-11-01T10:00",
                                                    settleVia: "douyin"), payments: []), "平台结算")
        XCTAssertEqual(Logic.payOf(SampleOrder.make(), payments: [Payment(oid: 1, kind: "定金", amount: 200,
                                                                         at: "2026-11-01T10:00", method: "微信", note: nil)]),
                       "待尾款", "有定金流水 → 待尾款")
        XCTAssertEqual(Logic.owedOf(SampleOrder.make(), payments: []), 1000, "未收任何款 → 欠全款")
        XCTAssertEqual(Logic.owedOf(SampleOrder.make(depositPaidAt: "2026-11-01T10:00"), payments: []), 800,
                       "收定金后仍欠尾款 800")
    }

    func testPartialPaymentsReduceRemainingAmount() {
        let order = SampleOrder.make(price: 1000, deposit: 200, depositPaidAt: "2026-11-01T10:00")
        let payments = [Payment(oid: 1, kind: "定金", amount: 200, at: "2026-11-01T10:00", method: "微信", note: nil),
                        Payment(oid: 1, kind: "尾款", amount: 300, at: "2026-11-02T10:00", method: "微信", note: nil)]
        XCTAssertEqual(Logic.unDep(order, payments: payments), 0)
        XCTAssertEqual(Logic.unFin(order, payments: payments), 500)
        XCTAssertEqual(Logic.owedOf(order, payments: payments), 500)
        XCTAssertEqual(Logic.payOf(order, payments: payments), "待尾款")
        XCTAssertFalse(Logic.hasReceipt(order, kind: "尾款", payments: payments))

        let completed = payments + [Payment(oid: 1, kind: "尾款", amount: 500, at: "2026-11-03T10:00", method: "微信", note: nil)]
        XCTAssertEqual(Logic.unFin(order, payments: completed), 0)
        XCTAssertEqual(Logic.payOf(order, payments: completed), "已结清")
        XCTAssertTrue(Logic.hasReceipt(order, kind: "尾款", payments: completed))

        let staleMarker = SampleOrder.make(price: 1000, deposit: 200, depositPaidAt: "2026-11-01T10:00",
                                           finalPaidAt: "2026-11-02T10:00")
        XCTAssertFalse(Logic.hasReceipt(staleMarker, kind: "尾款", payments: payments), "部分流水优先于旧的已收标记")
        XCTAssertEqual(Logic.unFin(staleMarker, payments: payments), 500)
    }

    /// 「留下过收款痕迹」与「整期收齐」的差别：部分收款也要能撤销。
    func testHasAnyReceiptOfKind() {
        let partial = [Payment(oid: 1, kind: "尾款", amount: 300, at: "2026-11-02T10:00", method: "微信", note: nil)]
        let order = SampleOrder.make(price: 1000, deposit: 200, depositPaidAt: "2026-11-01T10:00")
        XCTAssertFalse(Logic.hasReceipt(order, kind: "尾款", payments: partial), "只收 300 → 尾款未收齐")
        XCTAssertTrue(Logic.hasAnyReceiptOfKind(order, kind: "尾款", payments: partial), "有部分流水 → 有痕迹")
        XCTAssertFalse(Logic.hasAnyReceiptOfKind(order, kind: "尾款", payments: []), "没流水也没标记 → 无痕迹")
        XCTAssertTrue(Logic.hasAnyReceiptOfKind(order, kind: "定金", payments: []), "旧的已收标记算痕迹")
        XCTAssertTrue(Logic.hasAnyReceiptOfKind(order, kind: "定金",
                                                payments: [Payment(oid: 1, kind: "deposit", amount: 200, at: "2026-11-01T10:00",
                                                                   method: "微信", note: nil)]), "英文 kind 的旧流水也算痕迹")
        XCTAssertFalse(Logic.hasAnyReceiptOfKind(order, kind: "订金", payments: partial), "不认识的类型没有痕迹")
    }

    func testOverdue() {        let today = Format.parseLocal("2026-11-10T09:00")!
        XCTAssertEqual(Logic.overdueDays(SampleOrder.make(), payments: [], today: today), 9)
        XCTAssertEqual(Logic.overdueDays(SampleOrder.make(settleVia: "douyin"), payments: [], today: today), 0,
                       "平台结算不逾期")
        XCTAssertEqual(Logic.overdueDays(SampleOrder.make(depositPaidAt: "a", finalPaidAt: "b"), payments: [], today: today), 0,
                       "已结清不逾期")
        XCTAssertEqual(Logic.overdueDays(SampleOrder.make(shotAt: nil), payments: [], today: today), 0, "未拍摄不计逾期")
        XCTAssertFalse(Logic.isOver(SampleOrder.make(), payments: [], threshold: 15, today: today))
        XCTAssertTrue(Logic.isOver(SampleOrder.make(), payments: [], threshold: 9, today: today))
    }

    // MARK: - 排期重叠

    func testApptOverlap() {
        let orders = [SampleOrder.make(id: 2, appt: "2026-11-01T12:00"),
                      SampleOrder.make(id: 3, appt: "2026-11-01T13:00")]
        let at120 = Logic.apptOverlap(orders: orders, date: "2026-11-01", time: "10:00", excludeId: 1)
        XCTAssertEqual(at120.same.count, 2, "同日排期都算 same")
        XCTAssertEqual(at120.overlap.count, 1, "差 120 分钟算重叠，差 180 分钟不算")
        XCTAssertEqual(Logic.apptOverlap(orders: orders, date: "2026-11-01", time: "10:00", excludeId: 2).overlap.count, 0,
                       "排除自己后不与 12:00 重叠")
        XCTAssertEqual(Logic.apptOverlap(orders: orders, date: "", time: "10:00", excludeId: 1).same.count, 0, "无日期返回空")
    }

    // MARK: - 统计

    func testStatsWindow() {
        let now = Format.parseLocal("2026-11-22T12:00")!
        let orders = [SampleOrder.make(id: 1, price: 1000, appt: "2026-11-20T10:00",
                                       shortAt: "2026-11-20T18:00", longAt: "2026-11-20T18:00"),
                      SampleOrder.make(id: 2, price: 500, appt: "2026-10-25T10:00"),
                      SampleOrder.make(id: 3, price: 300, appt: "2026-09-01T10:00")]
        let payments = [Payment(oid: 1, kind: "定金", amount: 200, at: "2026-11-21T10:00", method: "微信", note: nil)]
        let month = Logic.statsFor(orders: orders, payments: payments, period: "M", list: nil, now: now)
        XCTAssertEqual(month.deals.count, 1, "本月只含 11 月的单")
        XCTAssertEqual(month.dealSum, 1000, "成交额按报价求和")
        XCTAssertEqual(month.paidSum, 200, "实收按流水求和")
        XCTAssertEqual(month.done.count, 1, "已交付计入")
        let d30 = Logic.statsFor(orders: orders, payments: payments, period: "30", list: nil, now: now)
        XCTAssertEqual(d30.deals.count, 2, "近 30 天含 10-25 的单")
        XCTAssertEqual(d30.dealSum, 1500, "窗口变大后成交额同步")
        XCTAssertEqual(Logic.statsFor(orders: orders, payments: payments, period: "7", list: nil, now: now).deals.count,
                       1, "近 7 天只含 11-20")
    }

    func testStatsOnlySubFilmCounts() {
        let now = Format.parseLocal("2026-11-22T12:00")!
        let subOnly = SampleOrder.make(id: 1, price: 1000, deposit: 0, appt: "2026-11-20T10:00",
                                       shotAt: "2026-11-20T11:00", submittedAt: "2026-11-20T12:00",
                                       shortAt: "2026-11-20T18:00", longAt: nil,
                                       deliverMain: false, deliverSub: true)
        XCTAssertEqual(Logic.workOf(subOnly), "已交付")
        let month = Logic.statsFor(orders: [subOnly], payments: [], period: "M", list: nil, now: now)
        XCTAssertEqual(month.done.count, 1, "统计页「已交付完结」不能漏计单副片订单")
        XCTAssertEqual(Logic.lastDeliveredAt(subOnly), "2026-11-20T18:00")
        let both = SampleOrder.make(shortAt: "2026-11-18T18:00", longAt: "2026-11-20T18:00")
        XCTAssertEqual(Logic.lastDeliveredAt(both), "2026-11-20T18:00")
    }

    // MARK: - 催收跟进

    func testRemindLog() {
        XCTAssertEqual(Logic.remindCount(SampleOrder.make()), 0, "没记过就是 0 次")
        XCTAssertNil(Logic.lastRemind(SampleOrder.make()))
        let log = [RemindEntry(at: "2026-11-10T10:00", note: "说这周给"),
                   RemindEntry(at: "2026-11-18T18:30", note: "财务走流程")]
        let tracked = SampleOrder.make(remindLog: log)
        XCTAssertEqual(Logic.remindCount(tracked), 2)
        XCTAssertEqual(Logic.lastRemind(tracked), log[1], "最近一次取数组末尾")
        XCTAssertEqual(Logic.remindCount(SampleOrder.make(remindLog: nil)), 0, "非数组按没记过处理")
    }

    // MARK: - 平台单预计到账

    func testExpectOverdue() {
        let today = Format.parseLocal("2026-11-22T09:00")!
        let douyin = SampleOrder.make(depositPaidAt: "2026-11-01T10:00", settleVia: "douyin",
                                      expectPayAt: "2026-11-15T10:00")
        XCTAssertEqual(Logic.expectOverdue(douyin, payments: [], today: today), 7)
        XCTAssertEqual(Logic.expectOverdue(SampleOrder.make(depositPaidAt: "2026-11-01T10:00", settleVia: "douyin",
                                                            expectPayAt: "2026-11-30T10:00"), payments: [], today: today),
                       0, "还没到日子不算超期")
        XCTAssertEqual(Logic.expectOverdue(SampleOrder.make(depositPaidAt: "2026-11-01T10:00", finalPaidAt: "2026-11-20T10:00",
                                                            settleVia: "douyin",
                                                            expectPayAt: "2026-11-15T10:00"), payments: [], today: today),
                       0, "已收款就不再提醒")
        XCTAssertEqual(Logic.expectOverdue(SampleOrder.make(depositPaidAt: "2026-11-01T10:00", settleVia: "douyin",
                                                            expectPayAt: nil), payments: [], today: today),
                       0, "没填到账日不提示")
        XCTAssertEqual(Logic.expectOverdue(SampleOrder.make(depositPaidAt: "2026-11-01T10:00", settleVia: "private",
                                                            expectPayAt: "2026-11-15T10:00"), payments: [], today: today),
                       0, "私收单带预计到账日不应算超期")
    }

    // MARK: - 未来 N 天

    func testUpcomingByDay() {
        let orders = [SampleOrder.make(id: 1, price: 1000, appt: "2026-11-22T10:00"),
                      SampleOrder.make(id: 2, price: 800, appt: "2026-11-22T15:00"),
                      SampleOrder.make(id: 3, price: 600, appt: "2026-11-25T09:00"),
                      SampleOrder.make(id: 4, price: 900, appt: "2026-12-01T09:00")]
        let week = Logic.upcomingByDay(orders: orders, fromISO: "2026-11-22", days: 7)
        XCTAssertEqual(week.count, 7, "含起点当天共 7 格")
        XCTAssertEqual(week[0].day, "2026-11-22")
        XCTAssertEqual(week[0].count, 2)
        XCTAssertEqual(week[0].sum, 1800, "当天两单合计")
        XCTAssertEqual(week[3].count, 1, "11-25 在窗口内")
        XCTAssertEqual(week[6].count, 0, "12-01 不在 7 天窗口内")
        XCTAssertEqual(Logic.upcomingByDay(orders: orders, fromISO: "不是日期", days: 7).count, 0, "起点非法返回空")
    }

    // MARK: - 金额

    func testMoney() {
        XCTAssertEqual(Logic.moneyCents(1000), 100_000)
        XCTAssertEqual(Logic.moneyCents(12.34), 1234)
        XCTAssertEqual(Logic.moneyCents(12.3), 1230)
        XCTAssertNil(Logic.moneyCents(-1), "负数拒绝")
        XCTAssertNil(Logic.moneyCents(nil))
        XCTAssertNil(Logic.orderMoney(SampleOrder.make(price: 1000, deposit: 2000)), "定金大于报价不合法")
        let money = Logic.orderMoney(SampleOrder.make(price: 1000, deposit: 200))
        XCTAssertEqual(money?.price, 100_000)
        XCTAssertEqual(money?.deposit, 20_000)
        XCTAssertEqual(money?.final, 80_000)
    }

    func testMoneyRejectsCentsBeyondInt64() {
        XCTAssertNil(Logic.moneyCents(Double(Int64.max) / 100), "边界值不能被 Double 舍入成 Int64 溢出值")
        XCTAssertNil(Logic.moneyCents(Double.greatestFiniteMagnitude))
        XCTAssertFalse(Logic.isMoneyAmount(Double(Int64.max) / 100))
        XCTAssertTrue(Logic.isMoneyAmount(12.34))
        XCTAssertFalse(Logic.isMoneyAmount(12.345))
    }

    // MARK: - 时间串校验

    func testValidDateTime() {
        XCTAssertTrue(Logic.validDateTime("2026-11-01T10:00"))
        XCTAssertTrue(Logic.validDateTime("2026-11-01T10:00:59"))
        XCTAssertTrue(Logic.validDateTime("2026-11-01T10:00:59.123"))
        XCTAssertFalse(Logic.validDateTime("2026-11-01T10:00junk"), "后缀必须完整匹配，不能只读前 16 字符")
        XCTAssertFalse(Logic.validDateTime("2026-11-01T10:00:60"), "闰秒不接受")
        XCTAssertFalse(Logic.validDateTime("2026-11-01T10:00:00.1234"), "毫秒最多三位")
        XCTAssertFalse(Logic.validDateTime(" 2026-11-01T10:00"))
        XCTAssertFalse(Logic.validDateTime("2026-02-30T10:00"), "非法日期要挡掉")
        XCTAssertFalse(Logic.validDateTime("2026-11-01"))
        XCTAssertFalse(Logic.validDateTime(""))
        XCTAssertFalse(Logic.validDateTime(nil))
    }

    // MARK: - 联系方式里的电话

    func testPhoneNumbersInContact() {
        XCTAssertEqual(Format.phoneNumbers(in: "张店长 138-0000-6678"), ["138-0000-6678"])
        XCTAssertEqual(Format.phoneNumbers(in: "0755-1234 5678"), ["0755-1234 5678"])
        XCTAssertEqual(Format.phoneNumbers(in: "13800006678 / 13900001111"), ["13800006678", "13900001111"])
        XCTAssertEqual(Format.phoneNumbers(in: "+86 138 0000 6678"), ["+86 138 0000 6678"])
        XCTAssertEqual(Format.phoneNumbers(in: "王店长"), [])
        XCTAssertEqual(Format.phoneNumbers(in: "138****2043"), [], "打码的演示号码不能拨")
        XCTAssertEqual(Format.phoneNumbers(in: "A13800006678"), [], "紧挨字母的是编号，不是电话")
        XCTAssertEqual(Format.phoneNumbers(in: "12-07"), [], "太短的不是电话")
        XCTAssertEqual(Format.dialURL(for: "138-0000 6678")?.absoluteString, "tel:13800006678")
    }

    // MARK: - 勋章门槛

    func testMedalRulesDefaults() {
        // 默认门槛与混合版 DEFAULT_MEDAL_RULES 一致，两版备份才能互导。
        XCTAssertEqual(MedalRules.standard.busyOrders, 3)
        XCTAssertEqual(MedalRules.standard.salesAmount, 1000)
        XCTAssertEqual(MedalRules.standard.hotOrders, 5)
        XCTAssertEqual(MedalRules.standard.aceAmount, 2500)
    }

    func testDayBadgeUsesConfiguredRules() {
        // 同一天只给最高一档。
        XCTAssertEqual(Logic.dayBadge(count: 3, sum: 0, rules: .standard)?.title, "忙碌日")
        XCTAssertEqual(Logic.dayBadge(count: 0, sum: 1000, rules: .standard)?.title, "千元日")
        XCTAssertEqual(Logic.dayBadge(count: 5, sum: 0, rules: .standard)?.title, "爆单")
        XCTAssertEqual(Logic.dayBadge(count: 0, sum: 2500, rules: .standard)?.title, "王牌日")
        XCTAssertNil(Logic.dayBadge(count: 2, sum: 999, rules: .standard))

        // 改门槛后历史日期立即按新门槛重判。
        let strict = MedalRules(busyOrders: 1, salesAmount: 100, hotOrders: 2, aceAmount: 200)
        XCTAssertEqual(Logic.dayBadge(count: 1, sum: 0, rules: strict)?.title, "忙碌日")
        XCTAssertNil(Logic.dayBadge(count: 1, sum: 0, rules: .standard), "旧门槛下单单一单不成勋章")
    }

    func testMedalRulesValidation() {
        // 爆单必须严于忙碌。
        XCTAssertThrowsError(try Logic.validateMedalRules(
            MedalRules(busyOrders: 5, salesAmount: 1000, hotOrders: 5, aceAmount: 2500)
        ))
        // 王牌不得低于千元。
        XCTAssertThrowsError(try Logic.validateMedalRules(
            MedalRules(busyOrders: 3, salesAmount: 3000, hotOrders: 5, aceAmount: 2500)
        ))
        // 单数至少 1。
        XCTAssertThrowsError(try Logic.validateMedalRules(
            MedalRules(busyOrders: 0, salesAmount: 1000, hotOrders: 5, aceAmount: 2500)
        ))
        // 金额必须大于 0。
        XCTAssertThrowsError(try Logic.validateMedalRules(
            MedalRules(busyOrders: 3, salesAmount: 0, hotOrders: 5, aceAmount: 2500)
        ))
        // 金额最多两位小数。
        XCTAssertThrowsError(try Logic.validateMedalRules(
            MedalRules(busyOrders: 3, salesAmount: 1000.123, hotOrders: 5, aceAmount: 2500)
        ))
        XCTAssertNoThrow(try Logic.validateMedalRules(.standard))
    }

    // MARK: - 账号对外等级

    func testAccountLevelFallback() {
        // 旧数据没有等级字段时按 Lv.5 兜底。
        let legacy = Account(id: 1, name: "小满")
        XCTAssertEqual(legacy.levelTitle, "Lv.5")
        // 非法等级同样回落，不让脏数据冒到界面上。
        let broken = Account(id: 1, name: "小满", level: "Lv.9")
        XCTAssertEqual(broken.levelTitle, "Lv.5")
        XCTAssertEqual(Account(id: 1, name: "小满", level: "Lv.6").levelTitle, "Lv.6")
        XCTAssertEqual(AccountLevel.titles, ["Lv.5", "Lv.6", "Lv.7"])
    }
}
