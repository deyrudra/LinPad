import Perception
import SwiftUI
import UIKit

/// A transparent layer over the whole window area that holds Linux popups (menus,
/// combo boxes, tooltips), so they can extend past their window and sit above
/// every other window. Touches anywhere else pass through; a touch outside the
/// open popups also dismisses them, as on other desktops.
final class LinuxPopupLayer: UIView {
    weak var bridge: LinuxGUIBridge?
    private var lastDismissTimestamp: TimeInterval = -1

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if hit !== self, hit != nil {
            return hit
        }
        // hitTest runs more than once per touch; dismiss once per event.
        if !subviews.isEmpty, let event, event.type == .touches, event.timestamp != lastDismissTimestamp {
            lastDismissTimestamp = event.timestamp
            MainActor.assumeIsolated { bridge?.dismissPopups() }
        }
        return nil
    }

    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        setHasPopups(true)
    }

    override func willRemoveSubview(_ subview: UIView) {
        super.willRemoveSubview(subview)
        // Called before the removal, so this subview is still counted.
        setHasPopups(subviews.count > 1)
    }

    /// Returning nil from `hitTest` is not enough on its own: iPadOS 16 keeps a hosted UIKit
    /// view hit-testable across its whole frame regardless (PR #10), and the same symptom is
    /// reported on iPadOS 17.6 — taps reaching nothing inside a window while the focus ring
    /// and the keyboard still work. A view with `isUserInteractionEnabled` false is skipped
    /// by hit testing on every version, so with no popup open the layer cannot swallow a
    /// touch even where that quirk applies. `allowsHitTesting` still gates the SwiftUI side.
    func setHasPopups(_ value: Bool) {
        isUserInteractionEnabled = value
        bridge?.hasPopups = value
    }
}

/// The layer takes part in hit testing only while a popup is open. iPadOS 16 keeps a hosted
/// UIKit view hit-testable across its whole frame even when its `hitTest` returns nil, so an
/// always-on layer swallowed every touch meant for the windows underneath. While a popup is
/// open there, a touch outside it only dismisses the popup.
struct LinuxPopupLayerHost: View {
    let bridge: LinuxGUIBridge

    var body: some View {
        WithPerceptionTracking {
            LinuxPopupLayerView(bridge: bridge)
                .allowsHitTesting(bridge.hasPopups)
        }
    }
}

private struct LinuxPopupLayerView: UIViewRepresentable {
    let bridge: LinuxGUIBridge

    func makeUIView(context: Context) -> LinuxPopupLayer {
        let layer = LinuxPopupLayer()
        layer.backgroundColor = .clear
        layer.bridge = bridge
        bridge.popupLayer = layer
        // A fresh layer holds no popups. SwiftUI can rebuild this representable while one is
        // open (rotation, a scene rebuild, the desktop reconfiguring), and `hasPopups` used
        // to survive that: the flag stayed true against an empty layer, nothing ever cleared
        // it, and the gate stayed open for the rest of the session.
        layer.setHasPopups(false)
        return layer
    }

    func updateUIView(_ uiView: LinuxPopupLayer, context: Context) {}
}
