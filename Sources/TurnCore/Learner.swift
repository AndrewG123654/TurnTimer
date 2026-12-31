import Foundation

/// Learns how you drive compared with Apple's time, separately for freeways and streets.
/// 0.90 means you usually take 90% of Apple's time.
public struct Learner: Codable, Sendable {
    struct Memory: Codable, Sendable { var logRatio = 0.0; var minutes = 0.0 }
    private var memory: [String: Memory] = [:]
    public init() {}

    /// Roads you've driven before: for each block or so, in each direction, how long it really took next to what was expected.
    /// This is how the app gets to know the one slow light by your house. It stays on the phone.
    struct Place: Codable, Sendable { var expected = 0.0, took = 0.0 }
    private var places: [String: Place]? = nil                       // optional, so what older versions saved still opens
    nonisolated(unsafe) public static var placeTrust = 200.0         // seconds of driving on a block before its own history counts for half
    public var placesKnown: Int { places?.count ?? 0 }
    static func key(_ a: Point, _ b: Point) -> String {
        let o = a.offset(to: b), way = Int((atan2(o.x, o.y) / (.pi / 4)).rounded()) & 7
        return "\(Int((a.lat / 0.0015).rounded())),\(Int((a.lon / 0.0018).rounded())),\(way)"
    }
    func place(_ key: String) -> Double {
        guard let p = places?[key] else { return 1 }
        return min(4, max(0.4, (p.took + Self.placeTrust) / (p.expected + Self.placeTrust)))
    }
    mutating func add(place key: String, expected: Double, took: Double) {
        guard expected > 1, took > 0 else { return }
        var all = places ?? [:], p = all[key] ?? Place()
        if p.expected > 600 { p.expected *= 0.8; p.took *= 0.8 }     // old drives slowly fade
        p.expected += expected; p.took += min(took, expected * 6 + 60); all[key] = p
        if all.count > 6000 { for k in all.sorted(by: { $0.value.expected < $1.value.expected }).prefix(600) { all[k.key] = nil } }
        places = all
    }

    public func ratio(_ kind: RoadKind) -> Double {
        guard let m = memory[kind.rawValue] else { return 1 }
        // Trust grows with minutes driven: half trust at 20 minutes, so one odd drive can't swing it.
        return exp(m.logRatio * m.minutes / (m.minutes + 20))
    }
    public func minutesLearned(_ kind: RoadKind) -> Double { memory[kind.rawValue]?.minutes ?? 0 }

    public mutating func add(kind: RoadKind, predicted: Double, actual: Double) {
        guard predicted >= 45, actual > 0 else { return }          // short stretches are mostly red-light luck
        let r = log(min(max(actual / predicted, 0.6), 1.7))        // one crash or one empty road is capped
        var m = memory[kind.rawValue] ?? Memory()
        let w = predicted / 60, keep = min(m.minutes, 600)          // after 10 hours, old drives slowly fade
        m.logRatio = (m.logRatio * keep + r * w) / (keep + w)
        m.minutes = keep + w
        memory[kind.rawValue] = m
    }
}
