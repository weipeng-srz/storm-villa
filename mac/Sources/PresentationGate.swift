import AppKit

/// Drives the interactive MTKView only. The offscreen renderer and the explicit
/// draws in --smoke do not need a key window, a display, or an active session.
@MainActor
final class PresentationGate {
    struct Snapshot {
        var active, hidden, key, minimized, visible, onActiveSpace, unoccluded: Bool

        var canPresent: Bool {
            active && !hidden && key && !minimized && visible && onActiveSpace && unoccluded
        }
    }

    private enum Blocker { case loading, resigning, hiding, minimizing, display, system, session }
    private var blockers: Set<Blocker> = [.loading]
    private var sample: (() -> Snapshot?)?
    private var onChange: ((Bool) -> Void)?
    private var stopped = false
    private(set) var isRunning = false

    private final class Observations {
        var tokens: [(NotificationCenter, NSObjectProtocol)] = []
        deinit { for (center, token) in tokens { center.removeObserver(token) } }
    }
    private var observations: Observations?

    /// Attach before ordering the window or starting asynchronous world loading.
    func observe(_ window: NSWindow, onChange: @escaping (Bool) -> Void) {
        guard !stopped, observations == nil, let app = NSApp else { return }
        // The screens may already be asleep at launch. Afterwards use workspace
        // events, so neither rendering nor suspension needs a polling timer.
        let screens = NSScreen.screens
        if !screens.isEmpty && screens.allSatisfy({ screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return false }
            return CGDisplayIsAsleep(id.uint32Value) != 0
        }) { blockers.insert(.display) }
        observe(window: window, application: app, center: .default,
                workspace: NSWorkspace.shared.notificationCenter, sample: { [weak window] in
            guard let window else { return nil }
            return Snapshot(active: app.isActive, hidden: app.isHidden, key: window.isKeyWindow,
                            minimized: window.isMiniaturized, visible: window.isVisible,
                            onActiveSpace: window.isOnActiveSpace,
                            unoccluded: window.occlusionState.contains(.visible))
        }, onChange: onChange)
    }

    /// Separate centers and a fresh window sample allow CPU-only lifecycle checks.
    func observe(window: AnyObject, application: AnyObject,
                 center: NotificationCenter, workspace: NotificationCenter,
                 sample: @escaping () -> Snapshot?, onChange: @escaping (Bool) -> Void) {
        guard !stopped, observations == nil else { return }
        self.sample = sample
        self.onChange = onChange
        let observers = Observations()
        observations = observers
        func listen(_ source: NotificationCenter, _ sender: AnyObject?, _ names: [Notification.Name]) {
            for name in names {
                let token = source.addObserver(forName: name, object: sender, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.receive(name) }
                }
                observers.tokens.append((source, token))
            }
        }
        listen(center, window, [
            NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
            NSWindow.willMiniaturizeNotification, NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification, NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didChangeScreenNotification, NSWindow.didEnterFullScreenNotification,
            NSWindow.didExitFullScreenNotification, NSWindow.willCloseNotification
        ])
        listen(center, application, [
            NSApplication.willResignActiveNotification, NSApplication.didResignActiveNotification,
            NSApplication.didBecomeActiveNotification, NSApplication.willHideNotification,
            NSApplication.didHideNotification, NSApplication.didUnhideNotification,
            NSApplication.didChangeScreenParametersNotification, NSApplication.willTerminateNotification
        ])
        listen(workspace, nil, [
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.activeSpaceDidChangeNotification
        ])
        refresh()
    }

    func ready() {
        blockers.remove(.loading)
        refresh()
    }

    /// Terminal even if asynchronous installation finishes after the window closes.
    func stop() {
        guard !stopped else { return }
        stopped = true
        observations = nil
        sample = nil
        refresh()
        onChange = nil
    }

    private func receive(_ name: Notification.Name) {
        // A "will" event can precede the property's new value. Latch each cause
        // independently so other notifications during that interval cannot resume us.
        switch name {
        case NSWindow.willCloseNotification, NSApplication.willTerminateNotification: stop(); return
        case NSWindow.willMiniaturizeNotification: blockers.insert(.minimizing)
        case NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification: blockers.remove(.minimizing)
        case NSApplication.willResignActiveNotification: blockers.insert(.resigning)
        case NSApplication.didResignActiveNotification, NSApplication.didBecomeActiveNotification: blockers.remove(.resigning)
        case NSApplication.willHideNotification: blockers.insert(.hiding)
        case NSApplication.didHideNotification, NSApplication.didUnhideNotification: blockers.remove(.hiding)
        case NSWorkspace.screensDidSleepNotification: blockers.insert(.display)
        case NSWorkspace.screensDidWakeNotification: blockers.remove(.display)
        case NSWorkspace.willSleepNotification: blockers.insert(.system)
        case NSWorkspace.didWakeNotification: blockers.remove(.system)
        case NSWorkspace.sessionDidResignActiveNotification: blockers.insert(.session)
        case NSWorkspace.sessionDidBecomeActiveNotification: blockers.remove(.session)
        default: break
        }
        refresh()
    }

    private func refresh() {
        let next = !stopped && blockers.isEmpty && sample?()?.canPresent == true
        guard next != isRunning else { return }
        isRunning = next
        onChange?(next)
    }
}
