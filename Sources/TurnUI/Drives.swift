import Foundation
import TurnCore

/// The last drives, as files in the app's own folder (Files app > On My iPhone > Turn Timer). They never leave the phone unless you share one.
enum Drives {
    static let folder = URL.documentsDirectory.appending(path: "Drives")
    static func write(_ log: TripLog) {
        Task.detached(priority: .utility) {
            guard let d = try? JSONEncoder().encode(log) else { return }
            let f = FileManager.default, day = log.started.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted).dateTimeSeparator(.space))
            try? f.createDirectory(at: folder, withIntermediateDirectories: true)
            // Readable while the phone is locked, because drives go on with the screen off.
            #if os(iOS)
            try? d.write(to: folder.appending(path: "\(day).json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try? d.write(to: folder.appending(path: "\(day).json"), options: .atomic)
            #endif
            for old in all().dropFirst(30) { try? f.removeItem(at: old) }
        }
    }
    /// Newest first.
    static func all() -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent } }
    /// How close the sign was on the newest drive that had enough turns to tell.
    static func last() async -> LastDrive? {
        await Task.detached(priority: .utility) {
            guard let u = all().first, let d = try? Data(contentsOf: u), let log = try? JSONDecoder().decode(TripLog.self, from: d), let m = log.usualMiss() else { return nil }
            return LastDrive(miss: m, file: u)
        }.value
    }
}
public struct LastDrive: Sendable { public var miss: Double, file: URL; public init(miss: Double, file: URL) { self.miss = miss; self.file = file } }
