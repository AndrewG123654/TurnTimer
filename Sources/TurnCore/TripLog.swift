import Foundation

/// Everything one real drive fed into the countdown, in order. Kept on the phone only. Running it again gives the same
/// countdown, so a change to the timing can be tried on real drives: `turnsim replay <file>`.
public struct TripLog: Codable, Sendable {
    public struct Step: Codable, Sendable {
        var t: Double                                                       // seconds since the drive began
        var fix: [Double]?, route: Route?, ahead: [Double]?, here: [Double]?   // exactly one of these
        var at: Double?                                                     // how far along that route we already were
    }
    public let started: Date, learner: Learner
    public private(set) var steps: [Step] = []
    let zero: Double
    public init(at now: Double, learner: Learner, started: Date = Date()) { zero = now; self.learner = learner; self.started = started }

    public mutating func add(route: Route, at now: Double, from: Double = 0) { steps.append(Step(t: now - zero, route: route, at: from > 0 ? from : nil)) }
    public mutating func add(_ f: Fix) { steps.append(Step(t: f.time - zero, fix: [f.point.lat, f.point.lon, f.accuracy, f.speed, f.course])) }
    /// A newer Apple time for a later stretch.
    public mutating func add(stretch i: Int, seconds: Double, at now: Double) { steps.append(Step(t: now - zero, ahead: [Double(i), seconds])) }
    /// A newer Apple time from here to the next turn.
    public mutating func add(from at: Double, seconds: Double, near: (to: Double, seconds: Double)?, now: Double) { steps.append(Step(t: now - zero, here: [at, seconds] + (near.map { [$0.to, $0.seconds] } ?? []))) }

    /// How far off the sign was, in seconds, with a given time really left. Above zero means it promised too much time.
    public struct Miss: Sendable { public var left: Int, by: Double }
    public static let marks = [300, 120, 60, 30]

    /// Drives it again and compares what the sign said with when each turn really came.
    public func replay(adaptive: Bool = true) -> [Miss] {
        var e: TurnEngine?, said: [(t: Double, seconds: Double)] = [], misses: [Miss] = []
        for s in steps {
            if let r = s.route { if let e { e.replace(route: r, at: s.at ?? 0) } else { e = TurnEngine(route: r, learner: learner, adaptive: adaptive) }; said = [] }
            guard let e else { continue }
            if let a = s.ahead, a.count == 2 { e.refresh(Int(a[0]), seconds: a[1]) }
            if let h = s.here, h.count > 1 { e.refreshCurrent(from: h[0], seconds: h[1], near: h.count > 3 ? (h[2], h[3]) : nil) }
            guard let f = s.fix, f.count == 5 else { continue }
            let was = e.info(now: s.t), i = e.update(Fix(time: s.t, point: Point(f[0], f[1]), accuracy: f[2], speed: f[3], course: f[4]))
            if i.offRoute { said = []; continue }
            if i.stretch == was.stretch + 1 || (i.arrived && !was.arrived) {          // made the turn
                for m in Self.marks { if let x = said.last(where: { s.t - $0.t >= Double(m) }), s.t - x.t < Double(m) + 5 { misses.append(Miss(left: m, by: x.seconds - (s.t - x.t))) } }
            }
            if i.stretch != was.stretch { said = [] }
            if i.arrived { break }
            if !i.guessed, !i.stale { said.append((s.t, i.seconds)) }
        }
        return misses
    }
    /// The usual miss over the last two minutes before turns. Nil when the drive had too few turns to say.
    public func usualMiss() -> Double? {
        let m = replay().filter { $0.left <= 120 }.map { abs($0.by) }
        return m.count < 4 ? nil : m.reduce(0, +) / Double(m.count)
    }
}
