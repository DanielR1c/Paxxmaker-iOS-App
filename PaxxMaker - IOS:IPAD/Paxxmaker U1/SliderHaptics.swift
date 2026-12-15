import SwiftUI
import UIKit

/// Gentle detent ticks for the slicer's sliders.
///
/// What iOS itself does for value pickers: the selection generator — the
/// faint "click" of a wheel with detents — not an impact. It ticks only when
/// the value crosses a sensible step (a millimetre, a layer, 5 %), at most
/// ~20 times a second so a fast swipe never turns into a buzz, and gives one
/// slightly firmer, soft tap when the end of the range is reached.
@MainActor final class SliderTicker {
    static let shared = SliderTicker()
    private let selection = UISelectionFeedbackGenerator()
    private let edge = UIImpactFeedbackGenerator(style: .soft)
    private var lastTick: CFTimeInterval = 0

    /// Wakes the Taptic Engine so the first tick is not late.
    func prepare() { selection.prepare(); edge.prepare() }

    func tick() {
        let now = CACurrentMediaTime()
        guard now - lastTick > 0.05 else { return }
        lastTick = now
        selection.selectionChanged()
        selection.prepare()
    }

    func edgeHit() {
        lastTick = CACurrentMediaTime()
        edge.impactOccurred(intensity: 0.5)
        edge.prepare()
    }
}

private struct SliderTicks: ViewModifier {
    let value: Double
    let step: Double
    let range: ClosedRange<Double>

    func body(content: Content) -> some View {
        content
            .onAppear { SliderTicker.shared.prepare() }
            .onChange(of: value) { old, new in
                guard step > 0, old != new else { return }
                let eps = step * 0.001
                let atEnd = new <= range.lowerBound + eps || new >= range.upperBound - eps
                let wasAtEnd = old <= range.lowerBound + eps || old >= range.upperBound - eps
                if atEnd && !wasAtEnd { SliderTicker.shared.edgeHit(); return }
                if ((old + eps) / step).rounded(.down) != ((new + eps) / step).rounded(.down) {
                    SliderTicker.shared.tick()
                }
            }
    }
}

extension View {
    /// A soft tick each time `value` crosses a multiple of `step`, a gentle
    /// tap at either end of `range`.
    func sliderTicks(_ value: Double, every step: Double, in range: ClosedRange<Double>) -> some View {
        modifier(SliderTicks(value: value, step: step, range: range))
    }
}
