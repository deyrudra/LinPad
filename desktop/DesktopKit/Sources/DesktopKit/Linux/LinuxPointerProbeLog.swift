import Foundation

#if DEBUG || DESKTOP_AUTOMATION
/// Pointer lines the host tried to send to the Linux bridge, newest last.
///
/// Dead pointer input has two causes that look identical on screen: the touch never reached
/// `LinuxSurfaceView` (something above it in iOS took the event), or it reached the view, was
/// turned into a Wayland event, and the guest ignored it. Only the second puts a line in here,
/// so a UI test can tell them apart. Recorded before the bridge's fd check, so the UX harness
/// — which runs with no guest behind the window — still sees every attempt.
@MainActor
public enum LinuxPointerProbeLog {
    private static var lines: [String] = []

    public static var all: [String] { lines }

    public static func record(_ line: String) {
        lines.append(line)
        if lines.count > 200 { lines.removeFirst(100) }
    }

    public static func reset() { lines.removeAll() }
}
#endif
