import XCTest
@testable import EyeLevelCore

final class StatsTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Ulaanbaatar")!
        return c
    }()

    func date(_ day: Int, _ hour: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: 10))!
    }

    func testDayKeyIsLocal() {
        XCTAssertEqual(StatsBook.dayKey(date(29, 23), calendar: cal), "2026-11-29")
    }

    func testRecordsIntoHours() {
        var b = StatsBook()
        b.record(seconds: 30, tilt: nil, turn: nil, at: date(29, 9), calendar: cal)
        b.record(seconds: 10, tilt: .right, turn: nil, at: date(29, 9), calendar: cal)
        b.record(seconds: 5, tilt: .right, turn: .left, at: date(29, 14), calendar: cal)
        let hours = b.hours(of: "2026-11-29")
        XCTAssertEqual(hours[9].straight, 30)
        XCTAssertEqual(hours[9].off, 10)
        XCTAssertEqual(hours[9].tiltRight, 10)
        XCTAssertEqual(hours[14].off, 5)       // both at once count once as off
        XCTAssertEqual(hours[14].turnLeft, 5)
        XCTAssertEqual(hours[3], HourStats())
    }

    func testSummary() {
        var b = StatsBook()
        b.record(seconds: 80, tilt: nil, turn: nil, at: date(29, 9), calendar: cal)
        b.record(seconds: 20, tilt: .right, turn: nil, at: date(29, 10), calendar: cal)
        b.recordWarning(at: date(29, 10), calendar: cal)
        let s = b.summary(of: "2026-11-29")
        XCTAssertEqual(s.percentStraight!, 80, accuracy: 1e-9)
        XCTAssertEqual(s.mostly, "tilted right")
        XCTAssertEqual(s.totals.warnings, 1)
    }

    func testTooLittleTimeHasNoScore() {
        var b = StatsBook()
        b.record(seconds: 30, tilt: nil, turn: nil, at: date(29, 9), calendar: cal)
        XCTAssertNil(b.summary(of: "2026-11-29").percentStraight)
        XCTAssertNil(b.summary(of: "2026-11-30").percentStraight)
    }

    func testSmallHabitIsNotMostly() {
        var b = StatsBook()
        b.record(seconds: 1000, tilt: nil, turn: nil, at: date(29, 9), calendar: cal)
        b.record(seconds: 20, tilt: .left, turn: nil, at: date(29, 9), calendar: cal)
        XCTAssertNil(b.summary(of: "2026-11-29").mostly)
    }

    func testCodableRoundTrip() throws {
        var b = StatsBook()
        b.record(seconds: 12.5, tilt: .left, turn: .right, at: date(29, 9), calendar: cal)
        let back = try JSONDecoder().decode(StatsBook.self, from: JSONEncoder().encode(b))
        XCTAssertEqual(back, b)
    }

    func testPrune() {
        var b = StatsBook()
        b.record(seconds: 1, tilt: nil, turn: nil, at: date(1, 9), calendar: cal)
        b.record(seconds: 1, tilt: nil, turn: nil, at: date(29, 9), calendar: cal)
        b.prune(before: date(29, 9), keepDays: 10, calendar: cal)
        XCTAssertEqual(Array(b.days.keys), ["2026-11-29"])
    }
}
