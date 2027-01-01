import Foundation
import TurnCore

/// A tougher made-up world, built from how roads work and not from how the app thinks: lights with cycles, stop-and-go
/// waves, jams that form or clear, drivers with their own speed, and an Apple time that is itself off.
struct World {
    struct Light { var at, cycle, green, offset: Double }
    struct Jam { var from, to, pace, starts, ends: Double }     // meters, meters, share of normal speed, seconds, seconds
    enum Kind: String, CaseIterable { case normal, rushHour = "rush hour", manyLights = "many lights", jamForms = "jam forms", jamClears = "jam clears", appleWrong = "Apple 30% off", badGPS = "bad GPS" }
    let r: Route, kind: Kind
    var cruise: [Double] = [], lights: [[Light]] = [], jams: [Jam] = [], wave = (size: 0.0, period: 1.0), bias: [Double] = []
    var crawl: Jam?                                              // Apple never hears about this one
    var halt: (at: Double, secs: Double)?, blocked: (at: Double, seen: Double, ends: Double, error: Double)?   // a dead stop, and what Apple knows about it

    init(_ r: Route, _ kind: Kind, seed: Int) {
        self.r = r; self.kind = kind; var d = Dice(seed &* 31 + 7)
        let day = 0.08 * d.bell()
        for (i, s) in r.stretches.enumerated() {
            let a = r.start(of: i), b = r.ends[i]
            cruise.append(s.kind == .freeway ? 27 + 4 * d.unit() : 11 + 6 * d.unit())
            var row: [Light] = []
            if s.kind == .street {
                var x = a + 100 + 250 * d.unit(); let gap = kind == .manyLights ? 170.0 : 380.0
                func light(_ at: Double) -> Light { .init(at: at, cycle: 60 + 60 * d.unit(), green: 0.4 + 0.25 * d.unit(), offset: 120 * d.unit()) }
                while x < b - 60 { row.append(light(x)); x += gap * (0.5 + d.unit()) }
                if b - a > 150 { row.append(light(b - 8)) }             // most turns are at a light too
            }
            lights.append(row)
            bias.append(exp(day + 0.08 * d.bell()) * (kind == .appleWrong ? (seed % 2 == 0 ? 1.3 : 0.75) : 1))
        }
        if kind == .rushHour { wave = (0.55, 100 + 140 * d.unit()); var x = 0.0; while x < r.length { let l = 800 + 3000 * d.unit(); jams.append(.init(from: x, to: x + l, pace: 0.25 + 0.6 * d.unit(), starts: -1e9, ends: 1e9)); x += l } }
        if kind == .jamForms || kind == .jamClears {                    // on the longer stretches, partway through
            var t = 0.0
            for i in r.stretches.indices { let len = r.ends[i] - r.start(of: i), secs = expected(r.start(of: i), r.ends[i], at: 0)
                if secs > 200 { let when = t + secs * (0.2 + 0.4 * d.unit()); let from = r.start(of: i) + len * 0.4
                    jams.append(.init(from: from, to: r.ends[i], pace: 0.3, starts: kind == .jamForms ? when : -1e9, ends: kind == .jamForms ? 1e9 : when)) }
                t += secs }
        }
    }
    func pace(_ x: Double, _ t: Double, waves: Bool = true) -> Double {
        var p = 1.0; for j in jams where x >= j.from && x < j.to && t >= j.starts && t < j.ends { p = min(p, j.pace) }
        return waves && wave.size > 0 ? max(0.05, p * (1 + wave.size * sin(2 * .pi * (t / wave.period + x / 900)))) : p
    }
    /// What a perfect traffic service would say at time t: traffic as it is right now, average luck at the lights.
    func expected(_ from: Double, _ to: Double, at t: Double) -> Double {
        var x = from, secs = 0.0, i = r.ends.firstIndex { $0 > from } ?? 0
        while x < to { while r.ends[i] <= x, i < r.ends.count - 1 { i += 1 }; let n = min(to, x + 50); secs += (n - x) / (cruise[i] * pace(x, t, waves: false)); x = n }
        for (i, row) in lights.enumerated() where r.ends[i] > from && r.start(of: i) < to { for l in row where l.at > from && l.at <= to { let red = 1 - l.green; secs += red * red * l.cycle / 2 + red * 7 } }
        if let b = blocked, from < b.at + 40, to > b.at, t >= b.seen, t < b.ends { secs += (b.ends - t) * b.error }
        return secs
    }

    struct Run { var fixes: [Fix] = [], truth: [Double] = [], turns: [Double] = [], halted: (from: Double, to: Double)? }
    func drive(_ habit: Double, seed: Int) -> Run {
        var d = Dice(seed &* 977 + 3), run = Run(), x = 0.0, v = 0.0, t = 0.0, i = 0, mood = 0.0, blind = 0.0
        while x < r.length, t < 20_000 {
            mood = mood * 0.97 + 0.02 * d.bell()                        // speed drifts a little, slowly
            var want = cruise[i] * pace(x, t) * habit * exp(mood)
            if let c = crawl, x >= c.from, x < c.to { want *= c.pace }
            let left = r.ends[i] - x, slowTurn = r.stretches[i].kind == .freeway ? 16.0 : 6.0
            want = min(want, sqrt(slowTurn * slowTurn + 2 * 1.8 * max(0, left)))
            if let l = lights[i].first(where: { $0.at > x }) {          // stop for red, go on green
                let phase = (t + l.offset).truncatingRemainder(dividingBy: l.cycle) / l.cycle, room = l.at - x
let justTurned = (phase - l.green) * l.cycle < 3
                if phase > l.green, !(justTurned && room < v * v / 7) {      // only runs it if it just turned and there's no room to stop
                    want = min(want, max(0, -2.2 + sqrt(2.2 * 2.2 + 2 * 2.2 * max(0, room - 3)))); if v > 0, room < 5 { v = min(v, max(0, room - 2)) } }
            }
            v += max(-3.5, min(2, want - v)); v = max(0, v)
            if let h = halt, x + v >= h.at { if run.halted == nil { run.halted = (t, t + h.secs) }; if t < run.halted!.to { v = 0 } }
            x += v; t += 1
            while i < r.ends.count, x >= r.ends[i] { run.turns.append(t); i += 1; if i == r.ends.count { break } }
            run.truth.append(x)
            if kind == .badGPS { if blind > 0 { blind -= 1; if i < r.ends.count { continue } } else if d.unit() < 0.008 { blind = 8 + 25 * d.unit() } }
            var p = r.point(at: min(x, r.length)); let bad = d.unit() < (kind == .badGPS ? 0.06 : 0.01), sd = bad ? 28.0 : kind == .badGPS ? 9 : 4
            p.lat += d.bell() * sd / 110_540; p.lon += d.bell() * sd / 92_000
            run.fixes.append(Fix(time: t, point: p, accuracy: bad ? 45 : kind == .badGPS ? 18 : 8, speed: max(0, v + 0.3 * d.bell()), course: v > 1 ? (r.heading(at: x - 5, ahead: 10) + 6 * d.bell() + 720).truncatingRemainder(dividingBy: 360) : -1))
            if i == r.ends.count { break }
        }
        return run
    }
    /// The route as Apple would hand it over when you set out.
    var route: Route { var q = r; for i in q.stretches.indices { q.stretches[i].seconds = max(3, expected(r.start(of: i), r.ends[i], at: 0) * bias[i]); q.stretches[i].guessed = false }; return q }
}

enum Hard {
    struct Miss { var early: [Double] = []; mutating func add(_ m: Double) { early.append(m) }
        var mean: Double { early.isEmpty ? .nan : early.reduce(0) { $0 + abs($1) } / Double(early.count) }
        var bad: Double { early.isEmpty ? .nan : Double(early.filter { $0 > 20 }.count) / Double(early.count) * 100 } }   // said over 20 s more than there was
    static let marks = [300, 120, 60, 30], bounce = -1, hours = -2, readUp = -3     // times the shown minute went back up, and hours driven

    /// One trip the way the app really runs it: a new Apple time every minute for this turn, every three for the next few.
    static func trip(_ w: World, _ run: World.Run, _ learner: Learner, adaptive: Bool, live: Bool, into out: inout [Int: Miss], watch: (TurnInfo, Double, Double) -> Void = { _, _, _ in }) -> Learner {
        let e = TurnEngine(route: w.route, learner: learner, adaptive: adaptive); var next = 60.0, long = 180.0, was = (stretch: -1, minute: 0), read = (text: "", seconds: 0.0)
        for f in run.fixes {
            let i = e.update(f)
            if live, f.time >= next { next += 60; let s = i.stretch
                let near = adaptive ? e.nearPoint : nil
                e.refreshCurrent(from: e.progress, seconds: max(1, w.expected(e.progress, w.r.ends[s], at: f.time - 15) * w.bias[s]), near: near.map { ($0, w.expected(e.progress, $0, at: f.time - 15) * w.bias[s]) })
                if f.time >= long { long += 180; for j in (s + 1)..<max(s + 1, min(s + 5, w.r.ends.count)) { e.refresh(j, seconds: max(1, w.expected(w.r.start(of: j), w.r.ends[j], at: f.time - 15) * w.bias[j])) } } }
            let shown = e.info(now: f.time); guard shown.stretch < run.turns.count, !shown.arrived else { continue }
            // Transit's public benchmark: how often is the arrival inside a window that tightens as it gets close? (seconds early, seconds late)
            let truly = run.turns[shown.stretch] - f.time, off = truly - shown.seconds
            if Int(f.time) % 5 == 0, truly > 0, truly < 900 { let b = truly < 180 ? 0 : truly < 360 ? 1 : truly < 600 ? 2 : 3, w = [(30.0, 90.0), (60, 150), (60, 210), (90, 270)][b]
                out[-10 - b, default: Miss()].add(off >= -w.0 && off <= w.1 ? 100 : 0) }
            watch(shown, f.time, truly)
            let text = Words.time(shown); if shown.stretch == was.stretch, text != read.text, shown.seconds > read.seconds, !shown.here { out[readUp, default: Miss()].add(1) }; read = (text, shown.seconds)
            let left = run.turns[shown.stretch] - f.time, minute = Int((shown.seconds / 60).rounded())
            if shown.stretch == was.stretch, minute > was.minute, minute > 1 { out[bounce, default: Miss()].add(1) }
            was = (shown.stretch, minute); if Int(f.time) % 60 == 0 { out[hours, default: Miss()].add(1.0 / 60) }
            for m in marks where Int(left) == m { out[m, default: Miss()].add(shown.seconds - left) }
        }
        return e.learner
    }

    /// The same commute day after day: the roads and lights stay, but light timing, traffic mood and Apple's daily error change.
    /// Compares knowing only the driver with knowing the driver and the roads, on days neither has seen.
    static func commute(_ routes: [Route], _ a: [String]) {
        let from = a.first.flatMap(Int.init) ?? 1, to = a.dropFirst().first.flatMap(Int.init) ?? 4, lock = NSLock(), habits = [0.86, 0.95, 1.04, 1.14]
        if let t = ProcessInfo.processInfo.environment["TRUST"].flatMap(Double.init) { Learner.placeTrust = t }
        func day(_ base: World, _ n: Int) -> World { var w = base, d = Dice(n &* 7919 + 13); let mood = exp(0.08 * d.bell()); w.bias = w.bias.map { $0 * mood }
            for i in w.lights.indices { for j in w.lights[i].indices { w.lights[i][j].offset = 120 * d.unit() } }; return w }
        for practice in [0, 1, 3, 10] { var rows = [[Int: Miss]](repeating: [:], count: 2)
            for blocks in [false, true] { TurnEngine.useBlocks = blocks
                DispatchQueue.concurrentPerform(iterations: (to - from + 1) * routes.count * 2) { n in
                    let s = from + n / (routes.count * 2), r = routes[n % routes.count], kind: World.Kind = (n / routes.count) % 2 == 0 ? .normal : .manyLights
                    let base = World(r, kind, seed: s * 101 + n), h = habits[(n + s) % 4]; var known = Learner(), out: [Int: Miss] = [:], trash: [Int: Miss] = [:]
                    for p in 0..<practice { let w = day(base, s * 1000 + p); known = trip(w, w.drive(h, seed: s * 50 + p), known, adaptive: true, live: true, into: &trash) }
                    for t in 0..<4 { let w = day(base, s * 1000 + 500 + t); _ = trip(w, w.drive(h, seed: s * 50 + 500 + t), known, adaptive: true, live: true, into: &out) }
                    lock.lock(); for (m, v) in out { rows[blocks ? 1 : 0][m, default: Miss()].early += v.early }; lock.unlock()
                } }
            func line(_ x: [Int: Miss]) -> String { marks.map { String(format: "%5.1f", x[$0]?.mean ?? .nan) }.joined() + "   too much " + marks.dropFirst().map { String(format: "%3.0f%%", x[$0]?.bad ?? .nan) }.joined() }
            print("after \(practice) earlier drives of the same trip   driver only \(line(rows[0]))\n                                              and roads   \(line(rows[1]))") }
        TurnEngine.useBlocks = true
    }

    /// How good could anyone be? A helper that knows today's exact traffic this second, the average wait at every light and the driver's habit,
    /// but not the future: no app can beat this by much. `turnsim limit [seeds from] [to]`
    static func limit(_ routes: [Route], _ a: [String]) {
        let from = a.first.flatMap(Int.init) ?? 11, to = a.dropFirst().first.flatMap(Int.init) ?? 13, habits = [0.86, 0.95, 1.04, 1.14]
        var all: [Int: Miss] = [:]
        for kind in World.Kind.allCases { var out: [Int: Miss] = [:]
            for s in from...to { for (n, h) in habits.enumerated() { for r in routes { let k = World.Kind.allCases.firstIndex(of: kind)! * 4 + n
                let w = World(r, kind, seed: s * 101 + k), run = w.drive(h, seed: s * 13 + k)
                for (i, end) in run.turns.enumerated() { for m in marks { let t = Int(end) - m; guard t > 0, t < run.truth.count, i == 0 || Double(t) > run.turns[i - 1] else { continue }
                    let lights = w.expected(run.truth[t], r.ends[i], at: Double(t)), clear = lights * (1 + (1 / h - 1) * 0.8)     // habit changes driving time, not waiting time
                    out[m, default: Miss()].add(clear - Double(m)) } } } } }
            print(kind.rawValue.padding(toLength: 16, withPad: " ", startingAt: 0), marks.map { String(format: "%5.0f", out[$0]?.mean ?? .nan) }.joined()); for m in marks { all[m, default: Miss()].early += out[m]?.early ?? [] } }
        print("ALL             ", marks.map { String(format: "%5.0f", all[$0]!.mean) }.joined())
    }

    static func options() {
        let v = ProcessInfo.processInfo.environment
        if let t = v["TUNE"] { TurnEngine.tune = t.split(separator: ",").compactMap { Double($0) } }
        if let t = v["LONGSTOP"].flatMap(Double.init) { TurnEngine.longStop = t }; if let t = v["HOLD"].flatMap(Double.init) { TurnEngine.hold = t }
    }

    /// The car stops dead for over 90 s in the middle of a long stretch. What does the sign promise while it waits, and for 3 minutes after?
    /// `turnsim stops [seeds from] [to]`
    static func stops(_ routes: [Route], _ a: [String]) {
        options(); let from = a.first.flatMap(Int.init) ?? 41, to = a.dropFirst().first.flatMap(Int.init) ?? 44, habits = [0.86, 0.95, 1.04, 1.14], lock = NSLock()
        let cases = ["long light", "blocked, Apple doesn't know", "blocked, Apple sees it", "then a crawl, unknown", "then a crawl, seen"]
        nonisolated(unsafe) var still = [Miss](repeating: Miss(), count: 5), after = still, count = [Int](repeating: 0, count: 5)
        let all = (from...to).flatMap { s in routes.indices.map { (s, $0) } }
        DispatchQueue.concurrentPerform(iterations: all.count * 5) { n in
            let c = n % 5, (s, q) = all[n / 5], r = routes[q]; var a = Miss(), b = Miss(), trash: [Int: Miss] = [:], done = 0
            for (k, h) in habits.enumerated() { var known = Learner()
                for p in 1...2 { let w = World(routes[p % routes.count], .normal, seed: 9000 + p + k * 10 + s); known = trip(w, w.drive(h, seed: s + p), known, adaptive: true, live: true, into: &trash) }
                for i in r.stretches.indices { var d = Dice(s * 7919 + i * 101 + k * 13 + q * 31 + c); var w = World(r, .normal, seed: s * 211 + i * 7 + k); let long = w.expected(r.start(of: i), r.ends[i], at: 0); guard long > 150 else { continue }
                    let at = r.start(of: i) + (r.ends[i] - r.start(of: i)) * (0.1 + 0.6 * d.unit()), secs = c == 0 ? 95 + 75 * d.unit() : 120 + 780 * d.unit() * d.unit()
                    w.halt = (at, secs); let crawl = World.Jam(from: at, to: r.ends[i], pace: 0.25 + 0.35 * d.unit(), starts: -1e9, ends: 1e9); if c > 2 { w.crawl = crawl }
                    let run = w.drive(h, seed: s * 17 + i + k * 5); guard let stop = run.halted else { continue }
                    var apple = w; let seen = stop.from + 60 + 240 * d.unit()
                    if c == 2 || c == 4 { apple.blocked = (at, seen, stop.to, exp(0.4 * d.bell())) }; if c == 4 { var j = crawl; j.starts = seen; apple.jams.append(j) }
                    done += 1
                    _ = trip(apple, run, known, adaptive: true, live: true, into: &trash) { t, now, left in guard t.stretch == i else { return }
                        if now > stop.from + 90, now < stop.to { a.add(t.seconds - left) } else if now >= stop.to, now < stop.to + 180, left > 20 { b.add(t.seconds - left) } } } }
            lock.lock(); still[c].early += a.early; after[c].early += b.early; count[c] += done; lock.unlock()
        }
        print("Average miss, share promising 20+ s too much. While stopped (after 90 s), then the 3 minutes after moving")
        for c in cases.indices { print(cases[c].padding(toLength: 30, withPad: " ", startingAt: 0), String(format: "%4d stops   %4.0f s %3.0f%%   %4.0f s %3.0f%%", count[c], still[c].mean, still[c].bad, after[c].mean, after[c].bad)) }
    }

    static func run(_ routes: [Route], _ a: [String]) {
        options()
        let from = a.first.flatMap(Int.init) ?? 1, to = a.dropFirst().first.flatMap(Int.init) ?? 6, habits = [0.86, 0.95, 1.04, 1.14]
        typealias Row = (old: [Int: Miss], live: [Int: Miss], new: [Int: Miss])
        let kinds = World.Kind.allCases; nonisolated(unsafe) var rows = [Row](repeating: ([:], [:], [:]), count: kinds.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: kinds.count * habits.count) { n in
            let k = n / habits.count, h = habits[n % habits.count]; var one: Row = ([:], [:], [:]), trash: [Int: Miss] = [:], known = Learner()
            for s in 1...4 { let w = World(routes[s % 2], .normal, seed: 9000 + s + n * 10); known = trip(w, w.drive(h, seed: s), known, adaptive: true, live: true, into: &trash) }
            for s in from...to { for r in routes { let w = World(r, kinds[k], seed: s * 101 + n), run = w.drive(h, seed: s * 13 + n)
                _ = trip(w, run, known, adaptive: false, live: false, into: &one.old); _ = trip(w, run, known, adaptive: false, live: true, into: &one.live); _ = trip(w, run, known, adaptive: true, live: true, into: &one.new) } }
            lock.lock(); for m in marks + [bounce, hours, readUp, -10, -11, -12, -13] { rows[k].old[m, default: Miss()].early += one.old[m]?.early ?? []; rows[k].live[m, default: Miss()].early += one.live[m]?.early ?? []; rows[k].new[m, default: Miss()].early += one.new[m]?.early ?? [] }; lock.unlock()
        }
        // At a red light the number may not climb.
        let q = World(routes[1], .manyLights, seed: 77), e = TurnEngine(route: q.route); var was = -1.0, climbs = 0, stops = 0, stretch = -1, halt = 0.0
        for f in q.drive(1, seed: 5).fixes { let i = e.update(f); if f.speed < 0.7 { halt += 1; if halt > 3, halt < 88, i.stretch == stretch, was >= 0 { stops += 1; if i.seconds > was + 1 { climbs += 1 } }; was = i.seconds } else { halt = 0; was = -1 }; stretch = i.stretch }
        print("Seconds waiting at lights: \(stops). Times the number climbed: \(climbs)")
        // The made-up world itself must be sane: cars stop at lights, and a perfect traffic service is right on average.
        var said = 0.0, took = 0.0, still = 0, ticks = 0
        for s in 1...12 { let w = World(routes[s % 2], .manyLights, seed: 500 + s), g = w.drive(1, seed: s); said += w.expected(0, w.r.length, at: 0); took += Double(g.truth.count); ticks += g.truth.count; still += zip(g.truth, g.truth.dropFirst()).filter { $1 - $0 < 0.1 }.count }
        print(String(format: "World check: a normal driver takes %.2f of the perfect prediction, standing still %.0f%% of the time", took / said, 100 * Double(still) / Double(ticks)))
        print("Average miss in seconds with 300 / 120 / 60 / 30 s truly left, then how often it promised 20+ s too much (120 / 60 / 30)")
        func line(_ x: [Int: Miss]) -> String { marks.map { String(format: "%4.0f", x[$0]!.mean) }.joined() + "   " + marks.dropFirst().map { String(format: "%3.0f%%", x[$0]!.bad) }.joined() + String(format: "   up %4.1f/hr, as read %4.1f", Double(x[bounce]?.early.count ?? 0) / max(0.01, (x[hours]?.early ?? []).reduce(0, +)), Double(x[readUp]?.early.count ?? 0) / max(0.01, (x[hours]?.early ?? []).reduce(0, +))) }
        var all: Row = ([:], [:], [:])
        for (k, kind) in kinds.enumerated() { let q = rows[k]; print("\(kind.rawValue)  (\(q.new[60]!.early.count) turns)\n   as tested before  \(line(q.old))\n   with live traffic \(line(q.live))\n   new               \(line(q.new))")
            for m in marks + [bounce, hours, readUp, -10, -11, -12, -13] { all.old[m, default: Miss()].early += q.old[m]?.early ?? []; all.live[m, default: Miss()].early += q.live[m]?.early ?? []; all.new[m, default: Miss()].early += q.new[m]?.early ?? [] } }
        func bench(_ x: [Int: Miss]) -> String { let g = [-10, -11, -12, -13].map { x[$0]?.mean ?? 0 }; return g.map { String(format: "%4.0f%%", $0) }.joined() + String(format: "   overall %.0f%%", g.reduce(0, +) / 4) }
        print("Transit benchmark (0-3, 3-6, 6-10, 10-15 min away)\n   before  \(bench(all.live))\n   new     \(bench(all.new))")
        print("ALL\n   as tested before  \(line(all.old))\n   with live traffic \(line(all.live))\n   new               \(line(all.new))")
    }
}
