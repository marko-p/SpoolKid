//
//  AceLineRouterTests.swift
//  SpoolKidTests
//
//  The orthogonal routes from ACE bay ports to the toolhead inlets.
//

import Testing
import CoreGraphics
@testable import SpoolKid

struct AceLineRouterTests {
    private func geometry(
        band: ClosedRange<CGFloat> = 300...340,
        centreFrame: CGRect = CGRect(x: 200, y: 0, width: 300, height: 280),
        rowMinX: CGFloat = 120, rowMaxX: CGFloat = 580,
        inletXs: [CGFloat] = [230, 290, 350, 410], inletY: CGFloat = 350
    ) -> AceRouteGeometry {
        var inlets: [Int: CGPoint] = [:]
        for (i, x) in inletXs.enumerated() { inlets[i] = CGPoint(x: x, y: inletY) }
        return AceRouteGeometry(inlets: inlets, band: band, centreFrame: centreFrame,
                                rowMinX: rowMinX, rowMaxX: rowMaxX)
    }

    private func port(_ unit: String, _ lane: Int, _ toolhead: Int, x: CGFloat, y: CGFloat,
                      side: AceSide, row: Int) -> AceLinePort {
        AceLinePort(key: AceBayKey(unit: unit, lane: lane), toolhead: toolhead,
                    point: CGPoint(x: x, y: y), side: side, row: row)
    }

    private func close(_ a: CGPoint, _ b: CGPoint) -> Bool {
        abs(a.x - b.x) < 0.001 && abs(a.y - b.y) < 0.001
    }

    /// A lane's port segment (port to channel) crossing another lane's channel vertical, strictly
    /// inside both. Full crossing-freeness is impossible for scrambled lane-to-toolhead maps.
    private func crossings(_ routes: [AceLineRoute]) -> Int {
        var count = 0
        for a in routes {
            for b in routes where a.key != b.key {
                let h0 = a.points[0], h1 = a.points[1]
                let v0 = b.points[1], v1 = b.points[2]
                guard h0.y == h1.y, h0.x != h1.x, v0.x == v1.x, v0.y != v1.y else { continue }
                if v0.x > min(h0.x, h1.x), v0.x < max(h0.x, h1.x),
                   h0.y > min(v0.y, v1.y), h0.y < max(v0.y, v1.y) { count += 1 }
            }
        }
        return count
    }

    @Test func trackPerToolhead() {
        let g = geometry()
        let ports = (0..<4).map { port("a", $0 + 1, $0, x: 246, y: 100 + CGFloat($0) * 10, side: .left, row: 0) }
        let routes = AceLineRouter.routes(ports: ports, geometry: g)
        #expect(routes.map { $0.points[3].y } == [305, 315, 325, 335])
    }

    @Test func routeShape() {
        let g = geometry()
        let p = port("a", 1, 1, x: 60, y: 135, side: .left, row: 0)
        let routes = AceLineRouter.routes(ports: [p], geometry: g)
        let cx = min(g.centreFrame.minX, g.inlets.values.map(\.x).min()!) - 7
        #expect(routes.count == 1)
        #expect(routes[0].points == [CGPoint(x: 60, y: 135), CGPoint(x: cx, y: 135),
                                     CGPoint(x: cx, y: 315), CGPoint(x: 290, y: 315),
                                     CGPoint(x: 290, y: 350)])
    }

    @Test func aPortWithNoInletGetsNoRoute() {
        let g = geometry()
        let ports = [port("a", 1, 4, x: 246, y: 135, side: .left, row: 0),
                     port("a", 2, 0, x: 246, y: 189, side: .left, row: 0)]
        let routes = AceLineRouter.routes(ports: ports, geometry: g)
        #expect(routes.map(\.key.lane) == [2])
    }

    @Test func noCrossingsWithinAStrip() {
        let g = geometry()
        let row0 = (0..<4).map { port("a", $0 + 1, $0, x: 60, y: [135, 189, 243, 297][$0], side: .left, row: 0) }
        #expect(AceLineRouter.routes(ports: row0, geometry: g).count == 4)
        #expect(crossings(AceLineRouter.routes(ports: row0, geometry: g)) == 0)
        let row1 = (0..<4).map { port("c", $0 + 1, $0, x: 60, y: [380, 424, 468, 512][$0], side: .left, row: 1) }
        #expect(AceLineRouter.routes(ports: row1, geometry: g).count == 4)
        #expect(crossings(AceLineRouter.routes(ports: row1, geometry: g)) == 0)
    }

    @Test func noSharedChannels() {
        let g = AceRouteGeometry(
            inlets: [0: CGPoint(x: 241.5, y: 290), 1: CGPoint(x: 369.5, y: 290),
                     2: CGPoint(x: 497.5, y: 290), 3: CGPoint(x: 625.5, y: 290)],
            band: 240...280, centreFrame: CGRect(x: 268.5, y: 16, width: 330, height: 200),
            rowMinX: 181.5, rowMaxX: 685.5)
        let row0Ys: [CGFloat] = [134, 178, 222, 266]
        let row1Ys: [CGFloat] = [424, 468, 512, 556]
        func unit(_ name: String, _ tools: [Int], x: CGFloat, ys: [CGFloat], side: AceSide, row: Int) -> [AceLinePort] {
            (0..<4).map { port(name, $0 + 1, tools[$0], x: x, y: ys[$0], side: side, row: row) }
        }
        let a = unit("a", [0, 1, 2, 3], x: 148, ys: row0Ys, side: .left, row: 0)
        let b = unit("b", [0, 2, 1, 3], x: 719, ys: row0Ys, side: .right, row: 0)
        let c = unit("c", [0, 1, 2, 3], x: 148, ys: row1Ys, side: .left, row: 1)
        let d = unit("d", [3, 1, 0, 2], x: 719, ys: row1Ys, side: .right, row: 1)
        let ra = AceLineRouter.routes(ports: a, geometry: g)
        let rb = AceLineRouter.routes(ports: b, geometry: g)
        let rc = AceLineRouter.routes(ports: c, geometry: g)
        let rd = AceLineRouter.routes(ports: d, geometry: g)
        for r in [ra, rb, rc, rd] {
            #expect(r.count == 4)
            #expect(crossings(r) == 0)
        }
        let left = (ra + rc).map { $0.points[1].x }
        let right = (rb + rd).map { $0.points[1].x }
        #expect(Set(left).count == 8)
        #expect(Set(right).count == 8)
        #expect(ra.allSatisfy { $0.points[1].x > g.rowMinX })
        #expect(rc.allSatisfy { $0.points[1].x < g.rowMinX })
        #expect(rb.allSatisfy { $0.points[1].x < g.rowMaxX })
        #expect(rd.allSatisfy { $0.points[1].x > g.rowMaxX })
    }

    @Test func rightSideMirrors() {
        let g = geometry()
        let centre: CGFloat = 350
        func m(_ x: CGFloat) -> CGFloat { 2 * centre - x }
        let mg = AceRouteGeometry(
            inlets: g.inlets.mapValues { CGPoint(x: m($0.x), y: $0.y) }, band: g.band,
            centreFrame: CGRect(x: m(g.centreFrame.maxX), y: g.centreFrame.minY,
                                 width: g.centreFrame.width, height: g.centreFrame.height),
            rowMinX: m(g.rowMaxX), rowMaxX: m(g.rowMinX))
        let ys: [CGFloat] = [135, 189, 243, 297]
        let tools = [2, 0, 3, 1]
        let left = (0..<4).map { port("a", $0 + 1, tools[$0], x: 246, y: ys[$0], side: .left, row: 0) }
        let right = (0..<4).map { port("a", $0 + 1, tools[$0], x: m(246), y: ys[$0], side: .right, row: 0) }
        let lr = AceLineRouter.routes(ports: left, geometry: g)
        let rr = AceLineRouter.routes(ports: right, geometry: mg)
        #expect(lr.count == 4 && rr.count == 4)
        for (l, r) in zip(lr, rr) {
            #expect(l.points.count == r.points.count)
            for (lp, rp) in zip(l.points, r.points) {
                #expect(close(CGPoint(x: m(lp.x), y: lp.y), rp))
            }
        }
    }

    @Test func mixedDirectionsMayCross() {
        // A strip with lanes running both ways can cross where a bay sits level with the band; allowed.
        let g = geometry(band: 240...280)
        let ports = [port("a", 1, 3, x: 60, y: 250, side: .left, row: 0),
                     port("a", 2, 0, x: 60, y: 300, side: .left, row: 0)]
        #expect(crossings(AceLineRouter.routes(ports: ports, geometry: g)) == 1)
    }

    @Test func topRowPortBelowBandUsesGutter() {
        let g = geometry(band: 240...280)
        let p = port("a", 1, 0, x: 60, y: 300, side: .left, row: 0)
        let routes = AceLineRouter.routes(ports: [p], geometry: g)
        #expect(routes.count == 1)
        let cx = routes[0].points[1].x
        #expect(cx == g.rowMinX - 5)
        #expect(cx < g.rowMinX)
        // The port horizontal stays left of the toolhead row.
        #expect(routes[0].points[0].x <= cx && cx < g.rowMinX)
    }

    @Test func gutterLanesOfASideShareOneOrderingBottommostInnermost() {
        let g = geometry(band: 240...280)
        let top = port("a", 1, 0, x: 60, y: 300, side: .left, row: 0)
        let bottom = port("c", 1, 1, x: 60, y: 420, side: .left, row: 1)
        let routes = AceLineRouter.routes(ports: [top, bottom], geometry: g)
        let xs = Dictionary(uniqueKeysWithValues: routes.map { ($0.key.unit, $0.points[1].x) })
        #expect(xs["c"] == g.rowMinX - 5)
        #expect(xs["a"] == g.rowMinX - 10)
        #expect(crossings(routes) == 0)
    }

    @Test func noPortHorizontalEntersTheToolheadRowBelowTheBand() {
        let g = AceRouteGeometry(
            inlets: [0: CGPoint(x: 241.5, y: 290), 1: CGPoint(x: 369.5, y: 290),
                     2: CGPoint(x: 497.5, y: 290), 3: CGPoint(x: 625.5, y: 290)],
            band: 240...280, centreFrame: CGRect(x: 268.5, y: 16, width: 330, height: 200),
            rowMinX: 181.5, rowMaxX: 685.5)
        // The top strips' lower ports sit below the band.
        let row0Ys: [CGFloat] = [134, 178, 300, 344]
        let row1Ys: [CGFloat] = [424, 468, 512, 556]
        func unit(_ name: String, _ tools: [Int], x: CGFloat, ys: [CGFloat], side: AceSide, row: Int) -> [AceLinePort] {
            (0..<4).map { port(name, $0 + 1, tools[$0], x: x, y: ys[$0], side: side, row: row) }
        }
        let ports = unit("a", [0, 1, 2, 3], x: 148, ys: row0Ys, side: .left, row: 0)
            + unit("b", [0, 2, 1, 3], x: 719, ys: row0Ys, side: .right, row: 0)
            + unit("c", [0, 1, 2, 3], x: 148, ys: row1Ys, side: .left, row: 1)
            + unit("d", [3, 1, 0, 2], x: 719, ys: row1Ys, side: .right, row: 1)
        let routes = AceLineRouter.routes(ports: ports, geometry: g)
        #expect(routes.count == 16)
        for r in routes where r.points[0].y > g.band.upperBound {
            let lo = min(r.points[0].x, r.points[1].x), hi = max(r.points[0].x, r.points[1].x)
            #expect(hi < g.rowMinX || lo > g.rowMaxX, "lane \(r.key.unit)\(r.key.lane) runs behind a toolhead")
        }
        for side in [[routes.filter { ["a", "c"].contains($0.key.unit) }],
                     [routes.filter { ["b", "d"].contains($0.key.unit) }]] {
            #expect(Set(side[0].map { $0.points[1].x }).count == 8)
        }
    }

    @Test func crossingHelperDetectsACrossing() {
        let p = AceLineRoute(key: AceBayKey(unit: "a", lane: 1), toolhead: 0, points: [
            CGPoint(x: 60, y: 100), CGPoint(x: 186, y: 100), CGPoint(x: 186, y: 305),
            CGPoint(x: 230, y: 305), CGPoint(x: 230, y: 350)])
        let q = AceLineRoute(key: AceBayKey(unit: "a", lane: 2), toolhead: 1, points: [
            CGPoint(x: 60, y: 200), CGPoint(x: 193, y: 200), CGPoint(x: 193, y: 315),
            CGPoint(x: 290, y: 315), CGPoint(x: 290, y: 350)])
        #expect(crossings([p, q]) == 1)
    }
}
