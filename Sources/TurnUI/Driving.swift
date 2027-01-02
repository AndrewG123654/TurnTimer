import AVFoundation
#if os(iOS)
import CallKit
#endif
import CoreLocation
import MapKit
import SwiftUI
import TurnCore

/// Things only the app itself may ask of the phone. The lock screen countdown shares this code and isn't allowed to.
@MainActor public enum Phone {
    // One per line: declared together, the optimized build read `live` as false.
    public static var awake: (Bool) -> Void = { _ in }
    public static var island: () -> Bool = { false }                // has the strip around the camera
    public static var live: () -> Bool = { true }                   // Live Activities are on in Settings
    public static var open: (URL, @escaping (Bool) -> Void) -> Void = { _, _ in }
}

/// Notes for the robot tester (iphone/Tests). Does nothing on a real phone.
enum Testing {
    /// Puts the floating sign's video layer in front of the big sign, to see what it holds.
    static var showFloat: Bool {
        #if targetEnvironment(simulator)
        CommandLine.arguments.contains("--show-float")
        #else
        false
        #endif
    }
    static func note(_ s: String) {
        #if targetEnvironment(simulator)
        print("TEST", s)
        let u = URL(fileURLWithPath: "/tmp/turntimer-log.txt"), old = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
        try? (old + "\(Date()) \(s)\n").write(to: u, atomically: true, encoding: .utf8)
        #endif
    }
    static func route(_ r: Route, again: Bool) {
        #if targetEnvironment(simulator)
        note("route \(again ? "again" : "first") \(r.way) \(Int(r.length)) m, stretches \(r.stretches.map(\.instruction))")
        if !again, let d = try? JSONSerialization.data(withJSONObject: ["line": r.line.map { [$0.lat, $0.lon] }, "ends": r.ends]) { try? d.write(to: URL(fileURLWithPath: "/tmp/turntimer-route.json"), options: .atomic) }
        #endif
    }
}

/// One drive: gets the route, follows GPS, talks, finds a new way when you leave the route, remembers how you drive.
@MainActor public final class Driving: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate, @preconcurrency AVSpeechSynthesizerDelegate {
    @Published public private(set) var info: TurnInfo?
    @Published public private(set) var here: Point?
    public private(set) var course: Double?                        // which way you're moving, for the map when you've left the route
    @Published public var cantFloat: URL?                          // the sign couldn't float; holds the maps app that was about to open
    @Published public var noFloat = false                          // came back from a maps app and the sign never floated there
    public var wontOpen = false                                    // the sign is fine, but the phone refused to open the maps app
    @Published public private(set) var engine: TurnEngine?
    @Published public private(set) var busy = false
    @Published public var problem: String?
    @Published public private(set) var choices: [Route] = []       // ways to go, waiting for a tap
    private var spares: [Route] = []                               // the other ways, in case you take one of them instead
    @Published public var partner = Partner(rawValue: UserDefaults.standard.string(forKey: "partner") ?? "") ?? .none { didSet { UserDefaults.standard.set(partner.rawValue, forKey: "partner") } }
    @Published public var muted = UserDefaults.standard.bool(forKey: "muted") { didSet { UserDefaults.standard.set(muted, forKey: "muted"); if muted { voice.stopSpeaking(at: .immediate) } } }
    /// "Next turn in 6 minutes" after each turn. On until switched off, and kept between trips.
    @Published public var tellsNext = UserDefaults.standard.object(forKey: "tellsNext") == nil || UserDefaults.standard.bool(forKey: "tellsNext") { didSet { UserDefaults.standard.set(tellsNext, forKey: "tellsNext"); engine?.tellsNext = tellsNext; if !tellsNext, quietly { voice.stopSpeaking(at: .immediate) } } }
    /// Another maps app is giving the directions, so our voice says only how long until the next turn.
    public var quietly: Bool { partner != .none && pretend == nil }
    public let float = FloatWindow()
    /// How the countdown shows over other apps. Kept between trips.
    @Published public var sign = SignSize(rawValue: UserDefaults.standard.string(forKey: "sign") ?? "") ?? .small { didSet { UserDefaults.standard.set(sign.rawValue, forKey: "sign"); fit() } }
    private func fit() {
        #if os(iOS)
        if sign == .top, let e = engine, let i = info, !i.arrived { lock.start(e.route.name, i) }        // it may have been cleared; only works while the app is open
        float.sign = sign == .top && !(lock.on && Phone.island()) ? .small : sign      // turned off in Settings, or no place for it: float instead
        #else
        float.sign = sign
        #endif
        if let i = info { float.show(i, now: now) }
    }
    #if os(iOS)
    private let lock = LockScreen()
    #endif
    /// Everything that shows the countdown gets it here, so the big sign, the floating one and the lock screen always agree.
    private func spread(_ new: TurnInfo, _ t: Double) {
        var i = new
        // With another maps app leading, leaving our route usually means it's going another way. It isn't a wrong turn, so never say "Rerouting".
        // Two splits in 5 minutes: say so a little longer, instead of counting to a turn you won't take.
        if partner != .none, i.offRoute || (splits.count > 1 && t - splits[splits.count - 1] < 90) { i.note = .differentRoute } else if i.offRoute, failed { i.note = .noSignal }
        info = i; float.over = quietly ? partner.rawValue : nil; float.show(i, now: t)
        #if os(iOS)
        lock.show(i, now: t)
        #endif
    }
    let gps = CLLocationManager(), voice = AVSpeechSynthesizer()
    private var goal: (name: String, point: Point)?, same: String?, kept = 0.0, clock: Timer?, times: Task<Void, Never>?, pretend: Task<Void, Never>?, giveUp: Task<Void, Never>?
    private var hushed = 0.0                                       // when we last let go of the sound, which also pauses the floating sign
    private var opened = false                                     // a maps app was opened and the sign should have floated
    // Ask the phone whether there's a call. Guessing from sound interruptions got stuck: Siri or an alarm starts one, and Apple
    // doesn't promise to say when it ends, which would leave the spoken line and the sign's button dead for the rest of the drive.
    #if os(iOS)
    private let calls = CXCallObserver()
    private var onCall: Bool { calls.calls.contains { !$0.hasEnded } }
    #else
    private let onCall = false
    #endif
    private var fake = false                                       // a pretend drive played into the phone from a computer: count it, but never learn from it or keep it
    private var speed = 0.0, leg = 0                               // `leg` numbers each route, so an answer about the last one isn't used on this one
    private var lastSearch = Date.distantPast, waiting = false, asked = 0, splits: [Double] = [], log: TripLog?, failed = false, resting: (at: Point, since: Double)?, arrivedAt: Double?   // `asked` numbers each search, so late answers to old ones are ignored

    public override init() {
        super.init()
        gps.delegate = self; gps.desiredAccuracy = kCLLocationAccuracyBestForNavigation; gps.activityType = .automotiveNavigation; voice.delegate = self
        float.change = { [weak self] in guard let self, !self.onCall, self.now > self.hushed + 2 else { return }; self.sign = self.sign == .big ? .small : .big }
        #if os(iOS)
        calls.setDelegate(self, queue: nil)
        // Something took the sound: a call, Siri, an alarm. The floating sign needs its own back, even if nobody says it's over.
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let over = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue
            MainActor.assumeIsolated {
                guard let self else { return }; self.hushed = self.now                  // it also pauses the sign; that isn't a tap on its button
                Testing.note("sound \(over ? "back" : "taken")"); if over { self.regain() } else { Task { [weak self] in try? await Task.sleep(for: .seconds(5)); self?.regain() } }
            }
        }
        gps.pausesLocationUpdatesAutomatically = false            // a pause could end the drive until the app is reopened
        gps.allowsBackgroundLocationUpdates = true; gps.showsBackgroundLocationIndicator = true   // needs "location" in the app's background modes
        #endif
    }

    /// Ask up front, so the first search already finds places nearby.
    public func askLocation() { if gps.authorizationStatus == .notDetermined { gps.requestWhenInUseAuthorization() } }
    private var allowed: Bool { ![.notDetermined, .denied, .restricted].contains(gps.authorizationStatus) }
    public func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        if allowed, engine == nil, !waiting { gps.requestLocation() }
        if waiting, !allowed, gps.authorizationStatus != .notDetermined { stop(); problem = "Turn on Location for this app in Settings." }
        if engine != nil, pretend == nil, allowed, m.accuracyAuthorization == .reducedAccuracy { stop(); problem = "Turn on Precise Location for this app in Settings." }
    }

    public func go(to name: String, _ p: Point) {
        if gps.accuracyAuthorization == .reducedAccuracy, allowed { problem = "Turn on Precise Location for this app in Settings."; return }
        pretend?.cancel(); pretend = nil; fake = false; problem = nil; goal = (name, p); same = nil; waiting = true; busy = true
        if gps.authorizationStatus == .notDetermined { gps.requestWhenInUseAuthorization() }
        gps.startUpdatingLocation()
        giveUp?.cancel()
        giveUp = Task { [weak self] in
            var tries = 0
            while tries < 25 {                                    // seconds, not counting time spent on the permission question
                try? await Task.sleep(for: .seconds(1)); guard let self, !Task.isCancelled, self.waiting else { return }
                if self.allowed { tries += 1 }
            }
            guard let self else { return }
            let rough = self.gps.accuracyAuthorization == .reducedAccuracy
            self.stop(); self.problem = rough ? "Turn on Precise Location for this app in Settings." : "GPS is weak here. Try again outside."
        }
    }

    /// Picks up a trip the phone cut short: same place, same road, and no questions.
    public func proceed(_ u: Unfinished) { go(to: u.name, u.point); if waiting { same = u.way } }
    private func keep() { if pretend == nil, !fake, let g = goal, let e = engine { kept = now; Unfinished.saved = .init(name: g.name, point: g.point, way: e.route.way, seen: Date()) } }

    public func stop() {
        if engine != nil, pretend == nil, !fake { Unfinished.saved = nil }; same = nil
        save(); gps.stopUpdatingLocation(); clock?.invalidate(); times?.cancel(); giveUp?.cancel(); pretend?.cancel(); pretend = nil; voice.stopSpeaking(at: .immediate)
        asked += 1; engine = nil; info = nil; log = nil; goal = nil; choices = []; spares = []; float.on = false; waiting = false; busy = false
        splits = []; failed = false; opened = false; resting = nil; arrivedAt = nil; course = nil; cantFloat = nil; here = nil     // the practice drive's pretend spot must not linger
        rest()
        #if os(iOS)
        lock.stop()
        #endif
    }
    /// Take the quiet sound session back, unless there's a call or we're mid-sentence.
    private func regain() {
        #if os(iOS)
        if float.on, !onCall, !voice.isSpeaking { FloatWindow.sound() }
        #endif
    }
    /// Let the screen sleep again.
    private func rest() {
        #if os(iOS)
        Phone.awake(false)
        #endif
    }
    /// Give music its volume back after each prompt.
    public func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { quiet() }
    public func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { quiet() }
    private func quiet() {
        #if os(iOS)
        guard !voice.isSpeaking else { return }
        hushed = now
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if float.on { FloatWindow.sound() }                       // the floating window needs a live session, one that leaves music alone
        #endif
    }

    public func locationManager(_ m: CLLocationManager, didUpdateLocations all: [CLLocation]) {
        guard pretend == nil else { return }                       // the practice drive only uses GPS to stay awake in the background
        for l in all where l.horizontalAccuracy >= 0 && abs(l.timestamp.timeIntervalSinceNow) < 10 {
            if l.sourceInformation?.isSimulatedBySoftware == true, !fake { fake = true; Testing.note("pretend GPS") }
            take(Fix(time: l.timestamp.timeIntervalSinceReferenceDate, point: Point(l.coordinate.latitude, l.coordinate.longitude), accuracy: l.horizontalAccuracy, speed: l.speed, course: l.course))
        }
    }
    public func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .denied { stop(); problem = "Turn on Location for this app in Settings." }
    }

    private func take(_ f: Fix) {
        guard f.accuracy <= 65 else { engine?.update(f); return }     // too rough to use, but the sign should know
        here = f.point; if f.course >= 0, f.speed > 2 { course = f.course }; speed = f.speed
        if waiting { waiting = false; search(from: f.point) }
        guard let e = engine else { return }
        let wasDone = e.info(now: f.time).arrived, was = e.info(now: f.time), i = e.update(f); spread(i, f.time); if !wasDone { log?.add(f) }
        if wasDone, !i.arrived { arrivedAt = nil; float.on = true; fit()                                      // not there after all
            #if os(iOS)
            Phone.awake(true)
            #endif
        }
        if f.time - kept > 60 || wasDone, !i.arrived { keep() }
        if let s = i.say, !quietly || (i.between && info?.note == nil && !onCall) { say(s) }
        if i.arrived, !wasDone { if pretend == nil, !fake { Unfinished.saved = nil }; if !quietly { say("You have arrived") }; save(); rest() }      // GPS stays on until the trip is put away, or the phone may freeze the app with "Here" still showing
        if !i.offRoute { failed = false }
        if i.stretch != was.stretch, i.guessed { Task { [weak self] in await self?.timeThisTurn(e.route) } }        // don't wait for the next round of questions
        if i.stretch != was.stretch { save() }                     // so closing the app mid-drive loses nothing
        if i.offRoute, !was.offRoute, pretend == nil { splits = splits.filter { f.time - $0 < 300 } + [f.time] }
        // Already on one of the other ways? Change to it at once, without asking Apple.
        if i.offRoute, pretend == nil { for (n, r) in spares.enumerated() { if let at = r.joined(f) { let old = e.route; spares[n] = old; if !splits.isEmpty { splits.removeLast() }; asked += 1; busy = false; failed = false; begin(r, again: true, at: at); spread(e.info(now: f.time), f.time); tell(e); return } } }
        // With another maps app leading, ask Apple less and less often: it allows only so many questions a minute.
        let pause = partner == .none ? 15.0 : [15, 30, 60][min(2, max(0, splits.count - 1))]
        if i.offRoute, !busy, pretend == nil, Date().timeIntervalSince(lastSearch) > pause { search(from: f.point) }
    }

    /// First trip and every new route after a wrong turn.
    private func search(from p: Point) {
        guard let g = goal else { return }
        busy = true; lastSearch = Date(); asked += 1
        let mine = asked
        Task {
            defer { if asked == mine { busy = false } }
            do {
                if engine == nil {                                  // a new trip: show the ways to go
                    let all = try await AppleRoute.patiently { try await AppleRoute.choices(g.name, p, g.point) }
                    guard asked == mine else { return }        // stopped or changed while waiting
                    choices = all.sorted { ($0.trip / 60).rounded() < ($1.trip / 60).rounded() }; gps.stopUpdatingLocation()       // no need for GPS while choosing
                    if let w = same { same = nil; if let n = choices.firstIndex(where: { $0.way == w }) { choose(n, back: true) } }          // your road isn't offered any more: you pick
                } else {
                    // Of the ways from here, take the one that goes the way you're already driving.
                    let all = try await onward(g.name, p, g.point)
                    guard asked == mine, info?.offRoute == true else { return }        // back on the road before Apple answered: keep the good route
                    let n = all.firstIndex(where: agrees) ?? 0
                    failed = false; spares = all; spares.remove(at: n); begin(all[n], again: true); if let e = engine { tell(e) }
                }
            } catch {
                guard asked == mine else { return }
                let busyThere = (error as? MKError)?.code == .loadingThrottled          // asked too often, which isn't bad signal
                if engine != nil { failed = !busyThere } else { gps.stopUpdatingLocation(); goal = nil; problem = busyThere ? "Apple Maps is busy. Try again in a minute." : "Apple Maps couldn't find a route. Check your signal and try again." }
            }
        }
    }

    /// Starts the way the car is already going.
    private func agrees(_ r: Route) -> Bool { course.map { Route.turn($0, r.heading(at: 0, ahead: 60)) < 60 } ?? true }
    /// Apple isn't told which way you're driving, so its new way can start behind you. Then ask once more, from a little farther down your road.
    private func onward(_ name: String, _ p: Point, _ to: Point) async throws -> [Route] {
        let all = try await AppleRoute.choices(name, p, to)
        guard let c = course, speed > 6, !all.contains(where: agrees) else { return all }
        let m = max(100, speed * 7), v = speed                    // not too far, or a bend in the road won't match the straight line to it
        let more = ((try? await AppleRoute.choices(name, p.moved(m, toward: c), to)) ?? []).filter { agrees($0) && $0.line[0].meters(to: p) < m * 1.5 }.map { $0.from(p, seconds: m / v) }
        return more.isEmpty ? all : more
    }

    /// After a missed turn, say what's next on the new way. Another maps app says its own.
    private func tell(_ e: TurnEngine) { if !quietly, let s = e.announce() { say(s) } }

    /// A way was tapped: start counting, float the sign, and open the other maps app if one was picked.
    public func choose(_ n: Int, back: Bool = false) {
        guard choices.indices.contains(n), let g = goal else { return }
        UserDefaults.standard.set(true, forKey: "settled"); let r = choices[n]; spares = choices; spares.remove(at: n); choices = []; gps.startUpdatingLocation(); begin(r); if let i = info { spread(i, now) }
        guard let u = back ? partner.app : partner.link(to: g.point) else { return }          // after a cut, its directions are usually still running
        #if os(iOS)
        if float.sign == .top { leave(u, tries: 2); return }
        Task {
            let up = await float.ready(); guard engine != nil else { return }
            if up { leave(u, tries: 2) } else { wontOpen = false; cantFloat = u }        // only leave if the sign will really float
        }
        #else
        NSWorkspace.shared.open(u)
        #endif
    }

    /// The app is on screen again: put the floating sign away, and repair anything that broke while it was gone.
    public func back() {
        float.away = false; float.land(); guard engine != nil else { return }
        if opened, !float.started { noFloat = true }
        opened = false; fit()
        #if os(iOS)
        if float.on { FloatWindow.sound() }
        #endif
    }
    /// Whether the map and sign questions have been answered once.
    public var settled: Bool { UserDefaults.standard.bool(forKey: "settled") }
    /// Back to the maps app, without starting its directions over.
    public func reopen() { if let u = partner.app { Phone.open(u) { _ in } } }
    /// Opens the maps app. If the phone refuses twice, asks for a tap instead of leaving you waiting.
    private func leave(_ u: URL, tries: Int) {
        Phone.open(u) { ok in Task { @MainActor in
            guard !ok, self.engine != nil else { self.opened = ok && self.engine != nil && self.float.sign != .top; return }
            if tries > 1 { try? await Task.sleep(for: .seconds(1)); guard self.engine != nil else { return }; self.leave(u, tries: tries - 1) } else { self.wontOpen = true; self.cantFloat = u }
        } }
    }
    private func begin(_ r: Route, again: Bool = false, at: Double = 0) {
        leg += 1
        Testing.route(r, again: again)
        if engine == nil { float.started = false }; float.on = true
        if let e = engine { e.replace(route: r, at: at) } else { let l = Self.saved(); engine = TurnEngine(route: r, learner: l); log = pretend == nil ? TripLog(at: now, learner: l) : nil }
        log?.add(route: r, at: now, from: at)
        engine!.tellsNext = tellsNext; engine!.otherMap = quietly; engine!.goal = pretend == nil ? goal?.point : nil
        keep()
        #if os(iOS)
        Phone.awake(true)
        #endif
        info = engine!.info(now: now)
        #if os(iOS)
        lock.start(r.name, info!)
        #endif
        fit()
        clock?.invalidate()
        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { guard let self, let e = self.engine, self.pretend == nil else { return }; let i = e.info(now: self.now); self.spread(i, self.now); if let s = e.blind(now: self.now), !self.quietly { self.say(s) }; self.wrapUp(i) }   // fades if GPS stops
        }
        // Real traffic times. First the next 20 stretches, then for the whole drive: the turn we're heading to and
        // the arrival time every minute, and the few turns after it every 3 minutes.
        times?.cancel()
        times = Task { [weak self] in
            await self?.timeThisTurn(r)                             // the one that matters now; until it's in, the sign shows only miles
            if !again, let e = self?.engine { let at = e.progress; if let whole = try? await AppleRoute.time(r, from: at, to: r.length, slack: 0.05), !Task.isCancelled { e.refreshTrip(seconds: whole, from: at) } }
            for i in 0..<min(r.stretches.count, again ? 4 : 10) { guard await self?.freshen(r, i) == true else { return } }
            var minute = 0, turns = 0
            while !Task.isCancelled {
                let soon = self?.info?.guessed == true              // still untimed: try again sooner
                try? await Task.sleep(for: .seconds(soon ? 20 : 60)); if !soon { minute += 1 }
                guard let self, !Task.isCancelled, let i = self.info, !i.arrived else { return }
                await self.timeThisTurn(r); turns += 1; if soon, turns % 3 != 0 { continue }        // a road Apple can't time mustn't hold up the rest
                if let e = self.engine { let at = e.progress; if let whole = try? await AppleRoute.time(r, from: at, to: r.length, slack: 0.05), !Task.isCancelled, !(self.info?.offRoute ?? true) { e.refreshTrip(seconds: whole, from: at) } }
                if minute % 3 == 0 { for j in (i.stretch + 1)..<max(i.stretch + 1, min(r.stretches.count, i.stretch + 5)) { guard await self.freshen(r, j) else { return } } }
            }
        }
    }
    /// Asks Apple how long it is from here to the next turn.
    private func timeThisTurn(_ r: Route) async {
        guard let e = engine, let i = info, !i.offRoute, !i.arrived else { return }
        let at = e.progress, mine = leg
        guard let t = try? await AppleRoute.time(r, from: at, to: r.ends[i.stretch], nudge: true), !Task.isCancelled, mine == leg, e.info(now: now).stretch == i.stretch else { return }
        // On long stretches, also time just the next two minutes, so a jam far ahead isn't spread over the road here.
        let split = e.nearPoint, soon: Double? = if let split { try? await AppleRoute.time(r, from: at, to: split) } else { nil }
        guard !Task.isCancelled, mine == leg, e.info(now: now).stretch == i.stretch else { return }
        let near = split.flatMap { s in soon.map { (to: s, seconds: $0) } }
        e.refreshCurrent(from: at, seconds: t, near: near); log?.add(from: at, seconds: t, near: near, now: now)
    }
    /// Ends a trip nobody ended, so the phone's battery doesn't pay for it.
    private func wrapUp(_ i: TurnInfo) {
        let t = now
        if i.arrived { if arrivedAt == nil { arrivedAt = t }; if t - arrivedAt! > 20 { float.on = false }; if t - arrivedAt! > 180 { stop() }; return }
        guard let h = here, let g = goal else { return }
        if resting == nil || resting!.at.meters(to: h) > 60 { resting = (h, t); return }
        // Parked at the end of the route counts as there after 5 minutes. Anywhere else only after 20: it could be a jam, or a line for parking.
        let there = h.meters(to: g.point) < 400 && i.stretch == (engine?.route.stretches.count ?? 0) - 1 && i.meters < 150
        // Parked well off the route, it's neither.
        guard t - resting!.since > (there ? 300 : i.offRoute ? 600 : 1200) else { return }
        let way = engine?.route.way ?? ""; stop()
        if !there, !fake { Unfinished.saved = .init(name: g.name, point: g.point, way: way, seen: Date()) }          // a long lunch: the start page offers to go on
    }
    private func freshen(_ r: Route, _ i: Int) async -> Bool {
        guard let e = engine, !Task.isCancelled else { return false }
        if i >= (info?.stretch ?? 0), let t = try? await AppleRoute.time(r, i), !Task.isCancelled { e.refresh(i, seconds: t); log?.add(stretch: i, seconds: t, at: now) }
        try? await Task.sleep(for: .milliseconds(300))
        return !Task.isCancelled
    }

    private var now: Double { Date().timeIntervalSinceReferenceDate }
    /// The best American voice on the phone. People who downloaded a better one in Settings get it.
    private static let speaker: AVSpeechSynthesisVoice? = {
        let plain = AVSpeechSynthesisVoice(language: "en-US")
        let better = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" && $0.quality != .default && $0.voiceTraits.isDisjoint(with: [.isNoveltyVoice, .isPersonalVoice]) }
        return better.max { $0.quality.rawValue < $1.quality.rawValue } ?? plain
    }()
    private func say(_ s: String) {
        let silent = muted && !quietly                            // the speaker button belongs to our own directions
        Testing.note("say\(silent ? " (muted)" : ""): \(Words.aloud(s))")
        guard !silent, !onCall else { return }                    // never talk over a phone call
        hushed = now                                              // taking the sound can pause the floating sign; that isn't a tap on its button
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt, options: quietly ? [.duckOthers] : [.duckOthers, .interruptSpokenAudioAndMixWithOthers])      // never cut off the other app's directions
        #endif
        let u = AVSpeechUtterance(string: Words.aloud(s)); u.voice = Self.speaker
        if voice.isSpeaking { voice.stopSpeaking(at: .word) }     // late directions are worse than none
        voice.speak(u)
    }
    private static func saved() -> Learner {
        UserDefaults.standard.data(forKey: "learner").flatMap { try? JSONDecoder().decode(Learner.self, from: $0) } ?? Learner()
    }
    private func save() {
        guard pretend == nil, !fake, let e = engine, let d = try? JSONEncoder().encode(e.learner) else { return }
        UserDefaults.standard.set(d, forKey: "learner")
        if let log, log.steps.count > 120 { Drives.write(log) }
    }

    /// Lets you see it work without driving: real Apple route, pretend car, 8 times speed. Learns nothing.
    public func showDemo() {
        busy = true; problem = nil
        pretend = Task {
            do {
                let r = try await AppleRoute.find("USC", Point(34.0720, -118.3577), Point(34.0224, -118.2851))
                try Task.checkCancellation(); busy = false; begin(r); if allowed { gps.startUpdatingLocation() }
                var t = now; let step = CommandLine.arguments.contains("--slow") ? 500 : 125   // slow is for the robot, which needs minutes to find a button
                for (i, s) in r.stretches.enumerated() {
                    let a = r.start(of: i), n = max(1, Int(s.seconds))
                    for k in 1...n {
                        try await Task.sleep(for: .milliseconds(step)); t += 1
                        take(Fix(time: t, point: r.point(at: a + (r.ends[i] - a) * Double(k) / Double(n)), accuracy: 5, speed: (r.ends[i] - a) / Double(n)))
                    }
                }
                try await Task.sleep(for: .seconds(20)); stop()
            } catch { guard !Task.isCancelled else { return }; busy = false; problem = "Apple Maps couldn't find a route. Check your signal and try again." }
        }
    }
}

#if os(iOS)
/// A call just ended: the floating sign needs its sound back, and nobody else promises to say so.
extension Driving: @preconcurrency CXCallObserverDelegate {
    public func callObserver(_ o: CXCallObserver, callChanged c: CXCall) {
        hushed = now; guard c.hasEnded else { return }
        Testing.note("call over"); Task { [weak self] in try? await Task.sleep(for: .seconds(1)); self?.regain() }
    }
}
#endif
