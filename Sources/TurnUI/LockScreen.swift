#if os(iOS)
import ActivityKit
import SwiftUI
import TurnCore
import WidgetKit

/// The countdown on the lock screen and in the Dynamic Island, for phones or moments where the floating sign can't show.
public struct TripActivity: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var instruction: String, seconds, meters: Double, stale, offRoute, arrived, guessed, act, here, held: Bool, then: String?, note: TurnInfo.Note?
        init(_ t: TurnInfo) { instruction = t.instruction; seconds = t.seconds; meters = t.meters; stale = t.stale; offRoute = t.offRoute; arrived = t.arrived; guessed = t.guessed; act = t.act; here = t.here; held = t.held; then = t.then; note = t.note }
        func info(old: Bool) -> TurnInfo { var t = TurnInfo(instruction: instruction, seconds: seconds, meters: meters, stale: stale || old, offRoute: offRoute, arrived: arrived); t.guessed = guessed; t.act = act; t.here = here; t.held = held; t.then = then; t.note = note; return t }
        /// What a person would read. The phone is only told when this changes.
        var words: String { [instruction, Words.time(seconds), Words.distance(meters), "\(stale)\(offRoute)\(arrived)\(guessed)\(act)\(here)\(held)\(note?.rawValue ?? "")"].joined(separator: "|") }
    }
    public var place: String
}

/// Starts, updates and ends that countdown.
@MainActor final class LockScreen {
    private var trip: Activity<TripActivity>?, shown = "", sent = 0.0
    /// Cleared from the lock screen, switched off in Settings or ended by the phone all count as off. "Stale" is only a gap in updates.
    var on: Bool { trip.map { $0.activityState == .active || $0.activityState == .stale } ?? false }
    init() {
        for old in Activity<TripActivity>.activities { Task { await old.end(nil, dismissalPolicy: .immediate) } }               // left over if the phone closed the app mid-drive
        // Swiped away: take the countdown along. The app is gone the moment this returns, so wait for it, but not for long.
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            let done = DispatchSemaphore(value: 0)
            Task.detached { for a in Activity<TripActivity>.activities { await a.end(nil, dismissalPolicy: .immediate) }; done.signal() }
            _ = done.wait(timeout: .now() + 2)
        }
    }
    func start(_ place: String, _ t: TurnInfo) {
        if !on { trip = nil; shown = "" }
        guard trip == nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        sent = 0; trip = try? Activity.request(attributes: TripActivity(place: place), content: Self.content(t))
    }
    func show(_ t: TurnInfo, now: Double) {
        guard let trip else { return }
        let c = TripActivity.ContentState(t)
        guard c.words != shown || now - sent > 10 else { return }
        shown = c.words; sent = now
        let new = Self.content(t); Task { await trip.update(new) }
    }
    func stop() { if let t = trip { Task { await t.end(nil, dismissalPolicy: .immediate) } }; trip = nil; shown = ""; sent = 0 }      // the practice drive's clock runs fast, so a leftover `sent` would block the next trip's updates
    /// If the app stops updating for 25 seconds, the phone marks it old and it says "No GPS" instead of a frozen number.
    private static func content(_ t: TurnInfo) -> ActivityContent<TripActivity.ContentState> { .init(state: .init(t), staleDate: Date().addingTimeInterval(25), relevanceScore: 100) }
}

public struct TripWidget: Widget {
    public init() {}
    public var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripActivity.self) { c in
            FloatCard(t: c.state.info(old: c.isStale), wide: true).activityBackgroundTint(.black)
        } dynamicIsland: { c in
            let t = c.state.info(old: c.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { FloatCard(t: t, wide: true, size: CGSize(width: 256, height: 106)).clipShape(.rect(cornerRadius: 14)) }
            } compactLeading: { PillLead(t: t) }
            compactTrailing: { PillTime(t: t) }
            minimal: { Text(PillTime.tiny(t)).font(Look.din(16)).foregroundStyle(TurnScreen<EmptyView>.signals(t) ? Look.yellow : .white).minimumScaleFactor(0.6) }
            .keylineTint(TurnScreen<EmptyView>.signals(t) ? Look.yellow : nil)
        }
    }
}
#endif
