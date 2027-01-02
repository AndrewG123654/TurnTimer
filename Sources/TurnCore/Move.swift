import Foundation

/// Apple's sentence, taken apart: "Take exit 24B onto Hill Street toward Dodger Stadium" -> exit right, 24B, Hill Street.
public struct Move: Equatable, Sendable {
    public enum Kind: String, Sendable { case left, right, slightLeft, slightRight, keepLeft, keepRight, exitLeft, exitRight, uturn, straight, arrive, roundabout }
    public struct Shield: Equatable, Sendable { public var system: String, number: String }   // "I", "105"
    public var kind: Kind, title: String, exit: String?, shield: Shield?
    private var leaving = false
    public var around: Int?                                      // which way out of a roundabout, counting from 1

    public init(_ sentence: String) {
        func find(_ pattern: String, in s: String) -> [String]? {
            guard let r = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive), let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
            return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
        }
        // The move comes before the road's name, so "Turn left onto Right St" stays a left.
        let head = sentence.lowercased().replacingOccurrences(of: #"\s(onto|towards?|at|for|on(?! the (left|right)\b))\s.*"#, with: "", options: .regularExpression)
        func has(_ w: String) -> Bool { head.range(of: "\\b\(w)\\b", options: .regularExpression) != nil }
        let left = has("left")
        let plain = sentence.lowercased().replacingOccurrences(of: #"\s(onto|towards?)\s.*"#, with: "", options: .regularExpression)
        let circle = plain.range(of: #"\b(roundabout|traffic circle|rotary)\b"#, options: .regularExpression) != nil
        if circle, plain.contains("u-turn") { kind = .uturn }
        else if circle {
            kind = .roundabout; leaving = plain.range(of: #"^(exit|leave) the"#, options: .regularExpression) != nil
            let words = ["first", "second", "third", "fourth", "fifth", "sixth"]
            if let w = find(#"\b(first|second|third|fourth|fifth|sixth|\d(?=st|nd|rd|th))\w* exit\b"#, in: plain)?.first { around = Int(w) ?? words.firstIndex(of: w).map { $0 + 1 } }
            else if let n = find(#"\bexit (\d)\b"#, in: plain)?.first { around = Int(n) }
        } else if has("u-turn") { kind = .uturn }
        else if has("exit") || has("ramp") { kind = left ? .exitLeft : .exitRight }
        else if has("keep") || has("bear") || has("stay") { kind = left ? .keepLeft : has("right") ? .keepRight : .straight }
        else if has("slight") { kind = left ? .slightLeft : .slightRight }
        else if left { kind = .left } else if has("right") { kind = .right }
        else { kind = has("park") || has("arrive") || has("destination") ? .arrive : .straight }

        exit = circle ? nil : find(#"\bexit (\d+[A-Z]?)\b"#, in: sentence)?.first
        // Apple may list several names for one road, or several places ahead. The first is enough for a sign.
        let road = find(#"\s(?:onto|on(?! (?:the|your) (?:left|right)\b))\s+([^,]+?)(?:\s+towards?\s.*|,.*)?$"#, in: sentence)?.first
        let toward = find(#"\stowards?\s+([^,]+)"#, in: sentence)?.first
        shield = nil
        if kind == .arrive { title = find(#"\bon (your (?:left|right))\b"#, in: sentence).map { "On " + $0[0].lowercased() } ?? "" }
        else if let named = road ?? toward, let p = find(#"^(IH?|US|[A-Z]{2})-(\d+[A-Z]?)(?:\s+(.*))?$"#, in: named) {
            shield = Shield(system: p[0].uppercased() == "IH" ? "I" : p[0].uppercased(), number: p[1])       // Texas writes IH-45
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
        case .roundabout: around.map { "Take the \(Self.order($0)) exit" } ?? (leaving ? "Exit the roundabout" : "Enter the roundabout")
        }
    }
    private static func order(_ n: Int) -> String { ["first", "second", "third", "fourth", "fifth", "sixth"].indices.contains(n - 1) ? ["first", "second", "third", "fourth", "fifth", "sixth"][n - 1] : "\(n)th" }
}
