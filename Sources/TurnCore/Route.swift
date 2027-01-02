import Foundation

public struct Point: Codable, Equatable, Sendable {
    public var lat, lon: Double
    public init(_ lat: Double, _ lon: Double) { self.lat = lat; self.lon = lon }
    /// Flat-earth offset in meters from self to other. Fine at city scale.
    func offset(to p: Point) -> (x: Double, y: Double) {
        ((p.lon - lon) * 111_320 * cos(lat * .pi / 180), (p.lat - lat) * 110_540)
    }
    public func meters(to p: Point) -> Double { let o = offset(to: p); return hypot(o.x, o.y) }
    /// The spot this many meters away in that direction, in degrees from north.
    public func moved(_ m: Double, toward d: Double) -> Point { Point(lat + m * cos(d * .pi / 180) / 110_540, lon + m * sin(d * .pi / 180) / (111_320 * cos(lat * .pi / 180))) }
}

public enum RoadKind: String, Codable, Sendable { case freeway, street }

/// The drive from one turn to the next. `instruction` is what to do at its END.
public struct Stretch: Codable, Sendable {
    public var instruction: String
    public var meters: Double
    public var seconds: Double      // Apple's time with traffic for this stretch
    public var kind: RoadKind
    public var guessed: Bool?       // true when Apple gave no time for this stretch, so it got a share of the trip
    public init(instruction: String, meters: Double, seconds: Double, kind: RoadKind, guessed: Bool? = nil) {
        self.instruction = instruction; self.meters = meters; self.seconds = seconds; self.kind = kind; self.guessed = guessed
    }
}

public struct Route: Codable, Sendable {
    public var name: String
    public var line: [Point]
    public var stretches: [Stretch]
    public private(set) var along: [Double]   // meters from the start to each point
    public private(set) var ends: [Double]    // meters from the start to the end of each stretch
    public var way = ""                        // the main road, to tell two routes apart. Not saved.
    public var length: Double { along.last ?? 0 }
    public var trip: Double { stretches.reduce(0) { $0 + $1.seconds } }

    public init(name: String, line: [Point], stretches: [Stretch]) {
        precondition(line.count > 1 && !stretches.isEmpty)
        self.name = name; self.line = line; self.stretches = stretches
        along = [0]
        for i in 1..<line.count { along.append(along[i-1] + line[i-1].meters(to: line[i])) }
        // Map services round step lengths, so scale them to fit the drawn line exactly.
        let total = stretches.reduce(0) { $0 + $1.meters }, scale = total > 0 ? along.last! / total : 0
        var sum = 0.0; ends = []
        for s in stretches { sum += s.meters * scale; ends.append(sum) }
        ends[ends.count - 1] = along.last!
    }

    /// A saved route goes through the same checks as a new one, so a damaged file is an error, not a crash.
    public init(from decoder: Decoder) throws {
        enum Keys: CodingKey { case name, line, stretches }
        let c = try decoder.container(keyedBy: Keys.self)
        let line = try c.decode([Point].self, forKey: .line), stretches = try c.decode([Stretch].self, forKey: .stretches)
        guard line.count > 1, !stretches.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .line, in: c, debugDescription: "empty route") }
        self.init(name: try c.decode(String.self, forKey: .name), line: line, stretches: stretches)
    }

    public func encode(to encoder: Encoder) throws {
        enum Keys: CodingKey { case name, line, stretches }
        var c = encoder.container(keyedBy: Keys.self); try c.encode(name, forKey: .name); try c.encode(line, forKey: .line); try c.encode(stretches, forKey: .stretches)
    }

    /// The same way, starting a little earlier, from a car that hasn't reached its first point yet.
    public func from(_ p: Point, seconds: Double) -> Route {
        var s = stretches; s[0].meters += p.meters(to: line[0]); s[0].seconds += seconds
        var r = Route(name: name, line: [p] + line, stretches: s); r.way = way; return r
    }

    /// Ends where the car does. For some places Apple adds the walk from the parking lot, with turns of its own.
    public func untilParked() -> Route {
        guard let i = stretches.indices.dropLast().first(where: { stretches[$0].instruction.lowercased().hasPrefix("prepare to park") }), ends[i] > 1 else { return self }
        var r = Route(name: name, line: line.indices.filter { along[$0] < ends[i] }.map { line[$0] } + [point(at: ends[i])], stretches: Array(stretches[...i])); r.way = way; return r
    }

    public func start(of i: Int) -> Double { i == 0 ? 0 : ends[i-1] }

    public func point(at m: Double) -> Point {
        let m = min(max(m, 0), length)
        var lo = 0, hi = along.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if along[mid] <= m { lo = mid } else { hi = mid } }
        let seg = along[hi] - along[lo], f = seg > 0 ? (m - along[lo]) / seg : 0
        return Point(line[lo].lat + (line[hi].lat - line[lo].lat) * f, line[lo].lon + (line[hi].lon - line[lo].lon) * f)
    }

    /// Which way the road goes, in degrees from north.
    public func heading(at m: Double, ahead: Double) -> Double {
        let a = min(max(m, 0), max(0, length - 5)), o = point(at: a).offset(to: point(at: min(length, a + ahead)))
        let d = atan2(o.x, o.y) * 180 / .pi; return d < 0 ? d + 360 : d
    }
    /// How far apart two headings are, 0 to 180.
    public static func turn(_ a: Double, _ b: Double) -> Double { let d = abs(a - b).truncatingRemainder(dividingBy: 360); return d > 180 ? 360 - d : d }

    /// Where on this route a moving car is, if it's on the road and going the way the route goes.
    public func joined(_ f: Fix) -> Double? {
        guard f.course >= 0, f.speed > 3, f.accuracy <= 25 else { return nil }
        return matches(f.point, from: 0, to: length, tolerance: 15 + f.accuracy).first { Self.turn(f.course, heading(at: $0, ahead: 40)) < 35 }
    }

    /// Every place on the route between two distances that passes within `tolerance` of a point, in driving order.
    /// A route can pass the same spot twice, so the closest one isn't always the right one.
    func matches(_ p: Point, from a: Double, to b: Double, tolerance: Double) -> [Double] {
        var out: [Double] = [], best: (along: Double, off: Double)?
        for i in 1..<line.count where along[i] >= a && along[i-1] <= b {
            let v = line[i-1].offset(to: line[i]), w = line[i-1].offset(to: p)
            let len2 = v.x * v.x + v.y * v.y
            // Stay between a and b BEFORE measuring, so "how far off" is to a spot we may really be at.
            let seg = along[i] - along[i-1], low = seg > 0 ? max(0, (a - along[i-1]) / seg) : 0, high = seg > 0 ? min(1, (b - along[i-1]) / seg) : 0
            let t = len2 > 0 ? min(max((w.x * v.x + w.y * v.y) / len2, low), high) : 0
            let off = hypot(w.x - t * v.x, w.y - t * v.y), at = along[i-1] + t * seg
            if off <= tolerance { if off < best?.off ?? .infinity { best = (at, off) } }
            else if let done = best { out.append(done.along); best = nil }
        }
        if let done = best { out.append(done.along) }
        return out
    }
}
