import Foundation

/// How the countdown shows over other apps. The phone only lets a floating window sit in a corner, so the one that never
/// moves and never covers the map is the strip at the top of the screen, around the camera.
public enum SignSize: String, CaseIterable, Sendable {
    case big, small, top
    public var title: String { switch self { case .big: "Big"; case .small: "Small"; case .top: "Locked" } }
    public var says: String { switch self { case .big: "Big: turn, time and miles"; case .small: "Small: turn and time"; case .top: "Locked: top of the screen" } }
    public var note: String { switch self { case .big: "Turn, time and miles. Drag it to any corner."; case .small: "Just the turn and time. Drag it to any corner."; case .top: "Locked at the top of the screen. Covers none of the map." } }
    /// The floating window takes the shape of its picture.
    var shape: CGSize { self == .big ? FloatCard.size : CGSize(width: 196, height: 72) }
    /// Phones without a camera cutout at the top have no place for that strip.
    @MainActor public static var all: [SignSize] { Phone.island() ? allCases : [.big, .small] }
}
