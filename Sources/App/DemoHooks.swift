#if targetEnvironment(simulator)
import UIKit

/// For recording demos in the simulator: with `-showTouches` every tap leaves a mark for a moment, so a viewer can
/// see what was pressed.
enum TouchDots {
    static func installIfAsked() {
        guard ProcessInfo.processInfo.arguments.contains("-showTouches"),
              let plain = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.sendEvent(_:))),
              let marking = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.demo_sendEvent(_:))) else { return }
        method_exchangeImplementations(plain, marking)
    }
}

extension UIWindow {
    @objc func demo_sendEvent(_ event: UIEvent) {
        for touch in event.allTouches ?? [] where touch.phase == .began {
            let point = touch.location(in: self)
            let dot = UIView(frame: CGRect(x: point.x - 27, y: point.y - 27, width: 54, height: 54))
            dot.isUserInteractionEnabled = false
            dot.layer.cornerRadius = 27
            dot.backgroundColor = UIColor(red: 0.72, green: 0.21, blue: 0.09, alpha: 0.30)
            dot.layer.borderColor = UIColor(red: 0.72, green: 0.21, blue: 0.09, alpha: 0.95).cgColor
            dot.layer.borderWidth = 2.5
            dot.layer.zPosition = 100_000
            addSubview(dot)
            UIView.animate(withDuration: 0.45, delay: 0.45, options: [.curveEaseOut]) {
                dot.alpha = 0
                dot.transform = CGAffineTransform(scaleX: 1.5, y: 1.5)
            } completion: { _ in dot.removeFromSuperview() }
        }
        demo_sendEvent(event)   // the original, after the exchange
    }
}
#endif
