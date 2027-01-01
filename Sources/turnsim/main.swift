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
case "replay": // turnsim replay <drive files>: real drives from the phone, with our timing and with Apple's own
    var ours: [TripLog.Miss] = [], apples: [TripLog.Miss] = []
    for f in CommandLine.arguments.dropFirst(2) { let l = try JSONDecoder().decode(TripLog.self, from: Data(contentsOf: URL(fileURLWithPath: f))); ours += l.replay(); apples += l.replay(adaptive: false) }
    for m in TripLog.marks { func s(_ a: [TripLog.Miss]) -> String { let b = a.filter { $0.left == m }.map(\.by), n = Double(max(1, b.count)); return String(format: "%3.0f s off (%+.0f)", b.map(abs).reduce(0, +) / n, b.reduce(0, +) / n) }
        print("\(m) s before the turn, \(ours.filter { $0.left == m }.count) turns: ours \(s(ours)), Apple's \(s(apples))") }
case "voice": // turnsim voice: everything said on each saved route
    for r in load() { let e = TurnEngine(route: r); print("--", r.name); for f in Drive(r, Driver(), seed: 3).fixes { let i = e.update(f); if let s = i.say { print(String(format: "%5.0f m %4.0f s  ", i.meters, i.seconds), Words.aloud(s)) } } }
case "check": Checks.run(load())
case "hard": Hard.run(load(), Array(CommandLine.arguments.dropFirst(2)))   // turnsim hard [seeds from] [seeds to]
case "commute": Hard.commute(load(), Array(CommandLine.arguments.dropFirst(2)))   // turnsim commute [seeds from] [seeds to]
case "icon": // turnsim icon <file.png>
    MainActor.assumeIsolated { let v = ImageRenderer(content: AppIcon()); v.isOpaque = true; let d = CGImageDestinationCreateWithURL(URL(filePath: CommandLine.arguments[2]) as CFURL, "public.png" as CFString, 1, nil)!; CGImageDestinationAddImage(d, v.cgImage!, nil); precondition(CGImageDestinationFinalize(d)) }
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
