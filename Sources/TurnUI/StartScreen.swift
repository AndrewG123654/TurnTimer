import SwiftUI
import TurnCore

/// One question, one box, one list. All type follows the phone's text size, and the whole page scrolls when it has to.
public struct StartScreen: View {
    public struct Place { let name, address: String, meters: Double?; public init(name: String, address: String, meters: Double?) { self.name = name; self.address = address; self.meters = meters } }
    @Binding var words: String
    let places: [Place], recent, busy, looking: Bool, problem: String?, last: LastDrive?, resume: String?, ends: String?, find, cancel, demo: () -> Void, again: () -> Void, go: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var size
    public init(words: Binding<String>, places: [Place], recent: Bool, busy: Bool, looking: Bool, problem: String?, last: LastDrive? = nil, resume: String? = nil, ends: String? = nil, again: @escaping () -> Void = {}, find: @escaping () -> Void, cancel: @escaping () -> Void, demo: @escaping () -> Void, go: @escaping (Int) -> Void) {
        _words = words; self.places = places; self.recent = recent; self.busy = busy; self.looking = looking; self.problem = problem; self.last = last; self.resume = resume; self.ends = ends; self.again = again; self.find = find; self.cancel = cancel; self.demo = demo; self.go = go
    }
    /// Follows Apple's own steps for body text; headings grow less, as Apple's do.
    private func type(_ points: Double) -> Font {
        let steps: [DynamicTypeSize: Double] = [.xSmall: 14, .small: 15, .medium: 16, .large: 17, .xLarge: 19, .xxLarge: 21, .xxxLarge: 23, .accessibility1: 28, .accessibility2: 33, .accessibility3: 40, .accessibility4: 47, .accessibility5: 53]
        let grow = (steps[size] ?? 17) / 17; return Look.din(points * (points > 30 ? min(grow, 1.4) : grow))
    }
    private var big: Bool { size.isAccessibilitySize }

    @FocusState private var typing: Bool                         // the keyboard goes away once a place is picked
    public var body: some View {
        VStack(spacing: 0) {
            ScrollView { VStack(alignment: .leading, spacing: 0) {
                Plate(radius: 14, inset: 5) { Text("Where to?").font(type(34)).padding(.horizontal, 18).padding(.vertical, 12) }.fixedSize().padding(.leading, -5).padding(.top, 12).padding(.bottom, 18).accessibilityAddTraits(.isHeader)
                box
                if let problem {
                    Text(problem).font(type(20)).padding(.top, 20)
                    if problem.hasSuffix("in Settings.") { Button { Phone.open(URL(string: "app-settings:")!) { _ in } } label: { Text("Open Settings").font(type(20)).underline().frame(minHeight: 48).contentShape(.rect) }.buttonStyle(.plain) }
                }
                // The phone closed the app in the middle of a trip.
                if let resume, !busy, words.isEmpty {
                    Button(action: again) { Plate(radius: 14, inset: 5) { Text("Continue to \(resume)").font(type(24)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 14) }.fixedSize(horizontal: false, vertical: true).contentShape(.rect) }.buttonStyle(.plain).padding(.top, 20).padding(.horizontal, -5)
                }
                if busy || looking {
                    HStack(spacing: 14) {
                        ProgressView(); Text(busy ? "Getting your route" : "Searching").font(type(20)); Spacer()
                        if busy { Button("Cancel", action: cancel).buttonStyle(.plain).font(type(20)).frame(minWidth: 80, minHeight: 48) }
                    }.frame(minHeight: 72)
                }
                if places.isEmpty, words.isEmpty, !busy, problem == nil { Text("See the minutes to your next turn. Works over Google Maps, Waze and Apple Maps.").font(type(22)).foregroundStyle(Look.quiet).padding(.top, 24) }
                if recent, !places.isEmpty, !busy { Text("Recent").font(type(20)).padding(.top, 28).accessibilityAddTraits(.isHeader) }
                ForEach(Array(places.enumerated()), id: \.offset) { n, p in
                    Button { go(n) } label: { row(p) }.buttonStyle(.plain).disabled(busy)
                    if n < places.count - 1 { Rectangle().fill(Look.line).frame(height: 1) }
                }.padding(.top, places.isEmpty ? 0 : 4)
                if big { foot.padding(.vertical, 32) }                // at the largest text sizes nothing may crowd the list
            }.padding(.horizontal, 20) }.scrollBounceBehavior(.basedOnSize)
            if !big { foot.padding(.horizontal, 20).padding(.vertical, 12) }
        }.foregroundStyle(Color.white).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color.black.ignoresSafeArea()).tint(.white)
    }

    private var foot: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let last {
                HStack(spacing: 12) {
                    Text("Turn times were off by about \(Int(last.miss.rounded())) sec last drive").font(type(20)).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 0)
                    ShareLink(item: last.file) { Text("Share").font(type(20)).underline().frame(minWidth: 60, minHeight: 48, alignment: .trailing).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Share last drive").accessibilityHint("The file shows where you drove")
                }
            }
            if let ends { Text(ends).font(type(20)).fixedSize(horizontal: false, vertical: true) }
            Text("If a road sign disagrees, trust the road sign.").font(type(17)).foregroundStyle(Look.quiet)
            Button(action: demo) { Text("Watch a practice drive").font(type(20)).padding(big ? 16 : 0).frame(maxWidth: .infinity, minHeight: 56).overlay { RoundedRectangle(cornerRadius: 8).stroke(Look.quiet, lineWidth: 2) }.contentShape(.rect) }
                .buttonStyle(.plain).disabled(busy)
        }
    }

    private var box: some View {
        HStack(spacing: 12) {
            if !big { Image(systemName: "magnifyingglass").font(type(22)).foregroundStyle(Color(white: 0.36)).accessibilityHidden(true) }
            TextField("Place, address or maps link", text: $words, prompt: Text("Place or address").foregroundStyle(Color(white: 0.36))).font(type(24)).textFieldStyle(.plain).submitLabel(.search).onSubmit(find).focused($typing).onChange(of: busy) { if busy { typing = false } }.autocorrectionDisabled().tint(.black)
            if !words.isEmpty { Button { words = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 24)).foregroundStyle(Color(white: 0.36)).frame(width: 44, height: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Clear").padding(.trailing, -8) }
        }.padding(.horizontal, 16).frame(minHeight: 60).foregroundStyle(.black).background(.white, in: .rect(cornerRadius: 8))
    }

    private func row(_ p: Place) -> some View {
        let far = p.meters.map { Text(Words.nearby($0)).font(type(20)).monospacedDigit().foregroundStyle(Look.quiet) }
        return HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(p.name).font(type(22)).lineLimit(big ? 4 : 2); Text(p.address).font(type(17)).foregroundStyle(Look.quiet).lineLimit(big ? 4 : 1)
                if big { far }
            }
            Spacer(minLength: 0)
            if !big { far?.fixedSize() }
        }.padding(.vertical, 12).frame(minHeight: 76).contentShape(.rect).accessibilityElement(children: .combine)
    }
}
