import Foundation
import TurnCore

struct Dice { // repeatable random numbers
    var s: UInt64
    init(_ seed: Int) { s = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func unit() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s >> 11) / Double(1 << 53) }
    mutating func bell() -> Double { sqrt(-2 * log(max(unit(), 1e-12))) * cos(2 * .pi * unit()) }
}

/// A made-up driver. `pace` is their true habit; every stretch also gets random luck and stops.
struct Driver { var freeway = 0.88, street = 1.08; func pace(_ k: RoadKind) -> Double { k == .freeway ? freeway : street } }

struct Drive {
    var fixes: [Fix] = []
    var truth: [Double] = []       // true meters along the route at each second
    var turnTimes: [Double] = []   // true time each stretch ended

    init(_ r: Route, _ d: Driver, seed: Int, dropGPS: ClosedRange<Double>? = nil, leaveAt: Double? = nil, uTurnAt: Double? = nil) {
        var dice = Dice(seed), t = 0.0
        for (i, s) in r.stretches.enumerated() {
            let a = r.start(of: i), len = r.ends[i] - a
            let total = max(6, s.seconds * d.pace(s.kind) * exp(0.12 * dice.bell()))
            // Streets lose time at red lights; freeways lose it in slow patches.
            var slow: [(at: Double, secs: Double)] = [], budget = total * 0.45
            if s.kind == .street { while budget > 12 { let w = min(budget, 12 + 30 * dice.unit()); slow.append((dice.unit(), w)); budget -= w } }
            slow.sort { $0.at < $1.at }
            let moving = total - slow.reduce(0) { $0 + $1.secs }, wobble = s.kind == .freeway ? 0.5 : 0.15, phase = dice.unit()
            var k = 0, f = 0.0, u = 0.0, clock = 0.0
            while clock < total {
                if k < slow.count, f >= slow[k].at {
                    for _ in 0..<Int(slow[k].secs) { log(r, a + f * len, &t, 0, &dice, dropGPS, leaveAt); clock += 1 }
                    clock += slow[k].secs - slow[k].secs.rounded(.down); k += 1; continue
                }
                u = min(1, u + 1 / moving); clock += 1
                let nf = min(1, max(f, u + wobble / (2 * .pi) * (sin(2 * .pi * (u + phase)) - sin(2 * .pi * phase))))
                let v = (nf - f) * len; f = nf
                log(r, a + f * len, &t, v, &dice, dropGPS, leaveAt)
                if u >= 1 { break }
            }
            turnTimes.append(t)
        }
        // A U-turn replays the road just driven, backwards.
        if let u = uTurnAt { let k = Int(u); fixes = fixes.map { f in
            guard f.time > u else { return f }
            var g = f; if g.course >= 0 { g.course = (r.heading(at: truth[k] - (truth[Int(f.time) - 1] - truth[k]) - 5, ahead: 10) + 180).truncatingRemainder(dividingBy: 360) }; g.point = r.point(at: truth[k] - (truth[Int(f.time) - 1] - truth[k])); return g } }
    }
    private mutating func log(_ r: Route, _ m: Double, _ t: inout Double, _ v: Double, _ dice: inout Dice, _ drop: ClosedRange<Double>?, _ leave: Double?) {
        t += 1; truth.append(m)
        if let d = drop, d.contains(t) { return }
        var p = r.point(at: m), way = r.heading(at: m - 5, ahead: 10)
        let bad = dice.unit() < 0.01, sd = bad ? 30.0 : 4.0
        p.lat += dice.bell() * sd / 110_540; p.lon += dice.bell() * sd / 92_000
        if let l = leave, t > l {    // turns 90 degrees off the road it was on
            let q = r.point(at: truth[Int(l)]), a = r.point(at: truth[Int(l)] - 40), n = hypot(q.lat - a.lat, (q.lon - a.lon) * 0.83)
            let d = (t - l) * 12 / 110_540
            way = atan2(-(q.lat - a.lat), (q.lon - a.lon) * 0.83) * 180 / .pi
            p = Point(q.lat + d * (q.lon - a.lon) * 0.83 / n, q.lon - d * (q.lat - a.lat) / n / 0.83) }
        fixes.append(Fix(time: t, point: p, accuracy: bad ? 40 : 8, speed: leave.map { t > $0 } == true ? 12 : v, course: v > 1 || leave.map { t > $0 } == true ? (way + 6 * dice.bell() + 720).truncatingRemainder(dividingBy: 360) : -1))
    }
}
