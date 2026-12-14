import XCTest
import UserNotifications
@testable import TanjiNative

final class TestNotificationCenter: NotificationManaging, @unchecked Sendable {
    var status: NotificationAuthorization = .authorized
    var requests: [String: UNNotificationRequest] = [:]
    var removed: [String] = []
    var authorizationRequests = 0

    func authorizationStatus() async -> NotificationAuthorization { status }

    func requestAuthorization() async throws -> Bool {
        authorizationRequests += 1
        return true
    }

    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        Array(requests.values)
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        removed.append(contentsOf: identifiers)
        for id in identifiers { requests.removeValue(forKey: id) }
    }

    func add(_ request: UNNotificationRequest) async throws {
        requests[request.identifier] = request
    }
}

final class NotificationTests: XCTestCase {
    private var center: TestNotificationCenter!
    private var originalCenter: (any NotificationManaging)!

    override func setUp() {
        super.setUp()
        center = TestNotificationCenter()
        originalCenter = Notifications.center
        Notifications.center = center
    }

    override func tearDown() {
        Notifications.center = originalCenter
        center = nil
        originalCenter = nil
        super.tearDown()
    }

    @MainActor
    func testReconcileBuildsAllReminderTypesAndDropsStaleRequests() async {
        center.requests["tanji.300099"] = notification(id: 300099)
        let order = SampleOrder.make(
            id: 1,
            store: "提醒探针",
            appt: Format.dayOffset(-20) + "T10:00",
            shotAt: Format.localString(Date().addingTimeInterval(-3600)),
            submittedAt: nil,
            remindAt: Format.localOffset(1, hourMinute: "09:00")
        )

        await Notifications.reconcile(
            orders: [
                order,
                SampleOrder.make(id: 2, store: "逾期探针",
                                 appt: Format.dayOffset(-20) + "T11:00",
                                 shotAt: Format.dayOffset(-20) + "T11:00")
            ],
            payments: [], threshold: 7, notifyEnabled: true, mode: .work
        )

        XCTAssertTrue(center.removed.contains("tanji.300099"))
        XCTAssertNotNil(center.requests["tanji.1"])
        XCTAssertNotNil(center.requests["tanji.100001"])
        XCTAssertNotNil(center.requests["tanji.300001"])
        XCTAssertEqual(center.requests["tanji.300001"]?.content.title, "探记 · 出片提醒")
    }

    @MainActor
    func testPaidAndDeliveredOrderLeavesNoPendingReminder() async {
        let order = SampleOrder.make(
            id: 2,
            appt: Format.dayOffset(-20) + "T10:00",
            shotAt: Format.localString(Date().addingTimeInterval(-3600)),
            shortAt: Format.localString(Date()),
            longAt: Format.localString(Date()),
            finalPaidAt: Format.localString(Date()),
            remindAt: Format.localOffset(1, hourMinute: "09:00")
        )
        center.requests["tanji.1"] = notification(id: 1)
        center.requests["tanji.100002"] = notification(id: 100002)
        center.requests["tanji.300002"] = notification(id: 300002)

        await Notifications.reconcile(orders: [order], payments: [], threshold: 7,
                                      notifyEnabled: true, mode: .work)

        XCTAssertTrue(center.requests.isEmpty)
    }

    @MainActor
    func testDisablingDailySummaryKeepsExplicitSnooze() async {
        let order = SampleOrder.make(id: 3, appt: Format.dayOffset(-20) + "T10:00",
                                     remindAt: Format.localOffset(1, hourMinute: "09:00"))
        await Notifications.reconcile(orders: [order], payments: [], threshold: 7,
                                      notifyEnabled: false, mode: .work)
        XCTAssertNil(center.requests["tanji.1"])
        XCTAssertNotNil(center.requests["tanji.100003"])
    }

    @MainActor
    func testDemoModeOnlyClearsItsOwnLegacyRequests() async {
        center.requests["tanji.500001"] = notification(id: 500001)
        center.requests["tanji.1"] = notification(id: 1)
        await Notifications.reconcile(orders: [SampleOrder.make()], payments: [], threshold: 7,
                                      notifyEnabled: true, mode: .demo)
        XCTAssertNil(center.requests["tanji.500001"])
        XCTAssertNotNil(center.requests["tanji.1"])
        XCTAssertEqual(center.authorizationRequests, 0)
    }

    /// 每日重复通知不能写死当天条数/最长天数，否则几天不打开 App 就会显示过期数字。
    @MainActor
    func testDailyReminderBodyStaysTrueWithoutReopeningTheApp() async {
        let overdue = SampleOrder.make(id: 2, store: "逾期探针",
                                       appt: Format.dayOffset(-30) + "T10:00",
                                       shotAt: Format.dayOffset(-30) + "T10:00")
        await Notifications.reconcile(orders: [overdue], payments: [],
                                      threshold: 7, notifyEnabled: true, mode: .work)

        let request = center.requests["tanji.1"]
        XCTAssertNotNil(request)
        XCTAssertEqual(request?.content.body, "有尾款已到催收阈值，打开探记查看催收清单并安排一次跟进")
        XCTAssertFalse((request?.content.body ?? "").contains("笔尾款已逾期"))
    }

    /// 单次催收备忘的正文要带可读日期，不能只剩 "2026-"。
    @MainActor
    func testExplicitSnoozeBodyContainsFormattedReminderDate() async throws {
        let remindAt = Format.localOffset(2, hourMinute: "09:00")
        let order = SampleOrder.make(id: 1, store: "提醒探针", remindAt: remindAt)
        await Notifications.reconcile(orders: [order], payments: [],
                                      threshold: 7, notifyEnabled: true, mode: .work)

        let request = try XCTUnwrap(center.requests["tanji.100001"])
        XCTAssertTrue(request.content.body.contains("（\(Format.fmtD(remindAt)) 的提醒）"))
        XCTAssertFalse(request.content.body.contains("（20"))
    }

    private func notification(id: Int) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "旧提醒"
        let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 9, minute: 0), repeats: false)
        return UNNotificationRequest(identifier: "tanji.\(id)", content: content, trigger: trigger)
    }
}
