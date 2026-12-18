// Lemonyde: original code, MIT licensed (see LICENSE).
import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
}

/// Dark, glowing, studio-plugin look. Palette comes from the LEMONYDE wordmark:
/// near-black ground #111111, cream ink #F4F1EA, lemon accent #F5D90A.
enum Theme {
    static let uiAccent = UIColor(hex: 0xF5D90A), uiInk = UIColor(hex: 0xF4F1EA), uiGround = UIColor(hex: 0x111111)
    static let uiBgTop = UIColor(hex: 0x262628), uiBgBottom = UIColor(hex: 0x0E0E0F)
    static let uiDim = UIColor(hex: 0x8C8A84), uiHot = UIColor(hex: 0xFF8A3D)
    static let accent = Color(uiColor: uiAccent), ink = Color(uiColor: uiInk), ground = Color(uiColor: uiGround)
    static let dim = Color(uiColor: uiDim)
    static let header = Color(uiColor: UIColor(hex: 0x0A0A0B)), panel = Color(uiColor: UIColor(hex: 0x17171A))
    static let raised = Color(uiColor: UIColor(hex: 0x252528)), line = Color(uiColor: UIColor(hex: 0x333337))
    static let track = Color(uiColor: UIColor(hex: 0x38383D))
}

/// The LEMONYDE wordmark: geometric single-weight strokes, all letters white.
struct LemonydeWordmark: View {
    var color: Color = .white

    var body: some View {
        Canvas { ctx, size in
            let s = size.width / 830
            ctx.scaleBy(x: s, y: s)
            ctx.clip(to: Path(CGRect(x: -10, y: 0, width: 860, height: 100)))
            let st = StrokeStyle(lineWidth: 10, lineCap: .butt, lineJoin: .miter, miterLimit: 4)
            func glyph(_ dx: CGFloat, _ build: (inout Path) -> Void) -> Path {
                var p = Path(); build(&p); return p.applying(CGAffineTransform(translationX: dx, y: 0))
            }
            func E(_ dx: CGFloat) -> Path {
                glyph(dx) { p in
                    p.move(to: CGPoint(x: 60, y: 5)); p.addLine(to: CGPoint(x: 5, y: 5))
                    p.addLine(to: CGPoint(x: 5, y: 95)); p.addLine(to: CGPoint(x: 60, y: 95))
                    p.move(to: CGPoint(x: 5, y: 50)); p.addLine(to: CGPoint(x: 50, y: 50))
                }
            }
            let L = glyph(0) { p in
                p.move(to: CGPoint(x: 5, y: 0)); p.addLine(to: CGPoint(x: 5, y: 95)); p.addLine(to: CGPoint(x: 60, y: 95))
            }
            let M = glyph(180) { p in
                p.move(to: CGPoint(x: 5, y: 100)); p.addLine(to: CGPoint(x: 5, y: 0)); p.addLine(to: CGPoint(x: 45, y: 62))
                p.addLine(to: CGPoint(x: 85, y: 0)); p.addLine(to: CGPoint(x: 85, y: 100))
            }
            let O = glyph(300) { p in p.addEllipse(in: CGRect(x: 5, y: 5, width: 70, height: 90)) }
            let N = glyph(410) { p in
                p.move(to: CGPoint(x: 5, y: 100)); p.addLine(to: CGPoint(x: 5, y: 0))
                p.addLine(to: CGPoint(x: 75, y: 100)); p.addLine(to: CGPoint(x: 75, y: 0))
            }
            let Y = glyph(520) { p in
                p.move(to: CGPoint(x: 5, y: 0)); p.addLine(to: CGPoint(x: 55, y: 66)); p.addLine(to: CGPoint(x: 105, y: 0))
                p.move(to: CGPoint(x: 55, y: 60)); p.addLine(to: CGPoint(x: 55, y: 100))
            }
            let bar = glyph(520) { p in p.move(to: CGPoint(x: 27.7, y: 30)); p.addLine(to: CGPoint(x: 82.3, y: 30)) }
            // One closed outline: clean square corners at the top and bottom left, no overlapping strokes
            let D = glyph(660) { p in
                p.move(to: CGPoint(x: 5, y: 5)); p.addLine(to: CGPoint(x: 38, y: 5))
                p.addCurve(to: CGPoint(x: 75, y: 50), control1: CGPoint(x: 58.43, y: 5), control2: CGPoint(x: 75, y: 25.15))
                p.addCurve(to: CGPoint(x: 38, y: 95), control1: CGPoint(x: 75, y: 74.85), control2: CGPoint(x: 58.43, y: 95))
                p.addLine(to: CGPoint(x: 5, y: 95))
                p.closeSubpath()
            }
            for path in [L, E(90), M, O, N, Y, bar, D, E(770)] { ctx.stroke(path, with: .color(color), style: st) }
        }
        .aspectRatio(830.0 / 100.0, contentMode: .fit)
        .accessibilityLabel("Lemonyde")
    }
}
