import SwiftUI
import TurnCore

/// The arrow for a move. The road you leave is faint, the way you go is solid. Drawn on a 100-point grid, one line weight.
struct Arrow: View {
    let kind: Move.Kind, height: Double
    var around: Int? = nil                                       // which way out of a roundabout, written inside it
    init(_ kind: Move.Kind, height: Double) { self.kind = kind; self.height = height }
    init(_ m: Move, height: Double) { kind = m.kind; around = m.around; self.height = height }

    private static func p(_ x: Double, _ y: Double) -> CGPoint { .init(x: x, y: y) }
    private static func road(_ width: Double = 16, _ make: (inout Path) -> Void) -> Path { var a = Path(); make(&a); return a.strokedPath(.init(lineWidth: width, lineCap: .butt, lineJoin: .round)) }
    private static func head(_ x: Double, _ y: Double, _ degrees: Double, _ size: Double = 1) -> Path {
        var a = Path(); a.move(to: p(0, -31)); a.addLine(to: p(27, 7)); a.addLine(to: p(-27, 7)); a.closeSubpath()
        return a.applying(CGAffineTransform(translationX: x, y: y).rotated(by: degrees * .pi / 180).scaledBy(x: size, y: size))
    }
    /// Drawn for a right turn, then flipped for a left.
    private static func draw(_ kind: Move.Kind) -> (solid: [Path], faint: [Path]) {
        switch kind {
        case .left, .right:
            return ([road { $0.move(to: p(26, 96)); $0.addLine(to: p(26, 60)); $0.addQuadCurve(to: p(46, 40), control: p(26, 40)); $0.addLine(to: p(68, 40)) }, head(66, 40, 90)], [])
        case .slightLeft, .slightRight:
            return ([road { $0.move(to: p(34, 96)); $0.addLine(to: p(34, 68)); $0.addQuadCurve(to: p(43, 46), control: p(34, 55)); $0.addLine(to: p(62, 27)) }, head(60, 29, 45)], [])
        case .keepLeft, .keepRight:
            return ([road { $0.move(to: p(46, 96)); $0.addLine(to: p(46, 82)); $0.addCurve(to: p(70, 42), control1: p(46, 60), control2: p(70, 64)); $0.addLine(to: p(70, 34)) }, head(70, 36, 0)],
                    [road { $0.move(to: p(46, 96)); $0.addLine(to: p(46, 82)); $0.addCurve(to: p(20, 42), control1: p(46, 60), control2: p(20, 64)); $0.addLine(to: p(20, 8)) }])
        case .exitLeft, .exitRight:
            return ([road { $0.move(to: p(24, 96)); $0.addLine(to: p(24, 84)); $0.addCurve(to: p(48, 54), control1: p(24, 70), control2: p(36, 64)); $0.addLine(to: p(70, 36)) }, head(67, 38.5, 51)],
                    [road { $0.move(to: p(24, 96)); $0.addLine(to: p(24, 5)) }])
        case .uturn:
            return ([road { $0.move(to: p(74, 96)); $0.addLine(to: p(74, 40)); $0.addArc(center: p(51, 40), radius: 23, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: true); $0.addLine(to: p(28, 62)) }, head(28, 60, 180)], [])
        case .roundabout:                                        // in at the bottom, then around the way American traffic goes
            return ([road(14) { $0.move(to: p(50, 97)); $0.addLine(to: p(50, 76)) }, road(12) { $0.addArc(center: p(50, 42), radius: 36, startAngle: .degrees(90), endAngle: .degrees(212), clockwise: true) }, head(17, 30, 202, 0.68)],
                    [road(12) { $0.addArc(center: p(50, 42), radius: 36, startAngle: .degrees(90), endAngle: .degrees(160), clockwise: false) }])
        case .straight: return ([road { $0.move(to: p(50, 96)); $0.addLine(to: p(50, 36)) }, head(50, 36, 0)], [])
        case .arrive:
            var pin = Path(); pin.addArc(center: p(50, 37), radius: 30, startAngle: .degrees(150), endAngle: .degrees(30), clockwise: false); pin.addLine(to: p(50, 96)); pin.closeSubpath()
            var hole = Path(); hole.addEllipse(in: CGRect(x: 38.5, y: 25.5, width: 23, height: 23)); return ([pin.subtracting(hole)], [])
        }
    }
    var body: some View {
        let d = Self.draw(kind), all = (d.solid + d.faint).reduce(Path()) { $0.union($1) }, box = all.boundingRect, k = height / 100
        let flip = [.left, .slightLeft, .keepLeft, .exitLeft].contains(kind)
        // The frame hugs the ink, so every arrow lines up with the text above it.
        let place = CGAffineTransform(scaleX: flip ? -k : k, y: k).translatedBy(x: flip ? -box.maxX : -box.minX, y: 0)
        let solid = d.solid.reduce(Path()) { $0.union($1) }
        ZStack {
            d.faint.reduce(Path()) { $0.union($1) }.subtracting(solid).applying(place).opacity(0.34)
            solid.applying(place)
            if let n = around { Text("\(n)").font(Look.din(height * 0.5)).fixedSize().position(x: (54 - box.minX) * k, y: 42 * k) }
        }.frame(width: box.width * k, height: height)
    }
}

/// Highway signs drivers already know: the interstate shield, the US shield, and California's green spade.
struct ShieldSign: View {
    let s: Move.Shield, height: Double
    private var wide: Double { s.number.count > 2 ? 1.22 : 1 }
    var body: some View {
        Text(s.number).font(.system(size: height * (s.number.count > 2 ? 0.44 : 0.52), weight: .bold)).foregroundStyle(s.system == "US" ? .black : .white)
            .offset(y: s.system == "I" ? height * 0.08 : s.system == "CA" ? height * 0.07 : 0)
            .frame(width: height * wide, height: height)
            .background { Canvas { g, z in
                let w = z.width, h = z.height
                func p(_ x: Double, _ y: Double) -> CGPoint { .init(x: x * w, y: y * h) }
                var a = Path()
                switch s.system {
                case "I", "US":
                    a.move(to: p(0.5, 0.06)); a.addQuadCurve(to: p(0.84, 0.02), control: p(0.68, 0.1)); a.addQuadCurve(to: p(0.5, 0.99), control: p(1.2, 0.72))
                    a.addQuadCurve(to: p(0.16, 0.02), control: p(-0.2, 0.72)); a.addQuadCurve(to: p(0.5, 0.06), control: p(0.32, 0.1))
                case "CA":
                    a.move(to: p(0.5, 0.01)); a.addQuadCurve(to: p(0.98, 0.62), control: p(0.94, 0.26)); a.addQuadCurve(to: p(0.68, 0.96), control: p(1.0, 0.94))
                    a.addLine(to: p(0.32, 0.96)); a.addQuadCurve(to: p(0.02, 0.62), control: p(0, 0.94)); a.addQuadCurve(to: p(0.5, 0.01), control: p(0.06, 0.26))
                default: a.addRoundedRect(in: CGRect(x: 0, y: h * 0.08, width: w, height: h * 0.84), cornerSize: .init(width: h * 0.16, height: h * 0.16))
                }
                a.closeSubpath()
                let edge = h * 0.05
                if s.system == "I" {
                    g.fill(a, with: .color(Color(red: 0, green: 0.25, blue: 0.53)))
                    var top = g; top.clip(to: a); top.fill(Path(CGRect(x: 0, y: 0, width: w, height: h * 0.27)), with: .color(Color(red: 0.69, green: 0.12, blue: 0.18)))
                    top.fill(Path(CGRect(x: 0, y: h * 0.27, width: w, height: edge)), with: .color(.white))
                } else { g.fill(a, with: .color(s.system == "US" ? .white : Color(red: 0, green: 0.42, blue: 0.25))) }
                g.stroke(a, with: .color(s.system == "US" ? .black : .white), lineWidth: edge)
            } }
    }
}
