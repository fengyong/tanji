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

    private func notification(id: Int) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "旧提醒"
        let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 9, minute: 0), repeats: false)
        return UNNotificationRequest(identifier: "tanji.\(id)", content: content, trigger: trigger)
    }
}
