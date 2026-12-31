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

    @MainActor static func all(to dir: URL) async throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (n, a, b) in trips {
            let r = try await route(n, a, b)
            try JSONEncoder().encode(r).write(to: dir.appending(path: n.replacingOccurrences(of: " ", with: "-") + ".json"))
        }
    }
}
