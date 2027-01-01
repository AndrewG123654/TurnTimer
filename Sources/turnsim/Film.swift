import AppKit
import MapKit
import SwiftUI
import TurnCore
import TurnUI

/// Pictures of the real driving screen over Apple's real map, from a simulated drive. For the video and for checking the design.
@MainActor enum Film {
    static var phone = CGSize(width: 393, height: 852), safeTop = 54.0, safeBottom = 24.0
    static var mapSize: CGSize { .init(width: phone.width, height: phone.height - safeTop - safeBottom - TurnScreen<EmptyView>.topHeight - TurnScreen<EmptyView>.bottomHeight) }

    struct Step { var t: TurnInfo, progress: Double, heading: Double, distance: Double, clock: Double }

    /// Every GPS second of the drive, with the camera eased the way the live map eases it.
    static func steps(_ r: Route) -> [Step] {
        let e = TurnEngine(route: r); var out: [Step] = [], h: Double?, d = 900.0
        for f in Drive(r, Driver(), seed: 7).fixes {
            let i = e.update(f), want = Cam.heading(r.point(at: e.progress), r.point(at: min(r.length, e.progress + 25)))
            let turn = h.map { (want - $0 + 540).truncatingRemainder(dividingBy: 360) - 180 } ?? 0
            h = ((h ?? want) + turn * 0.35 + 360).truncatingRemainder(dividingBy: 360); d += (Cam.distance(i) - d) * 0.12
            out.append(Step(t: i, progress: e.progress, heading: h!, distance: d, clock: f.time))
        }
        return out
    }

    static func picture(_ s: Step, _ r: Route, dark: Bool, scale: Double = 2) async throws -> CGImage {
        let here = r.point(at: s.progress), c = Cam.center(here, heading: s.heading, distance: s.distance)
        func at(_ p: TurnCore.Point) -> CLLocationCoordinate2D { .init(latitude: p.lat, longitude: p.lon) }
        let o = MKMapSnapshotter.Options(); o.size = mapSize; o.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        o.camera = MKMapCamera(lookingAtCenter: at(c), fromDistance: s.distance, pitch: Cam.pitch, heading: s.heading)
        let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .default); style.pointOfInterestFilter = .excludingAll; o.preferredConfiguration = style
        let shot = try await MKMapSnapshotter(options: o).start()
        func dot(_ m: Double) -> CGPoint { let p = shot.point(for: at(r.point(at: m))); return .init(x: p.x, y: mapSize.height - p.y) }
        func road(_ from: Double, _ to: Double) -> Path { var way = Path(), started = false, m = from
        while m < to { let q = dot(m); if q.x.isFinite, abs(q.x) < 4000, abs(q.y) < 4000 { if started { way.addLine(to: q) } else { way.move(to: q); started = true } }; m += 6 }; return way }
        let way = road(s.progress, min(r.length, s.progress + s.distance * 3)), behind = road(max(0, s.progress - s.distance * 0.25), s.t.offRoute ? min(r.length, s.progress + s.distance * 3) : s.progress)
        let posts = Words.marks(s.t, from: s.progress).map { ($0.minute, dot($0.along)) }.filter { CGRect(origin: .zero, size: mapSize).insetBy(dx: -20, dy: -20).contains($0.1) }
        let map = ZStack {
            Image(nsImage: shot.image).resizable()
            behind.stroke(Look.driven, style: .init(lineWidth: 6, lineCap: .round, lineJoin: .round))
            if !s.t.offRoute { way.stroke(.white, style: .init(lineWidth: 15, lineCap: .round, lineJoin: .round)); way.stroke(Look.route, style: .init(lineWidth: 10, lineCap: .round, lineJoin: .round))
            if !s.t.arrived, s.t.meters > 40 { TurnMark(s.t.instruction, hot: s.t.act).position(dot(s.t.turnAt)) }
            ForEach(posts, id: \.0) { Post(minute: $0.0).position($0.1) } }
            Puck(lost: s.t.stale && !s.t.arrived).position(dot(s.progress))
        }.frame(width: mapSize.width, height: mapSize.height)
        // 5:42 PM by day's end or 9:12 PM at night, so the arrival time matches the light.
        let start = Calendar.current.date(bySettingHour: dark ? 21 : 13, minute: 12, second: 0, of: Date())!
        let v = ImageRenderer(content: TurnScreen(t: s.t, place: r.name.components(separatedBy: " to ").last ?? r.name, arrival: start.addingTimeInterval(s.t.arriveAt), muted: partner ? nil : .constant(false), sign: .constant(.small), next: .constant(true), maps: partner ? {} : nil) { map }
            .padding(.top, safeTop).padding(.bottom, safeBottom).frame(width: phone.width, height: phone.height)
            .overlay(alignment: .top) { HStack { Text(start.addingTimeInterval(s.clock).formatted(date: .omitted, time: .shortened).replacingOccurrences(of: " PM", with: "").replacingOccurrences(of: "\u{202F}PM", with: "")); Spacer(); Image(systemName: "battery.75percent") }.font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, phone.height < 700 ? 14 : 34).padding(.top, phone.height < 700 ? 1 : 18) }
            .background(Color.black).environment(\.colorScheme, dark ? .dark : .light))
        v.scale = scale
        guard let image = v.cgImage else { throw CocoaError(.fileWriteUnknown) }
        return image
    }
    static func save(_ c: CGImage, _ url: URL) throws { try NSBitmapImageRep(cgImage: c).representation(using: .jpeg, properties: [.compressionFactor: 0.92])!.write(to: url) }

    /// `at` picks moments by turn number and seconds left, such as "2@180".
    static func stills(_ r: Route, _ at: [String], out: URL) async throws {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true); let all = steps(r)
        for a in at {
            if a == "se" { phone = CGSize(width: 375, height: 667); safeTop = 24; safeBottom = 0; continue }   // the rest on a small iPhone
            if a == "partner" { partner = true; continue }
            if a == "start" { try startScreen(out); continue }
            let dark = a.contains("n@") || a.hasSuffix("n"), p = a.split(separator: "@"), limit = Double(p[1].filter { $0 != "n" })!
            guard var s = all.first(where: { $0.t.stretch == Int(p[0])! && $0.t.seconds <= limit }) else { print("no", a); continue }
            print(a, "at", Int(s.clock), "s")
            // Moments a clean drive never shows: "2@100@lost", "@off", "@there", "@long".
            switch p.count > 2 ? p[2] : "" {
            case "float": try await floating(s, r, dark: dark, out.appending(path: "\(a).jpg")); continue
            case "lost": s.t.stale = true
            case "off": s.t.offRoute = true
            case "apart": s.t.note = .differentRoute
            case "nosignal": s.t.offRoute = true; s.t.note = .noSignal
            case "guess": s.t.guessed = true; s.t.posts = []
            case "there": s.t.arrived = true; s.t.stale = true
            case "long": s.t.seconds = 4310; s.t.meters = 118_000; s.t.total = 9000; s.t.instruction = "Take exit 147B onto Martin Luther King Jr Memorial Pkwy toward Downtown"; s.t.upcoming[0].instruction = "Keep left onto I-405 South toward Santa Ana"; s.t.posts = []
            default: break
            }
            try save(try await picture(s, r, dark: dark), out.appending(path: "\(a)\(phone.height < 700 ? "-small" : "").jpg"))
        }
    }

    /// What the small floating card could look like over somebody else's maps app (a stand-in, not a real one).
    static func floating(_ s: Step, _ r: Route, dark: Bool, _ out: URL) async throws {
        let here = r.point(at: s.progress), o = MKMapSnapshotter.Options(); o.size = phone; o.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        o.camera = MKMapCamera(lookingAtCenter: .init(latitude: here.lat, longitude: here.lon), fromDistance: 1500, pitch: 0, heading: s.heading)
        let plain = MKStandardMapConfiguration(); plain.pointOfInterestFilter = .excludingAll; o.preferredConfiguration = plain
        let shot = try await MKMapSnapshotter(options: o).start()
        let v = ImageRenderer(content: ZStack(alignment: .top) {
            Image(nsImage: shot.image).resizable().saturation(0.4)
            Text("Your usual maps app").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white).frame(width: phone.width - 28, height: 96).background(Color(white: 0.3), in: .rect(cornerRadius: 16)).padding(.top, 58)
            FloatCard(t: s.t, brief: true, size: SignSize.small.shape).clipShape(.rect(cornerRadius: 12)).compositingGroup().shadow(color: .black.opacity(0.35), radius: 14, y: 5).scaleEffect(177.0 / 256).position(x: phone.width - 16 - 88, y: phone.height - 190)
        }.frame(width: phone.width, height: phone.height).environment(\.colorScheme, dark ? .dark : .light))
        v.scale = 2; try save(v.cgImage!, out)
    }

    static var partner = false                    // the bottom row as it is when another maps app leads
    static func startScreen(_ out: URL) throws {
        Phone.island = { true }
        let far = [Route](repeating: Route(name: "Rose Bowl Stadium", line: [Point(34.072, -118.3577), Point(34.1613, -118.1676)], stretches: [.init(instruction: "Arrive", meters: 23_700, seconds: 2520, kind: .freeway)]), count: 3)
        let ways = zip(far, [("CA-110 N", 2520.0), ("Ventura Fwy", 2760), ("Sunset Blvd", 3300)]).map { r, w in var r = r; r.way = w.0; r.stretches[0].seconds = w.1; return r }
        for (name, app, settled) in [("routes", Partner.none, false), ("routes-google", .google, false), ("routes-again", .google, true)] {
            try window(RouteScreen(place: "Rose Bowl Stadium", routes: ways, partner: .constant(app), sign: .constant(.small), next: .constant(true), settled: settled, back: {}, go: { _ in }).padding(.top, safeTop).padding(.bottom, safeBottom).frame(width: phone.width, height: phone.height).background(Color.black), dark: false, out.appending(path: "\(name)\(phone.height < 700 ? "-small" : "").jpg"))
        }
        let places = [StartScreen.Place(name: "Rose Bowl Stadium", address: "1001 Rose Bowl Dr, Pasadena", meters: 24_300), .init(name: "Rose Bowl Aquatics Center", address: "360 N Arroyo Blvd, Pasadena", meters: 24_900), .init(name: "Rosewood Cafe", address: "5000 Melrose Ave, Los Angeles", meters: 5_200)]
        for (name, dark, words, list, size) in [("start", false, "", [], DynamicTypeSize.large), ("recent", false, "", places, .large), ("found", true, "rose bowl", places, .large), ("largest", false, "rose bowl", places, .accessibility5)] {
            try window(StartScreen(words: .constant(words), places: list, recent: words.isEmpty, busy: false, looking: false, problem: nil, last: name == "recent" ? LastDrive(miss: 14, file: out) : nil, find: {}, cancel: {}, demo: {}, go: { _ in })
                .padding(.top, safeTop).padding(.bottom, safeBottom).frame(width: phone.width, height: phone.height).background(Color.black).environment(\.colorScheme, dark ? .dark : .light).environment(\.dynamicTypeSize, size), dark: dark, out.appending(path: "\(name)\(phone.height < 700 ? "-small" : "").jpg"))
        }
    }
    static func window(_ page: some View, dark: Bool, _ out: URL) throws {
            let v = NSHostingView(rootView: page)
            // A real window, because text boxes and lists don't draw without one. It stays off the screen.
            let w = NSWindow(contentRect: .init(origin: .zero, size: phone), styleMask: .borderless, backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = v; v.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let b = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: b); try save(b.cgImage!, out)
    }

    /// The practice-drive video, one part of it at a time so several parts can be drawn at once.
    /// Long stretches run fast and turns run slowly, and the caption always says how fast.
    static func film(_ r: Route, from: Double, to: Double, dark: Bool, part: Int, of parts: Int, fps: Double, out: URL) async throws {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let all = steps(r); var now = from, n = 0, pace = 10.0
        while now < to {
            guard let k = all.firstIndex(where: { $0.clock > now }), k > 0 else { break }
            let a = all[k-1], b = all[k], f = (now - a.clock) / max(b.clock - a.clock, 0.01)
            let left = a.t.seconds, sinceTurn = 1 - a.t.fraction, want = left > 75 && sinceTurn > 0.02 ? 30.0 : left > 26 ? 12 : 4
            pace += (want - pace) * 0.12
            if n % parts == part, !FileManager.default.fileExists(atPath: out.appending(path: String(format: "f%05d.jpg", n)).path) {
                var s = a; s.clock = now
                s.progress = a.progress + (b.progress - a.progress) * f; s.distance = a.distance + (b.distance - a.distance) * f
                s.heading = a.heading + ((b.heading - a.heading + 540).truncatingRemainder(dividingBy: 360) - 180) * f
                let shot = try await picture(s, r, dark: dark)
                let v = ImageRenderer(content: VStack(spacing: 18) {
                    Image(decorative: shot, scale: 2).clipShape(.rect(cornerRadius: 50)).overlay { RoundedRectangle(cornerRadius: 50).stroke(.black, lineWidth: 9) }
                    Text("Practice drive on a real route, sped up \(want == 30 ? "30" : want == 12 ? "12" : "4") times").font(.system(size: 17, weight: .medium)).foregroundStyle(.black.opacity(0.7))
                }.frame(width: 540, height: 960).background(Color(red: 0.80, green: 0.83, blue: 0.87)))
                v.scale = 2; try save(v.cgImage!, out.appending(path: String(format: "f%05d.jpg", n)))
            }
            n += 1; now += pace / fps
        }
        if part == 0 { print(n, "frames") }
    }
}
