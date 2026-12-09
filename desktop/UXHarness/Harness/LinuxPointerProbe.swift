import DesktopKit
import SwiftUI

/// Reports what pointer input actually reached the Linux bridge, as an accessibility value:
/// "<count>|<last line>". A UI test can then tell a touch that never got through iOS
/// hit-testing from one that reached `LinuxSurfaceView` and was sent on — on screen both
/// look the same, which is how a dead-input bug hides.
struct LinuxPointerProbe: View {
    @State private var value = "0|none"

    var body: some View {
        Color.clear
            .frame(width: 2, height: 2)
            .accessibilityElement()
            .accessibilityLabel("Linux pointer probe")
            .accessibilityValue(value)
            .accessibilityIdentifier("harness.linuxPointer")
            .onReceive(Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()) { _ in
                let lines = LinuxPointerProbeLog.all
                value = "\(lines.count)|\(lines.last ?? "none")"
            }
    }
}
