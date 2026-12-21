import AppKit
import RipcordKit
import SwiftUI

/// The control strip: preset, delivery target, and eight controls over the designed chain.
///
/// Each control shows what it is doing rather than just where it is. A knob that has not been
/// touched reads AUTO and still shows the number the analysis chose, so handing a control back is a
/// visible act and not just a slider parked somewhere near the middle.
struct MixerView: View {
    @ObservedObject var controller: MasteringController
    @Environment(\.colorScheme) private var scheme

    private static let rows: [[Mixer.Knob]] = [
        [.targetLUFS, .ceilingDBTP, .compression, .width],
        [.toneAmount, .bassTrimDB, .airTrimDB, .resonanceAmount],
    ]

    var body: some View {
        VStack(spacing: 0) {
            Rule(opacity: 0.3)
            RegenBar(regen: controller.regen)
            VStack(spacing: 0) {
                header
                ForEach(Array(Self.rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(row) { knob in
                            knobColumn(knob)
                        }
                    }
                    .padding(.top, 9)
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 9)
            .padding(.bottom, 11)
            .disabled(!controller.isMixerEnabled)
            .opacity(controller.isMixerEnabled ? 1 : 0.4)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            IntensityPicker(controller: controller)
            DeliveryPicker(controller: controller)
            statusLabel
            Spacer()
            if controller.mixer.isTouched {
                Button("Reset all") { controller.resetAll() }
                    .buttonStyle(.plain)
                    .font(Theme.label)
                    .tracking(Theme.labelTracking)
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.ink(scheme).opacity(0.7))
                    .help("Hand every control back to the analysis")
                    .accessibilityLabel("Reset all controls")
            }
        }
    }

    @ViewBuilder
    private var statusLabel: some View {
        switch controller.regen {
        case .settled:
            SectionLabel(controller.mixer.isTouched ? "Adjusted" : "Automatic",
                         color: Theme.ink(scheme).opacity(0.62))
        case .pending:
            SectionLabel("Queued", color: Theme.accent(scheme))
        case .rendering(let stage, let progress):
            busy(stage.rawValue, progress)
        case .checking(let progress):
            busy("CHECKING", progress)
        }
    }

    private func busy(_ text: String, _ progress: Double) -> some View {
        HStack(spacing: 6) {
            SectionLabel(text, color: Theme.accent(scheme))
            Text(String(format: "%3.0f%%", progress * 100))
                .font(Theme.data(11))
                .monospacedDigit()
                .opacity(0.62)
        }
    }

    @ViewBuilder
    private func knobColumn(_ knob: Mixer.Knob) -> some View {
        let override = controller.mixer[knob]
        let auto = controller.design.map { knob.autoValue(in: $0) } ?? 0
        let value = override ?? auto

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                SectionLabel(knob.label)
                Spacer(minLength: 4)
                // The readout doubles as the way back to AUTO. Double-clicking the track works too,
                // but a slider that responds to a zero-distance drag will usually eat the second
                // click, so the only reliable way out cannot be a gesture on the slider itself.
                if override == nil {
                    Text(knob.format(value))
                        .font(Theme.data(11))
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink(scheme).opacity(0.62))
                } else {
                    Button { controller.reset(knob) } label: {
                        Text(knob.format(value))
                            .font(Theme.data(11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.accent(scheme))
                            .underline(true, pattern: .dot)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            KnobSlider(value: value,
                       auto: auto,
                       range: knob.range,
                       isOverridden: override != nil,
                       label: knob.label,
                       formatted: knob.format(value),
                       onBegin: { controller.beginEdit() },
                       onChange: { controller.set($0, for: knob) },
                       onReset: { controller.reset(knob) })
                .frame(height: 22)
        }
        .frame(maxWidth: .infinity)
        .help(override == nil
              ? "Auto: \(knob.format(auto)). Drag, or use the arrow keys; hold ⌥ for fine steps."
              : "Auto was \(knob.format(auto)). Click the figure or double-click the track to return to it.")
    }
}

/// A hairline track with a block handle, and a tick where the analysis put it.
///
/// Dragging moves the value by how far the pointer travels, not to where it is, so grabbing a
/// control never makes it jump. Option slows it to a tenth. Arrow keys step it when focused, and it
/// reads and adjusts as a slider to VoiceOver.
private struct KnobSlider: View {
    let value: Double
    let auto: Double
    let range: ClosedRange<Double>
    let isOverridden: Bool
    let label: String
    let formatted: String
    let onBegin: () -> Void
    let onChange: (Double) -> Void
    let onReset: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var dragOrigin: Double?
    @FocusState private var focused: Bool

    private var span: Double { range.upperBound - range.lowerBound }

    private func fraction(_ value: Double) -> Double {
        guard span > 0 else { return 0 }
        return ((value - range.lowerBound) / span).clamped(to: 0...1)
    }

    private func step(_ direction: Double, fine: Bool) {
        onBegin()
        onChange((value + direction * span / (fine ? 400 : 40)).clamped(to: range))
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let inset: CGFloat = 3
            let usable = max(width - inset * 2, 1)
            let x = inset + usable * CGFloat(fraction(value))
            let autoX = inset + usable * CGFloat(fraction(auto))

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Theme.ink(scheme).opacity(0.2))
                    .frame(height: 2)

                Rectangle()
                    .fill(isOverridden ? Theme.accent(scheme) : Theme.ink(scheme).opacity(0.45))
                    .frame(width: max(x - inset, 0), height: 2)
                    .offset(x: inset)

                Rectangle()
                    .fill(Theme.ink(scheme).opacity(0.4))
                    .frame(width: 1, height: 10)
                    .offset(x: autoX)

                Rectangle()
                    .fill(isOverridden ? Theme.accent(scheme) : Theme.ink(scheme).opacity(0.75))
                    .frame(width: 6, height: 18)
                    .overlay(Rectangle().stroke(Theme.accent(scheme), lineWidth: focused ? 1.5 : 0))
                    .offset(x: x - 3)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { drag in
                        if dragOrigin == nil {
                            dragOrigin = value
                            onBegin()
                        }
                        let fine = NSEvent.modifierFlags.contains(.option) ? 0.1 : 1
                        let moved = Double(drag.translation.width / usable) * span * fine
                        onChange(((dragOrigin ?? value) + moved).clamped(to: range))
                    }
                    .onEnded { _ in dragOrigin = nil }
            )
            .onTapGesture(count: 2) { onReset() }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .downArrow]) { press in
            step(-1, fine: press.modifiers.contains(.option))
            return .handled
        }
        .onKeyPress(keys: [.rightArrow, .upArrow]) { press in
            step(1, fine: press.modifiers.contains(.option))
            return .handled
        }
        .onKeyPress(.delete) {
            onReset()
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(isOverridden ? formatted : "\(formatted), automatic")
        .accessibilityAdjustableAction { direction in
            step(direction == .increment ? 1 : -1, fine: false)
        }
        .accessibilityAction(named: "Return to automatic") { onReset() }
    }
}

/// The one-pixel account of what is happening to the result on screen.
private struct RegenBar: View {
    let regen: MasteringController.Regen
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Color.clear
                switch regen {
                case .settled:
                    EmptyView()
                case .pending:
                    Rectangle()
                        .fill(Theme.accent(scheme).opacity(0.62))
                        .frame(width: geometry.size.width)
                case .rendering(_, let progress):
                    Rectangle()
                        .fill(Theme.accent(scheme))
                        .frame(width: geometry.size.width * progress)
                case .checking(let progress):
                    // Drawn hollow rather than solid: the master is already finished and audible,
                    // and only the claims about it are still being worked out.
                    Rectangle()
                        .fill(Theme.accent(scheme).opacity(0.62))
                        .frame(width: geometry.size.width * max(progress, 0.04))
                }
            }
        }
        .frame(height: 2)
        .animation(.easeOut(duration: 0.2), value: regen)
    }
}
