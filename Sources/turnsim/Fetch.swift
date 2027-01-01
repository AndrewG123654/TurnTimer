import Foundation
import TurnCore
import TurnUI

/// Saves real Apple routes for the simulator.
enum Fetch {
    static let trips: [(String, Point, Point)] = [
        ("The Grove to USC", Point(34.0720, -118.3577), Point(34.0224, -118.2851)),
        ("LAX to Rose Bowl", Point(33.9416, -118.4085), Point(34.1613, -118.1676)),
    ]
    @MainActor static func route(_ name: String, _ a: Point, _ b: Point) async throws -> Route {
        var r = try await AppleRoute.find(name, a, b)
        for i in r.stretches.indices {
            if let t = try? await AppleRoute.time(r, i) { r.stretches[i].seconds = t; r.stretches[i].guessed = false }
            let s = r.stretches[i]
            print(String(format: "  %5.1f mi %5.1f min  %@%@  %@", s.meters / 1609.34, s.seconds / 60, s.kind.rawValue, s.guessed == true ? " (share of trip)" : "", s.instruction))
        }
        print(String(format: "%@: stretches add to %.0f min", name, r.stretches.reduce(0) { $0 + $1.seconds } / 60)); return r
    }

    /// Apple's whole-trip time, its separate stretch times added up, and the same with each stretch timed 60 m past its turn.
    @MainActor static func whole() async {
        for (n, a, b) in trips + [("Getty Center to Santa Monica Pier", Point(34.0875, -118.4756), Point(34.0101, -118.4960)), ("UCLA to The Grove", Point(34.0700, -118.4440), Point(34.0720, -118.3577))] {
            guard let r = try? await AppleRoute.find(n, a, b) else { print(n, "no answer"); continue }
            var sum = 0.0, past = 0.0, missing = 0
            for i in r.stretches.indices {
                let from = r.start(of: i), to = r.ends[i], t = try? await AppleRoute.time(r, from: from, to: to), p = try? await AppleRoute.time(r, from: from, to: min(r.length, to + 60))
                if t == nil { missing += 1 }
                sum += t ?? r.stretches[i].seconds; past += p.map { $0 * (to - from) / (min(r.length, to + 60) - from) } ?? t ?? r.stretches[i].seconds
                try? await Task.sleep(for: .milliseconds(200))
            }
            print(String(format: "%@: whole %.1f min, added up %.1f (%.0f%%), timed past each turn %.1f; %d turns, %d too short to time", n, r.trip / 60, sum / 60, sum / r.trip * 100, past / 60, r.stretches.count, missing))
        }
    }

    @MainActor static func all(to dir: URL) async throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (n, a, b) in trips {
            let r = try await route(n, a, b)
            try JSONEncoder().encode(r).write(to: dir.appending(path: n.replacingOccurrences(of: " ", with: "-") + ".json"))
        }
    }
}
