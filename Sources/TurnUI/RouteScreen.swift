import SwiftUI
import TurnCore

/// After picking a place: which way, and which app shows the map. Tapping a way starts the drive.
public struct RouteScreen: View {
    let place: String, routes: [Route], back: () -> Void, go: (Int) -> Void
    @Binding var partner: Partner
    @Binding var sign: SignSize
    @Binding var next: Bool
    @State private var open: Bool
    public init(place: String, routes: [Route], partner: Binding<Partner>, sign: Binding<SignSize>, next: Binding<Bool>, settled: Bool = false, back: @escaping () -> Void, go: @escaping (Int) -> Void) { self.place = place; self.routes = routes; _partner = partner; _sign = sign; _next = next; _open = State(initialValue: !settled); self.back = back; self.go = go }
    public var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 0) {
            Button(action: back) { Text("Back").font(Look.din(24)).frame(minWidth: 80, minHeight: 52, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain)
            Text(place).font(Look.din(38)).lineLimit(2).minimumScaleFactor(0.7).padding(.bottom, 14).accessibilityAddTraits(.isHeader)
            if open { settings } else {
                Button { open = true } label: {
                    HStack(spacing: 10) { Text(partner == .none ? partner.rawValue : "\(partner.rawValue), \(sign == .top ? "locked" : sign.title.lowercased()) sign").font(Look.din(22)).lineLimit(1).minimumScaleFactor(0.7); Spacer(minLength: 8); Text("Change").font(Look.din(22)).underline() }.frame(minHeight: 52).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityHint("Pick the maps app and the sign size")
            }
            Toggle(isOn: $next) { VStack(alignment: .leading, spacing: 1) { Text("Say time to next turn").font(Look.din(22)); Text("After each turn: \u{201C}Next turn in 6 minutes\u{201D}").font(Look.din(17)).foregroundStyle(Look.quiet) }.lineLimit(1).minimumScaleFactor(0.7) }.toggleStyle(.switch).tint(Look.green).frame(minHeight: 56).padding(.top, open ? 14 : 0)
            Text("Tap a route to start").font(Look.din(24)).padding(.top, open ? 22 : 10).padding(.bottom, 10)
            ForEach(Array(routes.enumerated()), id: \.offset) { n, r in
                Button { go(n) } label: {
                    Plate(radius: 16, inset: 5) {
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 2) { Text(r.way).font(Look.din(28)).lineLimit(1).minimumScaleFactor(0.6); Text(Words.distance(r.length)).font(Look.din(21)) }
                            Spacer(minLength: 10); let c = Words.clock(r.trip); HStack(alignment: .firstTextBaseline, spacing: 6) { Text(c.number).font(Look.din(50)); if let u = c.unit { Text(u).font(Look.din(24)) } }
                        }.padding(.horizontal, 14).padding(.vertical, 12)
                    }.fixedSize(horizontal: false, vertical: true)
                }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityHint("Starts this route")
            }.padding(.horizontal, -12).padding(.bottom, 10)
        }.padding(.horizontal, 20).frame(maxWidth: .infinity, alignment: .leading) }.scrollBounceBehavior(.basedOnSize).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color.black.ignoresSafeArea())
    }
    /// Asked on the first trip. After that it's one line, so the routes come first.
    @ViewBuilder private var settings: some View {
        Text("Show the map in").font(Look.din(24))
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 0) { ForEach(Partner.allCases, id: \.self) { p in
            Button { partner = p } label: {
                HStack(spacing: 10) { Circle().strokeBorder(.white, lineWidth: 2.5).overlay { if p == partner { Circle().fill(.white).padding(6) } }.frame(width: 26, height: 26); Text(p.rawValue).font(Look.din(24)).lineLimit(1).minimumScaleFactor(0.8); Spacer(minLength: 0) }.frame(minHeight: 50).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityAddTraits(p == partner ? .isSelected : [])
        } }
        if partner != .none {
            Text("\(partner.rawValue) picks its own route. Choose the same one there.").font(Look.din(19)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
            Text("Countdown over the map").font(Look.din(24)).padding(.top, 16).padding(.bottom, 8)
            HStack(spacing: 8) { ForEach(SignSize.all, id: \.self) { s in
                let on = s == (SignSize.all.contains(sign) ? sign : .small), ink = on ? Color.black : .white
                Button { sign = s } label: { VStack(spacing: 5) { SignSpot(size: s, ink: ink); Text(s.title).font(Look.din(21)) }.foregroundStyle(ink).frame(maxWidth: .infinity, minHeight: 88).background(on ? .white : .clear, in: .rect(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white, lineWidth: 2) }.contentShape(.rect) }
                    .buttonStyle(.plain).accessibilityLabel(s.title).accessibilityHint(s.note).accessibilityAddTraits(on ? .isSelected : [])
            } }
            if Phone.island(), !Phone.live() { Text("To lock it at the top, turn on Live Activities for this app in Settings.").font(Look.din(19)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true).padding(.top, 8) }
            Text((SignSize.all.contains(sign) ? sign : .small).note).font(Look.din(19)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }
    }
}
