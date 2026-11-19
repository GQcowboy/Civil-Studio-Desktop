import XCTest
@testable import CivilCore

/// Registration: the move from picked pairs, and from two overlapping clouds.
final class RegistrationTests: XCTestCase {
    private func near(_ a: Point3D, _ b: Point3D, _ tol: Double = 1e-9) -> Bool { abs(a.x - b.x) < tol && abs(a.y - b.y) < tol && abs(a.z - b.z) < tol }

    /// A move with a turn, a lean both ways and a shift.
    private var known: Transform3D {
        Transform3D.rotation(angle: 0.4, axis: Point3D(x: 0, y: 0, z: 1), through: Point3D(x: 50, y: 40, z: 0))
            .then(.rotation(angle: 0.06, axis: Point3D(x: 1, y: 0.3, z: 0), through: Point3D(x: 50, y: 40, z: 100)))
            .then(.translation(Point3D(x: 12.5, y: -7.25, z: 3.1)))
    }

    func testThreePairsRecoverAMoveExactly() throws {
        let from = [Point3D(x: 10, y: 10, z: 100), Point3D(x: 80, y: 15, z: 104), Point3D(x: 40, y: 70, z: 98)]
        let to = from.map(known.apply)
        let r = try XCTUnwrap(RigidFit.fit(from: from, to: to))
        XCTAssertLessThan(r.rms, 1e-9)
        XCTAssertTrue(r.tilts)
        XCTAssertNil(r.note)
        // The move itself, not just at the three points: a fourth point lands where the known move puts it.
        let other = Point3D(x: 62, y: 33, z: 111)
        XCTAssertTrue(near(r.transform.apply(other), known.apply(other), 1e-8))
        XCTAssertEqual(r.transform.determinant, 1, accuracy: 1e-10, "a move, not a mirror")
    }

    func testManyNoisyPairsAverageOut() throws {
        var rng = SplitMix(seed: 21)
        var from: [Point3D] = [], to: [Point3D] = []
        for _ in 0..<10 {
            let p = Point3D(x: rng.next() * 100, y: rng.next() * 80, z: 95 + rng.next() * 10)
            let q = known.apply(p)
            from.append(p)
            to.append(Point3D(x: q.x + (rng.next() - 0.5) * 0.04, y: q.y + (rng.next() - 0.5) * 0.04, z: q.z + (rng.next() - 0.5) * 0.04))
        }
        let r = try XCTUnwrap(RigidFit.fit(from: from, to: to))
        XCTAssertLessThan(r.rms, 0.03)
        XCTAssertGreaterThan(r.rms, 0.001, "the noise is still there in the residuals")
        XCTAssertEqual(r.residuals.count, 10)
        let other = Point3D(x: 50, y: 40, z: 100)
        XCTAssertTrue(near(r.transform.apply(other), known.apply(other), 0.03))
    }

    func testOnePairShiftsAndTwoTurnAboutTheVertical() throws {
        // One pair: a shift, nothing else.
        let one = try XCTUnwrap(RigidFit.fit(from: [Point3D(x: 1, y: 2, z: 3)], to: [Point3D(x: 11, y: 0, z: 5)]))
        XCTAssertTrue(near(one.transform.apply(Point3D(x: 0, y: 0, z: 0)), Point3D(x: 10, y: -2, z: 2)))
        XCTAssertFalse(one.tilts)
        // Two pairs: the cloud is turned so the line between them points the right way, and raised by the mean.
        let level = Transform3D.rotation(angle: 0.7, axis: Point3D(x: 0, y: 0, z: 1), through: Point3D(x: 5, y: 5, z: 0)).then(.translation(Point3D(x: 100, y: 50, z: 2)))
        let from = [Point3D(x: 0, y: 0, z: 10), Point3D(x: 30, y: 4, z: 12)]
        let two = try XCTUnwrap(RigidFit.fit(from: from, to: from.map(level.apply)))
        XCTAssertLessThan(two.rms, 1e-9)
        XCTAssertFalse(two.tilts)
        XCTAssertNotNil(two.note, "says that two pairs cannot lean the cloud")
        XCTAssertTrue(near(two.transform.apply(Point3D(x: 9, y: -3, z: 20)), level.apply(Point3D(x: 9, y: -3, z: 20)), 1e-8))
        // Two pairs whose rise differs: the misfit is shared, half each, and reported.
        let to2 = [level.apply(from[0]), Point3D(x: level.apply(from[1]).x, y: level.apply(from[1]).y, z: level.apply(from[1]).z + 0.4)]
        let slanted = try XCTUnwrap(RigidFit.fit(from: from, to: to2))
        XCTAssertEqual(slanted.residuals[0], 0.2, accuracy: 1e-9); XCTAssertEqual(slanted.residuals[1], 0.2, accuracy: 1e-9)
    }

    func testKeepLevelAndPointsInALine() throws {
        // Many pairs from a move that leans, held level: the fit does not lean, and says how far off it is.
        var rng = SplitMix(seed: 4)
        let from = (0..<8).map { _ in Point3D(x: rng.next() * 100, y: rng.next() * 80, z: 100) }
        let r = try XCTUnwrap(RigidFit.fit(from: from, to: from.map(known.apply), level: true))
        XCTAssertFalse(r.tilts)
        XCTAssertGreaterThan(r.rms, 0.5)
        XCTAssertEqual(r.transform.tilt, 0, accuracy: 1e-9)
        // Three points in a line cannot fix the lean: the fit falls back to a level one and says why.
        let line = [Point3D(x: 0, y: 0, z: 0), Point3D(x: 10, y: 10, z: 1), Point3D(x: 20, y: 20, z: 2)]
        let l = try XCTUnwrap(RigidFit.fit(from: line, to: line.map { Point3D(x: $0.x + 5, y: $0.y, z: $0.z + 1) }))
        XCTAssertFalse(l.tilts)
        XCTAssertNotNil(l.note)
        XCTAssertLessThan(l.rms, 1e-9)
    }

    func testSymmetricEigenAndSolve() throws {
        // A matrix with known eigenvalues 1, 2, 4, 7 turned by a rotation.
        let m: [[Double]] = [[4, 1, 0, 0], [1, 3, 1, 0], [0, 1, 2, 1], [0, 0, 1, 5]]
        let (values, vectors) = try XCTUnwrap(RigidFit.symmetricEigen(m))
        for k in 0..<4 {
            // M v = λ v
            for i in 0..<4 { XCTAssertEqual((0..<4).reduce(0.0) { $0 + m[i][$1] * vectors[$1][k] }, values[k] * vectors[i][k], accuracy: 1e-9) }
        }
        XCTAssertEqual(values.reduce(0, +), 14, accuracy: 1e-9)
        let x = try XCTUnwrap(RigidFit.solve([[2, 1, 0], [1, 3, 1], [0, 1, 4]], [3, 5, 6]))
        XCTAssertEqual(2 * x[0] + x[1], 3, accuracy: 1e-12); XCTAssertEqual(x[0] + 3 * x[1] + x[2], 5, accuracy: 1e-12); XCTAssertEqual(x[1] + 4 * x[2], 6, accuracy: 1e-12)
        XCTAssertNil(RigidFit.solve([[1, 2], [2, 4]], [1, 2]))
    }

    /// Points on a site with enough shape to pin every direction: sloping ground, a building with walls, a bank.
    private func site(seed: UInt64, count: Int, noise: Double = 0.01) -> [Point3D] {
        var rng = SplitMix(seed: seed)
        var out: [Point3D] = []
        func ground(_ x: Double, _ y: Double) -> Double { 100 + 0.04 * x + 0.02 * y + 0.5 * sin(x / 9) + (y > 55 ? (y - 55) * 0.4 : 0) }
        while out.count < count {
            let x = rng.next() * 60, y = rng.next() * 70
            let n = (rng.next() - 0.5) * 2 * noise
            if x > 20, x < 34, y > 15, y < 27 {
                // A building: its roof, and now and then a wall.
                out.append(Point3D(x: x, y: y, z: 106 + (x - 20) * 0.08 + n))
                if rng.next() < 0.5 {
                    let h = 101 + rng.next() * 5
                    switch Int(rng.next() * 4) {
                    case 0: out.append(Point3D(x: 20 + n, y: y, z: h))
                    case 1: out.append(Point3D(x: 34 + n, y: y, z: h))
                    case 2: out.append(Point3D(x: x, y: 15 + n, z: h))
                    default: out.append(Point3D(x: x, y: 27 + n, z: h))
                    }
                }
            } else { out.append(Point3D(x: x, y: y, z: ground(x, y) + n)) }
        }
        return out
    }

    func testCloudToCloudClosesAKnownGap() throws {
        // Two scans of the same site: different points, the second out by a small shift, a turn and a lean.
        let reference = site(seed: 1, count: 60_000)
        let off = Transform3D.rotation(angle: 0.012, axis: Point3D(x: 0, y: 0, z: 1), through: Point3D(x: 30, y: 35, z: 100))
            .then(.rotation(angle: 0.006, axis: Point3D(x: 1, y: 0, z: 0), through: Point3D(x: 30, y: 35, z: 100)))
            .then(.translation(Point3D(x: 0.25, y: -0.18, z: 0.12)))
        let moving = site(seed: 2, count: 12_000).map(off.apply)
        let r = try CloudICP.fit(moving: moving, reference: reference, options: .init(searchDistance: 1.0))
        XCTAssertGreaterThan(r.rmsBefore, 0.05)
        XCTAssertLessThan(r.rmsAfter, 0.03, "down to the noise")
        XCTAssertGreaterThan(r.matches, 6_000)
        // The move found undoes the one put in: a point carried out and back is where it began, to within a couple of centimetres.
        for p in [Point3D(x: 5, y: 5, z: 100), Point3D(x: 55, y: 65, z: 108), Point3D(x: 27, y: 21, z: 106)] {
            let back = r.transform.apply(off.apply(p))
            XCTAssertTrue(near(back, p, 0.03), "\(p) came back to \(back)")
        }
        XCTAssertEqual(r.transform.determinant, 1, accuracy: 1e-9)
    }

    func testCloudToCloudKeptLevelAndRefusedWhenApart() throws {
        let reference = site(seed: 1, count: 60_000)
        // Out by a shift and a turn only; fitted level, the answer does not lean at all.
        let off = Transform3D.rotation(angle: 0.01, axis: Point3D(x: 0, y: 0, z: 1), through: Point3D(x: 30, y: 35, z: 100)).then(.translation(Point3D(x: -0.2, y: 0.15, z: -0.1)))
        let moving = site(seed: 3, count: 12_000).map(off.apply)
        var o = CloudICP.Options(searchDistance: 1.0)
        o.level = true
        let r = try CloudICP.fit(moving: moving, reference: reference, options: o)
        XCTAssertEqual(r.transform.tilt, 0, accuracy: 1e-9)
        XCTAssertLessThan(r.rmsAfter, 0.03)
        let p = Point3D(x: 40, y: 10, z: 101)
        XCTAssertTrue(near(r.transform.apply(off.apply(p)), p, 0.03))
        // Clouds a hundred units apart do not overlap within the search distance: it says so and moves nothing.
        let far = moving.map { Point3D(x: $0.x + 100, y: $0.y, z: $0.z) }
        XCTAssertThrowsError(try CloudICP.fit(moving: far, reference: reference, options: .init(searchDistance: 1.0))) { error in
            guard case CloudICP.Failure.noOverlap = error else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(try CloudICP.fit(moving: Array(moving.prefix(10)), reference: reference, options: .init(searchDistance: 1.0)))
    }
}
