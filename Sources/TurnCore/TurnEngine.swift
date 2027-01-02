import Foundation

public struct Fix: Sendable {
    public var time: Double, point: Point, accuracy: Double, speed: Double   // speed in m/s, negative if unknown
    public var course: Double                                                // which way we're moving, in degrees, negative if unknown
    public init(time: Double, point: Point, accuracy: Double, speed: Double, course: Double = -1) {
        self.time = time; self.point = point; self.accuracy = accuracy; self.speed = speed; self.course = course
    }
}

public struct TurnInfo: Sendable {
    public var instruction: String, then: String?
    public var meters: Double, seconds: Double
    public var fraction: Double          // 1 at the start of the stretch, 0 at the turn (the closing ring)
    public var stretch: Int, stale: Bool, offRoute: Bool, arrived: Bool
    public var upcoming: [(instruction: String, seconds: Double, meters: Double)]
    public var total: Double             // seconds to the destination
    public var arriveAt: Double          // on the same clock as Fix.time; holds still unless it's really changed
    public var turnAt: Double            // where the turn is, in meters along the route
    public var posts: [(minute: Int, along: Double)]   // where on the road there are 1, 2, 3... minutes left before the turn
    public var say: String?              // speak this now
    public var between = false           // `say` is the line after a turn, about how long until the next one. Worth saying even when another maps app gives the directions
    public var guessed = false           // Apple hasn't timed this road yet: show the miles, never this time
    public var nextGuessed = false
    public var act = false               // time to act: the sign is yellow. One rule for the sign and the voice, and it stays on until the turn is done
    public var here = false              // this is the turn
    public var held = false              // standing in line for the turn, usually at a red light: seconds can't be known
    public var fresh = false             // the last turn was just made: the moment to name the next one
    public var note: Note?               // something the driver should know instead of a number
    public enum Note: String, Codable, Sendable { case differentRoute, noSignal, toRoute, finding }
}

extension TurnInfo {
    /// Just enough to draw a small sign, for the lock screen.
    public init(instruction: String, seconds: Double, meters: Double, stale: Bool, offRoute: Bool, arrived: Bool) {
        self.init(instruction: instruction, then: nil, meters: meters, seconds: seconds, fraction: 0, stretch: 0, stale: stale, offRoute: offRoute, arrived: arrived, upcoming: [], total: seconds, arriveAt: 0, turnAt: 0, posts: [], say: nil)
    }
}

/// Feed it GPS fixes. It says how many miles and minutes are left before the next turn.
public final class TurnEngine {
    public private(set) var route: Route
    public private(set) var learner: Learner
    public private(set) var progress = 0.0
    private var last: Fix?, matched: Double?, strays = 0, misses = 0, offRoute = false, arrived = false
    public var tellsNext = true                                  // after each turn, say how long until the next one
    public var otherMap = false                                  // another maps app gives the directions. It may know a different turn, so our voice never names one
    public var goal: Point?                                      // the place itself. Apple's line can stop at the curb of a big one
    private var begun = false                                    // really on the route, not still in the lot or garage it starts from
    private var unmet = 0                                        // fixes in that lot so far. The number can't move there, so it isn't shown
    private var heard: Double?                                   // the last usable fix, kept through a reroute
    private var early = false                                    // counted as arrived before the end of the line, so driving on takes it back
    private var blurred = false                                  // the phone still reports, but too roughly to use
    private var since: (stretch: Int, time: Double)?             // when this stretch got properly under way
    private var enteredAt: Double?, clean = false, spoken: Set<String> = [], warnedAt: Double?
    private var reach = 500.0                                    // how far ahead we could be since the last good match
    private var back: (point: Point, spots: [Double])?           // where we may have rejoined the route
    private var lostFor = 0.0                                    // longest GPS gap since the last good match
    private var tripTime: (seconds: Double, from: Double)?          // Apple's time for the rest of the trip, and where we were when it said so
    private var acting: (stretch: Int, here: Bool)?, held = false
    private var stoppedAt: Double?, settle = 0, arriveAt: Double?
    private var live: (stretch: Int, left: Double, seconds: Double, near: (to: Double, seconds: Double)?)?   // newest traffic time from here to the turn

    /// The route in 100-meter pieces: which block each is on, and a running total of how slow those blocks usually are for you.
    private var blocks: [String] = [], slow: [Double] = [0]
    private var onBlock: (key: String, expected: Double, took: Double)?
    nonisolated(unsafe) public static var useBlocks = true
    private func mapBlocks() {
        blocks = []; slow = [0]; onBlock = nil
        for n in 0..<max(1, Int((route.length / 100).rounded(.up))) {
            let k = Learner.key(route.point(at: Double(n) * 100 + 50), route.point(at: Double(n) * 100 + 90))
            blocks.append(k); slow.append(slow[n] + (Self.useBlocks ? learner.place(k) : 1))
        }
    }
    /// How much slower (or faster) than expected this piece of road usually is for you.
    private func habit(_ a: Double, _ b: Double) -> Double {
        func upTo(_ m: Double) -> Double { let x = min(max(m / 100, 0), Double(blocks.count)), n = min(Int(x), blocks.count - 1); return slow[n] + (slow[n + 1] - slow[n]) * (x - Double(n)) }
        return b - a > 1 ? (upTo(b) - upTo(a)) / (min(b / 100, Double(blocks.count)) - a / 100) : 1
    }
    /// Apple's time for the rest of a stretch, adjusted for how you drive and for these exact roads.
    private func yours(_ i: Int, from at: Double) -> Double { planned(i, from: at) * learner.ratio(route.stretches[i].kind) * habit(at, route.ends[i]) }
    /// Notes how long each block took. Skipped when GPS was lost, and for very long stops.
    private func noteBlock(_ i: Int, from a: Double, to b: Double, took: Double, trusted: Bool) {
        let key = blocks[min(blocks.count - 1, Int(max(0, b) / 100))]
        if !trusted { onBlock = nil; return }
        if let o = onBlock, o.key != key { learner.add(place: o.key, expected: o.expected, took: o.took); onBlock = nil }
        var o = onBlock ?? (key, 0, 0); o.expected += max(0, planned(i, from: a) - planned(i, from: b)) * learner.ratio(route.stretches[i].kind); o.took += took; onBlock = o
    }

    private let adaptive: Bool
    private var trail: [(time: Double, planned: Double)] = []    // the last few minutes: the clock, and what Apple's times said that road should take
    private var moved = 0.0
    private var today = (log: 0.0, seconds: 0.0)                 // how this trip has compared with Apple so far
    /// Seconds of driving to compare, trust, horizon, lean early, trip trust, seconds to ease in a change. Found by search (turnsim hard, seeds 1-2), checked on other drives.
    nonisolated(unsafe) public static var tune: [Double] = [300, 90, 3000, 0.95, 800, 60]

    /// Apple's time from here to the turn: the next couple of minutes and the rest are timed apart, so a jam far ahead doesn't color the road here.
    private func planned(_ i: Int, from at: Double) -> Double {
        let s = route.stretches[i], end = route.ends[i], left = max(0, end - at), whole = end - route.start(of: i)
        guard let l = live, l.stretch == i else { return whole > 0 ? s.seconds * left / whole : 0 }
        if let n = l.near, at < n.to { return max(0, l.seconds - n.seconds) + n.seconds * min(1, (n.to - at) / (n.to - (end - l.left))) }
        if let n = l.near { return max(0, l.seconds - n.seconds) * left / max(1, end - n.to) }
        return l.seconds * min(1, left / l.left)
    }

    /// Corrects Apple's time with how this drive compares, on the road just driven, with what Apple said it would take.
    private func correction(_ secs: Double, kind: RoadKind) -> Double {
        let k = Self.tune
        var shift = today.log * today.seconds / (today.seconds + k[4])
        func seen(_ window: Double, _ trust: Double) -> Double {
            guard let end = trail.last, let a = trail.first(where: { $0.time >= end.time - window }) else { return 0 }
            return log(min(2.5, max(0.4, (end.time - a.time + trust) / (end.planned - a.planned + trust))))
        }
        shift += seen(k[0], kind == .street ? k[1] : k[1] / 2) / (1 + secs / k[2])
        return min(0.7, max(-0.7, shift))
    }
    /// The correction in use. It moves gradually, so the number doesn't bounce between 4 and 5 minutes.
    private var eased = 0.0
    private var slept = 0.0                                      // standing still past 90 s, which says nothing about the road after it
    /// The number only goes up when the change is worth telling: this share of it, and at least 10 s.
    private static let hold = 0.12
    private var low: (stretch: Int, seconds: Double)?
    private func corrected(_ secs: Double) -> Double { adaptive && secs > 1 ? secs * exp(eased) * Self.tune[3] : secs }   // too much time is the dangerous mistake, so lean a little early
    public init(route: Route, learner: Learner = Learner(), adaptive: Bool = true) { self.route = route; self.learner = learner; self.adaptive = adaptive; mapBlocks(); wholeTrip() }

    /// Use after a reroute. Keeps what was learned.
    public func replace(route: Route, at: Double = 0) {
        self.route = route; progress = at; held = false; misses = 0; offRoute = false; arrived = false
        begun = true; unmet = 0; early = false; blurred = false; enteredAt = nil; clean = false; spoken = []; last = nil; matched = nil; strays = 0; reach = 500; back = nil; lostFor = 0; stoppedAt = nil; settle = 0; live = nil; arriveAt = nil; trail = []; moved = 0; acting = nil; low = nil; since = nil; mapBlocks(); wholeTrip()
    }

    /// Apple's whole-trip time counts the waiting at every turn. Its separate stretch times don't: added up, they came out 10% short on real routes.
    private func wholeTrip() { tripTime = route.stretches.allSatisfy { $0.guessed == true } ? (route.trip, 0) : nil }
    public func refreshTrip(seconds: Double, from at: Double) { if seconds > 0, at < route.length { tripTime = (seconds, at) } }
    private func rest(_ at: Double) -> Double {
        route.stretches.indices.reduce(0) { sum, i in let a = route.start(of: i), b = route.ends[i]; return b <= at || b <= a ? sum : sum + route.stretches[i].seconds * (b - max(a, at)) / (b - a) }
    }

    /// A fresher Apple time for a stretch we haven't started. The one being driven keeps its time, so learning stays fair.
    public func refresh(_ i: Int, seconds: Double) {
        guard route.stretches.indices.contains(i), seconds > 0, i > index || progress < 30 else { return }
        route.stretches[i].seconds = seconds; route.stretches[i].guessed = false
    }

    /// Where the next couple of minutes of road end, for asking Apple about them on their own. Nil when the turn is close anyway.
    public var nearPoint: Double? {
        let i = index, left = route.ends[i] - progress, secs = planned(i, from: progress)
        return secs > 240 ? progress + left * 130 / secs : nil
    }

    /// Newest traffic time from `at` meters along the route to the turn being driven toward. Changes what's shown, not what's learned from.
    public func refreshCurrent(from at: Double, seconds: Double, near: (to: Double, seconds: Double)? = nil) {
        let i = index, whole = route.ends[i] - route.start(of: i), left = route.ends[i] - at
        guard seconds > 0, left > 0, at >= route.start(of: i) - 12, whole > 0 else { return }
        var close = near
        if let n = near {
            let inside: Bool = n.to > at + 50 && n.to < route.ends[i] - 50
            let sensible: Bool = n.seconds > 0 && n.seconds < seconds
            if !inside || !sensible { close = nil }
        }
        live = (stretch: i, left: left, seconds: seconds, near: close)
        // Traffic changed a lot since we set out. That's the road, not the driver, so don't learn from this stretch.
        let was = route.stretches[i].seconds * left / whole
        if was > 90 || seconds > 90, abs(log(seconds / max(was, 1))) > 0.3 { clean = false }
    }

    /// Move on to the next turn only once clearly past this one, so GPS wobble at a red light can't skip it.
    private var index: Int { route.ends.firstIndex { $0 > progress - 12 } ?? route.ends.count - 1 }

    @discardableResult public func update(_ fix: Fix) -> TurnInfo {
        if arrived, early, fix.accuracy >= 0, fix.accuracy <= 25, fix.speed > 8, away(fix.point) > 200 { arrived = false; early = false; offRoute = true; back = nil }      // it was a wrong turn after all
        guard !arrived, fix.accuracy >= 0, fix.accuracy <= 65 else {
            if fix.accuracy > 65, fix.speed < 0 || fix.speed >= 1 { blurred = true }          // a garage or tunnel, not a phone resting at a light
            return info(now: fix.time)
        }
        if let l = last, fix.time <= l.time { return info(now: l.time) }
        // Parked or at a light, an iPhone sends few fixes. Still in the same spot means GPS was never lost.
        let quiet = last.map { $0.speed >= 0 && $0.speed < 1 && $0.point.meters(to: fix.point) < 30 } ?? false
        let real = last.map { fix.time - $0.time } ?? 0, gap = quiet ? min(real, 2) : real
        // A blurry fix is only worth using if there has been nothing better for a few seconds.
        if last != nil, fix.accuracy > 25, gap < 3 { return info(now: fix.time) }
        let before = index, was = progress
        // Only look a believable distance ahead. Otherwise one bad fix at a red light, or a road that
        // loops back, pushes us forward and the real position then looks off-route. The distance keeps
        // growing until a fix matches, so a bad first fix after a tunnel can't strand us.
        if let l = last { reach += gap <= 3 && fix.speed >= 0 ? gap * (max(fix.speed, l.speed) + 6) : 45 + gap * 45 }
        last = fix; heard = fix.time; lostFor = max(lostFor, gap); blurred = false
        let stopped = fix.speed >= 0 && fix.speed < 1
        if !stopped { stoppedAt = nil } else if stoppedAt == nil { stoppedAt = fix.time }
        // Creeping up in line doesn't end the wait. Driving off does.
        if let s = stoppedAt, fix.time - s >= 3 { held = true } else if fix.speed > 4 { held = false }

        // Came in another way and stopped at the door.
        if offRoute, fix.speed >= 0, fix.speed < 5, away(fix.point) < 45 { return park(fix) }
        var spots = route.matches(fix.point, from: max(0, progress - 90), to: offRoute ? route.length : min(route.length, progress + reach), tolerance: 35 + fix.accuracy)
        // Two sides of a hairpin, or a road passed twice: the way we're facing tells which.
        if offRoute || lostFor > 10, spots.count > 1, fix.course >= 0, fix.speed > 4 {
            let facing = spots.filter { Route.turn(fix.course, route.heading(at: $0, ahead: 25)) < 60 }; if !facing.isEmpty { spots = facing }
        }
        let along: Double
        if offRoute || (lostFor > 10 && spots.count > 1) {
            // After leaving the route, or losing GPS where the route passes twice, one matching fix isn't enough.
            // Wait until we have moved the way the route goes. Crossing it or driving it backwards doesn't count.
            guard !spots.isEmpty else { back = nil; return miss(fix) }
            guard let b = back else { back = (fix.point, spots); return info(now: fix.time) }
            let gone = b.point.meters(to: fix.point)
            if gone < (offRoute ? 80 : 40) { return info(now: fix.time) }
            guard let found = spots.first(where: { s in b.spots.contains { s - $0 > gone * 0.6 && s - $0 < gone * 2.5 } }) else {
                back = (fix.point, spots); return miss(fix)
            }
            along = found
            if offRoute { enteredAt = nil }
            offRoute = false; clean = false
        } else {
            // Too far from the road, or on it but clearly going back the way we came (a U-turn).
            let likely = progress + max(0, fix.speed) * min(gap, 3)
            guard let best = spots.filter({ $0 >= progress - 45 }).min(by: { abs($0 - likely) < abs($1 - likely) }) else { return miss(fix) }
            // Driving straight past a turn, the closest spot on the route stays the corner. Don't wait there saying "Now".
            if fix.course >= 0, fix.speed > 4, best > 30, best < was + 2, route.point(at: best).meters(to: fix.point) > 20 + fix.accuracy / 2, Route.turn(fix.course, route.heading(at: best, ahead: 25)) > 40 {
                strays += 1; if strays >= 2 { misses = max(misses, 4) }
                return miss(fix)
            }
            strays = 0; along = best
        }
        // Right after lost GPS the first match may be a bad one, so keep looking widely for a few more.
        if lostFor > 10 { settle = 4 }
        if settle > 0 { settle -= 1 } else { reach = 15 }
        misses = 0; unmet = 0; lostFor = 0; back = nil; matched = fix.time
        // Standing still, GPS wobble alone would creep us forward.
        if !stopped || along > progress + max(20, fix.accuracy) { progress = max(progress, along) }
        if gap > 10 || fix.time - (stoppedAt ?? fix.time) > 150 { clean = false }   // lost GPS or a long stop: don't learn from this
        if progress >= 40 { begun = true }
        if progress >= route.length - 25 { arrived = true }

        let now = index
        if now != before || arrived {
            if now == before + 1, clean, let t0 = enteredAt, route.stretches[before].guessed != true, expected(before) >= 45 {
                let w = expected(before), miss = log(min(2, max(0.5, (fix.time - t0) / w)))
                today = ((today.log * today.seconds + miss * w) / (today.seconds + w), min(1200, today.seconds + w))
            }
            trail = []; moved = 0
            if now == before + 1 || arrived, clean, let t0 = enteredAt, route.stretches[before].guessed != true {
                let s = route.stretches[before]
                learner.add(kind: s.kind, predicted: s.seconds, actual: fix.time - t0)
            }
            enteredAt = fix.time; clean = now == before + 1
        } else if progress < 30, stopped || enteredAt == nil { enteredAt = fix.time; clean = true }   // the clock starts when you pull out

        if gap > 0 { noteBlock(now, from: min(was, route.ends[now]), to: progress, took: real, trusted: now == before && real <= 5 && fix.time - (stoppedAt ?? fix.time) < 150 && route.stretches[now].guessed != true) }
        moved += max(0, planned(now, from: min(was, route.ends[now])) - planned(now, from: progress)) * learner.ratio(route.stretches[now].kind) * habit(min(was, progress - 2), progress)
        let standing = stopped && fix.time - (stoppedAt ?? fix.time) > 90
        if standing { slept += real }
        trail.append((fix.time - slept, moved)); if trail.count > 400 { trail.removeFirst(150) }
        // Standing still says nothing new until it's over, so the number holds. Only a new Apple time can move it.
        if !stopped {
            let kind = route.stretches[now].kind, want = correction(yours(now, from: progress), kind: kind)
            eased += (want - eased) * (min(1, max(1, gap) / Self.tune[5]))
        }
        var out = info(now: fix.time); arriveAt = out.arriveAt; low = (now, out.seconds)
        // 22 seconds is too late to cross lanes at freeway speed.
        let lanes = fix.speed > 20 && [.exitLeft, .exitRight, .keepLeft, .keepRight, .slightLeft, .slightRight].contains(Move(out.instruction).kind)
        if acting?.stretch != now || (out.seconds > 90 && acting?.here == false) { acting = nil }
        if (!out.guessed && out.seconds <= (lanes ? 35 : 22)) || (fix.speed > 2 && out.meters / fix.speed <= 12) { acting = (now, acting?.here ?? false) }
        if acting != nil, out.meters < 35 || (fix.speed > 2 && out.meters / fix.speed <= 4) { acting = (now, true) }
        else if acting?.here == true, stopped, out.meters > 60 { acting = (now, false) }   // stuck in the line before the light: yellow, but not "Now"
        out.act = acting != nil; out.here = acting?.here ?? false
        if since?.stretch != now, progress >= route.start(of: now) + 40 { since = (now, fix.time) }
        out.say = prompt(now, out, speed: fix.speed)
        if out.say == nil, let s = next(now, out) { out.say = s; out.between = true }
        return out
    }

    /// How far the place is, by its own spot or the end of Apple's line, whichever is closer.
    private func away(_ p: Point) -> Double { min(p.meters(to: route.point(at: route.length)), goal.map { p.meters(to: $0) } ?? .infinity) }
    private func park(_ fix: Fix) -> TurnInfo { arrived = true; early = true; offRoute = false; matched = fix.time; return info(now: fix.time) }

    private func miss(_ fix: Fix) -> TurnInfo {
        // Finding the way out of a parking lot isn't a wrong turn. Getting up to speed somewhere else is.
        if !begun, !offRoute, fix.speed < 9, fix.point.meters(to: route.point(at: 0)) < 300 { unmet += 1; misses = 0; strays = 0; enteredAt = nil; acting = nil; matched = fix.time; return info(now: fix.time) }
        if fix.speed < 0 || fix.speed >= 1 { misses += 1 }        // you can't leave the route while standing still
        // Heading another way than the road settles it sooner.
        let wrong = fix.course >= 0 && fix.speed > 3 && Route.turn(fix.course, route.heading(at: progress, ahead: 25)) > 50
        if misses >= (wrong ? 2 : 5), !offRoute {
            unmet = 0
            // Turning in to park near the end is arriving, not a wrong turn.
            if index == route.ends.count - 1, fix.speed < 13, route.length - progress < 400, away(fix.point) < 150 { return park(fix) }
            offRoute = true; clean = false; back = nil }
        return info(now: fix.time)
    }

    /// GPS went quiet on the way to a turn: a tunnel, tall buildings. Going by the last speed the turn is close, so say it once anyway. Call once a second.
    public func blind(now: Double) -> String? {
        guard let l = last, !arrived, !offRoute, begun, l.speed > 3, now - l.time > 4, now - l.time < 90 else { return nil }
        let i = index, left = route.ends[i] - progress - l.speed * (now - l.time), t = route.stretches[i].instruction
        guard left < l.speed * (l.speed > 20 ? 22 : 12), Move(t).kind != .arrive, spoken.insert("\(i)near").inserted else { return nil }
        for k in ["far", "lane", "next"] { spoken.insert("\(i)\(k)") }; warnedAt = now
        return "No GPS right now. Next, " + t.lowercasedFirst
    }

    /// Call once a second as well, so the screen can fade when GPS stops.
    public func info(now: Double) -> TurnInfo {
        let i = index, s = route.stretches[i]
        let left = max(0, route.ends[i] - progress), whole = route.ends[i] - route.start(of: i)
        let secs = corrected(yours(i, from: progress))
        var ups: [(String, Double, Double)] = [], t = secs, m = left
        for j in (i + 1)..<max(i + 1, min(i + 3, route.stretches.count)) {
            t += expected(j); m += route.ends[j] - route.ends[j-1]
            ups.append((route.stretches[j].instruction, t, m))
        }
        var total = secs + (i + 1..<max(i + 1, route.stretches.count)).reduce(0) { $0 + expected($1) }
        if let w = tripTime {
            let plain = rest(progress), then = rest(w.from), mine = route.stretches.indices.filter { $0 >= i }.reduce(0) { $0 + expected($1) } / max(1, route.stretches[i...].reduce(0) { $0 + $1.seconds })
            if then > 0 { total = max(secs, w.seconds * plain / then * mine) }
        }
        // They stand still on the road like mile markers. Only new traffic moves them.
        let guess = s.guessed == true && live?.stretch != i && secs > 40
        let posts = secs < 60 || guess ? [] : (1...Int(min(60, secs / 60))).map { (minute: $0, along: route.ends[i] - left * Double($0) * 60 / secs) }
        let quick = i + 1 < route.stretches.count && expected(i + 1) < 25
        var out = TurnInfo(instruction: s.instruction, then: quick ? route.stretches[i+1].instruction.lowercasedFirst : nil,
                        meters: left, seconds: secs, fraction: whole > 0 ? left / whole : 0, stretch: i,
                        stale: (matched ?? last?.time ?? heard).map { now - $0 > (stoppedAt == nil || blurred ? 5 : 45) } ?? true, offRoute: offRoute, arrived: arrived,
                        upcoming: ups.map { (instruction: $0.0, seconds: $0.1, meters: $0.2) }, total: total, arriveAt: arriveAt.map { abs(now + total - $0) < 50 ? $0 : now + total } ?? now + total, turnAt: route.ends[i], posts: posts, say: nil,
                        guessed: guess, nextGuessed: i + 1 < route.stretches.count && route.stretches[i + 1].guessed == true && expected(i + 1) > 40)
        if adaptive, let l = low, l.stretch == i, secs > l.seconds, secs < l.seconds + max(10, l.seconds * Self.hold) { out.seconds = l.seconds }
        if let a = acting, a.stretch == i { out.act = true; out.here = a.here }
        if !arrived, !offRoute { if heard == nil { out.note = .finding } else if unmet >= 3 { out.note = .toRoute } }
        out.fresh = since.map { $0.stretch == i && now - $0.time < 8 } ?? false
        out.held = held && out.seconds < 57.5 && !out.here && !out.guessed && !arrived
        return out
    }

    private func expected(_ i: Int) -> Double { route.stretches[i].seconds * learner.ratio(route.stretches[i].kind) * habit(route.start(of: i), route.ends[i]) }

    private func prompt(_ i: Int, _ t: TurnInfo, speed: Double) -> String? {
        guard !arrived, !offRoute else { return nil }
        // Average time includes red lights, so also go by how fast you're moving right now.
        if t.act, t.seconds <= 22 || speed <= 20 || t.meters / speed <= 12, spoken.insert("\(i)near").inserted {
            spoken.insert("\(i)far"); warnedAt = last?.time
            // Say how far, or someone may take the street before it.
            let lead = Move(t.instruction).kind == .arrive ? "" : Words.ahead(t.meters); if lead.isEmpty { spoken.insert("\(i)here") }
            return (lead.isEmpty ? t.instruction : lead + t.instruction.lowercasedFirst) + (t.then.map { ", then " + Move($0).action.lowercasedFirst } ?? "")
        }
        // And once more at the turn itself, short, unless the last words have only just been said.
        if spoken.contains("\(i)near"), t.here, spoken.insert("\(i)here").inserted {
            let m = Move(t.instruction)
            return m.kind == .straight || m.kind == .arrive || (last?.time ?? 0) - (warnedAt ?? 0) < 6 ? nil : m.action
        }
        if t.guessed { return nil }                                 // no promises about time until Apple has timed this road
        if t.seconds <= 125, t.seconds > 90, expected(i) >= 150, spoken.insert("\(i)far").inserted {
            spoken.insert("\(i)next")
            return "In about 2 minutes, " + t.instruction.lowercasedFirst
        }
        // 22 seconds is too late to cross lanes at freeway speed.
        if t.seconds <= 62, t.seconds > 30, speed > 20, expected(i) >= 90, [.exitLeft, .exitRight, .keepLeft, .keepRight, .slightLeft, .slightRight].contains(Move(t.instruction).kind), spoken.insert("\(i)lane").inserted {
            spoken.insert("\(i)next")
            return "In about a minute, " + t.instruction.lowercasedFirst
        }
        // A long quiet stretch: say so once, a little after the last turn, so you can relax.
        if !tellsNext, t.seconds >= 270, t.fraction < 0.98, t.fraction > 0.7, spoken.insert("\(i)calm").inserted { return "No turns for about \(Int((t.seconds / 60).rounded())) minutes" + bunch(i) }
        return nil
    }
    /// ", then 3 close together", when the turns after this one come fast.
    private func bunch(_ i: Int) -> String {
        var close = 1; while i + close < route.stretches.count, expected(i + close) < 45 { close += 1 }
        return close > 2 ? ", then \(close) close together" : ""
    }
    /// After a missed turn, the first words about the new way. It goes by distance, because Apple hasn't timed that road yet.
    public func announce() -> String? {
        let t = info(now: last?.time ?? 0), i = t.stretch; guard !arrived, !offRoute else { return nil }
        let lead = t.meters > 2400 ? "In \(Int((t.meters / 1609.34).rounded())) miles, " : Words.ahead(t.meters)
        if t.meters < 300 { spoken.insert("\(i)near"); spoken.insert("\(i)far") }             // that was the warning
        if t.meters <= 2400 { spoken.insert("\(i)next") }
        return "New route. " + (lead.isEmpty ? t.instruction : lead + t.instruction.lowercasedFirst)
    }
    /// A few seconds after a turn: "Next turn in 6 minutes". Under 3 minutes it names the turn, and the 2-minute warning stays quiet.
    private func next(_ i: Int, _ t: TurnInfo) -> String? {
        guard tellsNext, !arrived, !offRoute, !t.guessed, !t.act, t.seconds >= 60, let s = since, s.stretch == i, let n = last?.time, n - s.time >= 6, n - s.time < 90, spoken.insert("\(i)next").inserted else { return nil }
        let m = Move(t.instruction), long = Words.long(t.seconds)
        if t.seconds < 180 { spoken.insert("\(i)far") }
        if t.seconds < 90 { spoken.insert("\(i)lane") }
        if m.kind == .arrive { return "You\u{2019}ll arrive in \(long)" }
        if otherMap { return "Next turn in \(long)" }
        if t.seconds < 180 { return "In about \(long), " + t.instruction.lowercasedFirst }
        return ([.exitLeft, .exitRight].contains(m.kind) ? "Your exit is in " : "Next turn in ") + long + bunch(i)
    }
}

public enum Words {
    public static func time(_ s: Double) -> String {
        if s < 10 { return "now" }
        if s < 57.5 { return "\(Int((s / 5).rounded()) * 5) sec" }
        // Under 3 minutes it matters: count in halves and round down, so nobody thinks there's more time than there is.
        if s < 180 { let halves = max(2, Int(s / 30)); return "\(halves / 2)" + (halves % 2 == 1 ? "\u{00BD}" : "") + " min" }
        let m = Int((s / 60).rounded())
        return m < 60 ? "\(max(m, 1)) min" : "\(m / 60) hr \(m % 60) min"
    }
    /// "Now" only at the turn itself. Ten seconds out there may still be a street before it.
    public static func time(_ t: TurnInfo) -> String { t.here ? "now" : t.held ? "<1 min" : t.seconds < 10 ? "5 sec" : time(t.seconds) }
    public static func clock(_ t: TurnInfo) -> (number: String, unit: String?) { t.here ? ("Now", nil) : t.held ? ("<1", "min") : clock(max(t.seconds, 5)) }
    /// The same time split up, so the number can be drawn much bigger than its unit.
    public static func clock(_ s: Double) -> (number: String, unit: String?) {
        if s < 10 { return ("5", "sec") }
        if s >= 3570 { let m = Int((s / 60).rounded()); return ("\(m / 60):" + String(format: "%02d", m % 60), "hr") }
        let p = time(s).split(separator: " "); return (String(p[0]), String(p[1]))
    }
    /// The marks worth drawing: only ones still ahead, and never one that repeats the big number.
    public static func marks(_ t: TurnInfo, from progress: Double) -> [(minute: Int, along: Double)] {
        guard !t.stale, !t.offRoute, !t.arrived, t.note == nil else { return [] }
        return Array(t.posts.filter { $0.along > progress + 5 && time(Double($0.minute) * 60) != time(t.seconds) }.suffix(6))
    }
    /// Where GPS was lost.
    public static func lastSeen(_ s: Double) -> String { s < 10 ? "Last seen at the turn" : "Last seen \(time(s)) from the turn" }
    public static func arriving(_ s: Double) -> String { s < 10 ? "Arriving now" : "Arrive in \(time(s))" }
    /// Units in full, so VoiceOver says "1 minute" and not "1 min".
    public static func full(_ s: String) -> String {
        if let r = s.range(of: "\u{00BD} min") { return s.replacingCharacters(in: r, with: " and a half minutes") }
        return [("hr", "hour"), ("min", "minute"), ("sec", "second"), ("mi", "mile"), ("ft", "feet")].reduce(s) { out, u in
            let one = out.replacingOccurrences(of: "(?<![\\d.])1 \(u.0)\\b", with: "1 " + u.1, options: .regularExpression)
            return one.replacingOccurrences(of: "(?<=\\d) \(u.0)\\b", with: " " + (u.0 == "ft" ? "feet" : u.1 + "s"), options: .regularExpression)
        }
    }
    /// What VoiceOver reads: "3 minutes, 0.4 miles, turn right onto S La Brea Ave".
    public static func spoken(_ t: TurnInfo, place: String) -> String {
        if t.arrived { return "You\u{2019}ve arrived at \(place)" }
        if let n = t.note { return says(n).big + ". " + says(n).small }
        if t.offRoute { return "Rerouting. Finding a new way." }
        if t.stale { return "No GPS. \(full(lastSeen(t.seconds))). \(t.instruction)" }
        return (t.guessed ? "" : full(time(t)) + ", ") + full(distance(t.meters)) + ", " + t.instruction.lowercasedFirst + (t.upcoming.first.map { ". Then " + $0.instruction.lowercasedFirst } ?? "")
    }
    /// What to show when a number would mislead.
    public static func says(_ n: TurnInfo.Note) -> (big: String, small: String) {
        switch n { case .differentRoute: ("Different route", "Follow your maps app"); case .noSignal: ("No internet", "Follow the road signs")
        case .toRoute: ("Drive to the route", "The countdown starts there"); case .finding: ("Finding GPS", "One moment") }
    }
    /// How soon the turn after this one follows it.
    public static func gap(_ s: Double) -> String { s < 10 ? "right after" : time(s) + " later" }
    /// A straight line is shorter than any road there, so allow a third more and don't pretend to be exact.
    public static func nearby(_ m: Double) -> String { let mi = m * 1.33 / 1609.34; return mi < 1 ? "under 1 mi" : "about \(Int(mi.rounded())) mi" }
    public static func distance(_ m: Double) -> String {
        let mi = m / 1609.34
        return mi < 0.19 ? "\(max(50, Int((m * 3.28084 / 50).rounded()) * 50)) ft" : String(format: "%.1f mi", mi)
    }
}

extension String { var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() } }
