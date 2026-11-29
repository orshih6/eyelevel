import XCTest
@testable import EyeLevelCore

final class TiltTests: XCTestCase {
    func testLevelEyesAreZero() {
        XCTAssertEqual(eyeLineDegrees(CGPoint(x: 100, y: 200), CGPoint(x: 160, y: 200))!, 0, accuracy: 1e-9)
    }

    func testOrderDoesNotMatter() {
        let a = CGPoint(x: 100, y: 190), b = CGPoint(x: 160, y: 200)
        XCTAssertEqual(eyeLineDegrees(a, b)!, eyeLineDegrees(b, a)!, accuracy: 1e-9)
        XCTAssertGreaterThan(eyeLineDegrees(a, b)!, 0)  // smaller-x eye is lower
    }

    func testFortyFiveDegreesAndBeyond() {
        XCTAssertEqual(eyeLineDegrees(.zero, CGPoint(x: 50, y: 50))!, 45, accuracy: 1e-9)
        XCTAssertNil(eyeLineDegrees(.zero, CGPoint(x: 50, y: 60)))
    }

    func testTooCloseIsNil() {
        XCTAssertNil(eyeLineDegrees(CGPoint(x: 100, y: 0), CGPoint(x: 104, y: 2)))
    }

    func testWarnsOnlyAfterDelay() {
        let t = TiltTracker(config: TiltConfig(threshold: 6, delay: 3, smoothing: 1))
        let start = Date()
        XCTAssertFalse(t.update(rawAngle: 10, at: start).warning)
        XCTAssertFalse(t.update(rawAngle: 10, at: start + 2.9).warning)
        XCTAssertTrue(t.update(rawAngle: 10, at: start + 3).warning)
    }

    func testShortTiltResetsTimer() {
        let t = TiltTracker(config: TiltConfig(threshold: 6, delay: 3, smoothing: 1))
        let start = Date()
        t.update(rawAngle: 10, at: start)
        t.update(rawAngle: 0, at: start + 2)
        t.update(rawAngle: 10, at: start + 2.5)
        XCTAssertFalse(t.update(rawAngle: 10, at: start + 4).warning)
        XCTAssertTrue(t.update(rawAngle: 10, at: start + 5.5).warning)
    }

    func testHysteresis() {
        let t = TiltTracker(config: TiltConfig(threshold: 6, delay: 0, hysteresis: 1.5, smoothing: 1))
        let now = Date()
        XCTAssertTrue(t.update(rawAngle: -7, at: now).warning)
        XCTAssertTrue(t.update(rawAngle: -5, at: now + 1).warning)   // inside 4.5..6: still on
        XCTAssertFalse(t.update(rawAngle: -4, at: now + 2).warning)
    }

    func testBaselineIsSubtracted() {
        let t = TiltTracker(config: TiltConfig(threshold: 6, delay: 0, smoothing: 1), baseline: 4)
        let r = t.update(rawAngle: 8, at: Date())
        XCTAssertEqual(r.relative!, 4, accuracy: 1e-9)
        XCTAssertFalse(r.warning)
    }

    func testFaceLostClearsAfterTimeout() {
        let t = TiltTracker(config: TiltConfig(threshold: 6, delay: 0, smoothing: 1, faceLostAfter: 1.5))
        let now = Date()
        XCTAssertTrue(t.update(rawAngle: 10, at: now).warning)
        XCTAssertTrue(t.update(rawAngle: nil, at: now + 1).warning)
        let gone = t.update(rawAngle: nil, at: now + 2)
        XCTAssertFalse(gone.warning)
        XCTAssertNil(gone.relative)
    }

    func testCalibrationMedian() {
        XCTAssertNil(calibrationBaseline([1, 2, 3]))
        XCTAssertEqual(calibrationBaseline([5, 1, 30, 2, 3])!, 3)
        XCTAssertEqual(calibrationBaseline([1, 2, 3, 4, 5, 6])!, 3.5)
    }
}

final class TurnTests: XCTestCase {
    func testCenteredNoseIsZero() {
        XCTAssertEqual(noseTurnDegrees(eyeA: CGPoint(x: 100, y: 200), eyeB: CGPoint(x: 160, y: 200),
                                       nose: CGPoint(x: 130, y: 170))!, 0, accuracy: 1e-9)
    }

    func testNoseToLargerXIsPositive() {
        // 60 px eyes, depth 0.25 → 15 px * sin(turn); 15 * sin(30°) = 7.5 px.
        let d = noseTurnDegrees(eyeA: CGPoint(x: 100, y: 200), eyeB: CGPoint(x: 160, y: 200),
                                nose: CGPoint(x: 137.5, y: 170))!
        XCTAssertEqual(d, 30, accuracy: 1e-6)
        XCTAssertEqual(noseTurnDegrees(eyeA: CGPoint(x: 160, y: 200), eyeB: CGPoint(x: 100, y: 200),
                                       nose: CGPoint(x: 122.5, y: 170))!, -30, accuracy: 1e-6)
    }

    func testLeaningAloneIsNotATurn() {
        // Face rolled 20°, nose straight below the eye midpoint in the face's own frame.
        let r = 20 * Double.pi / 180
        func rot(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * cos(r) - y * sin(r), y: x * sin(r) + y * cos(r)) }
        let d = noseTurnDegrees(eyeA: rot(-30, 0), eyeB: rot(30, 0), nose: rot(0, -30))!
        XCTAssertEqual(d, 0, accuracy: 1e-9)
    }

    func testImpossibleOffsetIsNil() {
        XCTAssertNil(noseTurnDegrees(eyeA: CGPoint(x: 100, y: 200), eyeB: CGPoint(x: 160, y: 200),
                                     nose: CGPoint(x: 170, y: 170)))
    }
}
