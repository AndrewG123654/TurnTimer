import SwiftUI
import TurnCore

/// The countdown in the strip around the camera. Only an arrow when there's a turn to trust: an arrow beside "rerouting" could send someone the wrong way.
struct PillLead: View {
    let t: TurnInfo
    private var icon: String? {
        if t.arrived { return "mappin.circle.fill" }
        if t.note == .differentRoute { return "map.fill" }
        if t.note == .noSignal { return "wifi.slash" }
        if t.note != nil { return "location.fill" }
        return t.offRoute ? "arrow.triangle.2.circlepath" : nil
    }
    var body: some View {
        if let icon { Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white) }
        else { Arrow(Move(t.instruction), height: 23).foregroundStyle(t.stale ? Look.quiet : TurnScreen<EmptyView>.signals(t) ? Look.yellow : .white) }
    }
}
struct PillTime: View {
    let t: TurnInfo
    static func words(_ t: TurnInfo) -> (number: String, unit: String?) {
        if t.arrived { return ("Here", nil) }
        if t.note == .differentRoute { return ("Use map", nil) }
        if t.note == .noSignal { return ("No internet", nil) }
        if let n = t.note { return (n == .finding ? "Finding GPS" : "Go to route", nil) }
        if t.offRoute { return ("Rerouting", nil) }
        if t.stale { return ("No GPS", nil) }
        if t.guessed { let m = Words.distance(t.meters).split(separator: " ").map(String.init); return (m[0], m[1]) }
        return Words.clock(t)
    }
    /// When another app shares the strip there's room for one short word, and 45 seconds must never look like 45 minutes.
    static func tiny(_ t: TurnInfo) -> String {
        guard !t.arrived, !t.stale, !t.offRoute, !t.guessed, t.note == nil else { return "--" }
        let c = Words.clock(t); guard let u = c.unit else { return c.number }
        return c.number + (u == "hr" ? "" : String(u.prefix(1)))
    }
    var body: some View {
        let w = Self.words(t)
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if let u = w.unit { Count(words: w.number, size: 21); Text(u).font(Look.din(14)) } else { Text(w.number).font(Look.din(w.number.count > 4 ? 15 : 20)) }
        }.foregroundStyle(TurnScreen<EmptyView>.signals(t) && t.note == nil ? Look.yellow : .white).lineLimit(1).minimumScaleFactor(0.7)
    }
}
/// What the strip looks like, for checking it without a phone.
public struct PillLook: View {
    let t: TurnInfo; public init(t: TurnInfo) { self.t = t }
    public var body: some View {
        HStack(spacing: 8) {
            HStack { PillLead(t: t); Spacer(minLength: 120); PillTime(t: t) }.padding(.horizontal, 10).frame(height: 37).fixedSize().background(.black, in: .capsule)
            Text(PillTime.tiny(t)).font(Look.din(16)).minimumScaleFactor(0.6).foregroundStyle(.white).frame(width: 37, height: 37).background(.black, in: .circle)
        }
    }
}
