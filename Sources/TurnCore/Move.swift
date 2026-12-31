import Foundation

/// Apple's sentence, taken apart: "Take exit 24B onto Hill Street toward Dodger Stadium" -> exit right, 24B, Hill Street.
public struct Move: Equatable, Sendable {
    public enum Kind: String, Sendable { case left, right, slightLeft, slightRight, keepLeft, keepRight, exitLeft, exitRight, uturn, straight, arrive }
    public struct Shield: Equatable, Sendable { public var system: String, number: String }   // "I", "105"
    public var kind: Kind, title: String, exit: String?, shield: Shield?

    public init(_ sentence: String) {
        func find(_ pattern: String, in s: String) -> [String]? {
            guard let r = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive), let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
            return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
        }
        // The move comes before the road's name, so "Turn left onto Right St" stays a left.
        let head = sentence.lowercased().replacingOccurrences(of: #"\s(onto|towards?|at|for|on(?! the (left|right)\b))\s.*"#, with: "", options: .regularExpression)
        func has(_ w: String) -> Bool { head.range(of: "\\b\(w)\\b", options: .regularExpression) != nil }
        let left = has("left")
        if has("u-turn") { kind = .uturn }
        else if has("exit") || has("ramp") { kind = left ? .exitLeft : .exitRight }
        else if has("keep") || has("bear") || has("stay") { kind = left ? .keepLeft : has("right") ? .keepRight : .straight }
        else if has("slight") { kind = left ? .slightLeft : .slightRight }
        else if left { kind = .left } else if has("right") { kind = .right }
        else { kind = has("park") || has("arrive") || has("destination") ? .arrive : .straight }

        exit = find(#"\bexit (\d+[A-Z]?)\b"#, in: sentence)?.first
        let road = find(#"\s(?:onto|on(?! the (?:left|right)\b))\s+(.+?)(?:\s+towards?\s.*)?$"#, in: sentence)?.first
        let toward = find(#"\stowards?\s+([^,]+)"#, in: sentence)?.first
        shield = nil
        if let road, let p = find(#"^(I|US|CA|SR|[A-Z]{2})-(\d+[A-Z]?)(?:\s+(.*))?$"#, in: road) {
            shield = Shield(system: p[0].uppercased(), number: p[1])
            title = ["N": "North", "S": "South", "E": "East", "W": "West"][p[2]] ?? p[2]
        } else if let name = road ?? toward { title = name } else { title = "" }
        if title.isEmpty, shield == nil { title = action }
    }
    /// The move in plain words, for when there's no road name or two rows would share one.
    public var action: String {
        switch kind {
        case .left: "Turn left"; case .right: "Turn right"
        case .slightLeft: "Slight left"; case .slightRight: "Slight right"
        case .keepLeft: "Keep left"; case .keepRight: "Keep right"
        case .exitLeft: "Exit left"; case .exitRight: "Take the exit"
        case .uturn: "Make a U-turn"; case .straight: "Continue"; case .arrive: "Arrive"
        }
    }
}
