import AppKit
import SwiftUI
import TurnCore
import TurnUI

let dir = URL(filePath: FileManager.default.currentDirectoryPath).appending(path: "routes")
func load() -> [Route] {
    ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
        .sorted { $0.path < $1.path }.compactMap { try? JSONDecoder().decode(Route.self, from: Data(contentsOf: $0)) }
}
switch CommandLine.arguments.dropFirst().first {
case "fetch":
    Task { @MainActor in
        do { try await Fetch.all(to: dir); exit(0) } catch { print("Apple said no:", error); exit(1) }
    }
    RunLoop.main.run(until: Date().addingTimeInterval(110)); print("timed out"); exit(1)
case "whole": // turnsim whole: Apple's time for whole trips against its turn-by-turn times added up
    Task { @MainActor in await Fetch.whole(); exit(0) }
    RunLoop.main.run(until: Date().addingTimeInterval(110)); print("timed out"); exit(1)
case "replay": // turnsim replay <drive files>: real drives from the phone, with our timing and with Apple's own
    var ours: [TripLog.Miss] = [], apples: [TripLog.Miss] = []
    for f in CommandLine.arguments.dropFirst(2) { let l = try JSONDecoder().decode(TripLog.self, from: Data(contentsOf: URL(fileURLWithPath: f))); ours += l.replay(); apples += l.replay(adaptive: false) }
    for m in TripLog.marks { func s(_ a: [TripLog.Miss]) -> String { let b = a.filter { $0.left == m }.map(\.by), n = Double(max(1, b.count)); return String(format: "%3.0f s off (%+.0f)", b.map(abs).reduce(0, +) / n, b.reduce(0, +) / n) }
        print("\(m) s before the turn, \(ours.filter { $0.left == m }.count) turns: ours \(s(ours)), Apple's \(s(apples))") }
case "gpx": // turnsim gpx <route number> <file.gpx>: a made-up drive for playing into a real phone as pretend GPS. Never commit one from a real drive.
    let r = load()[Int(CommandLine.arguments[2])!], start = Date(), f = ISO8601DateFormatter()
    let dots = Drive(r, Driver(), seed: 3).truth.enumerated().map { n, m in let p = r.point(at: m); return String(format: "<trkpt lat=\"%.6f\" lon=\"%.6f\"><time>%@</time></trkpt>", p.lat, p.lon, f.string(from: start.addingTimeInterval(Double(n)))) }
    try ("<?xml version=\"1.0\"?>\n<gpx version=\"1.1\" creator=\"turnsim\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><trkseg>\n" + dots.joined(separator: "\n") + "\n</trkseg></trk></gpx>\n").write(toFile: CommandLine.arguments[3], atomically: true, encoding: .utf8); print("\(dots.count) seconds")
case "voice": // turnsim voice: everything said on each saved route
    for r in load() { let e = TurnEngine(route: r); print("--", r.name); for f in Drive(r, Driver(), seed: 3).fixes { let i = e.update(f); if let s = i.say { print(String(format: "%5.0f m %4.0f s  ", i.meters, i.seconds), Words.aloud(s)) } } }
case "check": Hard.options(); Checks.run(load())
case "roads": // turnsim roads: saves real Apple routes of every shape into roads/
    Task { @MainActor in await Stress.save(); exit(0) }
    RunLoop.main.run(until: Date().addingTimeInterval(110)); print("timed out: run it again for the rest"); exit(1)
case "times":
    Task { @MainActor in await Stress.times(Array(CommandLine.arguments.dropFirst(2))); exit(0) }
    RunLoop.main.run(until: Date().addingTimeInterval(600)); print("timed out"); exit(1)
case "read": Stress.read()
case "stress": Stress.run(Array(CommandLine.arguments.dropFirst(2)))   // turnsim stress [seeds from] [to] [show]
case "hard": Hard.run(load(), Array(CommandLine.arguments.dropFirst(2)))   // turnsim hard [seeds from] [seeds to]
case "stops": Hard.stops(load(), Array(CommandLine.arguments.dropFirst(2)))   // turnsim stops [seeds from] [seeds to]
case "commute": Hard.commute(load(), Array(CommandLine.arguments.dropFirst(2)))   // turnsim commute [seeds from] [seeds to]
case "icon": // turnsim icon <file.png>
    MainActor.assumeIsolated { let v = ImageRenderer(content: AppIcon()); v.isOpaque = true; let d = CGImageDestinationCreateWithURL(URL(filePath: CommandLine.arguments[2]) as CFURL, "public.png" as CFString, 1, nil)!; CGImageDestinationAddImage(d, v.cgImage!, nil); precondition(CGImageDestinationFinalize(d)) }
case "signs": // turnsim signs <file.png>: the floating sign in every state, twice its real size
    MainActor.assumeIsolated {
        func t(_ s: String, _ sec: Double, _ m: Double, act: Bool = false, here: Bool = false, stale: Bool = false, then: String? = nil, note: TurnInfo.Note? = nil) -> TurnInfo { var t = TurnInfo(instruction: s, seconds: sec, meters: m, stale: stale, offRoute: false, arrived: false); t.act = act; t.here = here; t.then = then; t.note = note; return t }
        let a = [t("Turn right onto S La Brea Ave", 95, 650), t("Take exit 9B onto I-110 N", 700, 14000), t("Turn left onto W 3rd St", 20, 180, act: true, then: "Turn right onto The Grove Dr"), t("Turn left onto W 3rd St", 3, 30, act: true, here: true), { var w = t("Turn left onto Jefferson Blvd", 9, 60, act: true); w.held = true; return w }(), t("Turn right onto S La Brea Ave", 95, 650, stale: true), t("Turn right onto S La Brea Ave", 95, 650, note: .differentRoute), t("Keep left onto Santa Monica Fwy", 4320, 99000), t("At the roundabout, take the second exit onto Main St", 130, 1100), t("Turn left", 95, 650, note: .toRoute), t("Turn left", 95, 650, note: .finding)]
        let v = VStack(spacing: 12) { ForEach(a.indices, id: \.self) { i in HStack(spacing: 12) { FloatCard(t: a[i], over: "Google Maps", size: SignSize.big.shape); FloatCard(t: a[i], over: "Google Maps", size: SignSize.big.shape).environment(\.colorScheme, .dark); FloatCard(t: a[i], size: SignSize.big.shape); FloatCard(t: a[i], over: "Google Maps", brief: true, size: SignSize.small.shape); FloatCard(t: a[i], over: "Google Maps", brief: true, size: SignSize.small.shape).environment(\.colorScheme, .dark); PillLook(t: a[i]) } } }.padding(16).background(.gray)
        let r = ImageRenderer(content: v); r.scale = 1.2; let d = CGImageDestinationCreateWithURL(URL(filePath: CommandLine.arguments[2]) as CFURL, "public.png" as CFString, 1, nil)!; CGImageDestinationAddImage(d, r.cgImage!, nil); CGImageDestinationFinalize(d)
    }
case "limit": Hard.limit(load(), Array(CommandLine.arguments.dropFirst(2)))
case "still": // turnsim still <folder> <route number> 2@180 3@15n ...   (n = night)
    NSApplication.shared.setActivationPolicy(.prohibited)
    let a = Array(CommandLine.arguments.dropFirst(2))
    Task { @MainActor in do { try await Film.stills(load()[Int(a[1])!], Array(a.dropFirst(2)), out: URL(filePath: a[0])); exit(0) } catch { print(error); exit(1) } }
    RunLoop.main.run(until: Date().addingTimeInterval(110)); print("timed out"); exit(1)
case "film": // turnsim film <folder> <route> <from> <to> day|night <part> <parts> <frames a second>
    NSApplication.shared.setActivationPolicy(.prohibited)
    let a = Array(CommandLine.arguments.dropFirst(2))
    Task { @MainActor in do { try await Film.film(load()[Int(a[1])!], from: Double(a[2])!, to: Double(a[3])!, dark: a[4] == "night", part: Int(a[5])!, of: Int(a[6])!, fps: Double(a[7])!, out: URL(filePath: a[0])); exit(0) } catch { print(error); exit(1) } }
    RunLoop.main.run(until: .distantFuture)
default: print("turnsim fetch | check | still <folder> <route> <moments> | film <folder> <route> <from> <to> day|night <part> <parts> <fps>")
}
