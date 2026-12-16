// Opt-in desktop check. From storm-villa:
// swiftc -target arm64-apple-macos14.0 -swift-version 5 -O mac/Sources/PresentationGate.swift \
//   mac/Tools/window-check.swift -o .mac-build/window-check && .mac-build/window-check
// Run `.mac-build/window-check --help` for prerequisites, sampled conditions and
// the exact meaning of each exit code: 0 = verified, 1 = mismatch, 77 = a
// desktop condition was unavailable (partial, not a pass), 2 = bad arguments.
// Needs a foreground desktop session and restores the previously frontmost app
// in finish(). It is opt-in and is NOT part of the default `npm run check`;
// `mac/Tools/gate-check.swift` only exercises the CPU state machine.
// Only the test's own windows are manipulated. No event synthesis or input monitors.
import AppKit
import MetalKit
import QuartzCore

private final class Cover: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@main @MainActor final class WindowCheck: NSObject, NSApplicationDelegate, NSWindowDelegate, MTKViewDelegate {
    private let previous: NSRunningApplication
    private let gate = PresentationGate()
    private var window: NSWindow!
    private var other: NSWindow!
    private var cover: Cover!
    private var view: MTKView?
    private var queue: MTLCommandQueue?
    private var callbacks = 0, submitted = 0, completed = 0, changes = 0
    private var didMinimize = false, didRestore = false
    private var drawingError: String?
    private var failed = false, skipped = false

    private init(previous: NSRunningApplication) { self.previous = previous }

    private static let help = """
    window-check — opt-in real-window check for PresentationGate (desktop session)

    Compile and run from storm-villa:
      swiftc -target arm64-apple-macos14.0 -swift-version 5 -O mac/Sources/PresentationGate.swift \\
        mac/Tools/window-check.swift -o .mac-build/window-check
      .mac-build/window-check

    What it verifies, using only its own windows (no synthetic input or event monitors):
      startup focus, partial cover keeps drawing, full cover stops drawing, uncovered
      resumes, losing key stops, regaining key resumes, minimize/deminiaturize, app
      hide/unhide, and restoring the previously frontmost application.

    Prerequisites:
      - macOS 14+ on Apple silicon with a Metal device (AppKit-only fallback if Metal
        is unavailable; drawing then cannot be checked).
      - A foreground desktop session started from Terminal. Another application must
        be frontmost at launch so window-check can hand focus back. Remote, headless,
        locked or fast-user-switched sessions are not supported.
      - Do not run full-screen apps or let the display sleep during the check.
      - NOT tested: screen/system sleep, session switches, full-game GPU power.

    Sampling: a stopped state must keep the AppKit condition, the gate and the view
    stable for 0.42 s (a sampling window, not a guaranteed occlusion duration); a
    running state uses 0.20 s. AppKit conditions are checked independently of the gate.

    Exit codes:
      0   every sample passed and the previous foreground app was restored
      1   at least one sample failed (gate, view, callback or foreground mismatch)
      77  a desktop condition was unavailable (no previous app, no display, Metal or
          an activation/focus transition was unavailable): partial, not a pass
      2   invalid command line

    This tool is opt-in and is not part of the default `npm run check` / `mac/check.sh`.
    Use `mac/Tools/gate-check.swift` for the always-on CPU state-machine coverage.
    """

    static func main() {
        let options = Array(CommandLine.arguments.dropFirst())
        if options.contains("--help") || options.contains("-h") {
            print(help)
            exit(0)
        }
        guard options.isEmpty else {
            FileHandle.standardError.write(Data(
                ("Unknown argument: " + options.joined(separator: " ") + "\nUsage: window-check [--help]\n").utf8))
            exit(2)
        }
        guard let previous = NSWorkspace.shared.frontmostApplication,
              previous.processIdentifier != getpid() else {
            print("SKIP no previous foreground application to restore")
            exit(77)
        }
        let app = NSApplication.shared
        guard app.activationPolicy() == .regular || app.setActivationPolicy(.regular) else {
            print("SKIP desktop activation unavailable")
            exit(77)
        }
        let test = WindowCheck(previous: previous)
        app.delegate = test
        withExtendedLifetime(test) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            if let screen = NSScreen.main {
                await exercise(screen)
            } else {
                skip("no display")
            }
            await finish()
        }
    }

    private func setup(_ screen: NSScreen) {
        let frame = screen.visibleFrame
        let rect = NSRect(x: frame.minX + 32, y: frame.minY + 36, width: 192, height: 96)
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        other = NSWindow(contentRect: NSRect(x: rect.maxX + 16, y: rect.minY, width: 96, height: 48),
                         styleMask: [.titled], backing: .buffered, defer: false)
        cover = Cover(contentRect: window.frame, styleMask: [.borderless, .nonactivatingPanel],
                      backing: .buffered, defer: false)
        for item: NSWindow in [window, other, cover] {
            item.isReleasedWhenClosed = false
            item.animationBehavior = item === window ? .documentWindow : .none
            item.tabbingMode = .disallowed
            item.ignoresMouseEvents = true
            item.hasShadow = false
            item.isOpaque = true
            item.alphaValue = 1
            item.backgroundColor = NSColor(srgbRed: 0.15, green: 0.25, blue: 0.31, alpha: 1)
        }
        window.title = "岬雨 · 窗口检查"
        window.delegate = self
        // Give AppKit the regular document-window / Dock path, including the
        // same Minimize action used by the game. No synthetic input is posted.
        let bar = NSMenu(), appItem = NSMenuItem(), windowsItem = NSMenuItem()
        bar.addItem(appItem)
        appItem.submenu = NSMenu()
        bar.addItem(windowsItem)
        let menu = NSMenu(title: "窗口")
        windowsItem.submenu = menu
        menu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "")
        NSApp.mainMenu = bar
        NSApp.windowsMenu = menu
        cover.level = .floating
        cover.backgroundColor = NSColor(srgbRed: 0.25, green: 0.37, blue: 0.40, alpha: 1)
        if let device = MTLCreateSystemDefaultDevice(), let commands = device.makeCommandQueue() {
            queue = commands
            let surface = MTKView(frame: NSRect(origin: .zero, size: rect.size), device: device)
            surface.isPaused = true
            surface.enableSetNeedsDisplay = false
            surface.preferredFramesPerSecond = 30
            surface.clearColor = MTLClearColorMake(0.15, 0.25, 0.31, 1)
            surface.delegate = self
            window.contentView = surface
            view = surface
        } else {
            skip("Metal unavailable, checking AppKit state only")
        }
        gate.observe(window) { [weak self] running in
            self?.changes += 1
            self?.view?.isPaused = !running
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        // Count even a late delegate entry rejected by the production draw guard.
        callbacks += 1
        guard gate.isRunning, let pass = view.currentRenderPassDescriptor,
              let target = view.currentDrawable else { return }
        guard let buffer = queue?.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
            drawingError = "no command buffer or encoder"
            return
        }
        encoder.endEncoding()
        buffer.present(target)
        buffer.addCompletedHandler { [weak self] result in
            let error = result.status == .completed ? nil : String(describing: result.error)
            Task { @MainActor in
                self?.completed += 1
                if let error { self?.drawingError = error }
            }
        }
        submitted += 1
        buffer.commit()
    }

    private var exposed: Bool { window.occlusionState.contains(.visible) }
    private var focused: Bool {
        NSApp.isActive && !NSApp.isHidden && window.isKeyWindow && !window.isMiniaturized
            && window.isVisible && window.isOnActiveSpace
    }
    private var state: String {
        "active=\(NSApp.isActive) hidden=\(NSApp.isHidden) key=\(window.isKeyWindow) " +
        "mini=\(window.isMiniaturized) visible=\(window.isVisible) exposed=\(exposed) " +
        "gate=\(gate.isRunning) paused=\(view.map { String($0.isPaused) } ?? "n/a")"
    }
    private func skip(_ message: String) { skipped = true; print("SKIP", message) }
    private func wait(_ seconds: Double, until condition: () -> Bool) async -> Bool {
        let deadline = CACurrentMediaTime() + seconds
        while !condition() {
            if CACurrentMediaTime() >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(16))
        }
        return true
    }

    /// First require the real AppKit condition, independently of the gate. Drain
    /// pre-pause submissions, or warm up with a new completed frame on recovery.
    @discardableResult private func sample(_ name: String, running: Bool, when condition: () -> Bool) async -> Bool {
        guard await wait(2.0, until: condition) else {
            skip("\(name) AppKit condition unavailable \(state)")
            return false
        }
        let prior = submitted
        let ready = await wait(1.4) {
            gate.isRunning == running && (view == nil || (view?.isPaused == !running &&
                (running ? completed > prior : submitted == completed)))
        }
        let start = CACurrentMediaTime()
        let c = callbacks, s = submitted, f = completed, edges = changes
        var stable = ready
        while stable && CACurrentMediaTime() - start < (running ? 0.20 : 0.42) {
            try? await Task.sleep(for: .milliseconds(16))
            stable = condition() && gate.isRunning == running && changes == edges
                && (view == nil || view?.isPaused == !running)
        }
        let elapsed = CACurrentMediaTime() - start
        let progress = running ? (callbacks > c && submitted > s && completed > s)
                               : (callbacks == c && submitted == s && completed == f)
        let ok = stable && drawingError == nil && (view == nil || progress)
        let metrics = view == nil ? "Metal=n/a" :
            "draw=\(callbacks-c) submit=\(submitted-s) complete=\(completed-f)"
        print(ok ? "PASS" : "FAIL", name, String(format: "%.3fs", elapsed), metrics, state, drawingError ?? "")
        failed = failed || !ok
        return ok
    }

    private func live(_ name: String) async -> Bool {
        await sample(name, running: true) { focused && exposed }
    }
    private var foregroundIsExpected: Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        return front.processIdentifier == getpid() || front.processIdentifier == previous.processIdentifier
    }

    func windowWillMiniaturize(_ notification: Notification) { print("EVENT will-minimize") }
    func windowDidMiniaturize(_ notification: Notification) {
        didMinimize = true
        print("EVENT did-minimize", state)
    }
    func windowDidDeminiaturize(_ notification: Notification) {
        didRestore = true
        print("EVENT did-restore", state)
    }

    // Unhiding, activating our app, and making its test window key are three
    // distinct operations. Never ask for activation over an unrelated app.
    private func recover(_ label: String) async -> Bool {
        guard foregroundIsExpected else { skip("\(label) foreground changed"); return false }
        if !NSApp.isActive {
            NSApp.activate()
            if !(await wait(0.5, until: { NSApp.isActive })), previous.isActive && foregroundIsExpected {
                let accepted = NSRunningApplication.current.activate(from: previous)
                print("EVENT own-activation requested=\(accepted)")
            }
        }
        guard await wait(1.5, until: { NSApp.isActive }), foregroundIsExpected else {
            skip("\(label) desktop did not grant activation \(state)")
            return false
        }
        window.makeKeyAndOrderFront(nil)
        return await live(label)
    }

    private func checkMinimize() async -> Bool {
        // Keep an eligible peer visible so our application can stay active
        // while the Dock takes the primary window.
        other.order(.below, relativeTo: window.windowNumber)
        defer { other.orderOut(nil) }
        let button = window.standardWindowButton(.miniaturizeButton)
        let enabled = button?.isEnabled == true && button?.isHidden == false
        print("EVENT minimize-button enabled=\(enabled) main=\(window.isMainWindow)")
        if enabled { window.performMiniaturize(nil) }
        else { window.miniaturize(nil) }
        let measured = await sample("minimized", running: false) {
            didMinimize && window.isMiniaturized
        }
        guard foregroundIsExpected else { skip("foreground changed during minimize"); return false }
        if window.isMiniaturized { window.deminiaturize(nil) }
        if measured, await wait(2, until: { didRestore && !window.isMiniaturized }) {
            return await recover("deminiaturized")
        }
        // A failed Dock transition can leave a visible non-key window. Getting
        // focus back in that case is not evidence of a deminiaturization.
        skip("deminiaturized no verified Dock round trip didMinimize=\(didMinimize) didRestore=\(didRestore)")
        return await recover("pre-hide")
    }

    private func exercise(_ screen: NSScreen) async {
        setup(screen)
        guard foregroundIsExpected else { skip("foreground changed before startup"); return }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        gate.ready()
        guard await recover("startup") else { return }

        cover.setFrame(window.frame.offsetBy(dx: window.frame.width / 2, dy: 0), display: true)
        cover.orderFront(nil)
        await sample("partial-cover", running: true) {
            focused && exposed && cover.isVisible && cover.frame.intersects(window.frame)
        }
        cover.setFrame(window.frame, display: true)
        await sample("full-cover", running: false) {
            focused && !exposed && cover.isVisible && cover.frame == window.frame
        }
        cover.orderOut(nil)
        guard await live("uncovered") else { return }

        other.makeKeyAndOrderFront(nil)
        await sample("not-key", running: false) {
            NSApp.isActive && other.isKeyWindow && !window.isKeyWindow && window.isVisible && exposed
        }
        other.orderOut(nil)
        guard NSApp.isActive else { skip("foreground changed during focus test"); return }
        window.makeKey()
        guard await live("key-again") else { return }

        guard await checkMinimize() else { return }

        NSApp.hide(nil)
        let hidden = await sample("hidden", running: false) { NSApp.isHidden && !NSApp.isActive }
        guard foregroundIsExpected else { skip("another app became active while hidden"); return }
        NSApp.unhideWithoutActivation()
        guard hidden, await wait(1.5, until: { !NSApp.isHidden && window.isVisible }) else {
            skip("unhidden no verified visibility transition \(state)")
            return
        }
        if !NSApp.isActive {
            await sample("unhidden-inactive", running: false) {
                !NSApp.isActive && !NSApp.isHidden && window.isVisible
            }
        }
        _ = await recover("unhidden")
    }

    private func finish() async {
        cover?.close()
        other?.close()
        window?.close()
        gate.stop()
        if foregroundIsExpected && !previous.isTerminated {
            if !previous.isActive {
                NSApp.yieldActivation(to: previous)
                _ = previous.activate(from: .current)
            }
            if await wait(1.5, until: { previous.isActive }) {
                print("PASS foreground-restored")
            } else {
                skip("previous app did not activate")
            }
        } else {
            skip("previous app unavailable or foreground changed, leaving focus alone")
        }
        print("UNTESTED screen sleep, system sleep, session switches, full game GPU power")
        exit(failed ? 1 : (skipped ? 77 : 0))
    }
}
