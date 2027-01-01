import SwiftUI
import TurnCore

/// After picking a place: which way, and which app shows the map. Tapping a way starts the drive.
public struct RouteScreen: View {
    let place: String, routes: [Route], back: () -> Void, go: (Int) -> Void
    @Binding var partner: Partner
    public init(place: String, routes: [Route], partner: Binding<Partner>, back: @escaping () -> Void, go: @escaping (Int) -> Void) { self.place = place; self.routes = routes; _partner = partner; self.back = back; self.go = go }
    public var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 0) {
            Button(action: back) { Text("Back").font(Look.din(24)).frame(minWidth: 80, minHeight: 52, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain)
            Text(place).font(Look.din(38)).lineLimit(2).minimumScaleFactor(0.7).padding(.bottom, 14).accessibilityAddTraits(.isHeader)
            Text("Show the map in").font(Look.din(24))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 0) { ForEach(Partner.allCases, id: \.self) { p in
                Button { partner = p } label: {
                    HStack(spacing: 10) { Circle().strokeBorder(.white, lineWidth: 2.5).overlay { if p == partner { Circle().fill(.white).padding(6) } }.frame(width: 26, height: 26); Text(p.rawValue).font(Look.din(24)).lineLimit(1).minimumScaleFactor(0.8); Spacer(minLength: 0) }.frame(minHeight: 50).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityAddTraits(p == partner ? .isSelected : [])
            } }
            Text(partner == .none ? "Leave this app anytime. The sign keeps floating." : "\(partner.rawValue) gives the directions. Our sign floats on top and stays quiet. If the two disagree, follow \(partner.rawValue).")
                .font(Look.din(19)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            Text("Tap a route to start").font(Look.din(24)).padding(.top, 22).padding(.bottom, 10)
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
}
