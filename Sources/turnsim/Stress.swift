import Foundation
import TurnCore
import TurnUI

/// Real roads of every shape, because two routes in Los Angeles prove little. `turnsim roads` saves them (Apple data: kept on the Mac), `turnsim stress` drives them.
enum Stress {
    static let folder = URL(filePath: FileManager.default.currentDirectoryPath).appending(path: "roads")
    static let trips: [(String, Point, Point)] = [
        ("Manhattan grid", Point(40.7527, -73.9772), Point(40.6712, -73.9636)),
        ("New York parkways", Point(40.7580, -73.9855), Point(41.0534, -73.5387)),
        ("Boston tunnels", Point(42.3467, -71.0972), Point(42.3656, -71.0096)),
        ("Cape Cod rotaries", Point(41.7420, -70.6150), Point(41.6525, -70.2881)),
        ("Providence airport", Point(41.7245, -71.4337), Point(41.8268, -71.4025)),
        ("Providence to Newport", Point(41.8268, -71.4025), Point(41.4901, -71.3128)),
        ("Carmel roundabouts", Point(39.9784, -86.1180), Point(39.9560, -86.1600)),
        ("Chicago Wacker", Point(41.8827, -87.6233), Point(41.9742, -87.9073)),
        ("Washington circles", Point(38.9097, -77.0434), Point(38.8893, -77.0502)),
        ("San Francisco hills", Point(37.7955, -122.3937), Point(37.7544, -122.4477)),
        ("Lombard curves", Point(37.8022, -122.4197), Point(37.8080, -122.4177)),
        ("Mulholland", Point(34.1017, -118.3455), Point(34.1250, -118.4790)),
        ("Mountain switchbacks", Point(36.4906, -118.8254), Point(36.5647, -118.7727)),
        ("Long Interstate", Point(34.3917, -118.5426), Point(36.7378, -119.7871)),
        ("Las Vegas Strip", Point(36.0840, -115.1537), Point(36.1699, -115.1398)),
        ("New Jersey jughandles", Point(40.3573, -74.6672), Point(40.5187, -74.4121)),
        ("Detroit Michigan lefts", Point(42.3314, -83.0458), Point(42.5630, -83.1700)),
        ("Houston frontage roads", Point(29.7604, -95.3698), Point(29.9902, -95.3368)),
        ("Seattle ferries", Point(47.6205, -122.3493), Point(47.4502, -122.3088)),
        ("Short hop", Point(34.0720, -118.3577), Point(34.0762, -118.3510)),
        ("Santa Monica to Malibu", Point(34.0101, -118.4960), Point(34.0381, -118.6923)),
        ("Neighborhood", Point(34.0500, -118.5300), Point(34.0780, -118.4740)),
    ]
    @MainActor static func save() async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (n, a, b) in trips {
            let file = folder.appending(path: n.replacingOccurrences(of: " ", with: "-") + ".json"); if FileManager.default.fileExists(atPath: file.path) { continue }
            do { let r = try await AppleRoute.find(n, a, b); try JSONEncoder().encode(r).write(to: file); print(n, r.stretches.count, "turns", Int(r.length / 1609), "mi") } catch { print(n, "no answer:", error.localizedDescription) }
            try? await Task.sleep(for: .milliseconds(1200))
        }
    }
    static func load() -> [Route] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
            .compactMap { try? JSONDecoder().decode(Route.self, from: Data(contentsOf: $0)).untilParked() }
            .map { var r = $0; for i in r.stretches.indices { r.stretches[i].kind = AppleRoute.kind(after: i == 0 ? "" : r.stretches[i - 1].instruction, meters: r.stretches[i].meters) }; return r }
    }

    /// How often does Apple time a stretch the way we drive it? Asks for each stretch as the app does, and when that fails, with the ends nudged.
    /// `turnsim times <first road> <last road>`: a few roads at a time, Apple allows about 50 questions a minute.
    @MainActor static func times(_ a: [String]) async {
        let roads = load(), from = a.first.flatMap(Int.init) ?? 0, to = min(roads.count - 1, a.dropFirst().first.flatMap(Int.init) ?? 3); guard from <= to else { return }
        for q in from...to { let r = roads[q]; var sum = 0.0, missing = 0.0; print("--", r.name)
            func ask(_ x: Double, _ y: Double) async -> (ratio: Double, secs: Double)? { try? await Task.sleep(for: .milliseconds(900)); return try? await AppleRoute.plain(r, from: x, to: y) }
            for i in r.stretches.indices { let x = r.start(of: i), y = r.ends[i]; guard y - x > 150 else { missing += y - x; continue }
                guard let t = await ask(x, y) else { print("  no answer"); continue }
                if abs(t.ratio - 1) < 0.15 { sum += t.secs; continue }
                missing += y - x; var more = ""
                for (n, c) in [("end 30 m early", (x, y - 30)), ("start 30 m late", (x + 30, y)), ("both", (x + 30, y - 30)), ("end 30 m past", (x, min(r.length, y + 30)))] { if let u = await ask(c.0, c.1) { more += String(format: "  %@ %.2f", n, u.ratio) } }
                print(String(format: "  FAIL %5.0f m ratio %.2f  after \"%@\" before \"%@\"%@", y - x, t.ratio, i == 0 ? "start" : r.stretches[i - 1].instruction, r.stretches[i].instruction, more)) }
            print(String(format: "  timed %.1f min, %.1f mi with no time of %.1f", sum / 60, missing / 1609, r.length / 1609)) }
    }

    /// How the app reads each of Apple's sentences.
    static func read() {
        for r in load() { print("--", r.name); for s in r.stretches { let m = Move(s.instruction)
            print("  \(s.kind == .freeway ? "FWY" : "st ") \(String(format: "%6.2f mi", s.meters / 1609.34))  \(m.kind.rawValue) | \(m.shield.map { $0.system + " " + $0.number + " " } ?? "")\(m.title) | \(m.exit ?? "-") | \(s.instruction)") } }
    }

    /// Drives every road several times, then goes straight past every turn once.
    static func run(_ a: [String]) {
        let from = a.first.flatMap(Int.init) ?? 1, to = a.dropFirst().first.flatMap(Int.init) ?? 3, roads = load(), lock = NSLock(), show = a.contains("show")
        struct Sum { var secs = 0, off = 0, wrongTurn = 0, lost = 0, drives = 0, unfinished = 0, turns = 0, silent = 0, miss: [Int: Hard.Miss] = [:], noticed: [Double] = [], never = 0, notes: [String] = [] }
        nonisolated(unsafe) var all = [Sum](repeating: Sum(), count: roads.count)
        DispatchQueue.concurrentPerform(iterations: roads.count) { q in let r = roads[q]; var s = Sum()
            for seed in from...to { for kind in [World.Kind.normal, .badGPS] {
                let w = World(r, kind, seed: seed * 101 + q), run = w.drive([0.86, 0.95, 1.04, 1.14][(seed + q) % 4], seed: seed * 13 + q), e = TurnEngine(route: w.route); s.drives += 1
                var spoke: Set<Int> = [], wrong = 0, place = 0, there = false, was = 0.0
                for f in run.fixes { if was > 0, f.time - was > 1 { for n in 1..<Int(f.time - was) where e.blind(now: was + Double(n)) != nil { spoke.insert(e.info(now: was).stretch) } }; was = f.time; let i = e.update(f); s.secs += 1; let truth = run.truth[Int(f.time) - 1], real = run.turns.firstIndex { $0 > f.time } ?? r.ends.count - 1
                    if i.offRoute { s.off += 1; if s.notes.count < 6, show { s.notes.append("\(kind.rawValue) off route at \(Int(truth)) m, turn \(real), \(r.stretches[real].instruction)") } }
                    if i.arrived { there = true; if r.length - truth > 160 { s.unfinished += 1; s.notes.append("arrived \(Int(r.length - truth)) m early") }; break }
                    if i.say != nil, i.act { spoke.insert(i.stretch) }
                    // A few seconds either side of the corner is fine.
                    wrong = i.stretch != real && abs(truth - r.ends[min(i.stretch, real)]) > 70 ? wrong + 1 : 0; if wrong == 5 { s.wrongTurn += 1; if show, s.notes.count < 6 { s.notes.append("\(kind.rawValue) on turn \(i.stretch), really \(real), at \(Int(truth)) m") } }
                    place = !i.offRoute && abs(e.progress - truth) > 150 ? place + 1 : 0; if place == 5 { s.lost += 1 }
                    for m in Hard.marks where Int(run.turns[min(real, run.turns.count - 1)] - f.time) == m && i.stretch == real { s.miss[m, default: .init()].add(i.seconds - Double(m)) }
                }
                if !there { s.unfinished += 1 }
                for i in r.stretches.indices.dropLast() where r.ends[i] - r.start(of: i) > 60 { s.turns += 1; if !spoke.contains(i) { s.silent += 1; if show, s.notes.count < 6 { s.notes.append("\(kind.rawValue) no warning: \(Int(r.ends[i] - r.start(of: i))) m, \(r.stretches[i].instruction)") } } }
            } }
            // Straight past each turn: keep the direction held just before it.
            let w = World(r, .normal, seed: 7 + q), run = w.drive(1, seed: 3 + q)
            for i in r.stretches.indices.dropLast() { let end = r.ends[i], way = r.heading(at: max(0, end - 30), ahead: 20), bend = Route.turn(way, r.heading(at: end + 15, ahead: 40)); guard bend > 25, end - r.start(of: i) > 80 else { continue }
                let e = TurnEngine(route: w.route), corner = r.point(at: end), v = r.stretches[i].kind == .freeway ? 25.0 : 12; var d = Dice(i + 5), t = 0.0, seen: Double?, parked = false
                for f in run.fixes { if run.truth[Int(f.time) - 1] >= end - 5 { t = f.time; break }; e.update(f) }
                for n in 1...60 { var p = corner.moved(Double(n) * v, toward: way); p = p.moved(4 * abs(d.bell()), toward: 360 * d.unit())
                    let i = e.update(Fix(time: t + Double(n), point: p, accuracy: 8, speed: v, course: (way + 6 * d.bell() + 720).truncatingRemainder(dividingBy: 360)))
                    if i.arrived { parked = true }; if i.offRoute { seen = Double(n); break } }
                if parked { continue }                                     // next door to the place: that counts as arriving
                if let seen { s.noticed.append(seen); if show, seen > 12 { s.notes.append("missed turn noticed after \(Int(seen)) s: bend \(Int(bend)), \(r.stretches[i].instruction)") } } else { s.never += 1; s.notes.append("missed turn NEVER noticed: bend \(Int(bend)), \(r.stretches[i].instruction)") }
            }
            lock.lock(); all[q] = s; lock.unlock()
        }
        print("road                      turns | off route  wrong turn  wrong place  no ending  no warning | missed turn noticed: average, worst, never | miss at 5 / 2 / 1 min / 30 s")
        for (q, r) in roads.enumerated() { let s = all[q]; func m(_ k: Int) -> String { s.miss[k].map { String(format: "%4.0f", $0.mean) } ?? "   -" }
            print(r.name.padding(toLength: 25, withPad: " ", startingAt: 0), String(format: "%5d | %8.2f%% %9d %11d %10d %8d/%d | %5.1f %5.0f %4d |", r.stretches.count, 100 * Double(s.off) / Double(max(1, s.secs)), s.wrongTurn, s.lost, s.unfinished, s.silent, s.turns, s.noticed.reduce(0, +) / Double(max(1, s.noticed.count)), s.noticed.max() ?? 0, s.never), Hard.marks.map(m).joined())
            for n in s.notes { print("      ", n) } }
        let seen = all.flatMap(\.noticed)
        print(String(format: "ALL: off route %.2f%%, wrong turn %d, wrong place %d, no ending %d of %d, no warning %d of %d, missed turns noticed in %.1f s (%d never of %d)", 100 * Double(all.reduce(0) { $0 + $1.off }) / Double(max(1, all.reduce(0) { $0 + $1.secs })), all.reduce(0) { $0 + $1.wrongTurn }, all.reduce(0) { $0 + $1.lost }, all.reduce(0) { $0 + $1.unfinished }, all.reduce(0) { $0 + $1.drives }, all.reduce(0) { $0 + $1.silent }, all.reduce(0) { $0 + $1.turns }, seen.reduce(0, +) / Double(max(1, seen.count)), all.reduce(0) { $0 + $1.never }, seen.count + all.reduce(0) { $0 + $1.never }))
    }
}
