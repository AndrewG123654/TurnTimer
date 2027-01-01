import Foundation

/// Whether the sun is down somewhere, good to a few minutes. Phones left in light mode still need night colors on a dark road.
public enum Sun {
    public static func down(at p: Point, _ date: Date) -> Bool {
        let days = date.timeIntervalSince1970 / 86400 - 10957.5, r = Double.pi / 180          // since noon, Jan 1 2000
        let g = (357.529 + 0.98560028 * days) * r, q = 280.459 + 0.98564736 * days
        let l = (q + 1.915 * sin(g) + 0.020 * sin(2 * g)) * r, tilt = 23.439 * r
        let across = atan2(cos(tilt) * sin(l), cos(l)), up = asin(sin(tilt) * sin(l))
        let hour = (280.46062 + 360.98564737 * days + p.lon) * r - across
        return sin(p.lat * r) * sin(up) + cos(p.lat * r) * cos(up) * cos(hour) < sin(-0.833 * r)
    }
}
