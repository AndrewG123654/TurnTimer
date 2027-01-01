import SwiftUI

/// How the countdown shows over other apps. The phone only lets a floating window sit in a corner, so the one that never
/// moves and never covers the map is the strip at the top of the screen, around the camera.
public enum SignSize: String, CaseIterable, Sendable {
    case big, small, top
    public var title: String { switch self { case .big: "Big"; case .small: "Small"; case .top: "Locked" } }
    public var note: String { switch self { case .big: "Turn, time and miles. Pinch it smaller, drag it to a corner, or push it off the side to hide it."; case .small: "Just the turn and time. Drag it to a corner, or push it off the side to hide it."; case .top: "Stays at the top. Never covers the map." } }
    /// The phone gives every floating window the same width, and its height follows the picture. So small means flat.
    public var shape: CGSize { self == .big ? FloatCard.size : CGSize(width: 200, height: 58) }
    /// Phones without a camera cutout at the top have no place for that strip.
    @MainActor public static var all: [SignSize] { Phone.island() && Phone.live() ? allCases : [.big, .small] }
}

/// A tiny phone with the sign where it will be, so nobody has to guess what "Locked" means.
struct SignSpot: View {
    let size: SignSize, ink: Color
    var body: some View {
        RoundedRectangle(cornerRadius: 6).strokeBorder(ink, lineWidth: 2).frame(width: 28, height: 46)
            .overlay(alignment: size == .top ? .top : .topTrailing) {
                switch size {
                case .big: Rectangle().fill(ink).frame(width: 16, height: 10).padding(5)
                case .small: Rectangle().fill(ink).frame(width: 16, height: 5).padding(5)
                case .top: Capsule().fill(ink).frame(width: 16, height: 5).padding(.top, 4)
                }
            }
    }
}
