import Foundation

/// What the voice says, written the way a person would say it.
extension Words {
    /// "In 600 feet, ". Empty when the turn is right there.
    static func ahead(_ m: Double) -> String {
        let feet = m * 3.28084
        switch feet {
        case ..<250: return ""
        case ..<1050: return "In \(Int((feet / 100).rounded()) * 100) feet, "
        case ..<1900: return "In a quarter mile, "
        case ..<3900: return "In half a mile, "
        default: return "In a mile, "
        }
    }
    /// The same time the sign shows, as words: "a minute and a half", "6 minutes", "1 hour and 5 minutes".
    public static func long(_ s: Double) -> String {
        func n(_ k: Int, _ w: String) -> String { "\(k) \(w)\(k == 1 ? "" : "s")" }
        if s < 180 { let h = max(2, Int(s / 30)), m = h / 2; return h % 2 == 0 ? (m == 1 ? "a minute" : n(m, "minute")) : m == 1 ? "a minute and a half" : "\(m) and a half minutes" }
        let m = Int((s / 60).rounded())
        return m < 60 ? n(m, "minute") : n(m / 60, "hour") + (m % 60 == 0 ? "" : " and " + n(m % 60, "minute"))
    }
    /// "Turn right onto S La Brea Ave" -> "Turn right onto South La Brea Avenue". "I-105 E" -> "Interstate 1 oh 5 East".
    public static func aloud(_ s: String) -> String {
        var t = s
        func swap(_ pattern: String, _ with: String) { t = t.replacingOccurrences(of: pattern, with: with, options: .regularExpression) }
        // One name for the road and one place ahead. The full list takes too long to hear.
        swap(#"(\bonto [^,]+), (?!then\b)[^,]+?(?=\s+towards?\b|, then\b|$)"#, "$1"); swap(#"(\btowards? [^,]+), (?!then\b).*?(?=, then\b|$)"#, "$1")
        for (k, v) in [("N", "North"), ("S", "South"), ("E", "East"), ("W", "West"), ("NE", "Northeast"), ("NW", "Northwest"), ("SE", "Southeast"), ("SW", "Southwest")] { swap(#"(?<=\s)"# + k + #"(?=\s+[A-Z0-9]|\s+(?:toward|then)\b|,|$)"#, v) }
        // Highway numbers, said the way people say them: 405 is "4 oh 5", 110 is "1 10".
        for (k, v) in [("IH?", "Interstate"), ("US", "U S"), ("RT", "Route"), ("[A-Z]{2}", "Highway")] {
            swap(#"\b(?:"# + k + #")-(\d)0([1-9])\b"#, v + " $1 oh $2"); swap(#"\b(?:"# + k + #")-(\d)([1-9]\d)\b"#, v + " $1 $2"); swap(#"\b(?:"# + k + #")-(?=\d)"#, v + " ")
        }
        swap(#"\b([Ee]xit \d+)([A-Z])\b"#, "$1 $2")
        // "St" ends a street's name but starts a saint's. "Dr" ends a drive's but starts a doctor's.
        let end = #"(?=,|$|\s+(?:toward|then|and|North|South|East|West)\b)"#
        swap(#"(?<=\S\s)St\.?"# + end, "Street"); swap(#"\bSt\.?(?=\s+[A-Z])"#, "Saint"); swap(#"(?<=\S\s)Dr\.?"# + end, "Drive"); swap(#"\bDr\.?(?=\s+[A-Z])"#, "Doctor")
        for (k, v) in [("Ave", "Avenue"), ("Blvd", "Boulevard"), ("Rd", "Road"), ("Ln", "Lane"), ("Pl", "Place"), ("Ct", "Court"), ("Fwy", "Freeway"), ("Hwy", "Highway"), ("Pkwy", "Parkway"), ("Cir", "Circle"), ("Ter", "Terrace"), ("Sq", "Square"), ("Expy", "Expressway"), ("Expwy", "Expressway"), ("Thwy", "Thruway"), ("Tpke", "Turnpike"), ("Ctr", "Center"), ("Br", "Bridge"), ("Jr", "Junior"), ("Mt", "Mount")] { swap(#"(?<=\s)"# + k + #"\b\.?"#, v) }
        return t
    }
}
