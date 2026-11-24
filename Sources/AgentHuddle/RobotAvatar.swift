import SwiftUI
import AppKit
import HuddleCore

/// Everything the drawing needs, as a pure function of time, session id, status, pointer and hover.
struct RobotPose {
    var bob: CGFloat = 0, hop: CGFloat = 0, tilt: Double = 0, lean: Double = 0, pulse: CGFloat = 1
    var openL: CGFloat = 1, openR: CGFloat = 1, widen: CGFloat = 1
    var eye = CGSize.zero
    var brows = false, mouthO = false, bubble = false, flat = false
    var smile: CGFloat = 0.4

    static func hash(_ s: String) -> UInt64 { s.utf8.reduce(14695981039346656037) { ($0 ^ UInt64($1)) &* 1099511628211 } }
    private static func rand(_ k: Int, _ h: UInt64) -> Double {
        let x = sin(Double(k) * 12.9898 + Double(h % 1000) * 78.233) * 43758.5453
        return x - floor(x)
    }

    /// `pointer`: vector from robot centre to mouse in points (nil = ignore). `still`: no looping motion.
    static func make(t: Double, id: String, status: Status, pointer: CGVector?, hovered: Bool, hopAge: Double?, still: Bool) -> RobotPose {
        var p = RobotPose()
        let h = hash(id), phase = Double(h % 6283) / 1000
        if status == .ended { p.flat = true; p.smile = 0; p.lean = 0.3; return p }

        switch status {
        case .working:      p.smile = 0.1
        case .needsPermission: p.openL = 1.3; p.openR = 1.3; p.brows = true; p.mouthO = true
        case .asking:       p.tilt = 0.14; p.openL = 0.3; p.bubble = true; p.smile = -0.1
        default:            p.openL = 0.55; p.openR = 0.55; p.smile = 0.5; p.lean = 0.3
        }
        if hovered { p.widen = 1.15; p.lean = 0; if status == .idle { p.openL = 0.8; p.openR = 0.8 } }

        if !still {
            let breath = status == .idle ? 5.0 : 3.2
            p.bob = CGFloat(sin(t * 2 * .pi / breath + phase) * 0.6)
            if !hovered && status != .asking { p.lean += 0.12 * sin(t * 1.3 + phase) }
            // Irregular blink: one per 4 s window at a random offset, own phase per session.
            let u = t + Double(h % 4000) / 1000
            let k = Int(floor(u / 4)), d = u - Double(k) * 4 - (0.4 + 3.0 * rand(k, h))
            if d >= 0 && d < 0.16 {
                let c = CGFloat(1 - sin(d / 0.16 * .pi) * 0.92)
                p.openL *= c; p.openR *= c
            }
            switch status {
            case .working:
                p.eye.width = CGFloat(sin(t * 2.4 + phase) * 1.2)
                p.pulse = 1 + 0.45 * CGFloat(sin(t * 9))
            case .needsPermission:
                let u = (t + phase).truncatingRemainder(dividingBy: 2.2) / 0.5
                if u < 1 { p.hop = CGFloat(sin(u * .pi)) * 2.5 }
            default: break
            }
            if let a = hopAge, a < 0.7 {
                p.hop += CGFloat(sin(a / 0.7 * .pi)) * 3.5
                p.lean = sin(a * 28) * 0.5 * (1 - a / 0.7)
                p.smile = 1.2
            }
        }
        if let v = pointer {
            let d = hypot(v.dx, v.dy)
            if d < 300, d > 0.001 {
                let m = min(1, d / 40) * 1.3
                p.eye = CGSize(width: v.dx / d * m, height: v.dy / d * m)
            }
        }
        return p
    }
}

struct RobotAvatar: View {
    @EnvironmentObject var ui: UIState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let id: String
    let status: Status
    let tint: Color
    let unknown: Bool
    let onTap: () -> Void

    init(session: Session, tint: Color, onTap: @escaping () -> Void) {
        self.init(id: session.id, status: session.status, tint: tint, onTap: onTap)
    }

    init(id: String, status: Status, tint: Color, unknown: Bool = false, onTap: @escaping () -> Void) {
        self.id = id
        self.status = status
        self.tint = tint
        self.unknown = unknown
        self.onTap = onTap
    }

    var body: some View {
        let hovered = ui.hovered == id
        let live = ui.panelVisible && !ui.collapsed && status != .ended
        let ticking = live && (!reduceMotion || hovered)
        GeometryReader { geo in
            let frame = geo.frame(in: .global)
            if ticking {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { ctx in
                    canvas(date: ctx.date, frame: frame, hovered: hovered, still: reduceMotion, usePointer: true)
                }
            } else {
                canvas(date: Date(), frame: frame, hovered: hovered, still: true, usePointer: false)
            }
        }
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .accessibilityHidden(true)
    }

    private func canvas(date: Date, frame: CGRect, hovered: Bool, still: Bool, usePointer: Bool) -> some View {
        let win = ui.window
        let hopAt = ui.hopAt[id]
        let fill = status == .ended ? Color(white: 0.4) : tint
        return Canvas { gc, size in
            var pointer: CGVector?
            if usePointer, let win {
                let m = NSEvent.mouseLocation   // screen coords; the panel's content view starts at the window origin
                pointer = CGVector(dx: m.x - win.frame.minX - frame.midX, dy: (win.frame.maxY - m.y) - frame.midY)
            }
            let age = hopAt.map { date.timeIntervalSince($0) }
            var pose = RobotPose.make(t: date.timeIntervalSinceReferenceDate, id: id, status: status, pointer: pointer,
                                      hovered: hovered, hopAge: age, still: still)
            if unknown {
                // The scanner has no lifecycle evidence; do not imply idle or working.
                pose.openL = 0.8; pose.openR = 0.8; pose.smile = 0; pose.lean = 0
            }
            Self.draw(&gc, size: size, pose: pose, status: status)
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fill.opacity(0.72)))
    }

    private static func draw(_ gc: inout GraphicsContext, size: CGSize, pose p: RobotPose, status: Status) {
        gc.scaleBy(x: size.width / 28, y: size.height / 28)
        let ink = Color(red: 0.19, green: 0.18, blue: 0.17), head = Color(white: status == .ended ? 0.66 : 0.95)
        var g = gc
        g.translateBy(x: 0, y: p.bob - p.hop)
        g.translateBy(x: 14, y: 17.5); g.rotate(by: .radians(p.tilt)); g.translateBy(x: -14, y: -17.5)

        // antenna
        let tip = CGPoint(x: 14 + sin(p.lean) * 5.5, y: 11 - cos(p.lean) * 5.5)
        var stem = Path(); stem.move(to: CGPoint(x: 14, y: 11)); stem.addLine(to: tip)
        g.stroke(stem, with: .color(head), lineWidth: 1.3)
        let r = 1.7 * p.pulse
        let tipColor = status == .needsPermission || status == .working ? Theme.accent : head
        g.fill(Path(ellipseIn: CGRect(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2)), with: .color(tipColor))
        // Small side bolts and a lower chassis give the face a mechanical silhouette.
        g.fill(Path(roundedRect: CGRect(x: 3.8, y: 15, width: 20.4, height: 5.5), cornerRadius: 2), with: .color(ink.opacity(0.55)))
        g.fill(Path(roundedRect: CGRect(x: 8, y: 21, width: 12, height: 4), cornerRadius: 1.5), with: .color(ink.opacity(0.7)))
        g.fill(Path(roundedRect: CGRect(x: 5, y: 11, width: 18, height: 13), cornerRadius: 4), with: .color(head))
        g.stroke(Path(roundedRect: CGRect(x: 5, y: 11, width: 18, height: 13), cornerRadius: 4), with: .color(ink.opacity(0.28)), lineWidth: 0.8)
        // eyes
        for (i, cx) in [10.0, 18.0].enumerated() {
            let open = (i == 0 ? p.openL : p.openR)
            let w = 4.0 * p.widen, hgt = p.flat ? 0.9 : max(0.9, 4.4 * open * p.widen)
            let c = CGPoint(x: cx + p.eye.width, y: 16.5 + p.eye.height)
            let rect = CGRect(x: c.x - w / 2, y: c.y - hgt / 2, width: w, height: hgt)
            g.fill(p.flat ? Path(roundedRect: rect, cornerRadius: 0.45) : Path(ellipseIn: rect), with: .color(ink))
            if p.brows {
                var b = Path(); let bx = cx + (i == 0 ? -0.6 : 0.6)
                b.move(to: CGPoint(x: bx - 2, y: 12.9 + (i == 0 ? 0.5 : -0.5))); b.addLine(to: CGPoint(x: bx + 2, y: 12.9 + (i == 0 ? -0.5 : 0.5)))
                g.stroke(b, with: .color(ink), lineWidth: 1)
            }
        }
        // mouth
        if p.mouthO {
            g.fill(Path(ellipseIn: CGRect(x: 12.8, y: 19.8, width: 2.4, height: 2.8)), with: .color(ink))
        } else {
            var m = Path()
            m.move(to: CGPoint(x: 11, y: 21.2))
            m.addQuadCurve(to: CGPoint(x: 17, y: 21.2), control: CGPoint(x: 14, y: 21.2 + 2.4 * p.smile))
            g.stroke(m, with: .color(ink), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
        }
        // "?" bubble (untransformed so it stays upright)
        if p.bubble {
            let bc = CGPoint(x: 22.5, y: 5.5)
            gc.fill(Path(ellipseIn: CGRect(x: bc.x - 4.5, y: bc.y - 4.5, width: 9, height: 9)), with: .color(Theme.accent))
            gc.draw(Text("?").font(.system(size: 8, weight: .heavy)).foregroundColor(.black), at: bc)
        }
    }
}
