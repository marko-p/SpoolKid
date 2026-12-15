//
//  CardPatchFinder.swift
//  SpoolKid
//
//  Purpose: Live card detection for camera color capture. Given the outlines Vision
//  found (anchors), searches the neighbourhood for plain neutral areas, keeps the
//  ones that form a black-grey-white brightness ladder, and returns one circle per
//  area with a role. Works on separate cards (fanned, held in one hand) as well as
//  a strip card. Pure functions; no UIKit.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import CoreGraphics

// MARK: - CardPatchFinder

nonisolated enum CardPatchFinder {

    /// A pixel is flat when its 3×3 neighbourhood stays within this luminance factor.
    static let flatRatio = 1.1
    /// Neighbouring pixels of one region differ in luminance by at most this factor.
    static let neighbourRatio = 1.08
    /// Added to both luminances before the neighbour ratio, so dark sensor noise is not a step.
    static let neighbourFloor = 0.02
    /// A region whose inscribed circle (grid pixels) is smaller than this is dropped.
    static let minimumInscribedRadius = 3.0
    /// A circle that is not uniform is retried at this share of its radius, down to `minimumInscribedRadius`.
    static let shrinkFactor = 0.8
    /// The inscribed radius is reduced by this many grid pixels: edge pixels are blended.
    static let edgeMargin = 0.5
    /// The search box reaches this many shorter sides of an anchor beyond its bounding box.
    static let boxGrowth = 1.0
    /// A lone patch at or above this linear luminance is white, below it grey.
    static let loneWhiteLuminance = 0.35
    /// Two patches at least this far apart in luminance are black and white.
    static let blackWhiteRatio = 10.0
    /// Cards held together sit close: every patch of a ladder must be within this share of the grid
    /// width of another patch of it (fanned cards in the owner's frames: at most 0.32; a stray bright
    /// spot on the wall: 0.6).
    static let clusterReach = 0.45
    /// Only the largest regions take part in the ladder search.
    private static let maxCandidates = 8

    /// The card circles around `anchors` in `grid`, darkest first; empty when no anchor or no ladder.
    /// `sampleCenter` (normalized) and `sampleRadiusFraction` (of the width) mark the sample circle,
    /// whose surroundings are skipped. `maxRadiusFraction` caps each circle's radius.
    static func circles(in grid: PixelGrid, anchors: [Quad], sampleCenter: CGPoint,
                        sampleRadiusFraction: Double, maxRadiusFraction: Double) -> [PatchCircle] {
        let width = grid.width, height = grid.height
        guard !anchors.isEmpty, width > 2, height > 2, grid.pixels.count == width * height else { return [] }

        let boxes = anchors.compactMap { searchBox(for: $0, width: width, height: height) }
        guard !boxes.isEmpty else { return [] }

        let count = width * height
        var luminance = [Double](repeating: 0, count: count)
        var neutral = [Bool](repeating: false, count: count)
        for index in 0..<count {
            let pixel = grid.pixels[index]
            luminance[index] = pixel.luminance
            neutral[index] = NeutralPatch.isNeutral(pixel)
        }

        let flat = flatPixels(width: width, height: height, luminance: luminance, neutral: neutral)
        let maxRadius = maxRadiusFraction * Double(width)
        let sampleX = Double(sampleCenter.x) * Double(width)
        let sampleY = Double(sampleCenter.y) * Double(height)
        let sampleRadius = sampleRadiusFraction * Double(width)
        let regions = findRegions(boxes: boxes, width: width, height: height, maxRadius: maxRadius,
                                  sample: (x: sampleX, y: sampleY, radius: sampleRadius),
                                  luminance: luminance, neutral: flat)
        let anchorCenters = anchors.map { quad -> (x: Double, y: Double) in
            let corners = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft]
            return (corners.map { Double($0.x) }.reduce(0, +) / 4 * Double(width),
                    corners.map { Double($0.y) }.reduce(0, +) / 4 * Double(height))
        }

        var candidates: [Candidate] = []
        // A region with any pixel inside the sample circle might be the filament: skipped, before the cap.
        let clear = regions.filter { !$0.touchesSample }
        for region in clear.sorted(by: { $0.inscribed > $1.inscribed }).prefix(maxCandidates) {
            let center = CGPoint(x: region.x / Double(width), y: region.y / Double(height))
            // The largest circle up to the cap that reads as one uniform neutral patch; a gradient
            // across the patch (a dim card, a shadow) is avoided by a smaller circle, never by a looser rule.
            var radius = min(region.inscribed, maxRadius)
            let floorRadius = min(minimumInscribedRadius, maxRadius)
            var mean: LinearRGB?
            while radius >= floorRadius, mean == nil {
                mean = NeutralPatch.uniformNeutralMean(
                    of: grid.pixels(inCircleCenter: center, radiusFraction: radius / Double(width)))
                if mean == nil { radius *= shrinkFactor }
            }
            guard let mean else { continue }
            let nearest = anchorCenters.map { hypot($0.x - region.x, $0.y - region.y) }.min() ?? 0
            candidates.append(Candidate(x: region.x, y: region.y, radius: radius,
                                        luminance: mean.luminance, anchorDistance: nearest))
        }
        guard let ladder = bestLadder(of: candidates, reach: clusterReach * Double(width)) else { return [] }
        // A ladder whose brightest patch is dark is a phone, a bag or a shadow, not a card: stretching it
        // onto nominal reflectances would give a silently wrong color.
        if (ladder.last?.luminance ?? 0) < ColorCorrection.minLonePatchLuminance { return [] }

        let roles = roles(for: ladder.map(\.luminance))
        return zip(ladder, roles).map { candidate, role in
            PatchCircle(center: CGPoint(x: candidate.x / Double(width), y: candidate.y / Double(height)),
                        radius: candidate.radius / Double(width), role: role)
        }
    }

    // MARK: - Roles

    /// Roles for patch luminances sorted ascending: three are black, grey, white; two are
    /// black and white when far apart, else white and grey when the brighter is bright, else grey and black;
    /// one is white when bright, else grey.
    static func roles(for sortedLuminances: [Double]) -> [PatchRole] {
        switch sortedLuminances.count {
        case 3:
            return [.black, .grey, .white]
        case 2:
            let low = sortedLuminances[0], high = sortedLuminances[1]
            if high >= blackWhiteRatio * low { return [.black, .white] }
            return high >= loneWhiteLuminance ? [.grey, .white] : [.black, .grey]
        case 1:
            return [sortedLuminances[0] >= loneWhiteLuminance ? .white : .grey]
        default:
            return []
        }
    }

    // MARK: - Private

    private struct Box {
        var x0: Int, y0: Int, x1: Int, y1: Int
    }

    private struct Region {
        /// Circle centre (pixel coordinates, pixel centres at +0.5) and inscribed radius, in grid pixels.
        var x: Double
        var y: Double
        var inscribed: Double
        /// True when any pixel of the region lies inside the live sample circle.
        var touchesSample = false
    }

    private struct Candidate {
        var x: Double
        var y: Double
        var radius: Double
        var luminance: Double
        var anchorDistance: Double
    }

    /// The anchor's bounding box grown by its shorter side, clamped to the grid; inclusive bounds.
    private static func searchBox(for quad: Quad, width: Int, height: Int) -> Box? {
        let corners = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft].map {
            (x: Double($0.x) * Double(width), y: Double($0.y) * Double(height))
        }
        guard corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        func length(_ a: Int, _ b: Int) -> Double { hypot(corners[a].x - corners[b].x, corners[a].y - corners[b].y) }
        let shorter = min((length(0, 1) + length(3, 2)) / 2, (length(0, 3) + length(1, 2)) / 2)
        let grow = boxGrowth * shorter
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let x0 = max((xs.min()! - grow).rounded(.down), 0), x1 = min((xs.max()! + grow).rounded(.up), Double(width - 1))
        let y0 = max((ys.min()! - grow).rounded(.down), 0), y1 = min((ys.max()! + grow).rounded(.up), Double(height - 1))
        guard x0 <= x1, y0 <= y1 else { return nil }
        return Box(x0: Int(x0), y0: Int(y0), x1: Int(x1), y1: Int(y1))
    }

    /// Neutral pixels whose 3×3 neighbourhood stays within `flatRatio` in luminance. Soft edges and
    /// steep shading are not flat, so they cut regions apart instead of chaining them together.
    private static func flatPixels(width: Int, height: Int, luminance: [Double], neutral: [Bool]) -> [Bool] {
        var flat = [Bool](repeating: false, count: width * height)
        for y in 0..<height {
            for x in 0..<width where neutral[y * width + x] {
                var low = Double.infinity, high = 0.0
                for ny in max(y - 1, 0)...min(y + 1, height - 1) {
                    for nx in max(x - 1, 0)...min(x + 1, width - 1) {
                        let value = luminance[ny * width + nx]
                        low = min(low, value); high = max(high, value)
                    }
                }
                flat[y * width + x] = high + neighbourFloor <= flatRatio * (low + neighbourFloor)
            }
        }
        return flat
    }

    /// 4-connected regions of neutral pixels seeded inside `boxes`. A region may grow past the
    /// boxes. Neighbouring pixels of a region stay within `neighbourRatio` in luminance.
    /// Regions whose inscribed circle is too small are dropped.
    private static func findRegions(boxes: [Box], width: Int, height: Int, maxRadius: Double,
                                    sample: (x: Double, y: Double, radius: Double),
                                    luminance: [Double], neutral: [Bool]) -> [Region] {
        var labels = [Int32](repeating: 0, count: width * height)
        var nextLabel: Int32 = 0
        var stack: [Int] = []
        var regions: [Region] = []
        let stepX = [-1, 1, 0, 0], stepY = [0, 0, -1, 1]
        // Smallest area that can hold a circle of the minimum radius; smaller regions skip the distance transform.
        let minimumArea = Int(Double.pi * minimumInscribedRadius * minimumInscribedRadius)

        for box in boxes {
            for sy in box.y0...box.y1 {
                for sx in box.x0...box.x1 {
                    let seed = sy * width + sx
                    guard neutral[seed], labels[seed] == 0 else { continue }
                    nextLabel += 1
                    labels[seed] = nextLabel
                    stack.append(seed)
                    var area = 0, sumX = 0, sumY = 0
                    var touchesSample = false
                    var minX = sx, maxX = sx, minY = sy, maxY = sy
                    while let index = stack.popLast() {
                        let x = index % width, y = index / width
                        area += 1; sumX += x; sumY += y
                        let sx = Double(x) + 0.5 - sample.x, sy = Double(y) + 0.5 - sample.y
                        if sx * sx + sy * sy <= sample.radius * sample.radius { touchesSample = true }
                        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                        let here = luminance[index]
                        for direction in 0..<4 {
                            let nx = x + stepX[direction], ny = y + stepY[direction]
                            guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                            let other = ny * width + nx
                            guard neutral[other], labels[other] == 0 else { continue }
                            let there = luminance[other]
                            let high = max(here, there) + neighbourFloor, low = min(here, there) + neighbourFloor
                            guard high <= neighbourRatio * low else { continue }
                            labels[other] = nextLabel
                            stack.append(other)
                        }
                    }
                    guard area >= minimumArea else { continue }
                    let centroid = (x: Double(sumX) / Double(area) + 0.5, y: Double(sumY) / Double(area) + 0.5)
                    if var region = inscribedCircle(label: nextLabel, labels: labels, width: width,
                                                    bounds: (minX, minY, maxX, maxY), centroid: centroid, maxRadius: maxRadius) {
                        region.touchesSample = touchesSample
                        regions.append(region)
                    }
                }
            }
        }
        return regions
    }

    /// Largest circle inside the labelled region by a 3-4 chamfer distance transform over its
    /// bounding box; outside the region and outside the grid count as background. Among
    /// centres that fit the capped circle, the one closest to the centroid is taken. Nil when smaller than the minimum.
    private static func inscribedCircle(label: Int32, labels: [Int32], width: Int,
                                        bounds: (minX: Int, minY: Int, maxX: Int, maxY: Int),
                                        centroid: (x: Double, y: Double), maxRadius: Double) -> Region? {
        let bw = bounds.maxX - bounds.minX + 3, bh = bounds.maxY - bounds.minY + 3
        let far: Int32 = 1 << 20
        var dist = [Int32](repeating: 0, count: bw * bh)
        for y in 0..<(bh - 2) {
            for x in 0..<(bw - 2) where labels[(bounds.minY + y) * width + bounds.minX + x] == label {
                dist[(y + 1) * bw + x + 1] = far
            }
        }
        for y in 1..<(bh - 1) {
            for x in 1..<(bw - 1) {
                let i = y * bw + x
                guard dist[i] != 0 else { continue }
                dist[i] = min(dist[i], dist[i - bw - 1] + 4, dist[i - bw] + 3, dist[i - bw + 1] + 4, dist[i - 1] + 3)
            }
        }
        var best: Int32 = 0
        for y in stride(from: bh - 2, through: 1, by: -1) {
            for x in stride(from: bw - 2, through: 1, by: -1) {
                let i = y * bw + x
                guard dist[i] != 0 else { continue }
                dist[i] = min(dist[i], dist[i + bw + 1] + 4, dist[i + bw] + 3, dist[i + bw - 1] + 4, dist[i + 1] + 3)
                best = max(best, dist[i])
            }
        }
        let inscribed = Double(best) / 3 - edgeMargin
        guard inscribed >= minimumInscribedRadius else { return nil }

        // Every centre where a circle of the capped radius still fits is as good as the maximum:
        // take the one nearest the centroid, which is where a person would put it.
        let fits = max(min(best - 2, Int32(((maxRadius + edgeMargin) * 3).rounded(.down))), 1)
        var chosen: (x: Double, y: Double)?
        var chosenGap = Double.infinity
        for y in 1..<(bh - 1) {
            for x in 1..<(bw - 1) where dist[y * bw + x] >= fits {
                let cx = Double(bounds.minX + x - 1) + 0.5, cy = Double(bounds.minY + y - 1) + 0.5
                let gap = hypot(cx - centroid.x, cy - centroid.y)
                if gap < chosenGap { chosenGap = gap; chosen = (cx, cy) }
            }
        }
        guard let chosen else { return nil }
        return Region(x: chosen.x, y: chosen.y, inscribed: inscribed)
    }

    /// The largest subset (up to three) whose luminances, sorted, each step up by `patchStepRatio`
    /// and whose members are held together (`isCluster`); on a tie the subset nearest the anchors.
    /// Returned darkest first.
    private static func bestLadder(of candidates: [Candidate], reach: Double) -> [Candidate]? {
        let sorted = candidates.sorted { $0.luminance < $1.luminance }
        var best: [Candidate] = []
        var bestDistance = Double.infinity

        func consider(_ subset: [Candidate]) {
            let steps = zip(subset, subset.dropFirst()).allSatisfy { $0.luminance * ColorCorrection.patchStepRatio <= $1.luminance }
            guard steps, isCluster(subset, reach: reach) else { return }
            let distance = subset.reduce(0) { $0 + $1.anchorDistance }
            if subset.count > best.count || (subset.count == best.count && distance < bestDistance) {
                best = subset
                bestDistance = distance
            }
        }
        for i in sorted.indices {
            consider([sorted[i]])
            for j in sorted.indices where j > i {
                consider([sorted[i], sorted[j]])
                for k in sorted.indices where k > j {
                    consider([sorted[i], sorted[j], sorted[k]])
                }
            }
        }
        return best.isEmpty ? nil : best
    }

    /// True when every member is within `reach` (grid pixels) of another member, chaining: of three,
    /// the two shortest of the three gaps must be within reach. One member is always a cluster.
    private static func isCluster(_ members: [Candidate], reach: Double) -> Bool {
        var gaps: [Double] = []
        for i in members.indices {
            for j in members.indices where j > i {
                gaps.append(hypot(members[i].x - members[j].x, members[i].y - members[j].y))
            }
        }
        return gaps.sorted().prefix(max(members.count - 1, 0)).allSatisfy { $0 <= reach }
    }
}
