import Foundation
import MapKit
import TurnCore

/// Real routes from Apple, plus Apple's with-traffic time for each stretch between turns.
public enum AppleRoute {
    static func item(_ p: Point) -> MKMapItem {
        MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)))
    }
    static func ask(_ a: Point, _ b: Point, all: Bool = false) -> MKDirections {
        let r = MKDirections.Request(); r.source = item(a); r.destination = item(b); r.transportType = .automobile
        r.requestsAlternateRoutes = all; return MKDirections(request: r)
    }
    static func points(_ l: MKPolyline) -> [Point] {
        (0..<l.pointCount).map { let c = l.points()[$0].coordinate; return Point(c.latitude, c.longitude) }
    }
    /// Goes by the road you get on, not the one it leads toward. Turning a corner onto CA-1 is a street; merging onto CA-110 isn't.
    public static func isFreeway(_ s: String) -> Bool {
        let kind = Move(s).kind; var road = s.replacingOccurrences(of: #"\stowards?\s.*"#, with: "", options: .regularExpression)
        func has(_ p: String) -> Bool { road.range(of: p, options: .regularExpression) != nil }
        if [.keepLeft, .keepRight].contains(kind), !has(#"\son(to)?\s"#) { road = s }              // "Keep left toward I-95 North" names nothing else
        return has(#"\bIH?-\d+|\b(Fwy|Freeway|Expy|Expwy|Expressway|Thruway|Thwy|Turnpike|Tpke|Tollway)\b"#) || has(#"\b[Mm]erge\b"#) && !has(#"\b(St|Ave|Blvd|Rd|Ln|Pl|Street|Avenue|Boulevard|Road)\b"#)
            || has(#"\b[A-Z]{2}-\d+"#) && ![.left, .right, .uturn, .roundabout, .arrive].contains(kind)
    }
    /// What kind of road follows this instruction. The short ramps before a freeway aren't one yet.
    public static func kind(after s: String, meters: Double) -> RoadKind { isFreeway(s) && meters > 800 ? .freeway : .street }

    /// The route right away. Stretch times start as a share of the trip; `time` gets the real ones.
    @MainActor public static func find(_ name: String, _ a: Point, _ b: Point) async throws -> Route { try await choices(name, a, b, all: false)[0] }
    /// With a weak signal Apple may never answer, not even with an error. Waiting forever would freeze the search, or rerouting for
    /// the rest of the drive, so after this long it counts as no answer. A late answer is thrown away.
    @MainActor public static func within<T>(_ seconds: Double, _ ask: @escaping @MainActor () async throws -> T) async throws -> T {
        let gate = Gate<T>()
        let job = Task { @MainActor in do { gate.open(.success(try await ask())) } catch { gate.open(.failure(error)) } }
        let limit = Task { @MainActor in try? await Task.sleep(for: .seconds(seconds)); guard !Task.isCancelled else { return }; job.cancel(); gate.open(.failure(URLError(.timedOut))) }
        defer { limit.cancel() }
        return try await gate.pass()
    }
    /// Lets the first answer through and ignores the rest.
    @MainActor private final class Gate<T> {
        private var waiting: CheckedContinuation<Void, Never>?, answer: Result<T, any Error>?
        func open(_ r: Result<T, any Error>) { guard answer == nil else { return }; answer = r; waiting?.resume(); waiting = nil }
        func pass() async throws -> T { if answer == nil { await withCheckedContinuation { waiting = $0 } }; return try answer!.get() }
    }
    /// Asks Apple once more if the first try fails for a passing reason, such as a second without signal.
    /// "There's nothing there" and "you're asking too often" are real answers, so those go straight back.
    @MainActor public static func patiently<T>(_ ask: @MainActor () async throws -> T) async throws -> T {
        do { return try await ask() } catch {
            let code = (error as? MKError)?.code
            guard code != .placemarkNotFound, code != .directionsNotFound, code != .loadingThrottled, !Task.isCancelled else { throw error }
            try await Task.sleep(for: .seconds(1)); return try await ask()
        }
    }
    /// Up to three ways to go, Apple's favorite first.
    @MainActor public static func choices(_ name: String, _ a: Point, _ b: Point, all: Bool = true) async throws -> [Route] {
        let found = try await within(12) { try await ask(a, b, all: all).calculate() }.routes.prefix(3).compactMap { try? route(name, $0) }
        guard !found.isEmpty else { throw MKError(.directionsNotFound) }
        return found
    }
    static func route(_ name: String, _ r: MKRoute) throws -> Route {
        var out: [Stretch] = [], on = ""
        for s in r.steps where s.distance > 0 {
            out.append(Stretch(instruction: s.instructions.isEmpty ? "Arrive" : s.instructions, meters: s.distance, seconds: s.distance / r.distance * r.expectedTravelTime,
                               kind: kind(after: on, meters: s.distance), guessed: true))
            on = s.instructions
        }
        let line = points(r.polyline)
        guard line.count > 1, !out.isEmpty else { throw MKError(.directionsNotFound) }
        var made = Route(name: name, line: line, stretches: out); made.way = r.name; return made.untilParked()
    }

    /// Apple's time for one stretch, or nil if it is tiny or Apple would drive it another way.
    @MainActor public static func time(_ r: Route, _ i: Int) async throws -> Double? {
        try await time(r, from: r.start(of: i), to: r.ends[i], nudge: true)
    }
    /// Apple's own answer between two spots on the road, and how much longer its way is than ours. For tests.
    @MainActor public static func plain(_ r: Route, from a: Double, to b: Double) async throws -> (ratio: Double, secs: Double) {
        let e = try await within(10) { try await ask(r.point(at: a), r.point(at: b)).calculateETA() }; return (e.distance / (b - a), e.expectedTravelTime)
    }
    @MainActor public static func time(_ r: Route, from a: Double, to b: Double, slack: Double = 0.15, nudge: Bool = false) async throws -> Double? {
        guard b - a > 150 else { return nil }
        // At a ramp or a split road, a corner can land on the wrong side and Apple goes the long way around. Moving one end a little fixed 3 of 5 of those.
        for (x, y) in nudge && b - a > 300 ? nudges(a, b, length: r.length) : [(a, b)] {
            let e = try await within(10) { try await ask(r.point(at: x), r.point(at: y)).calculateETA() }
            if abs(e.distance / (y - x) - 1) < slack { return e.expectedTravelTime * (b - a) / e.distance }
        }
        return nil
    }
    public static func nudges(_ a: Double, _ b: Double, length: Double) -> [(Double, Double)] { [(a, b), (a, b - 30), (a + 30, b)] + (b + 30 <= length ? [(a, b + 30)] : []) }
}
