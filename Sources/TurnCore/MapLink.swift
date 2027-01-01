import Foundation

/// The maps app that shows the way while our sign floats over it.
public enum Partner: String, CaseIterable, Sendable {
    case none = "Turn Timer", google = "Google Maps", waze = "Waze", apple = "Apple Maps"
    /// How to get the map and the sign on the same road.
    public var tip: String { switch self { case .none: ""; case .waze: "Waze picks its own way. If that\u{2019}s another road, the sign changes to it when it can."; case .google, .apple: "In \(rawValue), pick the same road, then tap \(self == .google ? "Start" : "Go")." } }
    /// Just brings the app forward, without starting its directions over.
    public var app: URL? { switch self { case .none: nil; case .google: URL(string: "comgooglemaps://"); case .waze: URL(string: "waze://"); case .apple: URL(string: "maps://") } }
    /// The company's own documented link: opens the app if it's there, the website if not.
    /// Google's link could start directions by itself, but then it picks the road. This way it shows its routes first, so you can pick the one being counted.
    public func link(to p: Point) -> URL? {
        let at = String(format: "%.6f,%.6f", locale: Locale(identifier: "en_US_POSIX"), p.lat, p.lon)
        switch self {
        case .none: return nil
        case .google: return URL(string: "https://www.google.com/maps/dir/?api=1&destination=\(at)&travelmode=driving")
        case .waze: return URL(string: "https://waze.com/ul?ll=\(at)&navigate=yes")
        case .apple: return URL(string: "https://maps.apple.com/?daddr=\(at)&dirflg=d")
        }
    }
}

/// Reads a link copied from Google Maps, Waze or Apple Maps, so a place found there can be timed here.
public enum MapLink: Equatable, Sendable {
    case place(Point, name: String?), words(String), short(URL)   // `short` has to be opened once to see where it leads
    public init?(_ text: String) {
        guard let raw = text.split(whereSeparator: \.isWhitespace).first(where: { $0.lowercased().hasPrefix("https://") || $0.lowercased().hasPrefix("http://") }),
              let c = URLComponents(string: String(raw)), let url = c.url, let host = c.host?.lowercased() else { return nil }
        func on(_ d: String) -> Bool { host == d || host.hasSuffix("." + d) }
        let google = host.range(of: #"^(www\.|maps\.)?google\.(com|co\.[a-z]{2}|com\.[a-z]{2}|[a-z]{2})$"#, options: .regularExpression) != nil
        if host == "maps.app.goo.gl" || (host == "goo.gl" && c.path.hasPrefix("/maps")) || host == "maps.apple" || (on("waze.com") && c.path.hasPrefix("/ul/h")) { self = .short(url); return }
        guard google || host == "maps.apple.com" || on("waze.com") else { return nil }
        func q(_ names: String...) -> String? { for n in names { if let v = c.queryItems?.first(where: { $0.name == n })?.value?.replacingOccurrences(of: "+", with: " "), !v.isEmpty { return v } }; return nil }
        let parts = c.path.split(separator: "/").map { String($0).replacingOccurrences(of: "+", with: " ") }
        func after(_ word: String) -> [String] { parts.firstIndex(of: word).map { Array(parts[($0 + 1)...]).filter { !$0.hasPrefix("@") && !$0.hasPrefix("data=") } } ?? [] }
        let label = after("place").first ?? after("dir").last ?? after("search").first
        // Google keeps the pin itself in the data part. The number after @ is only the middle of the map.
        if google, let m = c.path.range(of: #"!3d-?\d+\.\d+!4d-?\d+\.\d+(?!.*!3d)"#, options: .regularExpression) {
            let n = c.path[m].dropFirst(3).components(separatedBy: "!4d").compactMap(Double.init); if n.count == 2, let p = Self.point("\(n[0]),\(n[1])") { self = .place(p, name: label.flatMap { Self.point($0) == nil ? $0 : nil }); return }
        }
        let name = q("q", "name").flatMap { Self.point($0) == nil ? $0 : nil }
        for v in [q("destination"), q("daddr"), q("ll", "coordinate"), q("q", "query"), q("to").map { $0.replacingOccurrences(of: "ll.", with: "") }, label] { if let v, let p = Self.point(v) { self = .place(p, name: name); return } }
        if let w = q("destination", "daddr", "address", "q", "query") ?? label { self = .words(w); return }
        return nil
    }
    static func point(_ s: String) -> Point? {
        let n = s.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard n.count == 2, let a = n[0], let b = n[1], abs(a) <= 90, abs(b) <= 180, a != 0 || b != 0 else { return nil }
        return Point(a, b)
    }
}
