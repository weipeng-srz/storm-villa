// From storm-villa: swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
//   mac/Sources/PresentationGate.swift mac/Tools/gate-check.swift -o .mac-build/gate-check
// Uses private notification centers and plain NSObject senders. No window,
// NSApplication, MTKView, display query, audio device, or pointer access.
//
// This is a CPU-only state-machine test. It proves that PresentationGate maps
// recorded states and notification subsets to the expected running/stopped
// transitions; it cannot prove how AppKit actually occludes, focuses, hides or
// miniaturizes a real NSWindow. Real-window behaviour is checked separately by
// the opt-in mac/Tools/window-check.swift on a foreground desktop session.
// Exit codes: 0 all checks passed, 1 a precondition failed (crash/trap),
// 2 invalid command line. `--help` prints this scope and usage.
import AppKit

@main @MainActor enum GateCheck {
    private typealias Snapshot = PresentationGate.Snapshot

    private static let help = """
    gate-check — CPU-only PresentationGate state-machine check

    Usage: gate-check [--help]

    Compile and run from storm-villa:
      swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \\
        mac/Sources/PresentationGate.swift mac/Tools/gate-check.swift -o .mac-build/gate-check
      .mac-build/gate-check

    What it covers: 64 pending-event subsets x ready/not-ready x 128 state masks,
    lifecycle ordering, key/focus/screen/Space transitions, teardown and shutdown
    idempotence. It posts notifications through private NotificationCenters to
    plain NSObject senders and never creates an NSApplication, window, MTKView,
    display query, audio device or pointer access.

    What it does NOT cover: real NSWindow occlusion, key-window changes, Dock
    minimize/deminiaturize, NSApp hide/unhide, activation hand-off or foreground
    restoration. Those are verified by the opt-in mac/Tools/window-check.swift
    on a real foreground desktop session; do not read a gate-check pass as
    evidence of real-window timing.

    Exit codes: 0 success, 1 precondition failure (trap), 2 invalid arguments.
    """

    private static func snapshot(_ mask: Int) -> Snapshot {
        Snapshot(active: mask & 1 == 0, hidden: mask & 2 != 0, key: mask & 4 == 0,
                 minimized: mask & 8 != 0, visible: mask & 16 == 0,
                 onActiveSpace: mask & 32 == 0, unoccluded: mask & 64 == 0)
    }

    @MainActor private final class Probe {
        let gate = PresentationGate()
        let app = NSObject(), window = NSObject()
        let center = NotificationCenter(), workspace = NotificationCenter()
        var state: Snapshot? = snapshot(0)
        var changes: [Bool] = []

        init() {
            gate.observe(window: window, application: app, center: center, workspace: workspace,
                         sample: { [weak self] in self?.state }) { [weak self] running in
                guard let self else { preconditionFailure("Observer outlived the game") }
                precondition(self.gate.isRunning == running && self.changes.last != running)
                self.changes.append(running)
            }
        }
        func win(_ name: Notification.Name) { center.post(name: name, object: window) }
        func application(_ name: Notification.Name) { center.post(name: name, object: app) }
        func system(_ name: Notification.Name) { workspace.post(name: name, object: nil) }
        func refresh() { win(NSWindow.didChangeOcclusionStateNotification) }
    }

    private static func combinations() -> Int {
        var checks = 0
        for pending in 0..<64 {
            let p = Probe()
            if pending & 1 != 0 { p.application(NSApplication.willResignActiveNotification) }
            if pending & 2 != 0 { p.application(NSApplication.willHideNotification) }
            if pending & 4 != 0 { p.win(NSWindow.willMiniaturizeNotification) }
            if pending & 8 != 0 { p.system(NSWorkspace.screensDidSleepNotification) }
            if pending & 16 != 0 { p.system(NSWorkspace.willSleepNotification) }
            if pending & 32 != 0 { p.system(NSWorkspace.sessionDidResignActiveNotification) }
            for ready in [false, true] {
                if ready { p.gate.ready() }
                for mask in 0..<128 {
                    p.state = snapshot(mask)
                    p.refresh()
                    let expected = ready && mask == 0 && pending == 0
                    precondition(p.gate.isRunning == expected, "ready=\(ready) pending=\(pending) mask=\(mask)")
                    checks += 1
                }
            }
            precondition(p.changes == (pending == 0 ? [true, false] : []))
            p.state = snapshot(0)
            p.system(NSWorkspace.didWakeNotification)
            p.application(NSApplication.didBecomeActiveNotification)
            p.win(NSWindow.didDeminiaturizeNotification)
            p.application(NSApplication.didUnhideNotification)
            p.system(NSWorkspace.sessionDidBecomeActiveNotification)
            precondition(p.gate.isRunning == (pending & 8 == 0))
            p.system(NSWorkspace.screensDidWakeNotification)
            p.refresh()
            precondition(p.gate.isRunning)
        }
        return checks
    }

    private static func lifecycle() {
        let p = Probe()
        p.state = snapshot(64)
        p.win(NSWindow.didBecomeKeyNotification)
        p.gate.ready()
        precondition(p.changes.isEmpty)
        p.state = snapshot(0)
        p.refresh()
        p.gate.ready()
        p.refresh()
        precondition(p.changes == [true])

        // Another window, another application and the wrong notification center
        // must not stop a game. The game window can remain key while occluded.
        p.center.post(name: NSWindow.willCloseNotification, object: NSObject())
        p.center.post(name: NSApplication.willTerminateNotification, object: NSObject())
        p.center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        precondition(p.gate.isRunning)
        p.state = snapshot(64)
        p.refresh()
        p.state = snapshot(4)
        p.refresh()
        p.application(NSApplication.didBecomeActiveNotification)
        precondition(p.changes == [true, false])
        p.state = snapshot(0)
        p.win(NSWindow.didBecomeKeyNotification)
        precondition(p.gate.isRunning)

        p.application(NSApplication.willHideNotification)
        p.refresh()
        p.state = snapshot(2)
        p.application(NSApplication.didHideNotification)
        p.system(NSWorkspace.screensDidSleepNotification)
        p.state = snapshot(0)
        p.application(NSApplication.didUnhideNotification)
        p.system(NSWorkspace.willSleepNotification)
        p.system(NSWorkspace.screensDidWakeNotification)
        precondition(p.changes == [true, false, true, false])
        p.system(NSWorkspace.didWakeNotification)
        precondition(p.gate.isRunning)
        p.win(NSWindow.willMiniaturizeNotification)
        p.state = snapshot(8)
        p.win(NSWindow.didMiniaturizeNotification)
        p.state = snapshot(32)
        p.win(NSWindow.didDeminiaturizeNotification)
        precondition(!p.gate.isRunning)
        p.state = snapshot(0)
        p.system(NSWorkspace.activeSpaceDidChangeNotification)
        precondition(p.gate.isRunning)
        p.state = nil
        p.refresh()
        precondition(!p.gate.isRunning && p.changes.count == 8)
    }

    private static func focusAndScreenChanges() {
        let p = Probe()
        p.gate.ready()
        p.state = snapshot(4)
        p.win(NSWindow.didResignKeyNotification)
        precondition(!p.gate.isRunning)
        p.state = snapshot(0)
        p.win(NSWindow.didBecomeKeyNotification)
        p.application(NSApplication.willResignActiveNotification)
        precondition(!p.gate.isRunning)
        p.state = snapshot(1)
        p.application(NSApplication.didResignActiveNotification)
        p.refresh()
        precondition(!p.gate.isRunning)
        p.state = snapshot(0)
        p.application(NSApplication.didBecomeActiveNotification)
        precondition(p.gate.isRunning)
        // A screen or Space change can precede or follow the full screen transition.
        p.state = snapshot(32)
        p.win(NSWindow.didEnterFullScreenNotification)
        precondition(!p.gate.isRunning)
        p.state = snapshot(0)
        p.win(NSWindow.didChangeScreenNotification)
        precondition(p.gate.isRunning)
        p.state = snapshot(16)
        p.application(NSApplication.didChangeScreenParametersNotification)
        precondition(!p.gate.isRunning)
        p.state = snapshot(0)
        p.win(NSWindow.didExitFullScreenNotification)
        precondition(p.gate.isRunning && p.changes.count == 9)
    }

    private static func shutdown() {
        for loaded in [false, true] {
            for reason in 0..<3 {
                let p = Probe()
                if loaded { p.gate.ready() }
                switch reason {
                case 0: p.win(NSWindow.willCloseNotification)
                case 1: p.application(NSApplication.willTerminateNotification)
                default: p.gate.stop()
                }
                p.gate.ready()
                p.system(NSWorkspace.screensDidWakeNotification)
                p.refresh()
                p.gate.stop()
                precondition(!p.gate.isRunning && p.changes == (loaded ? [true, false] : []))
            }
        }
        // A synchronous failure during the first activation can stop the gate
        // before the activation callback returns.
        let gate = PresentationGate()
        var transitions: [Bool] = []
        gate.observe(window: NSObject(), application: NSObject(), center: NotificationCenter(),
                     workspace: NotificationCenter(), sample: { snapshot(0) }) { running in
            transitions.append(running)
            if running { gate.stop() }
        }
        gate.ready()
        gate.ready()
        precondition(!gate.isRunning && transitions == [true, false])
    }

    static func main() {
        let options = Array(CommandLine.arguments.dropFirst())
        if options.contains("--help") || options.contains("-h") {
            print(help)
            exit(0)
        }
        guard options.isEmpty else {
            FileHandle.standardError.write(Data(
                ("Unknown argument: " + options.joined(separator: " ") + "\nUsage: gate-check [--help]\n").utf8))
            exit(2)
        }
        precondition(NSApp == nil)
        let count = combinations()
        lifecycle()
        focusAndScreenChanges()
        shutdown()
        precondition(NSApp == nil)
        print("PresentationGate OK: \(count) combinations, launch, overlap, recovery, teardown. No NSApplication.")
    }
}
