// Lemonyde: original code, MIT licensed (see LICENSE).
import SwiftUI

/// Lets knobs tell the editor when a drag starts and ends, so one drag becomes one undo step.
struct EditHooks { var begin: () -> Void = {}; var end: () -> Void = {} }
private struct EditHooksKey: EnvironmentKey { static let defaultValue = EditHooks() }
extension EnvironmentValues {
    var editHooks: EditHooks { get { self[EditHooksKey.self] } set { self[EditHooksKey.self] = newValue } }
}

/// Rotary control: drag up or down to change, double-tap to reset. 270 degree arc, lemon accent.
struct Knob: View {
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    var reset: Float = 0
    var unit = ""
    var digits = 1
    var bipolar = false
    @State private var startValue: Float?
    @Environment(\.editHooks) private var hooks
    @Environment(\.compactUI) private var compact

    private var norm: Double { Double((value - range.lowerBound) / (range.upperBound - range.lowerBound)) }

    var body: some View {
        let ring: CGFloat = compact ? 40 : 58, line: CGFloat = compact ? 3 : 4
        VStack(spacing: compact ? 2 : 5) {
            Text(title.uppercased())
                .font(.system(size: compact ? 8 : 9, weight: .semibold)).tracking(1.0).foregroundStyle(Theme.dim)
            ZStack {
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Theme.track, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle().trim(from: bipolar ? 0.75 * min(norm, 0.5) : 0, to: 0.75 * (bipolar ? max(norm, 0.5) : norm))
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .shadow(color: Theme.accent.opacity(0.7), radius: 4)
                Circle()
                    .fill(RadialGradient(colors: [Color(uiColor: UIColor(hex: 0x45454A)), Color(uiColor: UIColor(hex: 0x1B1B1D))],
                                         center: .init(x: 0.35, y: 0.3), startRadius: 1, endRadius: 30))
                    .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                    .padding(compact ? 6 : 8)
                Capsule().fill(Theme.ink).frame(width: 3, height: compact ? 8 : 11).offset(y: -ring * 0.24)
                    .rotationEffect(.degrees(-135 + 270 * norm))
            }
            .frame(width: ring, height: ring)
            Text(String(format: "%.\(digits)f", value) + unit)
                .font(.system(size: compact ? 10 : 11, weight: .medium).monospacedDigit()).foregroundStyle(Theme.ink)
        }
        .frame(width: compact ? 56 : 76)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                if startValue == nil { startValue = value; hooks.begin() }
                let span = range.upperBound - range.lowerBound
                let v = (startValue ?? value) - Float(g.translation.height / 220) * span
                value = min(max(v, range.lowerBound), range.upperBound)
            }
            .onEnded { _ in startValue = nil; hooks.end() })
        .simultaneousGesture(TapGesture(count: 2).onEnded { hooks.begin(); value = reset; hooks.end() })
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(String(format: "%.\(digits)f", value) + unit)
        .accessibilityAdjustableAction { dir in
            let step = (range.upperBound - range.lowerBound) / 40
            value = min(max(value + (dir == .increment ? step : -step), range.lowerBound), range.upperBound)
        }
    }
}
