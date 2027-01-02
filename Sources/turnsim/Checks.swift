import Foundation
import TurnCore
import TurnUI

enum Checks {
    static var failed = 0
    static func ok(_ name: String, _ pass: Bool, _ detail: String = "") {
        print(pass ? "PASS" : "FAIL", name, detail); if !pass { failed += 1 }
    }
    static func mean(_ a: [Double]) -> Double { a.isEmpty ? .nan : a.reduce(0, +) / Double(a.count) }

    /// How far off the shown time was, sampled when the turn was truly 5, 2 and 1 minutes away.
    static func misses(_ r: Route, _ d: Drive, _ learner: Learner) -> [Int: [(ours: Double, bySpeed: Double)]] {
        let e = TurnEngine(route: r, learner: learner); var out: [Int: [(Double, Double)]] = [:]
        for f in d.fixes {
            let i = e.update(f), left = d.turnTimes[i.stretch] - f.time
            for mark in [300, 120, 60] where Int(left) == mark {
                out[mark, default: []].append((abs(i.seconds - left), abs(min(i.meters / max(f.speed, 1), 3600) - left)))
            }
        }
        return out.mapValues { $0.map { (ours: $0.0, bySpeed: $0.1) } }
    }

    static func run(_ routes: [Route]) {
        guard routes.count == 2 else { print("Run `turnsim fetch` first."); exit(1) }
        let r = routes[0], me = Driver()

        MainActor.assumeIsolated {
            let none = SignSize.all; Phone.island = { true }; let all = SignSize.all
            // A real iPhone keeps floating windows about the same height, so the narrower picture covers less.
            ok("Small covers less of the map than Big", SignSize.small.shape.width / SignSize.small.shape.height < SignSize.big.shape.width / SignSize.big.shape.height * 0.8)
            ok("Locked is offered only on phones with the strip", none == [.big, .small] && all == [.big, .small, .top])
        }
        let noon = Date(timeIntervalSince1970: 1_798_747_200), la = Point(34.05, -118.25)          // Dec 31 2026, noon in Los Angeles
        ok("night colors follow the sun", !Sun.down(at: la, noon) && !Sun.down(at: la, noon.addingTimeInterval(4.6 * 3600)) && Sun.down(at: la, noon.addingTimeInterval(5.2 * 3600)) && Sun.down(at: la, noon.addingTimeInterval(-5.4 * 3600)))
        // 1. Learning: 12 practice drives, then 40 new ones.
        var learned = Learner()
        for seed in 1...12 { for q in routes {
            let e = TurnEngine(route: q, learner: learned); for f in Drive(q, me, seed: seed).fixes { e.update(f) }; learned = e.learner
        } }
        print(String(format: "Learned: freeway %.2f (real habit %.2f), street %.2f (real habit %.2f)",
                     learned.ratio(.freeway), me.freeway, learned.ratio(.street), me.street))
        ok("learns freeway habit", abs(learned.ratio(.freeway) - me.freeway) < 0.05)
        ok("learns street habit", abs(learned.ratio(.street) - me.street) < 0.06)
        var plain: [Int: [Double]] = [:], ours: [Int: [Double]] = [:], speed: [Int: [Double]] = [:]
        for seed in 101...140 { for q in routes {
            let d = Drive(q, me, seed: seed)
            for (k, v) in misses(q, d, Learner()) { plain[k, default: []] += v.map(\.ours); speed[k, default: []] += v.map(\.bySpeed) }
            for (k, v) in misses(q, d, learned) { ours[k, default: []] += v.map(\.ours) }
        } }
        print("Average miss, in seconds, on 40 new simulated drives per route:")
        for k in [300, 120, 60] {
            print(String(format: "  true time left %3d s: Apple only %3.0f, with learning %3.0f, distance/speed %4.0f  (%d turns)", k, mean(plain[k]!), mean(ours[k]!), mean(speed[k]!), ours[k]!.count))
        }
        ok("learning helps at 5 minutes", mean(ours[300]!) < mean(plain[300]!))

        // 2. A normal drive.
        let d = Drive(r, me, seed: 7), e = TurnEngine(route: r)
        var said: [String] = [], worst = 0.0, off = false, backwards = false, prev = 0.0
        for f in d.fixes { let i = e.update(f)
            worst = max(worst, abs(e.progress - d.truth[Int(f.time) - 1])); off = off || i.offRoute
            backwards = backwards || e.progress < prev; prev = e.progress; if let s = i.say { said.append("\(i.stretch) \(s)") } }
        ok("arrives", e.info(now: d.fixes.last!.time).arrived)
        ok("follows the road", worst < 90, String(format: "(worst %.0f m)", worst))
        ok("no false off-route", !off); ok("never counts backwards", !backwards)
        ok("no turn announced twice", Set(said).count == said.count, "(\(said.count) prompts)")

        // 3. Every drive: no false off-route, everyone arrives.
        var falseOff = 0, notArrived = 0
        for seed in 200...449 { for q in routes { let e = TurnEngine(route: q), d = Drive(q, me, seed: seed); var o = false
            for f in d.fixes { o = e.update(f).offRoute || o }; if o { falseOff += 1 }; if !e.info(now: 0).arrived { notArrived += 1 } } }
        ok("500 drives, none wrongly off-route", falseOff == 0, "(\(falseOff))"); ok("500 drives all arrive", notArrived == 0, "(\(notArrived))")

        // 3b. Parked phones send few fixes: that isn't lost GPS. Moving and silent is.
        do {
            let a = r.point(at: 60), still = TurnEngine(route: r), moving = TurnEngine(route: r)
            still.update(Fix(time: 100, point: a, accuracy: 5, speed: 0)); moving.update(Fix(time: 100, point: a, accuracy: 5, speed: 12))
            ok("parked isn't lost GPS, moving and silent is", !still.info(now: 130).stale && still.info(now: 150).stale && moving.info(now: 106).stale)
        }
        // 3c. Yellow comes with the voice, never goes back to green before the turn, and "Now" means now.
        do {
            var back = 0, early = 0, silent = 0, turns = 0
            for q in routes { for seed in 1...6 { let e = TurnEngine(route: q); var was = false, at = -1
                for f in Drive(q, me, seed: seed).fixes { let i = e.update(f); if i.offRoute || i.arrived { continue }
                    if i.stretch != at { at = i.stretch; was = false; turns += 1 }
                    if was, !i.act { back += 1 }; was = i.act
                    if i.here, i.meters > 150 { early += 1 }; if let s = i.say, s.hasPrefix("In "), !s.contains("about"), !i.act { silent += 1 } } } }
            ok("yellow stays on until the turn, and the voice never beats it", back == 0 && silent == 0, "(\(turns) turns, back \(back), voice first \(silent))"); ok("\"Now\" only at the turn", early == 0, "(\(early))")
        }
        // 3d. The arrival time keeps Apple's whole-trip time, even after the shorter turn-by-turn times come in.
        do {
            var g = r; for i in g.stretches.indices { g.stretches[i].guessed = true }
            let e = TurnEngine(route: g), before = e.info(now: 0).total; for i in g.stretches.indices { e.refresh(i, seconds: g.stretches[i].seconds * 0.9) }
            ok("arrival time doesn't shrink when turns get timed", abs(e.info(now: 0).total / before - 1) < 0.03, String(format: "(%.1f, then %.1f min)", before / 60, e.info(now: 0).total / 60))
        }
        // 4. GPS drops out for 40 seconds (tunnel, garage).
        let t = Drive(r, me, seed: 9, dropGPS: 300...340), e2 = TurnEngine(route: r); var after = Double.nan
        for f in t.fixes { if f.time == 341 { ok("screen fades when GPS stops", e2.info(now: 346).stale) }
            e2.update(f); if f.time == 350 { after = abs(e2.progress - t.truth[349]) } }
        ok("finds itself again after GPS returns", after < 60, String(format: "(%.0f m)", after))

        // 5. Leaves the route, 40 times at different places; then U-turns.
        for (name, turn) in [("wrong turn", false), ("U-turn", true)] {
            var waits: [Double] = [], gone: [Double] = []
            for seed in 0..<40 { let q = routes[seed % 2], at = Double(200 + seed * 25)
                let w = turn ? Drive(q, me, seed: 300 + seed, uTurnAt: at) : Drive(q, me, seed: 300 + seed, leaveAt: at)
                // Count from when the car has really gone 60 m, not from a red light.
                let real = w.fixes.first { $0.time > at && $0.point.meters(to: q.point(at: w.truth[Int(at)])) > 60 }?.time ?? at
                let e3 = TurnEngine(route: q); var caught = 999.0, far = 9999.0
                for f in w.fixes where caught == 999 { if e3.update(f).offRoute, f.time > at { caught = f.time - real; far = f.point.meters(to: q.point(at: w.truth[Int(at)])) } }
                if CommandLine.arguments.contains("-v"), far > 200 { let i = e3.info(now: 0); print("   ", name, seed, q.name, "at \(at)s", String(format: "%.0f m, progress %.0f truth %.0f", far, e3.progress, w.truth[Int(at)]), i.instruction) }
                gone.append(far)
                waits.append(caught) }
            ok("notices a \(name) (40 tries)", gone.sorted()[37] <= 200, String(format: "(caught after: typical %.0f m, 38 of 40 within %.0f m, worst %.0f m)", gone.sorted()[20], gone.sorted()[37], gone.max()!))
        }

        // 6. Safety rails.
        var one = Learner(); one.add(kind: .street, predicted: 120, actual: 1200)
        ok("one terrible stretch barely moves it", one.ratio(.street) < 1.06, String(format: "(%.3f)", one.ratio(.street)))
        let bad = TurnEngine(route: r); bad.update(Fix(time: 1, point: Point(0, 0), accuracy: 900, speed: 0)); ok("ignores useless GPS", bad.progress == 0)
        ok("words", Words.time(8) == "now" && Words.time(44) == "45 sec" && Words.time(58) == "1 min" && Words.time(660) == "11 min" && Words.distance(7242) == "4.5 mi" && Words.distance(100) == "350 ft")
        let back = try! JSONDecoder().decode(Learner.self, from: JSONEncoder().encode(learned))
        ok("remembers after closing", back.ratio(.freeway) == learned.ratio(.freeway))

        // 7. Bugs an outside review found on Dec 29. Each of these failed before.
        func P(_ x: Double, _ y: Double) -> Point { Point(34 + y / 110_540, -118 + x / (111_320 * cos(34 * Double.pi / 180))) }
        func go(_ x: Double, _ y: Double, _ t: Int, _ v: Double) -> Fix { Fix(time: Double(t), point: P(x, y), accuracy: 8, speed: v) }
        let S = Route(name: "straight", line: [P(0, 0), P(0, 10_000)], stretches: [Stretch(instruction: "Take the exit", meters: 10_000, seconds: 400, kind: .freeway)])
        let L = Route(name: "corner", line: [P(0, 0), P(0, 1000), P(1000, 1000)], stretches: [Stretch(instruction: "Turn right", meters: 1000, seconds: 100, kind: .street), Stretch(instruction: "Arrive", meters: 1000, seconds: 100, kind: .street)])
        var stuck = 0
        for seed in 1...100 { for q in routes {
            let start = Double(200 + seed * 8), w = Drive(q, me, seed: 600 + seed, dropGPS: start...(start + 40)), e = TurnEngine(route: q); var first = true, lost = false, at = 0.0
            for f in w.fixes { var g = f
                if f.time > start + 40, first { first = false; g.point.lat += 80 / 110_540 }
                let i = e.update(g); if f.time == start + 60 { at = e.progress; lost = i.offRoute || abs(e.progress - w.truth[Int(f.time) - 1]) > 90 } }
            if lost { stuck += 1; if CommandLine.arguments.contains("-v") { let k = Int(start) + 59; print("    lost:", q.name, seed, "at \(start)", String(format: "progress %.0f truth %.0f (before tunnel %.0f)", at, w.truth[min(k, w.truth.count - 1)], w.truth[Int(start) - 1]), e.info(now: 0).offRoute) } } } }
        ok("tunnel, then a bad first fix (200 tries)", stuck == 0, "(\(stuck) still lost 20 s later)")
        let e4 = TurnEngine(route: S); var sawOff = false, end = false
        for k in 1...300 { end = e4.update(go(k > 100 && k < 140 ? 150 : 0, Double(k) * 25, k, 25)).offRoute; sawOff = sawOff || end }
        ok("leaves the road 40 s, then comes back", sawOff && !end && abs(e4.progress - 7500) < 30, String(format: "(progress %.0f of 7500)", e4.progress))
        let e5 = TurnEngine(route: S); for k in 1...40 { e5.update(go(0, Double(k) * 25, k, 25)) }
        for k in 41...80 { e5.update(go(Double(k - 40) * 15, 1000, k, 15)) }                      // drives off sideways
        for k in 81...160 { e5.update(go(600 - Double(k - 80) * 15, 1500, k, 15)) }               // later crosses the route
        ok("crossing the route isn't rejoining it", e5.info(now: 160).offRoute)
        // 9. From the Dec 31 review. Straight past the corner at 30 mph: how long does it keep saying "Now"?
        for (name, course) in [("with a heading", 0.0), ("without one", -1.0)] { var worst = 0.0
            for seed in 1...100 { var dice = Dice(seed), y = 0.0, t = 0; let e = TurnEngine(route: L); var caught = 99.0
                while y < 1400 { t += 1; y += 13.4; var f = go(dice.bell() * 4, y + dice.bell() * 4, t, 13.4); f.course = course; if e.update(f).offRoute, y > 1000 { caught = (y - 1000) / 13.4; break } }
                worst = max(worst, caught) }
            ok("missed turn noticed \(name)", worst <= (course >= 0 ? 6 : 10), String(format: "(worst of 100: %.1f s after the corner)", worst)) }
        var G = L; G.stretches[0].guessed = true; G.stretches[0].seconds = 300; let eg = TurnEngine(route: G); var told = false, unknown = true
        for k in 1...30 { let i = eg.update(go(0, Double(k) * 13, k, 13)); told = told || i.say?.contains("minute") == true; unknown = unknown && i.guessed && i.posts.isEmpty }
        eg.refreshCurrent(from: eg.progress, seconds: 60)
        ok("a guessed time is never shown", unknown && !told && !eg.info(now: 30).guessed)
        ok("half minutes round down", Words.time(119) == "1\u{00BD} min" && Words.time(89) == "1 min" && Words.time(179) == "2\u{00BD} min" && Words.time(180) == "3 min" && Words.full(Words.time(100)) == "1 and a half minutes")
        do { let e = TurnEngine(route: L); var i = e.info(now: 0), early = false, y = 0.0, t = 0
            while y < 900 { t += 1; y += 27; i = e.update(go(0, min(y, 900), t, 27)) }; early = i.here
            for _ in 0..<60 { t += 1; i = e.update(go(0, 900, t, 0)) }; let waiting = i.here, yellow = i.act
            while y < 990 { t += 1; y += 5; i = e.update(go(0, min(y, 990), t, 5)) }
            do { let e = TurnEngine(route: L); var i = e.info(now: 0), t = 0, y = 0.0
                while y < 930 { t += 1; y += 13; i = e.update(go(0, min(y, 930), t, 13)) }; let moving = Words.time(i)
                for k in 0..<40 { t += 1; y += k % 10 == 9 ? 2 : 0; i = e.update(go(0, y, t, k % 10 == 9 ? 2 : 0)) }; let line = Words.time(i)
                for _ in 0..<2 { t += 1; y += 6; i = e.update(go(0, y, t, 6)) }
                ok("waiting in line for the turn shows no seconds", moving.contains("sec") && line == "<1 min" && !i.held, "(\(moving), \(line), \(Words.time(i)))") }
            do { let M = Route(name: "other way", line: [P(0, 0), P(0, 500), P(-2000, 500)], stretches: [Stretch(instruction: "Turn left", meters: 500, seconds: 50, kind: .street), Stretch(instruction: "Arrive", meters: 2000, seconds: 200, kind: .street)])
                let e = TurnEngine(route: L); var t = 0, after = -1, i = e.info(now: 0), crossing = false
                func f(_ x: Double, _ y: Double, _ c: Double) -> Fix { t += 1; var g = go(x, y, t, 12); g.course = c; return g }
                for k in 1...41 { e.update(f(0, Double(k) * 12, 0)) }
                for k in 1...30 { let g = f(Double(k) * -12, 500, 270); i = e.update(g); if i.offRoute, after < 0, let at = M.joined(g) { after = k; e.replace(route: M, at: at) } }
                crossing = M.joined(f(-900, 500, 0)) != nil
                ok("takes the other way: changes to it at once", after > 0 && after <= 8 && i.stretch == 1 && !i.offRoute && abs(e.progress - 860) < 40 && !crossing, "(after \(after) s, \(Int(e.progress)) of 860 m)") }
            do { let e = TurnEngine(route: S); var i = e.info(now: 0), t = 0, y = 0.0
                while y < 5000 { t += 1; y += 25; i = e.update(go(0, y, t, 25)) }; let before = i.seconds
                for _ in 0..<600 { t += 1; i = e.update(go(0, y, t, 0)) }; let during = i.seconds
                for _ in 0..<60 { t += 1; y += 25; i = e.update(go(0, y, t, 25)) }
                let left = (10_000 - y) / 25; ok("a 10 minute stop doesn't make the rest of the road look slow", abs(during - before) < 10 && i.seconds < left * 1.25, String(format: "(%.0f s before, %.0f during; after it %.0f with %.0f left)", before, during, i.seconds, left)) }
            ok("stuck in line 100 m back isn't \"Now\", the corner is", early && !waiting && yellow && i.here, "(\(early) \(waiting) \(yellow) \(i.here))") }
        for (stop, most) in [(10.0, 10), (15.0, 2), (20.0, 0)] { var flips = 0
            for seed in 1...200 { var dice = Dice(seed), y = 0.0, t = 0, flip = false; let e = TurnEngine(route: L)
                while y < 1000 - stop { t += 1; y = min(y + 13, 1000 - stop); e.update(go(dice.bell() * 4, y + dice.bell() * 4, t, 13)) }
                for _ in 0..<60 { t += 1; flip = e.update(go(dice.bell() * 4, y + dice.bell() * 4, t, 0)).stretch == 1 || flip }
                if flip { flips += 1 } }
            ok("turn stays up at a red light \(Int(stop)) m before it", flips <= most, "(\(flips) of 200 slipped)") }
        func habit(wait: Int, midStop: Int) -> Double { let e = TurnEngine(route: L); var t = 0
            for _ in 0..<wait { t += 1; e.update(go(0, 0, t, 0)) }
            for k in 0..<201 { t += 1; e.update(k <= 100 ? go(0, Double(k) * 10, t, 10) : go(Double(k - 100) * 10, 1000, t, 10))
                if k == 50 { for _ in 0..<midStop { t += 1; e.update(go(0, 500, t, 0)) } } }
            return e.learner.ratio(.street) }
        ok("doesn't learn from sitting parked or a gas stop", abs(habit(wait: 300, midStop: 0) - habit(wait: 0, midStop: 0)) < 0.003 && abs(habit(wait: 0, midStop: 400) - 1) < 0.01,
           String(format: "(normal %.3f, parked first %.3f, gas stop %.3f)", habit(wait: 0, midStop: 0), habit(wait: 300, midStop: 0), habit(wait: 0, midStop: 400)))
        let slow = Route(name: "slow", line: [P(0, 0), P(0, 600), P(600, 600)], stretches: [Stretch(instruction: "Turn right", meters: 600, seconds: 300, kind: .street), Stretch(instruction: "Arrive", meters: 600, seconds: 60, kind: .street)])
        let e6 = TurnEngine(route: slow); var warned = 0.0
        for k in 1...50 { let i = e6.update(go(0, Double(k) * 13, k, 13)); if let s = i.say, s.hasPrefix("Turn") || s.hasPrefix("In "), !s.contains("minute"), warned == 0 { warned = i.meters / 13 } }
        ok("warns in time on a slow street taken fast", warned >= 9, String(format: "(%.0f s before the turn)", warned))
        // Round 2 of the outside review: a jam that forms on the stretch being driven.
        func jam(_ told: Bool, at when: Int = 200) -> (shown: Double, ratio: Double) { let e = TurnEngine(route: S); var t = 0, y = 0.0, shown = 0.0
            while y < 10_000 { let v = y < 2000 ? 25.0 : 5.0; t += 1; y += v; e.update(go(0, y, t, v))
                if told, t % 60 == 0 { let left = 10_000 - y; func real(_ to: Double) -> Double { max(0, min(to, 2000) - y) / 25 + max(0, to - max(y, 2000)) / 5 }
                    e.refreshCurrent(from: e.progress, seconds: max(1, real(y + left)), near: e.nearPoint.map { ($0, real($0)) }) }
                if t == when { shown = e.info(now: Double(t)).seconds } }
            return (shown, e.learner.ratio(.freeway)) }
        let truth = 80.0 + 1600 - 200, blind = jam(false), knows = jam(true), later = jam(true, at: 480), gone = truth - 280
        ok("sees a jam that forms on the way to this turn", knows.shown > truth * 0.8 && knows.shown <= truth && abs(later.shown / gone - 0.95) < 0.06 && abs(blind.shown - truth) > 600, String(format: "(2 min in: true %.0f s, shown %.0f, without the update %.0f; 7 min in: true %.0f, shown %.0f)", truth, knows.shown, blind.shown, gone, later.shown))
        ok("doesn't blame the driver for that jam", knows.ratio == 1, String(format: "(%.3f)", knows.ratio))
        let e7 = TurnEngine(route: L); for k in 1...30 { e7.update(go(0, Double(k) * 10, k, 10)) }
        let same = e7.info(now: 30).seconds; e7.refreshCurrent(from: e7.progress, seconds: L.stretches[0].seconds * (1000 - e7.progress) / 1000); let kept = e7.info(now: 30).seconds
        for k in 31...130 { e7.update(k <= 100 ? go(0, Double(k) * 10, k, 10) : go(Double(k - 100) * 10, 1000, k, 10)) }
        ok("an unchanged traffic time changes nothing, and learning continues", abs(kept - same) < 0.5 && e7.info(now: 130).stretch == 1 && e7.learner.minutesLearned(.street) > 0 && abs(e7.info(now: 130).seconds - 70) < 6)   // leans up to 5% early on purpose
        let bowl = Point(34.1613, -118.1676)
        func lands(_ s: String, _ name: String? = nil) -> Bool { if case .place(let p, let n)? = MapLink(s) { return p.meters(to: bowl) < 5 && n == name }; return false }
        ok("reads links from Google Maps, Waze and Apple Maps", lands("https://www.google.com/maps/place/Rose+Bowl+Stadium/@34.10,-118.20,17z/data=!3m1!4b1!4m6!3m5!1s0x0:0x0!8m2!3d34.1613!4d-118.1676!16z", "Rose Bowl Stadium")
           && lands("https://www.google.com/maps/dir/34.0720,-118.3577/34.1613,-118.1676/@34.1,-118.2,12z/data=!3m1") && lands("Meet here https://www.google.com/maps/dir/?api=1&destination=34.1613%2C-118.1676") && lands("https://waze.com/ul?ll=34.1613%2C-118.1676&navigate=yes")
           && lands("https://www.waze.com/live-map/directions?to=ll.34.1613%2C-118.1676") && lands("https://maps.apple.com/?ll=34.1613,-118.1676&q=Rose%20Bowl", "Rose Bowl") && lands("https://maps.apple.com/place?coordinate=34.1613,-118.1676&name=Rose%20Bowl", "Rose Bowl"))
        ok("knows short links, plain words and strangers' links apart", MapLink("https://maps.app.goo.gl/abc123") == .short(URL(string: "https://maps.app.goo.gl/abc123")!) && MapLink("https://maps.apple.com/?daddr=1001+Rose+Bowl+Dr") == .words("1001 Rose Bowl Dr") && MapLink("rose bowl") == nil && MapLink("https://google.com.evil.site/maps/dir/1,2/3,4") == nil && MapLink("https://notwaze.com/ul?ll=1,2") == nil)
        ok("its own links come back to the same place", Partner.allCases.dropFirst().allSatisfy { lands($0.link(to: bowl)!.absoluteString) })
        let signs: [(String, Move.Kind, String, String)] = [   // Apple's sentence, arrow, name on the sign, "exit/shield"
            ("Keep left to merge onto I-105 East toward Norwalk", .keepLeft, "East", "/I105"), ("Turn left to merge onto CA-2 North", .left, "North", "/CA2"), ("Take a slight right turn to merge onto I-105 East", .slightRight, "East", "/I105"),
            ("Take the exit on the left", .exitLeft, "Exit left", "/"), ("Take the exit to merge onto I-110 North toward Los Angeles", .exitRight, "North", "/I110"), ("Turn right onto Left St", .right, "Left St", "/"), ("Turn left onto Wright Ave", .left, "Wright Ave", "/"),
            ("Make a U-turn", .uturn, "Make a U-turn", "/"), ("Merge onto I-10 West", .straight, "West", "/I10"), ("Take exit 24B onto Hill Street toward Dodger Stadium", .exitRight, "Hill Street", "24B/"), ("Keep left on CA-110 N toward I-5 North", .keepLeft, "North", "/CA110"),
            ("Keep left toward Dodger Stadium", .keepLeft, "Dodger Stadium", "/"), ("Take the exit toward Vermont Ave, Hoover St", .exitRight, "Vermont Ave", "/"), ("Turn left", .left, "Turn left", "/"), ("Take a left", .left, "Turn left", "/"),
            ("Prepare to park your car", .arrive, "Arrive", "/"), ("Arrive at the destination", .arrive, "Arrive", "/"), ("Keep right onto Linda Vista Ave", .keepRight, "Linda Vista Ave", "/"),
            ("The destination is on your left", .arrive, "On your left", "/"), ("Prepare to park your car near W Lower Level T2 St", .arrive, "Arrive", "/"), ("Take a slight left turn to merge onto IH-45 North toward Dallas", .slightLeft, "North", "/I45"), ("Keep left toward I-95 North, Cr Bronx Expwy", .keepLeft, "North", "/I95"),
            ("Take exit 770C on the left onto I-69 North, US-59 North toward Cleveland", .exitLeft, "North", "770C/I69"), ("Take exit 43B on the left onto Kennedy Expy, Kennedy Expwy West toward O'Hare - Rockford", .exitLeft, "Kennedy Expy", "43B/"), ("Use the roundabout to make a U-turn", .uturn, "Make a U-turn", "/"),
            ("Turn left onto RT-238", .left, "", "/RT238"), ("Make a U-turn at El Medio Ave", .uturn, "Make a U-turn", "/")]
        let wrong = signs.compactMap { q -> String? in let m = Move(q.0), tag = "\(m.exit ?? "")/\(m.shield.map { $0.system + $0.number } ?? "")"
            return m.kind == q.1 && m.title == q.2 && tag == q.3 ? nil : "\(q.0) -> \(m.kind) '\(m.title)' \(tag)" }
        ok("every sentence becomes the right arrow and sign", wrong.isEmpty, wrong.joined(separator: "; "))
        ok("no road on either route ends up without a name", routes.allSatisfy { $0.stretches.allSatisfy { !Move($0.instruction).title.isEmpty } })
        ok("units are read out properly", Words.full("1 min") == "1 minute" && Words.full("1 hr 5 min") == "1 hour 5 minutes" && Words.full("11 min") == "11 minutes" && Words.full("0.4 mi") == "0.4 miles" && Words.full("50 ft") == "50 feet" && Words.full("1.1 mi") == "1.1 miles" && Words.full("now") == "now" && Words.full("2 hr 1 min") == "2 hours 1 minute", Words.full("1 hr 5 min"))
        // The minute marks: they stand still, and passing the "2" means 2 minutes are left.
        let e8 = TurnEngine(route: S); var spot: [Int: Double] = [:], moved = 0.0, drift = 0.0, calm = 0
        for k in 1...390 { let i = e8.update(go(0, Double(k) * 25, k, 25)); guard i.stretch == 0 else { continue }
            for q in i.posts { moved = max(moved, abs(q.along - (spot[q.minute] ?? q.along))); spot[q.minute] = q.along
                drift = max(drift, abs(i.seconds - Double(q.minute) * 60 - (q.along - e8.progress) / max(i.meters, 1) * i.seconds)) } }
        ok("minute marks stand still and tell the truth", !spot.isEmpty && moved < 1 && drift < 1, String(format: "(%d marks, moved %.2f m, off %.2f s)", spot.count, moved, drift))
        let e9 = TurnEngine(route: r); e9.tellsNext = false; for f in Drive(r, me, seed: 3).fixes { if let s = e9.update(f).say, s.hasPrefix("No turns") { calm += 1 } }
        var lines: [(String, Double, Double)] = [], chances: Set<Int> = []; let e11 = TurnEngine(route: r); for f in Drive(r, me, seed: 3).fixes { let i = e11.update(f); if i.seconds > 30, i.seconds <= 62, f.speed > 20, r.stretches[i.stretch].seconds >= 100, [.exitRight, .keepLeft, .keepRight, .slightLeft, .slightRight].contains(Move(i.instruction).kind) { chances.insert(i.stretch) }; if let s = i.say, !i.between { lines.append((s, i.seconds, f.speed)) } }
        let early = lines.filter { $0.0.hasPrefix("In about a minute") }
        ok("freeway exits get a one-minute warning", !early.isEmpty && early.count >= chances.count && early.allSatisfy { $0.1 > 30 && $0.1 <= 62 && $0.2 > 20 }, "(\(early.count) of \(chances.count) taken at freeway speed)")
        let e10 = TurnEngine(route: r), trip = Drive(r, me, seed: 3).fixes; var jumps = 0, was = 0.0, finish = 0.0
        for f in trip { let i = e10.update(f); if was > 0, i.arriveAt != was { jumps += 1 }; was = i.arriveAt; finish = f.time }
        ok("arrival time holds still and ends up right", jumps < trip.count / 60 && abs(was - finish) < 90, "(changed \(jumps) times in \(trip.count / 60) minutes)")
        // A drive written down and run again must give the same countdown.
        var log = TripLog(at: 0, learner: Learner()), heard: [(t: Double, left: Double, stretch: Int)] = [], truth60: [Double] = []; log.add(route: r, at: 0); let e12 = TurnEngine(route: r)
        for f in trip { let i = e12.update(f); log.add(f)
            if let l = heard.last, i.stretch == l.stretch + 1 || i.arrived, let x = heard.last(where: { f.time - $0.t >= 60 }), x.stretch == l.stretch { truth60.append(x.left - (f.time - x.t)) }
            if i.arrived { break }; if !i.offRoute { heard.append((f.time, i.seconds, i.stretch)) } }
        let again = (try? JSONDecoder().decode(TripLog.self, from: JSONEncoder().encode(log)))?.replay().filter { $0.left == 60 }.map(\.by) ?? []
        ok("a saved drive replays the same countdown", !again.isEmpty && again.count == truth60.count && zip(again, truth60).allSatisfy { abs($0 - $1) < 0.5 }, "(\(again.count) turns, \(truth60.count) live, usual miss \(Int(log.usualMiss() ?? -1)) s)")
        // The voice: how far, then once more at the turn, and never a street too early.
        var calls: [(s: String, m: Double, stretch: Int)] = []; let e13 = TurnEngine(route: r); for f in trip { let i = e13.update(f); if let s = i.say { calls.append((s, i.meters, i.stretch)) } }
        let early2 = calls.filter { c in c.m > 110 && !c.s.hasPrefix("In ") && !c.s.hasPrefix("No turns") && !c.s.hasPrefix("Next turn") && !c.s.hasPrefix("Your exit") && !c.s.hasPrefix("You\u{2019}ll arrive") && Move(c.s).kind != .arrive }, short = calls.filter { ["Turn left", "Turn right", "Keep left", "Keep right", "Take the exit"].contains($0.s) && $0.m < 130 }
        ok("directions say how far, and again at the turn", early2.isEmpty && short.count >= 3, "(\(calls.count) said, \(short.count) at the turn) \(early2.map(\.s))")
        // After each turn, how long until the next: once per stretch, soon after the turn, the same time as the sign, and never on top of another warning.
        var twice = 0, missed: [Int] = [], misread: [String] = [], crowded = 0, timesSaid = 0, offSaid = 0
        for q in routes { for on in [true, false] {
            let e = TurnEngine(route: q); e.tellsNext = on; var got: Set<Int> = [], other: Set<Int> = [], fits: [Int: Double] = [:], start: [Int: Double] = [:], lastAt = -99.0
            for f in Drive(q, me, seed: 3).fixes { let i = e.update(f); if i.arrived { break }
                if start[i.stretch] == nil { start[i.stretch] = f.time; fits[i.stretch] = i.seconds }
                guard let s = i.say else { continue }
                if i.between { if !on { offSaid += 1 }; timesSaid += 1; if !got.insert(i.stretch).inserted { twice += 1 }; if !s.contains(Words.long(i.seconds)) || i.seconds < 60 || f.time - start[i.stretch]! > 100 { misread.append("\(s) at \(Int(i.seconds)) s") } } else { other.insert(i.stretch) }
                if f.time - lastAt < 5, i.between { crowded += 1 }; lastAt = f.time }
            if on { missed += fits.filter { $0.value > 130 && !got.contains($0.key) && !other.contains($0.key) }.keys } } }
        ok("after each turn, says how long until the next, once", timesSaid > 0 && twice == 0 && missed.isEmpty && misread.isEmpty && crowded == 0, "(\(timesSaid) said, twice \(twice), missed \(missed), crowded \(crowded)) \(misread.prefix(4))")
        ok("that line can be switched off", offSaid == 0)
        // Another maps app may know a different turn, so over it our voice gives the time and never a road or a direction.
        var over: [String] = []; for q in routes { let e = TurnEngine(route: q); e.otherMap = true; for f in Drive(q, me, seed: 3).fixes { let i = e.update(f); if i.between, let s = i.say { over.append(s) } } }
        ok("over another maps app the voice says only the time", over.count > 3 && over.allSatisfy { $0.hasPrefix("Next turn in ") || $0.hasPrefix("You\u{2019}ll arrive in ") }, "(\(over.count) said)")
        // From the Jan 1 reviews. A big place: turning in to park 120 m early is arriving; the same wander mid-route is a wrong turn.
        func wander(_ at: Double, _ v: Double, goal: Point? = nil, far: Double = 200) -> TurnInfo { let e = TurnEngine(route: L); e.goal = goal; var t = 0, i = e.info(now: 0), y = 0.0
            func step(_ x: Double, _ y: Double, _ v: Double, _ c: Double) { t += 1; var f = go(x, y, t, v); f.course = c; i = e.update(f) }
            while y < min(at, 1000) { y += 12; step(0, min(y, 1000), 12, 0) }; var x = 0.0; while x < at - 1000 { x += 12; step(x, 1000, 12, 90) }
            var s = 0.0; while s < far { s += v; step(max(0, at - 1000), min(at, 1000) + s, v, 0) }; return i }
        ok("turning in to park near the end is arriving", wander(1880, 6).arrived && wander(1700, 6, goal: P(750, 1100)).arrived)
        ok("the same turn far from the place is still a wrong turn", wander(1500, 6).offRoute && !wander(1500, 6).arrived && wander(1880, 25, far: 300).offRoute)
        do { let e = TurnEngine(route: L); e.goal = P(700, 1300); var i = e.info(now: 0), t = 0
            for k in 1...40 { t += 1; var f = go(0, Double(k) * 12, t, 12); f.course = 0; i = e.update(f) }
            for k in 1...60 { t += 1; var f = go(Double(k) * 12, 480 + Double(k) * 13, t, 15); f.course = 45; i = e.update(f) }; let off = i.offRoute
            for _ in 0..<3 { t += 1; i = e.update(go(710, 1290, t, 2)) }; ok("came in another way: stopping at the door is arriving", off && i.arrived && !i.offRoute) }
        // A parking lot 150 m deep before the first road. Then the same spot at driving speed, which is a wrong turn.
        func lot(_ v: Double) -> (off: Bool, ends: TurnInfo) { let e = TurnEngine(route: L); var t = 0, off = false, i = e.info(now: 0)
            func step(_ x: Double, _ y: Double, _ v: Double, _ c: Double) { t += 1; var f = go(x, y, t, v); f.course = c; i = e.update(f); off = off || i.offRoute }
            var x = -150.0; while x > -220 { x -= v; step(x, -60, v, 270) }; while x < 0 { x += v; step(x, -60, v, 90) }; var y = -60.0; while y < 600 { y += 10; step(0, y, 10, 0) }; return (off, i) }
        let lost = TurnEngine(route: L), before = lost.info(now: 0).note; for k in 0..<8 { lost.update(go(-200 - Double(k) * 5, -60, k + 1, 5)) }
        ok("no live-looking number before the countdown can move", before == .finding && lost.info(now: 9).note == .toRoute)
        // A reroute starts on the road, so leaving that one slowly is noticed like any wrong turn.
        let again2 = TurnEngine(route: L); again2.update(go(0, 0, 1, 6)); again2.replace(route: L); var k2 = 1; while !again2.info(now: Double(k2)).offRoute, k2 < 40 { k2 += 1; again2.update(go(Double(k2) * 6, 0, k2, 6)) }
        ok("leaving a new route slowly is noticed", k2 < 20 && !again2.info(now: Double(k2)).stale, "(after \(k2) s)")
        do { let e = TurnEngine(route: L); var t = 0, i = e.info(now: 0); for y in stride(from: 0.0, through: 1000, by: 12) { t += 1; i = e.update(go(0, y, t, 12)) }; for x in stride(from: 12.0, through: 876, by: 12) { t += 1; i = e.update(go(x, 1000, t, 12)) }
            for k in 1...12 { t += 1; i = e.update(go(880, 1000 + Double(k) * 8, t, 8)) }; let was = i.arrived; for k in 1...20 { t += 1; i = e.update(go(880, 1100 + Double(k) * 13, t, 13)) }
            ok("driving on after an early arrival takes it back", was && !i.arrived && i.offRoute, "(\(was) \(i.arrived) \(i.offRoute))") }
        let slowLot = lot(5), fast = lot(14)
        ok("finding the way out of a parking lot isn't a wrong turn", !slowLot.off && abs(slowLot.ends.meters - 400) < 15 && !slowLot.ends.stale && slowLot.ends.note == nil && fast.off, "(\(Int(slowLot.ends.meters)) m left of 400)")
        // Into a garage right after a stop: rough GPS keeps coming, and the old number may not stay up. Parked with rough GPS, it may.
        func garage(_ v: Double) -> Bool { let e = TurnEngine(route: L); for k in 1...20 { e.update(go(0, Double(k) * 12, k, 12)) }; for k in 21...25 { e.update(go(0, 240, k, 0)) }
            for k in 26...34 { var f = go(0, 250, k, v); f.accuracy = 120; e.update(f) }; return e.info(now: 34).stale }
        ok("a number never freezes going into a garage", garage(5) && garage(-1) && !garage(0))
        let fw: [(String, Bool)] = [("Turn right onto Venice Blvd toward I-405", false), ("Turn left onto CA-1 N", false), ("Merge onto CA-110 N", true), ("Turn right to merge onto US-101 N", true), ("Take the exit onto I-10 W toward Santa Monica", true), ("Keep left on CA-110 N toward I-5 North", true), ("Turn right onto I-10 E", true), ("Turn left onto W 3rd St", false),
            ("Keep left to merge onto Henry Hudson Pkwy N toward Bronx", true), ("Keep left on New England Thruway", true), ("Keep left toward I-95 North, Cr Bronx Expwy", true), ("Keep left on IH-69 N toward Cleveland", true), ("Take exit 79C on the right to merge onto Kennedy Expy toward O'Hare", true), ("Take exit 24B on the left to merge onto RT-4 S toward North Kingstown", true),
            ("Turn left onto RT-238", false), ("Turn left onto McBean Pkwy", false), ("Keep left toward Rental Car Return, Cell Phone Lot", false), ("Merge onto Main St", false)]
        ok("only real freeways teach the freeway habit", fw.allSatisfy { AppleRoute.isFreeway($0.0) == $0.1 }, fw.filter { AppleRoute.isFreeway($0.0) != $0.1 }.map(\.0).joined(separator: "; "))
        let rings: [(String, Int?, String, String)] = [("At the roundabout, take the second exit onto Main St", 2, "Main St", "Take the second exit"), ("Take the 3rd exit at the roundabout", 3, "Take the third exit", "Take the third exit"), ("Enter the roundabout", nil, "Enter the roundabout", "Enter the roundabout"), ("Exit the roundabout onto Elm St", nil, "Elm St", "Exit the roundabout"), ("At the traffic circle, take the 1st exit toward Downtown", 1, "Downtown", "Take the first exit"), ("At the roundabout, take exit 2 onto Oak Ave", 2, "Oak Ave", "Take the second exit")]
        let bent = rings.filter { q in let m = Move(q.0); return m.kind != .roundabout || m.around != q.1 || m.title != q.2 || m.action != q.3 || m.exit != nil }.map(\.0)
        ok("roundabouts get their own arrow, not a freeway exit's", bent.isEmpty && Move("Turn left onto Rotary Dr").kind == .left, bent.joined(separator: "; "))
        do { let n = L.from(P(0, -200), seconds: 15), p = P(0, 0).moved(300, toward: 90)
            ok("a way that starts farther down the road joins up with the car", abs(n.length - 2200) < 1 && abs(n.ends[0] - 1200) < 1 && n.heading(at: 0, ahead: 60) < 1 && p.meters(to: P(300, 0)) < 1) }
        // Apple never answers: give up on time, ask once more, and take that answer.
        do { var late: Double?, second: Int?, tries = 0; let began = Date()
            Task { @MainActor in
                do { _ = try await AppleRoute.within(0.2) { try await Task.sleep(for: .seconds(60)); return 1 } } catch { late = Date().timeIntervalSince(began) }
                second = try? await AppleRoute.patiently { tries += 1; let n = tries; return try await AppleRoute.within(0.2) { if n == 1 { await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in } }; return 7 } }
            }
            while second == nil, Date().timeIntervalSince(began) < 5 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            ok("when Apple never answers, the app gives up and asks again", (late ?? 9) < 1 && second == 7 && tries == 2) }
        // GPS cuts out on the way to the corner. At speed it still warns, once; waiting at a light it doesn't make things up.
        func tunnel(_ v: Double, until: Int) -> [String] { let e = TurnEngine(route: L); for k in 1...50 { e.update(go(0, Double(k) * 14, k, 14)) }; e.update(go(0, 714, 51, v)); return (52...until).compactMap { e.blind(now: Double($0)) } }
        ok("lost GPS before a turn: it still says the turn, once", tunnel(14, until: 110) == ["No GPS right now. Next, turn right"] && tunnel(14, until: 56).isEmpty && tunnel(0, until: 110).isEmpty)
        do { let n = Route(name: "x", line: [P(0, 0), P(0, 1000), P(300, 1000), P(300, 1100)], stretches: [.init(instruction: "Turn right onto A St", meters: 1000, seconds: 100, kind: .street), .init(instruction: "Prepare to park your car", meters: 300, seconds: 40, kind: .street), .init(instruction: "Take a left", meters: 100, seconds: 70, kind: .street)]).untilParked()
            ok("the trip ends at the parking lot, not on the walk from it", n.stretches.count == 2 && abs(n.length - 1300) < 1 && abs(n.ends[0] - 1000) < 1 && L.untilParked().stretches.count == L.stretches.count) }
        // After a missed turn: the new way, by distance, and not the same warning twice.
        let e14 = TurnEngine(route: r); e14.replace(route: r); let first = e14.announce() ?? "", far14 = e14.info(now: 0).meters
        ok("after a missed turn it says the new way", first.hasPrefix("New route. ") && first.contains("onto") == r.stretches[0].instruction.contains("onto") && (far14 < 76 || first.contains("In ")), first)
        let e15 = TurnEngine(route: r); var named = 0, late = 0; for f in Drive(r, me, seed: 3).fixes { let i = e15.update(f); if i.fresh { named += 1; if i.fraction < 0.05 { late += 1 } } }
        ok("the sign names the next road only right after a turn", named > 20 && named < r.stretches.count * 12, "(\(named) s, \(late) near a turn)")
        let day = ISO8601DateFormatter().date(from: "2027-01-08T20:00:00Z")!, file = "junk<key>ExpirationDate</key>\n\t<date>2027-01-08T20:00:00Z</date>junk"
        ok("warns two days before a free install stops opening", Install.says(file, now: day.addingTimeInterval(-3 * 86400)) == nil && Install.says(file, now: day.addingTimeInterval(-86400))?.contains("stops opening") == true && Install.says("nothing", now: day) == nil, Install.says(file, now: day.addingTimeInterval(-86400)) ?? "")
        let spans: [(Double, String)] = [(65, "a minute"), (95, "a minute and a half"), (125, "2 minutes"), (170, "2 and a half minutes"), (360, "6 minutes"), (3600, "1 hour"), (3905, "1 hour and 5 minutes")]
        ok("times are said the way people say them", spans.allSatisfy { Words.long($0.0) == $0.1 }, spans.filter { Words.long($0.0) != $0.1 }.map { Words.long($0.0) }.joined(separator: "; "))
        let spoke: [(String, String)] = [("Turn right onto S La Brea Ave", "Turn right onto South La Brea Avenue"), ("Turn left onto W 3rd St", "Turn left onto West 3rd Street"), ("Keep left on CA-110 N toward I-5 North", "Keep left on Highway 1 10 North toward Interstate 5 North"),
            ("Keep left to merge onto I-105 East toward Norwalk", "Keep left to merge onto Interstate 1 oh 5 East toward Norwalk"), ("Take exit 24B onto Hill Street toward Dodger Stadium", "Take exit 24 B onto Hill Street toward Dodger Stadium"), ("Turn right onto The Grove Dr, then turn left onto W 3rd St", "Turn right onto The Grove Drive, then turn left onto West 3rd Street"),
            ("Turn left onto St Andrews Pl", "Turn left onto Saint Andrews Place"), ("Turn left onto Dr Martin Luther King Jr Blvd", "Turn left onto Doctor Martin Luther King Junior Boulevard"), ("Merge onto US-101 N", "Merge onto U S 1 oh 1 North"), ("Turn right onto St James St", "Turn right onto Saint James Street"), ("Take a left", "Take a left"),
            ("Take exit 17 toward Airport, RT-1A", "Take exit 17 toward Airport"), ("Take exit 43B on the left onto Kennedy Expy, Kennedy Expwy West toward O'Hare", "Take exit 43 B on the left onto Kennedy Expressway toward O'Hare"), ("Turn left onto RT-238, then turn right", "Turn left onto Route 2 38, then turn right"), ("Keep left to merge onto Storrow Dr. toward Downtown, US-1", "Keep left to merge onto Storrow Drive toward Downtown"), ("Turn right onto Elm St, then turn left onto Oak Ave", "Turn right onto Elm Street, then turn left onto Oak Avenue")]
        let badly = spoke.filter { Words.aloud($0.0) != $0.1 }.map { "\($0.0) -> \(Words.aloud($0.0))" }
        ok("road names are said the way people say them", badly.isEmpty, badly.joined(separator: "; "))
        let quiet = r.stretches.filter { $0.seconds >= 330 }.count
        ok("long quiet stretches are announced once each", calm >= quiet && calm <= quiet + 1, "(\(calm) said, \(quiet) long stretches)")
        ok("a damaged saved route is refused, not a crash", (try? JSONDecoder().decode(Route.self, from: Data(#"{"name":"x","line":[],"stretches":[],"along":[],"ends":[]}"#.utf8))) == nil)
        print(failed == 0 ? "ALL PASS" : "\(failed) FAILED"); exit(failed == 0 ? 0 : 1)
    }
}
