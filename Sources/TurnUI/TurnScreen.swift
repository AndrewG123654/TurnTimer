import CoreText
import SwiftUI
import TurnCore

/// Every color and letter in the app, taken from road signs: green guide sign, yellow warning sign, white on black.
public enum Look {
    public static let green = Color(red: 0, green: 0.40, blue: 0.28), yellow = Color(red: 1, green: 0.80, blue: 0)
    public static let amber = Color(red: 0.86, green: 0.63, blue: 0)     // the yellow at night, so it doesn't glare
    public static let quiet = Color(white: 0.72), line = Color(white: 0.28)
    public static let route = Color(red: 0.04, green: 0.45, blue: 1), driven = Color(red: 0.60, green: 0.63, blue: 0.68)
    /// DIN, the lettering on German road signs. It's on every iPhone and Mac.
    public static func din(_ size: Double) -> Font { .custom("DINAlternate-Bold", fixedSize: size) }
    /// How wide words will be. Rows use this to pick a size; SwiftUI's ViewThatFits looped forever on these signs and crashed.
    static func width(_ s: String, _ size: Double) -> Double {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("DINAlternate-Bold" as CFString, size, nil)]))
        return CTLineGetTypographicBounds(line, nil, nil, nil) + 1
    }
}

/// A road sign: a colored plate with a thin border set in from the edge.
struct Plate<C: View>: View {
    var hot = false, trouble = false, radius = 20.0, inset = 6.0, border = 3.0
    @Environment(\.colorScheme) private var light
    @ViewBuilder let content: C
    var body: some View {
        let ink = hot ? Color.black : .white
        content.frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(ink)
            .overlay { RoundedRectangle(cornerRadius: radius - inset).strokeBorder(ink, lineWidth: border) }
            .padding(inset).background(hot ? (light == .dark ? Look.amber : Look.yellow) : trouble ? .black : Look.green, in: .rect(cornerRadius: radius))
    }
}

/// The driving screen: what's next and how long, on a sign; then the road. `map` is Apple's live map in the app and pictures of it in the video.
public struct TurnScreen<M: View>: View {
    let t: TurnInfo, place: String, arrival: Date, end: () -> Void, muted: Binding<Bool>?, sign: Binding<SignSize>?, next: Binding<Bool>?, maps: (() -> Void)?, map: M   // `muted` is nil when another maps app does the talking
    public init(t: TurnInfo, place: String, arrival: Date, muted: Binding<Bool>? = nil, sign: Binding<SignSize>? = nil, next: Binding<Bool>? = nil, maps: (() -> Void)? = nil, end: @escaping () -> Void = {}, @ViewBuilder map: () -> M) { self.sign = sign; self.next = next; self.maps = maps; self.t = t; self.place = place; self.arrival = arrival; self.end = end; self.muted = muted; self.map = map() }

    public static var topHeight: Double { 286 }
    public static var bottomHeight: Double { 76 }
    /// The sign turns yellow only when it's time to act, and never on a guess.
    public static func signals(_ t: TurnInfo) -> Bool { !t.arrived && !t.offRoute && !t.stale && t.act }
    /// No number to trust right now. Green always means a live countdown.
    static func troubled(_ t: TurnInfo) -> Bool { !t.arrived && (t.stale || t.offRoute || t.note != nil) }
    @State private var sure = false
    private var move: Move { Move(t.instruction) }
    private var hot: Bool { Self.signals(t) && t.note == nil }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Plate(hot: hot, trouble: Self.troubled(t)) { face }.animation(.easeOut(duration: 0.25), value: hot).padding(.horizontal, 8)
                NextRow(t: t).padding(.horizontal, 20).frame(height: 48)
            }.frame(height: Self.topHeight).accessibilityElement(children: .ignore).accessibilityLabel(Words.spoken(t, place: place))
            map.frame(maxWidth: .infinity, maxHeight: .infinity).clipped().accessibilityHidden(true)
            bottom.padding(.leading, 20).padding(.trailing, 8).frame(height: Self.bottomHeight)
        }.foregroundStyle(.white).background(Color.black.ignoresSafeArea())
    }

    @ViewBuilder private var face: some View {
        if t.arrived { message("You\u{2019}ve arrived", place) }
        else if let n = t.note { let w = Words.says(n); message(w.big, w.small) }
        else if t.offRoute { message("Rerouting", "Finding a new way") }
        else {
            VStack(spacing: 0) {
                TurnRow(move: move, hot: hot).padding(.horizontal, 14).frame(height: 98)
                Rectangle().fill(hot ? .black : .white).frame(height: 3)
                Group {
                    if t.stale { HStack(alignment: .firstTextBaseline) { Text("No GPS").font(Look.din(52)).fixedSize(); Spacer(minLength: 10); Text(Words.lastSeen(t.seconds)).font(Look.din(21)).multilineTextAlignment(.trailing).lineLimit(2) } }
                    else {
                        BigTime(t: t)
                    }
                }.padding(.horizontal, 16).frame(maxHeight: .infinity)
            }
        }
    }

    private func message(_ big: String, _ small: String) -> some View {
        VStack(spacing: 6) { Text(big).font(Look.din(54)); Text(small).font(Look.din(28)) }.lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 16)
    }

    private var bottom: some View {
        HStack(spacing: 0) {
            if t.arrived { Spacer(); button("Done"); Spacer() }
            else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.offRoute || t.note != nil ? "Arrival time" : "Arrive \(t.stale ? "~" : "")\(arrival.formatted(date: .omitted, time: .shortened))").font(Look.din(27))
                    Text(t.offRoute || t.note != nil ? "--" : t.total < 10 ? "now" : "in \(Words.time(t.total))").font(Look.din(21)).foregroundStyle(Look.quiet)
                }.lineLimit(1).minimumScaleFactor(0.7).accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                if let muted {
                    Button { muted.wrappedValue.toggle() } label: { Image(systemName: muted.wrappedValue ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 25)).frame(width: 56, height: 64).contentShape(.rect) }
                        .buttonStyle(.plain).accessibilityLabel(muted.wrappedValue ? "Turn voice on" : "Turn voice off")
                }
                if let maps { Button(action: maps) { labeled("map.fill", "Maps") }.buttonStyle(.plain).accessibilityLabel("Back to your maps app") }
                if let sign {
                    Menu { Picker("Countdown over other apps", selection: sign) { ForEach(SignSize.all, id: \.self) { Text($0.title).tag($0) } }; if let next { Toggle("Say time to next turn", isOn: next) } } label: { labeled("pip", "Sign") }.menuOrder(.fixed)
                        .buttonStyle(.plain).accessibilityLabel("Sign size and voice")
                }
                // One bump in a mount shouldn't end the trip, so it takes two taps.
                Button { if sure { end() } else { sure = true } } label: { Text(sure ? "Sure?" : "End").font(Look.din(28)).frame(width: 74, height: 64).contentShape(.rect) }.buttonStyle(.plain)
                    .padding(.leading, 2).accessibilityLabel(sure ? "End trip, tap again to end it" : "End trip")
                    .task(id: sure) { if sure { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled { sure = false } } }
            }
        }
    }
    private func labeled(_ icon: String, _ word: String) -> some View { VStack(spacing: 3) { Image(systemName: icon).font(.system(size: 23)).frame(height: 26); Text(word).font(Look.din(14)) }.frame(width: 56, height: 64).contentShape(.rect) }
    private func button(_ word: String) -> some View { Button(action: end) { Text(word).font(Look.din(28)).frame(width: 84, height: 64).contentShape(.rect) }.buttonStyle(.plain) }
}

/// Giant minutes on the left, miles on the right. Long trips ("1:12 hr") shrink just enough to fit.
struct BigTime: View {
    let t: TurnInfo
    var body: some View {
        GeometryReader { g in
            // Until Apple has timed this road, the miles are the big number and no time is shown.
            let miles = Words.distance(t.meters).split(separator: " ").map(String.init)
            let c: (number: String, unit: String?) = t.guessed ? (miles[0], miles[1]) : Words.clock(t), far = t.guessed ? "Timing\u{2026}" : Words.distance(t.meters)
            let need = Count.width(c.number, 116) + (c.unit.map { Look.width($0, 44) + 9 } ?? 0) + Look.width(far, 44) + 20, k = min(1, g.size.width / need)
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Count(words: c.number, size: 116 * k).contentTransition(c.unit == nil ? .identity : .numericText()).id(c.unit == nil).transition(.identity); if let u = c.unit { Text(u).font(Look.din(44 * k)) }
                Spacer(minLength: 0); Text(far).font(Look.din(44 * k))
            }.lineLimit(1).frame(width: g.size.width, height: g.size.height)
        }
    }
}

/// The big number. A half is drawn small and high, or "1\u{00BD}" looks like eleven over two.
struct Count: View {
    let words: String, size: Double
    private static let half = "\u{00BD}"
    static func width(_ s: String, _ size: Double) -> Double { s.hasSuffix(half) ? Look.width(String(s.dropLast()), size) + Look.width(half, size * 0.62) - size * 0.06 : Look.width(s, size) }
    var body: some View {
        if words.hasSuffix(Self.half) { HStack(alignment: .firstTextBaseline, spacing: -size * 0.06) { Text(words.dropLast()).font(Look.din(size)).tracking(-size / 58); Text(Self.half).font(Look.din(size * 0.62)).baselineOffset(size * 0.27) }.fixedSize() }
        else { Text(words).font(Look.din(size)).tracking(-size / 58) }
    }
}

/// The turn itself: arrow, exit number, highway sign, road name. Long names wrap before they shrink.
struct TurnRow: View {
    let move: Move, hot: Bool
    var body: some View {
        HStack(spacing: 14) {
            Arrow(move.kind, height: 60)
            GeometryReader { g in words(g.size.width).frame(width: g.size.width, height: g.size.height, alignment: .leading) }
        }
    }
    private func badgeWidth(_ h: Double) -> Double { move.shield.map { h * ($0.number.count > 2 ? 1.22 : 1) + 10 } ?? 0 }
    private func words(_ room: Double) -> AnyView {
        let tag = move.exit.map { Look.width("EXIT \($0)", 21) + 24 } ?? 0
        let one = [(48.0, 38.0), (42, 32)].first { tag + badgeWidth($0.0) + Look.width(move.title, $0.1) <= room }
        let left = max(60, room - badgeWidth(36)), wide = Look.width(move.title, 30), fits = wide <= left
        let size = fits ? 30.0 : wide * 26 / 30 <= left * 1.8 && move.exit == nil ? 26 : 22      // two lines, with slack for where the words break
        // Only the pieces that exist go in. Empty optional pieces inside nested stacks made SwiftUI redraw forever.
        let h = one?.0 ?? 36, title = one.map { AnyView(name($0.1, 1)) } ?? AnyView(name(size, fits ? 1 : 2).frame(width: left, alignment: .leading))
        let line = move.shield.map { s in AnyView(HStack(spacing: 10) { ShieldSign(s: s, height: h); title }) } ?? title
        guard let e = move.exit else { return line }
        return one != nil ? AnyView(HStack(spacing: 10) { exitTag(e); line }) : AnyView(VStack(alignment: .leading, spacing: 3) { exitTag(e); line })
    }
    private func exitTag(_ e: String) -> some View { Text("EXIT \(e)").font(Look.din(21)).fixedSize().padding(.horizontal, 7).padding(.vertical, 1).overlay { Rectangle().stroke(hot ? .black : .white, lineWidth: 2) } }
    private func name(_ size: Double, _ lines: Int) -> some View { Text(move.title).font(Look.din(size)).lineLimit(lines) }
}

/// The turn after this one, and how long after. Words drop away before the type shrinks.
struct NextRow: View {
    let t: TurnInfo
    var body: some View {
        GeometryReader { g in
            if !t.arrived, !t.offRoute, t.note == nil, let n = t.upcoming.first { row(Move(n.instruction), t.guessed || t.nextGuessed ? nil : Words.gap(n.seconds - t.seconds), g.size.width).frame(height: g.size.height) }
        }
    }
    private func row(_ next: Move, _ gap: String?, _ room: Double) -> some View {
        // The same road name twice looks like a mistake, so then say the move instead.
        let now = Move(t.instruction); var m = next; if m.title == now.title, m.shield == now.shield { m.title = m.action; m.shield = nil }
        return row(named: m, gap, room)
    }
    private func row(named m: Move, _ gap: String?, _ room: Double) -> some View {
        let fixed = 40 + (m.shield == nil ? 0 : 46.0)
        func fits(_ then: Bool, _ g: Bool, _ size: Double) -> Bool { fixed + Look.width(m.title, size) + (then ? Look.width("then", size) + 9 : 0) + (g && gap != nil ? Look.width(gap ?? "", size) + 16 : 0) <= room }
        let pick = [(true, true, 25.0), (false, true, 25), (false, true, 22), (false, false, 25)].first { fits($0.0, $0.1, $0.2) } ?? (false, false, 22)
        return HStack(spacing: 9) {
            if pick.0 { Text("then").foregroundStyle(Look.quiet) }
            Arrow(m.kind, height: 28); if let s = m.shield { ShieldSign(s: s, height: 30) }; Text(m.title)
            Spacer(minLength: 4); if pick.1, let gap { Text(gap).foregroundStyle(Look.quiet) }
        }.font(Look.din(pick.2)).lineLimit(1)
    }
}

/// The small sign that floats over other apps. 16 by 9, the shape of a floating video window.
/// Over a maps app, which already names the road, the room goes to the arrow, the time and the miles.
/// `brief` is only the arrow and the time, for the small size and for a big sign pinched small.
public struct FloatCard: View {
    let t: TurnInfo, wide: Bool, over: String?, brief: Bool, size: CGSize          // wide: fills the lock screen's own width. over: the maps app giving directions
    public init(t: TurnInfo, wide: Bool = false, over: String? = nil, brief: Bool = false, size: CGSize = FloatCard.size) { self.t = t; self.wide = wide; self.over = over; self.brief = brief; self.size = size }
    public static let size = CGSize(width: 256, height: 144)
    private var hot: Bool { TurnScreen<EmptyView>.signals(t) && t.note == nil }
    private var move: Move { Move(t.instruction) }
    private var big: (number: String, unit: String?) { if t.guessed { let m = Words.distance(t.meters).split(separator: " ").map(String.init); return (m[0], m[1]) }; return Words.clock(t) }
    private var low: Bool { size.height < 100 }
    /// Nothing to count, so nothing worth covering the map for.
    public static func quiet(_ t: TurnInfo) -> Bool { t.arrived || t.note != nil }
    private var far: String { t.guessed ? "Timing\u{2026}" : Words.distance(t.meters) }
    private var instead: String? {
        if t.arrived { return "You\u{2019}ve arrived" }
        if t.note == .differentRoute { return "Follow \(over ?? "your maps app")" }
        return t.note.map { Words.says($0).big } ?? (t.offRoute ? "Rerouting" : nil)
    }
    public var body: some View {
        Plate(hot: hot, trouble: TurnScreen<EmptyView>.troubled(t), radius: wide ? 20 : 0, inset: low ? 3 : 4, border: low ? 2 : 3) {
            if let instead { Text(instead).font(Look.din(low ? 26 : 36)).lineLimit(1).minimumScaleFactor(0.6).padding(10) }
            else if brief { short }
            else if over != nil, !wide, !(t.fresh && !hot && !t.stale) { if tight { row } else { bare } }      // right after a turn it names the next road, so you can see whether the map agrees
            else { named }
        }.frame(minWidth: size.width, maxWidth: wide ? .infinity : size.width).frame(height: size.height)
    }
    /// Arrow and time. Nothing else.
    private var short: some View {
        let arrow = low ? 42.0 : 78, tall = low ? 54.0 : 104
        return HStack(spacing: 6) { Arrow(move.kind, height: arrow); Spacer(minLength: 0); if t.stale { Text("No GPS").font(Look.din(low ? 30 : 40)).fixedSize() } else { number(tall, unit: low ? 27 : tall * 0.39, room: size.width - arrow - 30) } }.lineLimit(1).padding(.horizontal, 10).frame(height: size.height - (low ? 6 : 8))     // or tall letters push the sign out of its window
    }
    private func number(_ tall: Double = 82, unit: Double = 32, room: Double = 160) -> some View {
        // Sizes are worked out, not left to shrink, so the number and its unit stay in proportion.
        let k = min(1, room / (Count.width(big.number, tall) + (big.unit.map { Look.width($0, unit) + 5 } ?? 0)))
        return HStack(alignment: .firstTextBaseline, spacing: 5) { Count(words: big.number, size: tall * k); if let u = big.unit { Text(u).font(Look.din(unit * k)) } }
    }
    private var bare: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) { Arrow(move.kind, height: 54); Spacer(minLength: 0); if t.stale { Text("No GPS").font(Look.din(44)) } else { number() } }.frame(height: 80)
            HStack(spacing: 8) {
                if hot, let n = t.then { Text("then").font(Look.din(30)); Arrow(Move(n).kind, height: 34) } else if let s = move.shield { ShieldSign(s: s, height: 36) }
                Spacer(minLength: 0); Text(t.stale ? "last \(far)" : far).font(Look.din(t.stale ? 30 : 38)).foregroundStyle(t.stale ? AnyShapeStyle(Look.quiet) : AnyShapeStyle(.foreground))
            }.frame(height: 44)
        }.lineLimit(1).padding(.horizontal, 10)
    }
    /// The same three things in a wider, lower sign.
    private var row: some View {
        HStack(spacing: 8) {
            Arrow(move.kind, height: 72); Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 0) {
                Group { if t.stale { Text("No GPS").font(Look.din(40)) } else { number(68, unit: 29) } }.frame(height: 56)
                HStack(spacing: 7) {
                    if let s = move.shield, !hot || t.then == nil { ShieldSign(s: s, height: 29) }
                    Text(t.stale ? "last \(far)" : far).font(Look.din(t.stale ? 25 : 29)).foregroundStyle(t.stale ? AnyShapeStyle(Look.quiet) : AnyShapeStyle(.foreground))
                    if hot, let n = t.then { Text("then").font(Look.din(24)).padding(.leading, 5); Arrow(Move(n).kind, height: 27) }          // after the distance, which belongs to the first turn
                }.frame(height: 34)
            }
        }.lineLimit(1).padding(.horizontal, 12)
    }
    private var tight: Bool { size.height < 130 }                  // the opened strip has less height than the lock screen
    private var named: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) { Arrow(move.kind, height: 38); if let s = move.shield { ShieldSign(s: s, height: 32) }; Text(move.title).font(Look.din(26)).lineLimit(1).minimumScaleFactor(0.65); Spacer(minLength: 0); if wide, hot, let n = t.then { Text("then").font(Look.din(22)); Arrow(Move(n).kind, height: 28) } }.padding(.horizontal, 12).frame(height: tight ? 42 : 52)
            Rectangle().fill(hot ? .black : .white).frame(height: 2)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if t.stale { Text("No GPS").font(Look.din(44)); Spacer(minLength: 0) }
                else { Count(words: big.number, size: tight ? 50 : 74); if let u = big.unit { Text(u).font(Look.din(tight ? 24 : 29)) }; Spacer(minLength: 5); Text(far).font(Look.din(tight ? 26 : 32)) }
            }.lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 12).frame(maxHeight: .infinity)
        }
    }
}

/// A mile marker standing beside the road where that many minutes are left.
public struct Post: View {
    let minute: Int
    public init(minute: Int) { self.minute = minute }
    public var body: some View {
        VStack(spacing: -3) { Text("\(minute)").font(Look.din(30)); Text("MIN").font(Look.din(13)) }.foregroundStyle(.white).fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 3).background(Look.green).border(.white, width: 2).offset(x: 36)
    }
}

/// Where the turn is: a diamond, yellow when the sign is.
public struct TurnMark: View {
    let kind: Move.Kind, hot: Bool
    public init(_ sentence: String, hot: Bool = false) { kind = Move(sentence).kind; self.hot = hot }
    public var body: some View {
        Arrow(kind, height: 25).foregroundStyle(hot ? .black : .white).frame(width: 58, height: 58)
            .background { RoundedRectangle(cornerRadius: 5).fill(hot ? Look.yellow : Look.green).overlay { RoundedRectangle(cornerRadius: 3).inset(by: 2.5).stroke(hot ? .black : .white, lineWidth: 2) }.frame(width: 42, height: 42).rotationEffect(.degrees(45)) }
    }
}

/// You, pointing the way you're heading. Gray when GPS is lost.
public struct Puck: View {
    let lost: Bool
    public init(lost: Bool = false) { self.lost = lost }
    public var body: some View {
        Canvas { g, z in
            let w = z.width
            var a = Path(); a.move(to: .init(x: w * 0.5, y: w * 0.08)); a.addLine(to: .init(x: w * 0.87, y: w * 0.9)); a.addLine(to: .init(x: w * 0.5, y: w * 0.73)); a.addLine(to: .init(x: w * 0.13, y: w * 0.9)); a.closeSubpath()
            g.stroke(a, with: .color(.white), style: .init(lineWidth: w * 0.16, lineJoin: .round)); g.fill(a, with: .color(lost ? .init(white: 0.45) : Look.route))
        }.frame(width: 50, height: 50).shadow(color: .black.opacity(0.35), radius: 4, y: 2)
    }
}

/// Where the map camera sits: turned the way you're heading, far enough out to see about the next minute of road.
public enum Cam {
    public static let pitch = 40.0
    public static func distance(_ t: TurnInfo) -> Double {
        let perMinute = t.seconds > 5 ? t.meters / t.seconds * 60 : 300
        return min(3400, max(560, min(perMinute * 2.4, max(560, t.meters * 3))))
    }
    public static func heading(_ a: TurnCore.Point, _ b: TurnCore.Point) -> Double {
        let d = atan2((b.lon - a.lon) * cos(a.lat * .pi / 180), b.lat - a.lat) * 180 / .pi; return d < 0 ? d + 360 : d
    }
    /// A little ahead of you, so you sit low on the screen and most of the map is road to come.
    public static func center(_ here: TurnCore.Point, heading: Double, distance: Double) -> TurnCore.Point {
        let m = distance * 0.2, r = heading * .pi / 180
        return .init(here.lat + m * cos(r) / 110_540, here.lon + m * sin(r) / (111_320 * cos(here.lat * .pi / 180)))
    }
}
