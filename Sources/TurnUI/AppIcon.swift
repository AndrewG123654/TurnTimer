import SwiftUI

/// The app's icon: the sign itself. A turn, and how many minutes until it. Drawn with `turnsim icon <file.png>`.
public struct AppIcon: View {
    public init() {}
    public var body: some View {
        ZStack {
            Look.green
            RoundedRectangle(cornerRadius: 168, style: .continuous).strokeBorder(.white, lineWidth: 26).padding(58)
            HStack(alignment: .center, spacing: 40) {
                Arrow(.right, height: 430)
                Text("3").font(Look.din(660)).fixedSize().offset(y: -8)
            }.foregroundStyle(.white)
        }.frame(width: 1024, height: 1024)
    }
}
