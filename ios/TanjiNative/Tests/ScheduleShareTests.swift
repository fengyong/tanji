import XCTest
@testable import TanjiNative

/// 行程分享图：画出来是一张固定宽度、高度随当天单数增长的图，只取当天的单。
final class ScheduleShareTests: XCTestCase {
    @MainActor
    func testImageHasFixedWidthAndOnlyCoversThatDay() throws {
        let orders = [
            SampleOrder.make(id: 1, store: "乙店", appt: "2026-12-12T14:00"),
            SampleOrder.make(id: 2, store: "甲店", appt: "2026-12-12T09:30"),
            SampleOrder.make(id: 3, store: "别的一天", appt: "2026-12-13T10:00")
        ]
        XCTAssertEqual(ScheduleShareCard.orders(onDay: "2026-12-12", in: orders).map(\.store),
                       ["甲店", "乙店"], "只取当天的单，按预约时间排")
        let image = try XCTUnwrap(ScheduleShareImage.make(day: "2026-12-12", orders: orders))
        XCTAssertEqual(image.scale, 2)
        XCTAssertEqual(image.size.width, ScheduleShareCard.width, accuracy: 0.5)
        XCTAssertEqual(image.size.height, ScheduleShareCard.height(orderCount: 2), accuracy: 0.5)
    }

    @MainActor
    func testEmptyDayStillRenders() throws {
        let image = try XCTUnwrap(ScheduleShareImage.make(day: "2026-12-12", orders: []))
        XCTAssertEqual(image.size.height, ScheduleShareCard.height(orderCount: 0), accuracy: 0.5)
    }

    func testDateTitle() {
        XCTAssertEqual(ScheduleShareCard.dateTitle("2026-12-12"), "2026年12月12日 周六")
    }
}
