import MapKit
import SwiftUI
import TurnCore

public struct RootScreen: View {
    @StateObject private var drive = Driving()
    @State private var words = ""
    @State private var places: [MKMapItem] = []
    @State private var looking = false
    @State private var search: Task<Void, Never>?
    @State private var searched = ""   // `searched`: the words the results are for
    @State private var recent = Recent.all
    @State private var last: LastDrive?
    @State private var resume = Unfinished.saved
    @Environment(\.scenePhase) private var phase
    @State private var left = false
    let demo: Bool
    @Environment(\.colorScheme) private var scheme
    public init(demo: Bool = false) { self.demo = demo }

    public var body: some View {
        Group {
            if let e = drive.engine, let i = drive.info { driving(e, i) }
            else if !drive.choices.isEmpty { RouteScreen(place: drive.choices[0].name, routes: drive.choices, partner: $drive.partner, sign: $drive.sign, next: $drive.tellsNext, settled: drive.settled, back: { drive.stop() }) { drive.choose($0) } }
            else { start }
        }
            .alert(drive.wontOpen ? "Open \(drive.partner.rawValue)?" : "The sign can\u{2019}t float right now", isPresented: Binding(get: { drive.cantFloat != nil }, set: { if !$0 { drive.cantFloat = nil } }), presenting: drive.cantFloat) { u in
                Button("Stay here", role: .cancel) {}
                Button("Open \(drive.partner.rawValue)") { Phone.open(u) { _ in } }
            } message: { _ in Text(drive.wontOpen ? "The countdown will stay on top." : "Stay here for the countdown, or open \(drive.partner.rawValue)\(Phone.island() ? ". The countdown will be at the top of the screen." : " without it.")") }
            .alert("The sign didn\u{2019}t float", isPresented: $drive.noFloat) {
                if Phone.island(), Phone.live() { Button("Use Locked instead") { drive.sign = .top } }
                Button("OK", role: .cancel) {}
            } message: { Text("In Settings, open General, then Picture in Picture, and turn on Start PiP Automatically.") }
            .onChange(of: phase) { if phase == .background { left = true; drive.float.away = true } else if phase == .active, left { left = false; drive.back() } }
            .onChange(of: night, initial: true) { drive.float.dark = night }
            .onChange(of: words) { if words != searched { forget() } }
            .task(id: words) {                                    // search as you type, after a short pause
                guard words.count > 2, words != searched, !drive.busy, drive.engine == nil else { return }
                try? await Task.sleep(for: .milliseconds(450)); if !Task.isCancelled, !drive.busy, drive.engine == nil { find() }
            }
            .onChange(of: drive.engine == nil) { if drive.engine != nil { words = "" } else { resume = Unfinished.saved } }          // a search stays until the trip starts, so Back returns to it
            .task(id: drive.engine == nil) { if drive.engine == nil { try? await Task.sleep(for: .seconds(1)); last = await Drives.last() } }   // a second, so the drive that just ended is saved
            .onAppear { if demo { drive.showDemo() } else { drive.askLocation() } }
    }

    /// Dark when the phone is, or when the sun is down where you are.
    private var night: Bool { (phase == .background ? drive.float.dark : scheme == .dark) || me.map { Sun.down(at: $0, Date()) } == true }
    private func driving(_ e: TurnEngine, _ i: TurnInfo) -> some View {
        TurnScreen(t: i, place: e.route.name, arrival: Date(timeIntervalSinceReferenceDate: i.arriveAt), muted: drive.quietly ? nil : $drive.muted, sign: $drive.sign, next: $drive.tellsNext, maps: drive.quietly ? { drive.reopen() } : nil, end: { drive.stop() }) {
            LiveMap(route: e.route, t: i, here: drive.here ?? e.route.line[0], progress: e.progress, course: drive.course)
        }.environment(\.colorScheme, night ? .dark : .light).background(alignment: .top) { if !Testing.showFloat { floatSource } }.overlay(alignment: .top) { if Testing.showFloat { floatSource } }
    }

    private var floatSource: some View { FloatSource(window: drive.float).frame(width: FloatCard.size.width, height: FloatCard.size.height).padding(.top, 40) }

    private var me: Point? { drive.here ?? drive.gps.location.map { Point($0.coordinate.latitude, $0.coordinate.longitude) } }
    /// Search results, or the last few places you went when the box is empty.
    private var shown: [Recent] {
        words.isEmpty ? recent : places.filter { p in searched == words || [p.name, p.placemark.title].contains { $0?.localizedCaseInsensitiveContains(words) == true } }.map { Recent(name: $0.name ?? "Place", address: address($0.placemark), point: Point($0.placemark.coordinate.latitude, $0.placemark.coordinate.longitude)) }
    }
    private var start: some View {
        StartScreen(words: $words, places: shown.map { p in .init(name: p.name, address: p.address, meters: me?.meters(to: p.point)) }, recent: words.isEmpty, busy: drive.busy, looking: looking, problem: drive.problem, last: last, resume: resume?.name, ends: Install.warning, again: { resume.map { drive.proceed($0) } }, find: find, cancel: { drive.stop() }, demo: { drive.showDemo() }) { n in
            let p = shown[n]; forget(); recent = Recent.keep(p); drive.go(to: p.name, p.point)
        }
    }

    private func find() {
        let asked = words
        guard !asked.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        search?.cancel(); looking = true; drive.problem = nil
        search = Task {
            var asked = asked
            if let link = await Self.follow(asked) {              // a link copied from another maps app
                guard !Task.isCancelled else { return }
                switch link {
                case .place(let p, let name): places = []; looking = false; let to = Recent(name: name ?? "Shared place", address: "", point: p); words = ""; recent = Recent.keep(to); drive.go(to: to.name, p); return
                case .words(let w): asked = w; searched = w; words = w
                case .short: looking = false; drive.problem = "Can\u{2019}t read that link. Type the address instead."; return
                }
            }
            let q = MKLocalSearch.Request(); q.naturalLanguageQuery = asked
            if let me { q.region = MKCoordinateRegion(center: .init(latitude: me.lat, longitude: me.lon), latitudinalMeters: 40_000, longitudinalMeters: 40_000) }
            do {
                let found = try await AppleRoute.patiently { try await AppleRoute.within(8) { try await MKLocalSearch(request: q).start().mapItems } }
                guard !Task.isCancelled else { return }
                places = Array(found.prefix(6)); searched = asked; looking = false
                if places.isEmpty { drive.problem = "Nothing found. Try the full address." }
            } catch {
                guard !Task.isCancelled else { return }
                looking = false; let none = (error as? MKError)?.code == .placemarkNotFound
                if none { places = []; searched = asked }
                drive.problem = none ? "Nothing found. Try the full address." : "Can\u{2019}t search right now. Check your signal."
            }
        }
    }
    /// Short links have to be opened once to see where they lead. Only the maps apps' own links are followed.
    private static func follow(_ text: String) async -> MapLink? {
        guard case .short(let u)? = MapLink(text) else { return MapLink(text) }
        guard let answer = try? await URLSession.shared.data(from: u).1, let end = answer.url else { return .short(u) }
        return MapLink(end.absoluteString) ?? .short(u)
    }
    /// The words changed or a place was picked: whatever was being looked up no longer matters.
    private func forget() { search?.cancel(); search = nil; looking = false; drive.problem = nil }
    /// "1001 Rose Bowl Dr, Pasadena", without the state, ZIP and country.
    private func address(_ p: MKPlacemark) -> String {
        let street = [p.subThoroughfare, p.thoroughfare].compactMap { $0 }.joined(separator: " "), parts = [street, p.locality ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? p.title ?? "" : parts.joined(separator: ", ")
    }
}

/// A place you picked before. Kept only on the phone.
struct Recent: Codable {
    var name, address: String, point: Point
    static var all: [Recent] { UserDefaults.standard.data(forKey: "recent").flatMap { try? JSONDecoder().decode([Recent].self, from: $0) } ?? [] }
    static func keep(_ p: Recent) -> [Recent] {
        let list = Array(([p] + all.filter { $0.point.meters(to: p.point) > 60 }).prefix(5))
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: "recent") }
        return list
    }
}

/// The trip under way, kept in case the phone closes the app. Gone once you arrive or end it.
public struct Unfinished: Codable, Sendable {
    public var name: String, point: Point, way: String, seen: Date
    static var saved: Unfinished? {
        get { UserDefaults.standard.data(forKey: "trip").flatMap { try? JSONDecoder().decode(Self.self, from: $0) }.flatMap { abs($0.seen.timeIntervalSinceNow) < 1800 ? $0 : nil } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "trip") }
    }
}

/// A copy installed with a free Apple ID stops opening after 7 days, and the phone never says why. So say it before.
public enum Install {
    static let warning: String? = {
        guard let u = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let d = try? Data(contentsOf: u) else { return nil }
        return says(String(decoding: d, as: UTF8.self), now: Date())
    }()
    public static func says(_ profile: String, now: Date) -> String? {
        guard let r = profile.range(of: #"<key>ExpirationDate</key>\s*<date>[^<]+"#, options: .regularExpression), let day = profile[r].split(separator: ">").last.flatMap({ try? Date(String($0), strategy: .iso8601) }), day.timeIntervalSince(now) < 2 * 86400 else { return nil }
        return "This copy stops opening \(day.formatted(.dateTime.weekday(.wide).hour())). Install it again before then."
    }
}

/// Apple's live map with traffic, your route, and the minute marks standing on it.
struct LiveMap: View {
    let route: Route, t: TurnInfo, here: Point, progress: Double, course: Double?
    @State private var camera = MapCameraPosition.automatic
    @State private var moved = Date.distantPast
    private func at(_ p: Point) -> CLLocationCoordinate2D { .init(latitude: p.lat, longitude: p.lon) }
    /// The route's own bends between two distances along it.
    private func road(_ a: Double, _ b: Double) -> [CLLocationCoordinate2D] {
        guard b > a else { return [] }
        return [at(route.point(at: a))] + zip(route.line, route.along).filter { $0.1 > a && $0.1 < b }.map { at($0.0) } + [at(route.point(at: b))]
    }
    var body: some View {
        Map(position: $camera, interactionModes: []) {
            if t.offRoute { MapPolyline(coordinates: route.line.map(at)).stroke(Look.driven, style: .init(lineWidth: 6, lineCap: .round, lineJoin: .round)) }
            else {
                // Only the part that can be on screen: redrawing a 300 mile line every second warms up the phone.
                let from = max(0, progress - 2000), to = min(route.length, progress + 12_000)
                MapPolyline(coordinates: road(from, progress)).stroke(Look.driven, style: .init(lineWidth: 6, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: road(progress, to)).stroke(.white, style: .init(lineWidth: 15, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: road(progress, to)).stroke(Look.route, style: .init(lineWidth: 10, lineCap: .round, lineJoin: .round))
                if !t.arrived, t.meters > 40 { Annotation("", coordinate: at(route.point(at: t.turnAt))) { TurnMark(t.instruction, hot: TurnScreen<EmptyView>.signals(t)) } }
                let marks = Words.marks(t, from: progress)
                ForEach(marks, id: \.minute) { p in Annotation("", coordinate: at(route.point(at: p.along))) { Post(minute: p.minute) } }
            }
            Annotation("", coordinate: at(here)) { Puck(lost: t.stale && !t.arrived) }
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll, showsTraffic: true)).mapControls {}                    // no compass: the map already turns with you
        .onAppear { follow() }.onChange(of: here) {
            // Glide for about as long as the next position takes to arrive. A longer glide never finishes, and the map falls behind the car.
            let gap = Date().timeIntervalSince(moved); moved = Date()
            if gap > 0.5, gap < 5 { withAnimation(.linear(duration: min(0.9, gap * 0.9))) { follow() } } else { follow() }
        }
    }
    private func follow() {
        let d = Cam.distance(t), h = t.offRoute ? course ?? route.heading(at: progress, ahead: 60) : route.heading(at: progress, ahead: 60)     // the road's own direction, so GPS wobble can't swing the map
        camera = .camera(MapCamera(centerCoordinate: at(Cam.center(here, heading: h, distance: d)), distance: d, heading: h, pitch: Cam.pitch))
    }
}
