import SwiftUI
import UIKit

extension View {
    func swipeBack(enabled: Bool = true, action: @escaping () -> Void) -> some View {
        gesture(BackSwipe(enabled: enabled, perform: action))
            .accessibilityAction(.escape) { if enabled { action() } }
    }
}

private struct BackSwipe: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let perform: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.isEnabled = enabled
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        pan.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        guard enabled, pan.state == .ended else { return }
        let movement = pan.translation(in: nil)
        let speed = pan.velocity(in: nil).x
        let distance = abs(movement.x)
        guard movement.x < 0 || context.coordinator.beganAtLeftEdge,
              distance > 2 * abs(movement.y),
              distance >= 92 || (distance >= 44 && abs(speed) > 550),
              movement.x * speed >= 0 else { return }
        perform()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var beganAtLeftEdge = false

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: nil)
            return abs(velocity.x) > 2 * abs(velocity.y)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            beganAtLeftEdge = touch.location(in: nil).x <= 36
            var view = touch.view
            while let current = view {
                if current is UITextInput { return false }
                if let scroll = current as? UIScrollView,
                   scroll.isZooming || scroll.zoomScale > scroll.minimumZoomScale ||
                    scroll.alwaysBounceHorizontal || scroll.contentSize.width > scroll.bounds.width + 1 {
                    return false
                }
                view = current.superview
            }
            return true
        }
    }
}
