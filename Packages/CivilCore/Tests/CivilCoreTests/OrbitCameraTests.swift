import XCTest
import simd
@testable import CivilCore

final class OrbitCameraTests: XCTestCase {
    private let tanHalf = tan(25.0 * .pi / 180), aspect = 1.6

    private func assertEqual(_ a: SIMD3<Double>, _ b: SIMD3<Double>, accuracy: Double = 1e-9, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(simd_length(a - b), 0, accuracy: accuracy, "\(a) is not \(b)", file: file, line: line)
    }

    func testAxesAreSquareAndLookAtTheTarget() {
        let target = SIMD3<Double>(10, 2, -30)
        let cam = OrbitCamera(target: target, distance: 50, yaw: 0.7, pitch: 0.4)
        XCTAssertEqual(simd_length(cam.forward), 1, accuracy: 1e-12)
        XCTAssertEqual(simd_dot(cam.forward, cam.right), 0, accuracy: 1e-12)
        XCTAssertEqual(simd_dot(cam.forward, cam.up), 0, accuracy: 1e-12)
        XCTAssertEqual(cam.right.y, 0, accuracy: 1e-12)
        XCTAssertGreaterThan(cam.up.y, 0)
        XCTAssertEqual(cam.depth(of: target), 50, accuracy: 1e-9)
        let p = cam.project(target, tanHalfFov: tanHalf, aspect: aspect)!
        XCTAssertEqual(p.x, 0, accuracy: 1e-12); XCTAssertEqual(p.y, 0, accuracy: 1e-12)
        // Looking north with no pitch: east is to the right.
        let north = OrbitCamera(eye: .zero, yaw: 0, pitch: 0)
        assertEqual(north.forward, SIMD3(0, 0, -1)); assertEqual(north.right, SIMD3(1, 0, 0)); assertEqual(north.up, SIMD3(0, 1, 0))
    }

    func testDirectionAndProjectAgree() {
        let cam = OrbitCamera(target: SIMD3(0, 0, 0), distance: 80, yaw: -1.1, pitch: 0.9)
        for (x, y) in [(0.0, 0.0), (0.8, -0.6), (-1, 1), (0.25, 0.9)] {
            let d = cam.direction(x: x, y: y, tanHalfFov: tanHalf, aspect: aspect)
            let p = cam.project(cam.eye + d * 37, tanHalfFov: tanHalf, aspect: aspect)!
            XCTAssertEqual(p.x, x, accuracy: 1e-9); XCTAssertEqual(p.y, y, accuracy: 1e-9)
        }
        XCTAssertNil(cam.project(cam.eye - cam.forward * 5, tanHalfFov: tanHalf, aspect: aspect))
    }

    func testDollyKeepsTheAnchorUnderTheCursorAndConverges() {
        var cam = OrbitCamera(target: SIMD3(0, 0, 0), distance: 400, yaw: 0.6, pitch: 0.5)
        // Something off to one side of the view, not at its middle.
        let anchor = cam.eye + cam.direction(x: 0.7, y: -0.5, tanHalfFov: tanHalf, aspect: aspect) * 320
        let before = cam.project(anchor, tanHalfFov: tanHalf, aspect: aspect)!
        var last = simd_length(cam.eye - anchor)
        for _ in 0..<200 {
            guard cam.dolly(toward: anchor, factor: 1.25, closest: 0.01) else { break }
            let d = simd_length(cam.eye - anchor)
            XCTAssertLessThan(d, last); last = d
            let p = cam.project(anchor, tanHalfFov: tanHalf, aspect: aspect)!
            XCTAssertEqual(p.x, before.x, accuracy: 1e-6); XCTAssertEqual(p.y, before.y, accuracy: 1e-6)
        }
        // It ends at the closest approach, in front of the anchor, never past it.
        XCTAssertEqual(last, 0.01, accuracy: 1e-9)
        XCTAssertGreaterThan(cam.depth(of: anchor), 0)
        XCTAssertFalse(cam.dolly(toward: anchor, factor: 1.25, closest: 0.01))
        // And out again the same way.
        XCTAssertTrue(cam.dolly(toward: anchor, factor: 0.5, closest: 0.01))
        XCTAssertEqual(simd_length(cam.eye - anchor), 0.02, accuracy: 1e-9)
    }

    func testOrbitKeepsThePivotInPlace() {
        var cam = OrbitCamera(target: SIMD3(0, 0, 0), distance: 250, yaw: 0.3, pitch: 0.4)
        let pivot = cam.eye + cam.direction(x: -0.6, y: 0.4, tanHalfFov: tanHalf, aspect: aspect) * 90
        let before = cam.project(pivot, tanHalfFov: tanHalf, aspect: aspect)!
        let range = simd_length(cam.eye - pivot)
        for (dy, dp) in [(0.3, 0.1), (-1.2, -0.3), (2.5, 0.2), (0.01, -0.01)] {
            cam.orbit(about: pivot, yawBy: dy, pitchBy: dp)
            let p = cam.project(pivot, tanHalfFov: tanHalf, aspect: aspect)!
            XCTAssertEqual(p.x, before.x, accuracy: 1e-9); XCTAssertEqual(p.y, before.y, accuracy: 1e-9)
            XCTAssertEqual(p.depth, before.depth, accuracy: 1e-9)
            XCTAssertEqual(simd_length(cam.eye - pivot), range, accuracy: 1e-9)
        }
    }

    func testOrbitStopsAtThePitchLimit() {
        var cam = OrbitCamera(target: SIMD3(0, 0, 0), distance: 100, yaw: 0, pitch: 1.2)
        cam.orbit(about: .zero, yawBy: 0, pitchBy: 5)
        XCTAssertEqual(cam.pitch, OrbitCamera.pitchLimit, accuracy: 1e-12)
        XCTAssertEqual(simd_length(cam.eye), 100, accuracy: 1e-9)
        XCTAssertGreaterThan(cam.up.y, 0)
        cam.orbit(about: .zero, yawBy: 0, pitchBy: -10)
        XCTAssertEqual(cam.pitch, -OrbitCamera.pitchLimit, accuracy: 1e-12)
        // A full turn comes back to where it started.
        var turn = OrbitCamera(target: SIMD3(5, 1, 2), distance: 60, yaw: 0.4, pitch: 0.3)
        let start = turn
        for _ in 0..<8 { turn.orbit(about: SIMD3(5, 1, 2), yawBy: .pi / 4, pitchBy: 0) }
        assertEqual(turn.eye, start.eye, accuracy: 1e-9)
        XCTAssertEqual(turn.yaw, start.yaw, accuracy: 1e-9)
    }

    func testPanMovesWhatIsAtThatDepthByThePixels() {
        var cam = OrbitCamera(target: SIMD3(0, 0, 0), distance: 120, yaw: 1, pitch: 0.6)
        let p = cam.eye + cam.forward * 40
        let per = OrbitCamera.unitsPerPoint(depth: 40, tanHalfFov: tanHalf, viewHeight: 800)
        cam.pan(right: -100 * per, up: -50 * per)       // drag 100 points right and 50 up
        let q = cam.project(p, tanHalfFov: tanHalf, aspect: aspect)!
        XCTAssertEqual(q.x * 800 * aspect / 2, 100, accuracy: 1e-6)
        XCTAssertEqual(q.y * 800 / 2, 50, accuracy: 1e-6)
    }

    func testFrameFitsTheSphereAndKeepsTheAngles() {
        var cam = OrbitCamera(target: .zero, distance: 3, yaw: 2, pitch: 0.2)
        let centre = SIMD3<Double>(100, 5, -40)
        for a in [1.6, 0.5] {
            cam.frame(centre: centre, radius: 25, tanHalfFov: tanHalf, aspect: a)
            XCTAssertEqual(cam.yaw, 2); XCTAssertEqual(cam.pitch, 0.2)
            let p = cam.project(centre, tanHalfFov: tanHalf, aspect: a)!
            XCTAssertEqual(p.x, 0, accuracy: 1e-9); XCTAssertEqual(p.y, 0, accuracy: 1e-9)
            // The top of the sphere sits inside the view.
            let top = cam.project(centre + cam.up * 25, tanHalfFov: tanHalf, aspect: a)!
            XCTAssertLessThanOrEqual(top.y, 1.0001)
            let side = cam.project(centre + cam.right * 25, tanHalfFov: tanHalf, aspect: a)!
            XCTAssertLessThanOrEqual(side.x, 1.0001)
        }
    }

    func testClipPlanesHoldTheModelFromAnywhere() {
        let centre = SIMD3<Double>(0, 0, 0)
        for eye in [SIMD3<Double>(0, 0, 0), SIMD3(3000, 400, -200), SIMD3(0.01, 0, 0)] {
            let cam = OrbitCamera(eye: eye, yaw: 0.2, pitch: 0.3)
            let c = cam.clipPlanes(sceneCentre: centre, sceneRadius: 2500, closest: 0.02)
            XCTAssertGreaterThanOrEqual(c.far, simd_length(eye) + 2500)
            XCTAssertLessThan(c.near, 0.02)            // nearer than the closest the eye gets to anything
            XCTAssertGreaterThan(c.near, 0)
            XCTAssertEqual(c.near, 0.005, accuracy: 1e-12)
        }
    }

    func testMeasureBetweenTwoPoints() {
        let m = Measure3D(from: Point3D(x: 100, y: 200, z: 50), to: Point3D(x: 103, y: 204, z: 62))
        XCTAssertEqual(m.horizontal, 5, accuracy: 1e-12)
        XCTAssertEqual(m.deltaZ, 12, accuracy: 1e-12)
        XCTAssertEqual(m.distance, 13, accuracy: 1e-12)
        XCTAssertEqual(m.grade!, 2.4, accuracy: 1e-12)
        XCTAssertEqual(m.slopeAngle, atan2(12.0, 5.0) * 180 / .pi, accuracy: 1e-9)
        XCTAssertEqual(m.ratio, "0.42:1")
        let r = m.report(unit: "ft")
        XCTAssertTrue(r.contains("3D distance = 13.0000 ft")); XCTAssertTrue(r.contains("Horizontal = 5.0000")); XCTAssertTrue(r.contains("Delta Z = +12.0000")); XCTAssertTrue(r.contains("240.00%"))
        XCTAssertTrue(m.label(unit: "ft").hasPrefix("13.000 ft"))
        // Straight down: no grade, no bearing.
        let v = Measure3D(from: Point3D(x: 1, y: 1, z: 10), to: Point3D(x: 1, y: 1, z: 4))
        XCTAssertNil(v.grade); XCTAssertNil(v.ratio)
        XCTAssertEqual(v.distance, 6, accuracy: 1e-12); XCTAssertEqual(v.slopeAngle, -90, accuracy: 1e-9)
        XCTAssertTrue(v.report(unit: "m").hasSuffix("vertical"))
        // Level.
        let l = Measure3D(from: Point3D(x: 0, y: 0, z: 3), to: Point3D(x: 10, y: 0, z: 3))
        XCTAssertEqual(l.grade!, 0); XCTAssertNil(l.ratio); XCTAssertEqual(l.label(unit: "m"), "10.000 m   H 10.000   ΔZ +0.000")
        XCTAssertEqual(Measure3D.total([Point3D(x: 0, y: 0, z: 0), Point3D(x: 3, y: 4, z: 0), Point3D(x: 3, y: 4, z: 12)]), 17, accuracy: 1e-12)
    }
}
