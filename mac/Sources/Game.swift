import AppKit
import MetalKit
import QuartzCore
import simd

// Interactive frame accounting for the real game window. The lightweight
// counters always run (draw callbacks, submissions, presentations, zero
// timestamps, missed frames, longest stutter). A token-indexed ring keeps
// per-frame records for slow-frame attribution; CSV/JSON files and the
// slowest 1% attribution summary are produced only when CAPE_FRAME_STATS is
// enabled (never in --smoke). Presentation times come from
// CAMetalDrawable.addPresentedHandler and update the same ring from the
// callback thread under a lock; no drawable or command buffer is retained.
// Renderer's typed failure carries the authoritative category; keep the
// conformance in the interactive target so Adjustments.swift compiles both
// with and without Renderer (tools compile it without Metal).
extension RenderFailure:RenderCauseProviding {
    var failureCause:FailureCopy.Cause {
        switch kind {
        case .memory: return .memory
        case .pipeline: return .shader
        case .gpuFatal,.resource: return .render
        }
    }
}
final class FrameStats {
    struct HudWindow {
        var drawCallbacks = 0
        var submitted = 0
        var presented = 0
        var zeroTime = 0
        var intervals = 0
        var intervalSeconds = 0.0
        var missed = 0
        var maxIntervalMs = 0.0
        var fps: Double { intervals > 0 && intervalSeconds > 0 ? Double(intervals)/intervalSeconds : 0 }
    }
    private enum Status: String { case pending, presented, zeroTime }
    private struct Record {
        var token = -1
        var epoch = 0
        var drawIndex = 0
        var drawStart = 0.0
        var drawCallMs = 0.0
        var preRenderMs = 0.0
        var acquireMs = 0.0
        var engineCallMs = 0.0
        var callGapMs = 0.0
        var pendingWaitMs = 0.0
        var encodeMs = 0.0
        var submitTime = 0.0
        var gpuStart = 0.0
        var gpuEnd = 0.0
        var gpuDone = false
        var gpuFailed = false
        var presentedTime = 0.0
        var deliveredTime = 0.0
        var status = Status.pending
        var intervalMs = -1.0
        var missed = 0
    }
    private struct DrawContext {
        let drawIndex: Int
        let drawStart: Double
        let preRenderMs: Double
        let acquireMs: Double
        let callGapMs: Double
    }
    private struct Totals {
        var drawCallbacks = 0
        var submitted = 0
        var validPresented = 0
        var zeroTimestamps = 0
        var pausedHolds = 0
        var noDrawables = 0
        var gpuErrors = 0
        var stalePresentations = 0
        var nonMonotonic = 0
        var epochResets = 0
        var longGaps = 0
        // Renderer diagnostics from the last submitted live frame.
        var roomCacheMode = "off"
        var roomCacheBytes = 0
        var roomCacheFailures = 0
        var roomCacheDegraded = false
        var roomCacheBudgetLimited = false
        var targetBytes = 0
        var retiredBytes = 0
        var gpuRecoveries = 0
        var rendererInFlight = 0
    }
    private struct Snapshot {
        let records: [Record]
        let totals: Totals
        let epochs: Int
        let firstSubmit: Double
        let lastSubmit: Double
        let surface: [Int]
        let started: Date
        let now: Double
    }
    private struct Row {
        let record: Record
        let status: String
        let mainOtherMs: Double
        let gpuMs: Double
        let queueMs: Double
        let postGpuMs: Double
        let deliveryMs: Double
        let presentLatencyMs: Double
        let unaccountedMs: Double
        let cpuBlockMs: Double
        let dominant: String
    }

    private let targetHz = 60.0
    private let gapBreakSeconds = 1.0
    private let missingGraceSeconds = 0.5
    private let capacity: Int
    private let detailed: Bool
    private let outputDir: URL?
    private let build: String
    private let gpuName: String
    private let started = Date()
    private let lock = NSLock()
    private let writeQueue = DispatchQueue(label: "studio.caperain.frame-stats", qos: .utility)
    private var ring: [Record]
    private var currentEpoch = 0
    private var pendingDraw: DrawContext?
    private var lastCallbackEnd = 0.0
    private var lastSurface = [0, 0, 0, 0]
    private var drawCallbacks = 0
    private var submitted = 0
    private var validPresented = 0
    private var zeroTimestamps = 0
    private var pausedHolds = 0
    private var noDrawables = 0
    private var gpuErrors = 0
    private var stalePresentations = 0
    private var nonMonotonic = 0
    private var epochResets = 0
    private var longGaps = 0
    private var lastPresentedTime = 0.0
    private var lastPresentedToken = -1
    private var firstSubmit = 0.0
    private var lastSubmit = 0.0
    private var lastFlush = 0.0
    private var didFinalFlush = false
    private var hudDraw = 0
    private var hudSubmitted = 0
    private var hudPresented = 0
    private var hudZero = 0
    private var hudIntervals = 0
    private var hudIntervalSeconds = 0.0
    private var hudMissed = 0
    private var hudMaxIntervalMs = 0.0
    private var hudLastPresented = 0.0
    private var hudLastToken = -1
    // Latest Renderer diagnostics (cache mode/bytes, retired buffers, recovery count).
    private var roomCacheMode = "off"
    private var roomCacheBytes = 0
    private var roomCacheFailures = 0
    private var roomCacheDegraded = false
    private var roomCacheBudgetLimited = false
    private var targetBytes = 0
    private var retiredBytes = 0
    private var gpuRecoveries = 0
    private var rendererInFlight = 0

    init(build: String, gpu: String, smoke: Bool) {
        self.build = build
        self.gpuName = gpu
        let env = ProcessInfo.processInfo.environment
        let raw = (env["CAPE_FRAME_STATS"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let off = ["", "0", "false", "no", "off"].contains(raw.lowercased())
        let on = !smoke && !off
        let cap = on ? 65536 : 8192
        self.detailed = on
        self.capacity = cap
        self.ring = Array(repeating: Record(), count: cap)
        if on {
            var directory = env["CAPE_FRAME_STATS_DIR"].flatMap { $0.isEmpty ? nil : $0 }
            if directory == nil, raw.contains("/") { directory = raw }
            if let directory, !directory.isEmpty {
                self.outputDir = URL(fileURLWithPath: directory, isDirectory: true).standardizedFileURL
            } else {
                let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true))
                    ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyyMMdd-HHmmss"
                let safe = build.replacingOccurrences(of: "/", with: "-")
                let pid = String(ProcessInfo.processInfo.processIdentifier)
                self.outputDir = base.appendingPathComponent("岬雨/FrameStats", isDirectory: true)
                    .appendingPathComponent(safe + "-" + formatter.string(from: Date()) + "-" + pid, isDirectory: true)
            }
        } else {
            self.outputDir = nil
        }
        if on { lastFlush = CACurrentMediaTime() }
    }

    // MARK: Main-thread hooks

    func drawCallback() {
        lock.lock(); defer { lock.unlock() }
        drawCallbacks += 1
        hudDraw += 1
    }

    func beginDraw(callbackStart: Double, preRenderMs: Double, acquireMs: Double,
                   surfaceWidth: Int, surfaceHeight: Int, sourceWidth: Int, sourceHeight: Int) {
        lock.lock(); defer { lock.unlock() }
        let gap = lastCallbackEnd > 0 ? max(0, callbackStart - lastCallbackEnd) * 1000 : 0
        pendingDraw = DrawContext(drawIndex: drawCallbacks, drawStart: callbackStart,
                                  preRenderMs: max(0, preRenderMs), acquireMs: max(0, acquireMs), callGapMs: gap)
        lastSurface = [surfaceWidth, surfaceHeight, sourceWidth, sourceHeight]
    }

    func finishDraw(token: Int, engineCallMs: Double, drawCallMs: Double, callbackStart: Double) {
        lock.lock(); defer { lock.unlock() }
        lastCallbackEnd = callbackStart + max(0, drawCallMs) / 1000
        let slot = token % capacity
        if ring[slot].token == token {
            ring[slot].engineCallMs = max(0, engineCallMs)
            ring[slot].drawCallMs = max(0, drawCallMs)
        }
    }

    func abandonDraw() {
        lock.lock(); defer { lock.unlock() }
        pendingDraw = nil
        lastCallbackEnd = 0
    }

    // Pausing redraws, changing focus, taking a photo or losing a drawable
    // starts a new epoch; stale presentation callbacks from the old epoch are
    // counted but never bridged into the next interval.
    private func resetChainLocked() {
        currentEpoch += 1
        epochResets += 1
        lastPresentedTime = 0
        lastPresentedToken = -1
        hudLastPresented = 0
        hudLastToken = -1
        hudDraw = 0; hudSubmitted = 0; hudPresented = 0; hudZero = 0
        hudIntervals = 0; hudIntervalSeconds = 0; hudMissed = 0; hudMaxIntervalMs = 0
        pendingDraw = nil
        lastCallbackEnd = 0
    }
    func markGap() {
        lock.lock(); defer { lock.unlock() }
        resetChainLocked()
    }
    func notePausedHold() {
        lock.lock(); defer { lock.unlock() }
        pausedHolds += 1
        resetChainLocked()
    }
    func noteNoDrawable() {
        lock.lock(); defer { lock.unlock() }
        noDrawables += 1
        resetChainLocked()
    }

    // MARK: Presentation callback (any thread)

    func record(_ event: FrameEvent) {
        lock.lock(); defer { lock.unlock() }
        let slot = event.token % capacity
        switch event.phase {
        case .submitted:
            // Photo and diagnostic draws share the renderer but are not part of
            // the interactive presentation chain.
            guard let context = pendingDraw else { return }
            pendingDraw = nil
            // Allocation/cache state accompanies every submitted live frame; it
            // is recorded even if the frame is later superseded.
            if let d = event.diagnostics {
                roomCacheMode = d.roomCache.mode
                roomCacheBytes = d.roomCache.bytes
                roomCacheFailures = d.roomCache.failures
                roomCacheDegraded = d.roomCache.degraded
                roomCacheBudgetLimited = d.roomCache.budgetLimited
                targetBytes = d.targetBytes
                retiredBytes = d.retiredBytes
                gpuRecoveries = d.gpuRecoveries
                rendererInFlight = d.inFlight
            }
            var record = Record()
            record.token = event.token
            record.epoch = currentEpoch
            record.drawIndex = context.drawIndex
            record.drawStart = context.drawStart
            record.preRenderMs = context.preRenderMs
            record.acquireMs = context.acquireMs
            record.callGapMs = context.callGapMs
            record.pendingWaitMs = max(0, event.pendingWaitMs)
            record.encodeMs = max(0, event.encodeMs)
            record.submitTime = event.submitTime
            ring[slot] = record
            submitted += 1
            hudSubmitted += 1
            if firstSubmit == 0 { firstSubmit = event.submitTime }
            lastSubmit = event.submitTime
        case .completed:
            guard ring[slot].token == event.token else { return }
            ring[slot].gpuStart = event.gpuStart
            ring[slot].gpuEnd = event.gpuEnd
            ring[slot].gpuDone = true
            if event.failed && !ring[slot].gpuFailed { gpuErrors += 1 }
            ring[slot].gpuFailed = event.failed
        case .presented:
            guard ring[slot].token == event.token, ring[slot].status == .pending else { return }
            ring[slot].deliveredTime = event.deliveredTime
            if event.presentedTime > 0 {
                ring[slot].presentedTime = event.presentedTime
                ring[slot].status = .presented
                validPresented += 1
                acceptPresentationLocked(slot: slot, token: event.token)
            } else {
                ring[slot].status = .zeroTime
                zeroTimestamps += 1
                if ring[slot].epoch == currentEpoch { hudZero += 1 }
            }
        }
    }

    private func acceptPresentationLocked(slot: Int, token: Int) {
        let time = ring[slot].presentedTime
        let epoch = ring[slot].epoch
        guard epoch == currentEpoch else {
            stalePresentations += 1
            return
        }
        hudPresented += 1
        if hudLastToken >= 0, time > hudLastPresented {
            let delta = time - hudLastPresented
            if delta <= gapBreakSeconds {
                let missed = max(0, Int((delta * targetHz).rounded()) - 1)
                hudIntervals += 1
                hudIntervalSeconds += delta
                hudMissed += missed
                hudMaxIntervalMs = max(hudMaxIntervalMs, delta * 1000)
            }
        }
        hudLastPresented = time
        hudLastToken = token
        if lastPresentedToken >= 0 {
            let delta = time - lastPresentedTime
            if delta > 0 {
                ring[slot].intervalMs = delta * 1000
                if delta <= gapBreakSeconds {
                    ring[slot].missed = max(0, Int((delta * targetHz).rounded()) - 1)
                } else {
                    longGaps += 1
                }
            } else {
                nonMonotonic += 1
            }
        }
        lastPresentedTime = time
        lastPresentedToken = token
    }

    // MARK: HUD window (presentation based)

    func resetHudWindow() {
        lock.lock(); defer { lock.unlock() }
        hudDraw = 0; hudSubmitted = 0; hudPresented = 0; hudZero = 0
        hudIntervals = 0; hudIntervalSeconds = 0; hudMissed = 0; hudMaxIntervalMs = 0
        hudLastPresented = 0; hudLastToken = -1
    }
    func hudSnapshot() -> HudWindow {
        lock.lock(); defer { lock.unlock() }
        var window = HudWindow()
        window.drawCallbacks = hudDraw
        window.submitted = hudSubmitted
        window.presented = hudPresented
        window.zeroTime = hudZero
        window.intervals = hudIntervals
        window.intervalSeconds = hudIntervalSeconds
        window.missed = hudMissed
        window.maxIntervalMs = hudMaxIntervalMs
        hudDraw = 0; hudSubmitted = 0; hudPresented = 0; hudZero = 0
        hudIntervals = 0; hudIntervalSeconds = 0; hudMissed = 0; hudMaxIntervalMs = 0
        return window
    }

    // MARK: Output

    func periodicFlushIfNeeded(now: Double) {
        guard detailed else { return }
        lock.lock()
        let due = !didFinalFlush && (lastFlush == 0 || now - lastFlush >= 10)
        if due { lastFlush = now }
        lock.unlock()
        guard due else { return }
        writeQueue.async { [weak self] in self?.flushNow(final: false) }
    }

    func finish() {
        guard detailed else { return }
        lock.lock()
        if didFinalFlush { lock.unlock(); return }
        didFinalFlush = true
        lock.unlock()
        writeQueue.sync { self.flushNow(final: true) }
    }

    private func snapshotLocked(now: Double) -> Snapshot {
        let records = ring.filter { $0.token >= 0 }.sorted { $0.token < $1.token }
        var totals = Totals()
        totals.drawCallbacks = drawCallbacks
        totals.submitted = submitted
        totals.validPresented = validPresented
        totals.zeroTimestamps = zeroTimestamps
        totals.pausedHolds = pausedHolds
        totals.noDrawables = noDrawables
        totals.gpuErrors = gpuErrors
        totals.stalePresentations = stalePresentations
        totals.nonMonotonic = nonMonotonic
        totals.epochResets = epochResets
        totals.longGaps = longGaps
        totals.roomCacheMode = roomCacheMode
        totals.roomCacheBytes = roomCacheBytes
        totals.roomCacheFailures = roomCacheFailures
        totals.roomCacheDegraded = roomCacheDegraded
        totals.roomCacheBudgetLimited = roomCacheBudgetLimited
        totals.targetBytes = targetBytes
        totals.retiredBytes = retiredBytes
        totals.gpuRecoveries = gpuRecoveries
        totals.rendererInFlight = rendererInFlight
        return Snapshot(records: records, totals: totals, epochs: currentEpoch + 1,
                        firstSubmit: firstSubmit, lastSubmit: lastSubmit, surface: lastSurface,
                        started: started, now: now)
    }

    private func makeRow(_ record: Record, now: Double) -> Row {
        let gpuMs = record.gpuDone && record.gpuEnd > record.gpuStart ? (record.gpuEnd - record.gpuStart) * 1000 : 0
        let hasSubmit = record.submitTime > 0
        let hasPresent = record.status == .presented && record.presentedTime > 0
        let queueMs = record.gpuDone && hasSubmit ? (record.gpuStart - record.submitTime) * 1000 : 0
        let postGpuMs = hasPresent && record.gpuDone ? (record.presentedTime - record.gpuEnd) * 1000 : 0
        let presentLatencyMs = hasPresent && hasSubmit ? (record.presentedTime - record.submitTime) * 1000 : -1
        let deliveryMs = hasPresent && hasSubmit && record.deliveredTime > 0 ? (record.deliveredTime - record.submitTime) * 1000 : -1
        let mainOtherMs = max(0, record.drawCallMs - record.engineCallMs - record.acquireMs)
        let cpuBlockMs = mainOtherMs + max(0, record.encodeMs)
        let frameMs = record.intervalMs > 0 ? record.intervalMs : 0
        let accounted = cpuBlockMs + max(0, record.acquireMs) + max(0, record.pendingWaitMs)
            + max(0, queueMs) + max(0, gpuMs) + max(0, postGpuMs)
        let unaccountedMs = frameMs > 0 ? max(0, frameMs - accounted) : 0
        let dominant = frameMs > 0
            ? FrameStats.dominant(cpuBlock: cpuBlockMs, drawableWait: max(0, record.acquireMs),
                                  inflightWait: max(0, record.pendingWaitMs), gpu: max(0, gpuMs),
                                  presentationWait: max(0, postGpuMs), gpuQueue: max(0, queueMs),
                                  scheduling: unaccountedMs, frameMs: frameMs)
            : "n/a"
        let status: String
        if record.status == .presented { status = "presented" }
        else if record.status == .zeroTime { status = "zeroTime" }
        else if record.gpuFailed { status = "gpuError" }
        else if record.gpuDone && now - record.gpuEnd > missingGraceSeconds { status = "missingPresentation" }
        else { status = "inFlight" }
        return Row(record: record, status: status, mainOtherMs: mainOtherMs, gpuMs: gpuMs,
                   queueMs: queueMs, postGpuMs: postGpuMs, deliveryMs: deliveryMs,
                   presentLatencyMs: presentLatencyMs, unaccountedMs: unaccountedMs,
                   cpuBlockMs: cpuBlockMs, dominant: dominant)
    }

    private static func dominant(cpuBlock: Double, drawableWait: Double, inflightWait: Double,
                                 gpu: Double, presentationWait: Double, gpuQueue: Double,
                                 scheduling: Double, frameMs: Double) -> String {
        let items: [(String, Double)] = [
            ("cpuBlock", cpuBlock), ("drawableWait", drawableWait), ("inflightWait", inflightWait),
            ("gpuSaturated", gpu), ("presentationWait", presentationWait), ("gpuQueue", gpuQueue),
            ("scheduling", scheduling),
        ]
        var best = items[0]
        for item in items.dropFirst() where item.1 > best.1 { best = item }
        if best.1 < 0.05 || best.1 < frameMs * 0.08 { return "distributed" }
        return best.0
    }

    private func rounded(_ value: Double, _ digits: Int = 3) -> Double {
        guard value.isFinite else { return 0 }
        let scale = pow(10.0, Double(digits))
        return (value * scale).rounded() / scale
    }
    private func finite(_ value: Double) -> Any {
        value.isFinite ? value : NSNull()
    }

    private func distribution(_ values: [Double]) -> [String: Any] {
        let v = values.filter { $0.isFinite }.sorted()
        guard let first = v.first, let last = v.last else { return ["n": 0] }
        func q(_ p: Int) -> Double { v[(v.count * p - 1) / 100] }
        let mean = v.reduce(0, +) / Double(v.count)
        return ["n": v.count, "min": rounded(first), "mean": rounded(mean), "p50": rounded(q(50)),
                "p95": rounded(q(95)), "p99": rounded(q(99)), "max": rounded(last)]
    }

    private static let csvHeader = "token,epoch,status,draw_index,interval_ms,missed,dominant,draw_start,draw_call_ms,pre_render_ms,main_other_ms,acquire_ms,pending_wait_ms,encode_ms,engine_call_ms,call_gap_ms,submit_time,gpu_start,gpu_end,gpu_ms,gpu_queue_ms,presented_time,present_delivery_ms,present_latency_ms,post_gpu_ms,unaccounted_ms,cpu_block_ms"

    private func csv(_ row: Row, rank: Int? = nil) -> String {
        let r = row.record
        func f(_ value: Double, _ digits: Int = 3) -> String {
            guard value.isFinite else { return "0" }
            return String(format: "%.\(digits)f", value)
        }
        let fields: [String] = [
            String(r.token), String(r.epoch), row.status, String(r.drawIndex),
            f(r.intervalMs), String(r.missed), row.dominant,
            f(r.drawStart, 6), f(r.drawCallMs), f(r.preRenderMs), f(row.mainOtherMs),
            f(r.acquireMs), f(r.pendingWaitMs), f(r.encodeMs), f(r.engineCallMs),
            f(r.callGapMs), f(r.submitTime, 6), f(r.gpuStart, 6), f(r.gpuEnd, 6),
            f(row.gpuMs), f(row.queueMs), f(r.presentedTime, 6), f(row.deliveryMs),
            f(row.presentLatencyMs), f(row.postGpuMs), f(row.unaccountedMs), f(row.cpuBlockMs),
        ]
        if let rank { return String(rank) + "," + fields.joined(separator: ",") }
        return fields.joined(separator: ",")
    }

    private func rowJSON(_ row: Row, rank: Int? = nil) -> [String: Any] {
        let r = row.record
        var d: [String: Any] = [
            "token": r.token, "epoch": r.epoch, "status": row.status, "drawIndex": r.drawIndex,
            "drawStart": finite(r.drawStart), "intervalMs": finite(r.intervalMs), "missed": r.missed,
            "dominant": row.dominant,
            "drawCallMs": finite(r.drawCallMs), "preRenderMs": finite(r.preRenderMs),
            "mainOtherMs": finite(row.mainOtherMs), "acquireMs": finite(r.acquireMs),
            "pendingWaitMs": finite(r.pendingWaitMs), "encodeMs": finite(r.encodeMs),
            "engineCallMs": finite(r.engineCallMs), "callGapMs": finite(r.callGapMs),
            "submitTime": finite(r.submitTime), "gpuStart": finite(r.gpuStart), "gpuEnd": finite(r.gpuEnd),
            "gpuMs": finite(row.gpuMs), "gpuQueueMs": finite(row.queueMs),
            "presentedTime": finite(r.presentedTime), "presentDeliveryMs": finite(row.deliveryMs),
            "presentLatencyMs": finite(row.presentLatencyMs), "postGpuMs": finite(row.postGpuMs),
            "unaccountedMs": finite(row.unaccountedMs), "cpuBlockMs": finite(row.cpuBlockMs),
            "timeline": [
                "callbackToAcquireMs": finite(max(0, r.preRenderMs)),
                "drawableWaitMs": finite(max(0, r.acquireMs)),
                "inflightWaitMs": finite(max(0, r.pendingWaitMs)),
                "encodeMs": finite(max(0, r.encodeMs)),
                "submitToGpuStartMs": finite(max(0, row.queueMs)),
                "gpuExecutionMs": finite(max(0, row.gpuMs)),
                "gpuEndToPresentedMs": finite(max(0, row.postGpuMs)),
                "unaccountedMs": finite(row.unaccountedMs),
            ],
        ]
        if let rank { d["rank"] = rank }
        return d
    }

    private func summarize(_ snap: Snapshot, rows: [Row]) -> (summary: [String: Any], slowest: [Row]) {
        let intervalRows = rows.filter { $0.status == "presented" && $0.record.intervalMs > 0 }
        let intervals = intervalRows.map { $0.record.intervalMs }.sorted()
        let n = intervals.count
        let sum = intervals.reduce(0, +)
        let fps: Any = n > 0 && sum > 0 ? finite(1000.0 * Double(n) / sum) : NSNull()
        let k = n > 0 ? max(1, (n + 99) / 100) : 0
        let slowest = k > 0 ? Array(intervalRows.sorted { $0.record.intervalMs > $1.record.intervalMs }.prefix(k)) : []
        let slowSum = slowest.reduce(0.0) { $0 + $1.record.intervalMs }
        let onePercentLow: Any = n >= 100 && slowSum > 0 ? finite(1000.0 * Double(k) / slowSum) : NSNull()
        let missedFrames = intervalRows.reduce(0) { $0 + $1.record.missed }
        var run: [Row] = []
        var bestRun: [Row] = []
        func closeRun() {
            guard !run.isEmpty else { return }
            let duration = run.reduce(0.0) { $0 + $1.record.intervalMs }
            let best = bestRun.reduce(0.0) { $0 + $1.record.intervalMs }
            if duration > best { bestRun = run }
            run.removeAll(keepingCapacity: true)
        }
        for row in intervalRows {
            if row.record.missed > 0 {
                if let last = run.last, last.record.epoch != row.record.epoch { closeRun() }
                run.append(row)
            } else {
                closeRun()
            }
        }
        closeRun()
        var longest: [String: Any] = [
            "frames": 0, "missedFrames": 0, "durationMs": 0.0,
            "startToken": NSNull(), "endToken": NSNull(),
        ]
        if let first = bestRun.first, let last = bestRun.last {
            longest["frames"] = bestRun.count
            longest["missedFrames"] = bestRun.reduce(0) { $0 + $1.record.missed }
            longest["durationMs"] = finite(rounded(bestRun.reduce(0.0) { $0 + $1.record.intervalMs }))
            longest["startToken"] = first.record.token
            longest["endToken"] = last.record.token
        }
        let missing = rows.filter { $0.status == "missingPresentation" }.count
        let inFlight = rows.filter { $0.status == "inFlight" }.count
        let ringValid = rows.filter { $0.record.status == .presented }.count
        let ringZero = rows.filter { $0.record.status == .zeroTime }.count
        let counts: [String: Any] = [
            "drawCallbacks": snap.totals.drawCallbacks,
            "submitted": snap.totals.submitted,
            "validPresented": snap.totals.validPresented,
            "zeroTimestamps": snap.totals.zeroTimestamps,
            "missingPresentations": missing,
            "gpuErrors": snap.totals.gpuErrors,
            "gpuRecoveries": snap.totals.gpuRecoveries,
            "roomCacheFailures": snap.totals.roomCacheFailures,
            "targetBytes": snap.totals.targetBytes,
            "retiredBytes": snap.totals.retiredBytes,
            "pausedHolds": snap.totals.pausedHolds,
            "noDrawables": snap.totals.noDrawables,
            "inFlight": inFlight,
            "stalePresentations": snap.totals.stalePresentations,
            "nonMonotonicPresentations": snap.totals.nonMonotonic,
            "longGaps": snap.totals.longGaps,
            "epochResets": snap.totals.epochResets,
            "ringRecords": rows.count,
            "ringCapacity": capacity,
            "ringPresented": ringValid,
            "ringZeroTimestamps": ringZero,
            "ringValidIntervals": n,
        ]
        var dominantCounts = [String: Int]()
        for row in slowest { dominantCounts[row.dominant, default: 0] += 1 }
        func mean(_ value: (Row) -> Double) -> Double {
            guard !slowest.isEmpty else { return 0 }
            return rounded(slowest.reduce(0.0) { $0 + value($1) } / Double(slowest.count))
        }
        let components: [String: Any] = [
            "intervalMs": mean { $0.record.intervalMs },
            "missed": mean { Double($0.record.missed) },
            "cpuBlockMs": mean { $0.cpuBlockMs },
            "drawableWaitMs": mean { max(0, $0.record.acquireMs) },
            "inflightWaitMs": mean { max(0, $0.record.pendingWaitMs) },
            "encodeMs": mean { max(0, $0.record.encodeMs) },
            "gpuMs": mean { $0.gpuMs },
            "gpuQueueMs": mean { $0.queueMs },
            "presentationWaitMs": mean { $0.postGpuMs },
            "unaccountedMs": mean { $0.unaccountedMs },
            "presentLatencyMs": mean { $0.presentLatencyMs },
        ]
        let attribution: [String: Any] = [
            "frames": slowest.count,
            "dominantCounts": dominantCounts,
            "meanComponentsMs": components,
            "note": "dominant is the largest measured component of each slow frame's presentation interval; unaccounted is the interval minus measured phases (call gap, commit and presentation scheduling).",
        ]
        let slowestJSON = slowest.enumerated().map { rowJSON($1, rank: $0 + 1) }
        let method: [String] = [
            "drawCallbacks counts every MTKView draw callback that passed the active-window guard, including paused-hold and no-drawable callbacks.",
            "submitted counts committed command buffers; validPresented counts presentedTime > 0; zeroTimestamps counts presentedTime == 0; missingPresentations counts GPU-completed frames whose presentation handler had not fired after 0.5 s.",
            "fps is the count of valid presentation intervals divided by their summed duration; intervals only chain inside one epoch. Pausing redraws, photo capture, drawable loss, focus loss and gaps over 1 s reset the chain and are not reported as missed frames. Zero timestamps are counted separately; as in present-check, the next valid presentation interval still spans them.",
            "missedFrames is the sum over intervals of max(0, round(interval * 60) - 1); longestStutter is the longest consecutive run of such intervals.",
            "Per-frame phases: drawCallMs and engineCallMs are main-thread walls; mainOtherMs = drawCallMs - engineCallMs - acquireMs; encodeMs runs from just before pending.wait() to just before commit and excludes the in-flight wait; gpuMs = gpuEnd - gpuStart; gpuQueueMs = gpuStart - submitTime; postGpuMs = presentedTime - gpuEnd; unaccountedMs = intervalMs - measured phases.",
            "dominant picks the largest of cpuBlockMs (mainOther + encode), acquireMs, pendingWaitMs, gpuMs, postGpuMs, gpuQueueMs and unaccountedMs; it is a heuristic attribution from host timings, not a GPU trace.",
            "Ring records keep the newest frames only (capacity 65536 detailed / 8192 lightweight). Percentiles, 1% Low and slowest frames use ring records; global counters cover the entire process. At 60 Hz, 8192 records cover about 136 s.",
        ]
        var summary: [String: Any] = [
            "schema": 1,
            "build": build,
            "gpu": gpuName,
            "targetHz": targetHz,
            "startedAt": ISO8601DateFormatter().string(from: snap.started),
            "finishedAt": ISO8601DateFormatter().string(from: Date()),
            "outputDirectory": outputDir?.path ?? "",
            "window": ["drawableWidth": snap.surface[0], "drawableHeight": snap.surface[1],
                       "sourceWidth": snap.surface[2], "sourceHeight": snap.surface[3]],
            "counts": counts,
            "roomCache": [
                "mode": snap.totals.roomCacheMode,
                "bytes": snap.totals.roomCacheBytes,
                "failures": snap.totals.roomCacheFailures,
                "degraded": snap.totals.roomCacheDegraded,
                "budgetLimited": snap.totals.roomCacheBudgetLimited,
            ],
            "rendererInFlight": snap.totals.rendererInFlight,
            "epochs": snap.epochs,
            "firstSubmit": finite(snap.firstSubmit),
            "lastSubmit": finite(snap.lastSubmit),
            "spanSeconds": finite(rounded(max(0, snap.lastSubmit - snap.firstSubmit))),
            "fps": fps,
            "presentationIntervalMs": distribution(intervals),
            "onePercentLowFps": onePercentLow,
            "slowestFrames": k,
            "missedFrames": missedFrames,
            "longestStutter": longest,
            "slowestOnePercent": slowestJSON,
            "attribution": attribution,
            "method": method,
        ]
        // `final` is set by flushNow once all in-flight callbacks had their grace period.
        summary["final"] = false
        return (summary, slowest)
    }

    private func flushNow(final: Bool) {
        let now = CACurrentMediaTime()
        lock.lock()
        let snap = snapshotLocked(now: now)
        lock.unlock()
        let rows = snap.records.map { makeRow($0, now: now) }
        var (summary, slowest) = summarize(snap, rows: rows)
        summary["final"] = final
        guard let outputDir else { return }
        do {
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: summary,
                                                   options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: outputDir.appendingPathComponent("summary.json"), options: .atomic)
            if final {
                var frames = FrameStats.csvHeader + "\n"
                for row in rows { frames += csv(row) + "\n" }
                try frames.write(to: outputDir.appendingPathComponent("frames.csv"), atomically: true, encoding: .utf8)
                var slow = "rank," + FrameStats.csvHeader + "\n"
                for (index, row) in slowest.enumerated() { slow += csv(row, rank: index + 1) + "\n" }
                try slow.write(to: outputDir.appendingPathComponent("slowest.csv"), atomically: true, encoding: .utf8)
                let compact = try JSONSerialization.data(withJSONObject: summary,
                                                         options: [.sortedKeys, .withoutEscapingSlashes])
                let text = "[frame-stats] dir=\(outputDir.path)\n[frame-stats] "
                    + String(decoding: compact, as: UTF8.self) + "\n"
                FileHandle.standardError.write(Data(text.utf8))
            }
        } catch {
            FileHandle.standardError.write(Data("[frame-stats] write failed: \(error)\n".utf8))
        }
    }
}

final class GameView: MTKView, MTKViewDelegate {
    private var player:Player?
    private var renderer:Renderer?
    let hud=Overlay()
    private let sound=Sound()
    private var keys=Set<UInt16>()
    private var fast=false
    private var tracking:NSTrackingArea?
    private var dragStart=NSPoint.zero
    private var distance:CGFloat=0
    private var dragID = -1
    private var last:CFTimeInterval=0
    private var lastOverlay:CFTimeInterval=0
    private var timerStart:CFTimeInterval=0
    private var stats=false
    private var photographing=false
    private var audioRunning=false
    private var audioUnavailable=false
    private var pointerLocked=false
    private var activeGame=false
    private var heldDraw=false
    private var frameStats:FrameStats?
    private var terminateObserver:NSObjectProtocol?
    private var failureObserver:NSObjectProtocol?
    private var photoCancelObserver:NSObjectProtocol?
    private var screenObservers:[NSObjectProtocol]=[]
    private var presentation=PresentationGate()
    private var presentationNeedsRestart=false
    private var pausedDrawing=PausedDrawing()
    private var dirtySettings=false
    private var resetConfirm=ResetConfirmation()
    private let photoCancelLock=NSLock()
    private var photoCancelRequested=false
    // Launch observes notifications instead of GameView exposing its state:
    // retry (900) restarts loading, photo in-flight guards close/quit, and the
    // close/quit alert can cancel an in-flight photo. Wired in prepare().
    deinit {
        if let terminateObserver {NotificationCenter.default.removeObserver(terminateObserver)}
        if let failureObserver {NotificationCenter.default.removeObserver(failureObserver)}
        if let photoCancelObserver {NotificationCenter.default.removeObserver(photoCancelObserver)}
        for token in screenObservers {NotificationCenter.default.removeObserver(token)}
    }
    func observePresentation(){
        guard !smokeTest,let w=window else{return}
        presentation.observe(w){[weak self] running in self?.setActive(running)}
    }
    func fullScreenChanged(_ fullscreen:Bool) {
        guard let p=player,!smokeTest else{return}
        p.settings.fullScreen=fullscreen
        p.settings.save()
        overlay(CACurrentMediaTime(),true)
    }
    private func persist() {
        guard !smokeTest,let p=player else{return}
        p.settings.save()
        dirtySettings=false
    }
    // Device-adaptive first-launch default, also used by "reset all settings".
    // Saved preferences are read before this policy is ever consulted.
    private func defaultSettings()->GameOptions {
        guard let engine=renderer else{return GameOptions()}
        return GameOptions.adaptiveDefault(workingSetBytes:engine.device.recommendedMaxWorkingSetSize,
                                           deviceName:engine.device.name,metalFX:engine.supportsMetalFX)
    }
    private func pointer(_ requested:Bool){
        let wanted=requested && activeGame && !smokeTest && hud.mode==0 && !hud.failed
            && NSApp.isActive && window?.isKeyWindow==true
        if wanted == pointerLocked {return}
        if wanted {
            // Only take relative movement while this game is foreground.
            // Put the invisible pointer in the content area, away from the
            // title bar, so AppKit continues dispatching mouseMoved.
            guard let w=window,let home=NSScreen.screens.first else{return}
            let at=w.convertPoint(toScreen:convert(.init(x:bounds.midX,y:bounds.midY),to:nil))
            CGWarpMouseCursorPosition(CGPoint(x:at.x,y:home.frame.maxY-at.y))
            if CGAssociateMouseAndMouseCursorPosition(0) == .success {
                NSCursor.hide()
                pointerLocked=true
            }
        }else{
            CGAssociateMouseAndMouseCursorPosition(1)
            NSCursor.unhide()
            pointerLocked=false
        }
    }
    private func look(_ dx:CGFloat,_ dy:CGFloat){
        guard hud.mode==0,!photographing,!hud.failed,let p=player else{return}
        let speed:Float=p.settings.sensitivity*2.48 / Float(max(800,bounds.width))
        if !hud.clean && (dx != 0 || dy != 0) {hud.show()}
        p.input.pan-=Float(dx)*speed
        p.input.tilt-=Float(dy)*speed
    }
    override var acceptsFirstResponder:Bool{true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    func prepare(){
        self.colorPixelFormat = .bgra8Unorm
        framebufferOnly=false;isPaused=true
        preferredFramesPerSecond=60
        autoResizeDrawable=false
        hud.frame=bounds;hud.autoresizingMask=[.width,.height]
        hud.wantsLayer=true;addSubview(hud)
        hud.onActivate={ [weak self] id in self?.perform(id) }
        hud.onNudge={ [weak self] id,dir in self?.applyAdjustment(id,nudge:dir) }
        // Launch's structured startup failure and its close/quit-photo cancel
        // arrive as notifications; the HUD error page consumes the copy.
        failureObserver=NotificationCenter.default.addObserver(forName:.capeFailure,object:nil,queue:.main){ [weak self] note in
            guard let self else{return}
            if let copy=note.userInfo?["copy"] as? FailureCopy {
                self.hud.failure=copy
                // Focus the Retry button so Return/Enter retries and Tab reaches
                // the log/quit actions (the error page is keyboard reachable).
                self.hud.focus = 900
            }
            self.hud.needsDisplay=true
        }
        photoCancelObserver=NotificationCenter.default.addObserver(forName:.capePhotoCancel,object:nil,queue:.main){ [weak self] _ in
            self?.requestPhotoCancel()
        }
        delegate=self
    }
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        for token in screenObservers {NotificationCenter.default.removeObserver(token)}
        screenObservers.removeAll()
        guard let window else{return}
        for name in [NSWindow.didChangeScreenNotification,NSWindow.didChangeBackingPropertiesNotification] {
            screenObservers.append(NotificationCenter.default.addObserver(forName:name,object:window,queue:.main){ [weak self] _ in
                self?.backingChanged()
            })
        }
    }
    // Moving between a Retina and a 1x display changes backingScaleFactor (and
    // with it the adaptive/Retina target); recompute instead of keeping the
    // old drawable until the next resize or setting change.
    override func viewDidChangeBackingProperties(){
        super.viewDidChangeBackingProperties()
        backingChanged()
    }
    private func backingChanged(){
        guard !smokeTest,let p=player,!photographing else{return}
        applyQuality()
        pausedDrawing.reset()
        renderer?.adaptive.reset()
        p.changed=true
        overlay(CACurrentMediaTime(),true)
    }
    func install(world:World,engine:Renderer) throws{
        let p=try Player(at:world.path)
        player=p;renderer=engine
        var notice:String?
        if !smokeTest {
            // Missing or wholly unreadable preferences use the device-adaptive
            // first-launch default; repaired/migrated data keeps every field
            // it could decode and reports a one-time notice.
            let loaded=SettingsStore.load()
            switch loaded.status {
            case .missing,.unreadable: p.settings=defaultSettings()
            default: p.settings=loaded.options
            }
            notice=loaded.notice
            if !engine.supportsMetalFX {p.settings.renderScale=1;p.settings.dynamicScale=false}
            p.setTime(0);p.advance(0)
            let recorder=FrameStats(build:buildID,gpu:engine.device.name,smoke:smokeTest)
            frameStats=recorder
            engine.onFrame={ [recorder] event in recorder.record(event) }
            if let terminateObserver {NotificationCenter.default.removeObserver(terminateObserver)}
            terminateObserver=NotificationCenter.default.addObserver(
                forName:NSApplication.willTerminateNotification,object:nil,queue:.main
            ){ [recorder] _ in recorder.finish() }
        }
        hud.metalFX=engine.supportsMetalFX
        hud.choices=world.config.locations.map{$0.name}
        sound.onStateChange={ [weak self] state in
            guard let self else {return}
            let wasUnavailable=self.audioUnavailable
            self.audioRunning = state == .running
            self.audioUnavailable = state == .unavailable
            self.hud.audioUnavailable = self.audioUnavailable
            if state == .unavailable {
                self.hud.say("音频设备不可用",duration:4)
                self.hud.needsDisplay=true
                NSLog("Audio device unavailable")
            } else if state == .running, wasUnavailable {
                self.hud.say("环境声已恢复")
            }
            self.overlay(CACurrentMediaTime(),true)
        }
        hud.failed=false;hud.failure=nil;hud.resetArmed=false;hud.focus = -1
        hud.loading="";hud.show()
        hud.clean=false
        dirtySettings=false
        resetConfirm.cancel()
        keys.removeAll();fast=false;dragID = -1;distance=0;hud.hover = -1
        applyQuality()
        window?.makeFirstResponder(self)
        if !smokeTest {
            // A render failure stops the gate terminally; retry installs a new
            // player/renderer, so rebuild and re-observe the gate before ready.
            if presentationNeedsRestart {
                presentation=PresentationGate()
                observePresentation()
                presentationNeedsRestart=false
            }
            presentation.ready()
            if p.settings.fullScreen && window?.styleMask.contains(.fullScreen)==false {
                window?.toggleFullScreen(nil)
            }
        }
        if let notice,!smokeTest {hud.say(notice,duration:4)}
    }
    private func setActive(_ active:Bool){
        guard !smokeTest,let p=player else{return}
        let focused=active && !hud.failed
        activeGame=focused
        pausedDrawing.reset()
        renderer?.adaptive.reset()
        pointer(focused)
        if dirtySettings {persist()}
        frameStats?.markGap()
        frameStats?.resetHudWindow()
        heldDraw=false
        last=0;lastOverlay=0;timerStart=CACurrentMediaTime()
        keys.removeAll();fast=false;p.input=Inputs()
        dragID = -1;distance=0;hud.hover = -1
        resetConfirm.cancel()
        isPaused = !focused
        if focused && !audioRunning {
            do {
                try sound.start(); audioRunning=true
                if audioUnavailable {audioUnavailable=false;hud.audioUnavailable=false}
            }catch {
                audioRunning=false;audioUnavailable=true;hud.audioUnavailable=true
                hud.say("音频设备不可用",duration:4);NSLog("Audio %@",String(describing:error))
            }
        }else if !focused {
            sound.stop();audioRunning=false
        }
        overlay(CACurrentMediaTime(),true)
    }
    func applyQuality(){
        guard let p=player,bounds.width>0,bounds.height>0 else{return}
        let index=p.settings.quality
        let ratio=bounds.width/bounds.height
        let density=window?.backingScaleFactor ?? 2
        let pixels:CGFloat=[1440000,3200000,7200000,10600000][index]
        let nominal:CGFloat=[1,1.36,max(density,1.75),max(density,3840/bounds.width)][index]
        let target:CGFloat
        switch p.settings.resolution {
        case 1:target=1920
        case 2:target=2560
        case 3:target=bounds.width*density
        case 4:target=3840
        default:target=min(bounds.width*nominal,sqrt(pixels*ratio))
        }
        let w=max(320,min(target,6016,4320*ratio))
        let h=w/ratio
        let requested=CGSize(width:w.rounded(),height:h.rounded())
        if requested != drawableSize {drawableSize=requested;p.changed=true}
    }
    override func layout(){
        super.layout()
        if !inLiveResize {applyQuality()}
    }
    override func viewDidEndLiveResize(){super.viewDidEndLiveResize();applyQuality()}
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let old=tracking { removeTrackingArea(old) }
        let a=NSTrackingArea(rect:.zero,options:[.mouseMoved,.inVisibleRect,.activeInKeyWindow],owner:self)
        addTrackingArea(a);tracking=a
    }
    func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize){pausedDrawing.reset()}
    private func overlay(_ t:Double,_ force:Bool=false) {
        guard let p=player else{return}
        let wasArmed=resetConfirm.isArmed(.all,now:t)
        resetConfirm.expire(now:t)
        let nowArmed=resetConfirm.isArmed(.all,now:t)
        let fading=hud.mode==0 && !hud.clean && t>hud.tipUntil-0.4 && lastOverlay<=hud.tipUntil
        if force || fading || t-lastOverlay>0.16 {
            let moved=hud.state.place != p.state.place
            let restChanged = hud.canRest != p.canRest || hud.state.seated != p.state.seated
                || hud.state.touring != p.state.touring || hud.frozen != p.frozen
                || hud.state.place != p.state.place
            hud.state=p.state;hud.settings=p.settings
            hud.canRest=p.canRest;hud.frozen=p.frozen
            hud.resetArmed=nowArmed;hud.statsOn=stats;hud.locked=pointerLocked
            hud.audioUnavailable=audioUnavailable;hud.retryAvailable=true
            if fading || restChanged || wasArmed != nowArmed ||
               (lastOverlay<=hud.messageUntil && t>hud.messageUntil) || stats || force ||
               hud.mode>0 || (t<hud.tipUntil && moved) {hud.needsDisplay=true}
            lastOverlay=t
        }
    }
    func draw(in view:MTKView){
        guard (smokeTest || presentation.isRunning),!photographing,let p=player,let engine=renderer else{return}
        let callbackStart=CACurrentMediaTime(),now=callbackStart
        let firstFrame = last==0
        let dt:Float=firstFrame ? 0:min(0.093,Float(now-last))
        last=now
        // Start the tip window at the first displayed frame (the first draw
        // after launch/resize can be slow under load), not at install time.
        if firstFrame && hud.mode==0 && !hud.clean {hud.show()}
        frameStats?.drawCallback()
        func down(_ a:UInt16,_ b:UInt16)->Float{keys.contains(a)||keys.contains(b) ? 1:0}
        p.input.x=down(2,124)-down(0,123)
        p.input.z=down(1,125)-down(13,126)
        p.input.fast=fast
        // An open menu holds movement, seating and an auto-tour in place while
        // keeping look/zoom/exposure (and, unless Space froze the world, the
        // storm) live; closing the menu resumes from the same spot.
        p.advance(dt,held:hud.mode != 0)
        // Poll completion-handler GPU failures before the paused-hold return so
        // a frozen view still surfaces recoverable OOM or a fatal interruption.
        do {
            if let notice=try engine.pollGPUError() {
                p.changed=true
                if notice.severity == .recoverable {
                    hud.say(notice.summary+"，已释放缓存并重试",duration:4)
                }
            }
        } catch {
            frameStats?.abandonDraw()
            renderFailed(error)
            return
        }
        if !keys.isEmpty && hud.mode==0 && !hud.clean {hud.show()}
        if audioRunning {sound.update(p.state,p.mixed,dt,time:p.time,wetness:p.wetness,frozen:p.frozen)}
        if !smokeTest && pausedDrawing.hold(p,width:Int(drawableSize.width),height:Int(drawableSize.height),
                    sourceWidth:engine.attachments?.width ?? 0,sourceHeight:engine.attachments?.height ?? 0) {
            if !heldDraw {frameStats?.notePausedHold();heldDraw=true}
            if stats {hud.timing="时间暂停   ·   已停止重复绘制   ·   "+buildID}
            timerStart=now
            overlay(now)
            return
        }
        if heldDraw {frameStats?.markGap();heldDraw=false}
        let acquireStart=CACurrentMediaTime()
        guard let drawable=currentDrawable else {
            pausedDrawing.reset()
            frameStats?.noteNoDrawable()
            return
        }
        let acquired=CACurrentMediaTime()
        if stats {
            if now-timerStart>0.62 {
                if let window=frameStats?.hudSnapshot() {
                    let resolution=String(format:"%d × %d",drawable.texture.width,drawable.texture.height)
                    let scaled=engine.attachments.map{ $0.width != drawable.texture.width ? "MetalFX  "+String($0.width)+" × "+String($0.height)+" → " : "" } ?? ""
                    var line=String(format:"%.1f fps 呈现   ·   绘制 %d / 提交 %d",window.fps,window.drawCallbacks,window.submitted)
                    if window.missed>0 {line+=" / 漏帧 \(window.missed)"}
                    if window.zeroTime>0 {line+=" / 零时间戳 \(window.zeroTime)"}
                    line+="   ·   "+scaled+resolution+"   ·   "+buildID
                    hud.timing=line
                }
                timerStart=now
            }
        }
        overlay(now)
        frameStats?.beginDraw(callbackStart:callbackStart,preRenderMs:(acquireStart-callbackStart)*1000,
                              acquireMs:(acquired-acquireStart)*1000,
                              surfaceWidth:drawable.texture.width,surfaceHeight:drawable.texture.height,
                              sourceWidth:engine.attachments?.width ?? 0,sourceHeight:engine.attachments?.height ?? 0)
        let token=engine.frame
        let engineStart=CACurrentMediaTime()
        do{
            try _=engine.draw(p,dt,to:drawable.texture,present:drawable,sync:smokeTest)
            let end=CACurrentMediaTime()
            frameStats?.finishDraw(token:token,engineCallMs:(end-engineStart)*1000,
                                   drawCallMs:(end-callbackStart)*1000,callbackStart:callbackStart)
            frameStats?.periodicFlushIfNeeded(now:end)
        }catch{
            frameStats?.abandonDraw()
            renderFailed(error)
        }
    }
    // A failure after startup is a render interruption, not a launch failure:
    // classify + log it, stop presentation/audio/pointer and show the error page.
    private func renderFailed(_ error: Error) {
        presentation.stop();pointer(false)
        isPaused=true;sound.stop();audioRunning=false
        presentationNeedsRestart=true
        let copy=FailureLog.report(kind:.render,error:error,stage:"渲染",build:buildID)
        hud.failure=copy
        hud.failed=true;hud.loading=copy.hudText;hud.needsDisplay=true
        hud.focus = 900;hud.resetArmed=false
        presentFailureAlert(copy,on:window)
    }
    // --smoke writes ui1..ui8.png into an explicit folder. Never overwrite a
    // non-empty user folder: Capture.prepareSmokeDirectory allows a new/empty
    // directory and (only with CAPE_CAPTURE_FORCE=1) a previous smoke run.
    func exercise()throws{
        // --smoke takes exactly one folder. Extra arguments used to be ignored
        // silently, which could make a mistyped run write somewhere unexpected.
        guard CommandLine.arguments.count==3 else{throw Failure("Usage: --smoke <folder>")}
        let destination:URL?=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
        if let destination {
            try prepareSmokeDirectory(destination,force:try captureForceFlag())
        }
        do {try exerciseBody(destination:destination)}
        catch {
            // Remove only the UI snapshots this run wrote; leave user files.
            if let destination {discardSmokeOutput(destination)}
            throw error
        }
    }
    // UI snapshots are written atomically; a read-only/denied folder reports
    // the path and a readable reason instead of a bare NSCocoaErrorDomain dump.
    private func writeSmokePNG(_ bitmap:NSBitmapImageRep,to url:URL)throws{
        guard let data=bitmap.representation(using:.png,properties:[:]) else{
            throw Failure("PNG 编码失败：\(url.path)")
        }
        do {try data.write(to:url,options:.atomic)}
        catch {throw Failure("写入失败：\(url.path)（\(error.localizedDescription)）")}
    }
    private func exerciseBody(destination:URL?)throws{
        let engine=try checked(renderer,"No renderer")
        let p=try checked(player,"No player")
        // The mode-0 Tab pill is drawn only while the tip is up; pin the tip
        // window so a slow first draw on a loaded builder cannot turn the
        // `expected 1 click` assertion into a real-time race.
        hud.tipUntil=CACurrentMediaTime()+3600
        let yaw=p.state.yaw, pitch=p.state.pitch
        // Deliver a mouseMoved event locally without posting it to the OS.
        // Smoke mode never hides or takes control of the user's pointer.
        let screenTop=NSScreen.screens.first?.frame.maxY ?? bounds.height
        let pt=CGPoint(x:bounds.midX,y:screenTop-bounds.midY)
        let raw=try checked(CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,
                                   mouseCursorPosition:pt,mouseButton:.left),"Mouse event")
        raw.setIntegerValueField(.mouseEventDeltaX,value:40)
        raw.setIntegerValueField(.mouseEventDeltaY,value:-18)
        let move=try checked(NSEvent(cgEvent:raw),"Local mouseMoved")
        guard move.type == .mouseMoved,window?.acceptsMouseMovedEvents==true else{throw Failure("Mouse input")}
        mouseMoved(with:move);p.advance(1/60)
        guard p.state.yaw<yaw && p.state.pitch>pitch else{throw Failure("Free look")}
        menu(1);mouseMoved(with:move)
        guard p.input.pan==0 && p.input.tilt==0 else{throw Failure("Menu did not release camera")}
        menu(0);p.action("snap",0)
        p.settings.quality=0
        applyQuality()
        for i in 0..<14 {
            switch i {
            case 2:perform(80)
            case 3:perform(101)
            case 4:perform(102)
            case 5:perform(3)
            case 6:p.action("snap",3)
            case 7:perform(224)
            case 8:perform(224)
            case 9:perform(224);p.action("snap",18)
            case 10:perform(211)
            case 11:perform(221)
            case 12:p.action("snap",19)
            case 13:perform(212)
            default:break
            }
            // Belt-and-suspenders for the mode-0 Tab pill: refresh the tip
            // right before the asserted draws; the pinned window above keeps
            // it up even when engine.draw/hud redraw is slow under load.
            if i <= 1 {hud.show()}
            draw()
            if hud.failed {throw Failure(hud.loading)}
            if (7...9).contains(i) {
                let scale:Float=engine.supportsMetalFX ? [0.75,2.0/3.0,1.0][i-7] : 1
                guard p.settings.renderScale==scale,
                      let input=engine.attachments,
                      abs(Float(input.width)-Float(drawableSize.width)*scale)<=1,
                      abs(Float(input.height)-Float(drawableSize.height)*scale)<=1 else{throw Failure("MetalFX resize")}
                if i==9 && p.state.place != 18 {throw Failure("Orchid bed")}
            }
            guard engine.frame==i+1 else {throw Failure("No MTKView drawable")}
            if i>=1 && i<=4 {
                hud.displayIfNeeded()
                guard let bitmap=hud.bitmapImageRepForCachingDisplay(in:hud.bounds) else{throw Failure("Overlay surface")}
                hud.cacheDisplay(in:hud.bounds,to:bitmap)
                // mode 0: Tab pill (smoke never locks the pointer);
                // mode 1: 7 tabs + return + 20 places + auto-walk + mute = 30;
                // mode 2: 8 chrome + 10 sliders + 3 actions = 21;
                // mode 3: 8 + 4 quality + 5 resolution + 4 render modes (MetalFX
                // only) + 3 actions = 24, or 20 without MetalFX.
                let expected=[0,1,30,21,hud.metalFX ? 24 : 20][i]
                guard hud.clicks.count>=expected else{
                    throw Failure("Menu missing at \(i): clicks=\(hud.clicks.count) expected>=\(expected) mode=\(hud.mode) tip=\(hud.tipUntil>CACurrentMediaTime()) folder=\(destination?.path ?? "-")")
                }
                if let destination {try writeSmokePNG(bitmap,to:destination.appendingPathComponent("ui\(i).png"))}
            }
        }
        guard p.state.place==19 && !p.settings.headBob && p.settings.quality==2 else{
            throw Failure("Gym, head motion or quality setting")
        }
        for tab in 4...7 {
            menu(tab);draw();hud.displayIfNeeded()
            let need=[16,17,21,8][tab-4]
            guard let bitmap=hud.bitmapImageRepForCachingDisplay(in:hud.bounds),
                  hud.clicks.count>=need else{
                throw Failure("Missing advanced controls at mode \(tab): clicks=\(hud.clicks.count) expected>=\(need) folder=\(destination?.path ?? "-")")
            }
            hud.cacheDisplay(in:hud.bounds,to:bitmap)
            if let destination {
                try writeSmokePNG(bitmap,to:destination.appendingPathComponent("ui\(tab+1).png"))
            }
        }
        menu(0)
        p.action("snap",5);p.advance(0)
        guard p.canRest else {throw Failure("Lounge seat missing")}
        perform(226)
        for _ in 0..<155 {p.advance(1/60)}
        guard p.state.seated else {throw Failure("Chair transition")}
        perform(227)
        let pause=p.time
        p.advance(0.2)
        guard p.time==pause else{throw Failure("Camera freeze")}
        perform(227);p.input.z = -1
        for _ in 0..<155 {p.advance(1/60)}
        guard !p.state.seated && p.time>pause else{throw Failure("Chair exit")}
        // Unified pause: an open menu holds movement/tour without stopping the
        // world clock; Space freezes the clock and movement but the wake clock
        // keeps ageing so a paused click/footfall still animates.
        p.action("snap",5);p.advance(0)
        let holdPosition=p.state.position,holdTime=p.time
        p.input.x=1
        p.advance(0.4,held:true)
        guard p.state.position==holdPosition,p.time>holdTime else{throw Failure("Menu hold moved the player or stopped the clock")}
        p.input.x=0
        p.frozen=true
        let frozenTime=p.time,frozenPosition=p.state.position
        p.disturb(1,2,0.3)
        let wakeStart=p.wakeClock
        p.advance(0.4,held:true)
        guard p.time==frozenTime,p.state.position==frozenPosition,p.wakeClock>wakeStart,
              p.activeWakeClock>0 else{throw Failure("Frozen world, movement or wake clock")}
        p.frozen=false
        // Quality only changes the lighting tier; the render mode is independent.
        if hud.metalFX {
            perform(251)
            guard p.settings.renderMode == .quality else{throw Failure("Explicit MetalFX quality")}
            let scale=p.settings.renderScale
            perform(210)
            guard p.settings.quality==0,p.settings.renderScale==scale,
                  p.settings.renderMode == .quality else{throw Failure("Quality overwrote render scale")}
            perform(224)
            guard p.settings.renderMode == .balanced else{throw Failure("Render cycle 1")}
            perform(224)
            guard p.settings.renderMode == .native else{throw Failure("Render cycle 2")}
            perform(251)
        }
        // Reset all is a two-step action; the first press only arms it.
        p.settings.fov=70;p.settings.rain=0.37
        let beforeReset=p.settings
        perform(223)
        guard p.settings == beforeReset,hud.resetArmed else{throw Failure("Reset confirmed on first press")}
        perform(223)
        guard p.settings != beforeReset,!hud.resetArmed else{throw Failure("Reset confirmation")}
        perform(229);perform(263)
        guard p.settings.longEdge==7680,p.settings.photoSamples==64 else{throw Failure("Photography controls")}
        print("Seven panels, sitting, resume, clock and 8K photo controls OK")
        print("AppKit MTKView: \(engine.frame) frames, mouseMoved, menus, resize, MetalFX, orchids and gym OK")
        NSApp.terminate(nil)
    }
    var isPhotographing:Bool {photographing}
    private func requestPhotoCancel(){
        photoCancelLock.lock();photoCancelRequested=true;photoCancelLock.unlock()
    }
    private func photoCancelWanted()->Bool {
        photoCancelLock.lock();defer{photoCancelLock.unlock()}
        return photoCancelRequested
    }
    func cancelPhoto(){
        guard photographing else{return}
        requestPhotoCancel()
        hud.say("正在取消拍摄…",duration:1.2)
    }
    private func photoFailure(_ copy:FailureCopy,_ message:String){
        hud.say(message,duration:6)
        presentFailureAlert(copy,on:window,allowQuit:false)
    }
    private func takePhoto(wallpaper:Bool){
        guard let p=player,let engine=renderer else{return}
        if photographing {hud.say(UXCopy.photoBusy,duration:2.2);return}
        let size=p.settings.longEdge,short=size*9/16
        let h=wallpaper ? size:short,w=wallpaper ? short:size
        let count=p.settings.photoSamples
        let label=p.settings.photoLabel
        // 1) Memory preflight before any target is allocated. 8K on a machine
        // with too little working set / RAM is refused with the real reason
        // instead of dying in the render loop as a "permissions" error.
        if !smokeTest,let reason=captureBudgetError(width:w,height:h,quality:3,renderScale:1,metalFX:false,device:engine.device) {
            let copy=FailureLog.report(kind:.photo,detail:"out of memory: "+reason,stage:"预算",build:buildID)
            photoFailure(copy,copy.title+"："+copy.summary+" "+copy.hint)
            return
        }
        // 2) 8K duration / low-memory confirmation; 4K never asks.
        if !smokeTest,let warning=PhotoBudget.warning(longEdge:size,samples:count,
                                                      physicalMemory:ProcessInfo.processInfo.physicalMemory) {
            let alert=NSAlert()
            alert.messageText="8K 照片提示"
            alert.informativeText=warning
            alert.addButton(withTitle:"继续拍摄");alert.addButton(withTitle:"取消")
            if alert.runModal() != .alertFirstButtonReturn {hud.say(UXCopy.photoCancelled);return}
        }
        // 3) Snapshot the current framing before the modal state begins.
        let shot:Player
        do {shot=try p.still(at:engine.world.path,wallpaper:wallpaper)}
        catch {
            let copy=FailureLog.report(kind:.photo,error:error,stage:"取景",build:buildID)
            photoFailure(copy,copy.title+"："+copy.summary+" "+copy.hint)
            return
        }
        let folder=FileManager.default.urls(for:.picturesDirectory,in:.userDomainMask)[0].appendingPathComponent("岬雨",isDirectory:true)
        let fmt=DateFormatter();fmt.dateFormat="yyyy-MM-dd HH.mm.ss.SSS"
        let file=folder.appendingPathComponent((wallpaper ? "海岬 · ":"")+fmt.string(from:Date())+".png")
        // Capture work is serial with respect to display rendering. AppKit
        // remains responsive; only Esc/P cancel, and all gameplay input is
        // ignored while photographing so the view cannot jump or drift.
        photographing=true
        photoCancelLock.lock();photoCancelRequested=false;photoCancelLock.unlock()
        NotificationCenter.default.post(name:.capePhotoActivity,object:nil,userInfo:["active":true])
        frameStats?.markGap()
        let clean=hud.clean
        menu(0);hud.clean=false
        let started=CACurrentMediaTime()
        hud.say(PhotoBudget.progressText(label:label,step:0,total:count,elapsed:0),duration:300)
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            var failure:FailureCopy?
            var cancelled=false
            // Stage names the real failing step in failure.log: allocation of the
            // capture targets, the render loop, or PNG encode/write.
            var stage="目录"
            do {
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                // Interactive drawing is suspended (photographing=true). Wait for
                // in-flight frames and release live targets/upscaler/idle/room
                // caches so the 8K capture targets do not peak on top of them.
                stage="分配"
                engine.prepareOffscreenCapture()
                let target=try texture(engine.device,w,h,.bgra8Unorm,"Photo",usage:[.shaderRead,.shaderWrite],shared:true)
                stage="渲染"
                for i in 0..<count {
                    if self?.photoCancelWanted() == true {cancelled=true;break}
                    _ = try engine.draw(shot,0,to:target,sync:true)
                    if self?.photoCancelWanted() == true {cancelled=true;break}
                    let step=i+1
                    let elapsed=CACurrentMediaTime()-started
                    let text=PhotoBudget.progressText(label:label,step:step,total:count,elapsed:elapsed)
                    DispatchQueue.main.async {self?.hud.say(text,duration:300)}
                }
                if self?.photoCancelWanted() == true {cancelled=true}
                if !cancelled {
                    stage="写入"
                    try saveFrame(target,to:file)
                }
            }catch {
                let copy=FailureLog.report(kind:.photo,error:error,stage:stage,build:buildID)
                failure=copy
                NSLog("Photo %@",String(describing:error))
            }
            let copy=failure
            DispatchQueue.main.async {
                // Frees the capture targets/caches; the next live draw rebuilds.
                engine.finishOffscreenCapture()
                self?.photographing=false
                self?.photoCancelLock.lock();self?.photoCancelRequested=false;self?.photoCancelLock.unlock()
                self?.last=0;p.changed=true
                self?.applyQuality()
                self?.frameStats?.markGap();self?.frameStats?.resetHudWindow();self?.heldDraw=false
                self?.hud.clean=clean
                NotificationCenter.default.post(name:.capePhotoActivity,object:nil,userInfo:["active":false])
                if let copy {
                    self?.hud.say(copy.title+"："+copy.summary+" "+copy.hint,duration:6)
                    presentFailureAlert(copy,on:self?.window,allowQuit:false)
                }else{
                    self?.hud.say(cancelled ? UXCopy.photoCancelled : UXCopy.photoSaved)
                }
                self?.overlay(CACurrentMediaTime(),true)
            }
        }
    }
    func menu(_ target:Int){
        guard let p=player,!hud.failed else{return}
        // While a photo is rendering the menu must not open (menu-bar shortcuts
        // call menu() directly); closing to roam (0) is still allowed.
        if photographing && target != 0 {return}
        keys.removeAll();fast=false;p.input=Inputs()
        if dirtySettings {persist()}
        if target != 0 {
            resetConfirm.cancel()
            // Drop residual look inertia so the camera does not keep turning in
            // the menu background. A tour is paused by `held` and must survive;
            // while touring, mouse look already cancelled the tour, so clearing
            // via `stop` here cannot lose an active tour.
            if !p.state.touring {_=p.action("stop")}
        }
        hud.mode=target
        pointer(target==0)
        hud.hover = -1
        hud.focus = -1
        // H hides everything in the roam view; opening a menu shows the menu
        // over that state and closing returns to it (perform 230 hides). The
        // tip window is always refreshed on return so a slow first frame after
        // a resize/capture cannot make the Tab hint expire before it is seen.
        if target == 0 {hud.show()}
        overlay(CACurrentMediaTime(),true)
    }
    private func perform(_ id:Int){
        if hud.failed {
            // Structured error page: retry restarts Launch's load, show-log
            // reveals the written failure.log, quit exits.
            switch id {
            case 900: NotificationCenter.default.post(name:.capeRetryLoad,object:nil)
            case 901: revealFailureLog(hud.failure?.logPath)
            case 902: NSApp.terminate(nil)
            default: break
            }
            return
        }
        if photographing {
            if id==228 || id==84 {hud.say(UXCopy.photoBusy,duration:2.2)}
            return
        }
        guard let p=player else{return}
        let prior=p.settings
        if id != 223 {resetConfirm.cancel()}
        switch id {
        case 0...19: p.action("goto",id);menu(0)
        case 80:menu(hud.mode==0 ? 1:0)
        case 82:p.action("tour");menu(0)
        case 84:takePhoto(wallpaper:true)
        case 83,222:
            p.settings.muted.toggle()
            hud.say(p.settings.muted ? "已静音":(audioUnavailable ? "音频设备不可用":"环境声已开启"))
        case 100...106:menu(id-99)
        case 210...213:
            // Quality only changes the lighting tier; the chosen native /
            // MetalFX / automatic render mode is preserved.
            _=p.settings.selectQuality(id-210)
            p.changed=true;applyQuality()
        case 220:
            p.settings.lightning.toggle()
            if p.settings.lightning && p.settings.lightningRate==0 {p.settings.lightningRate=1}
            hud.say(p.settings.lightning ? "雷电已开启":"雷电已关闭")
        case 221:p.settings.headBob.toggle();hud.say(p.settings.headBob ? "步行起伏已开启":"步行起伏已关闭")
        case 224:
            guard hud.metalFX else{hud.say("当前设备不支持 MetalFX");return}
            _=p.settings.cycleRenderMode(metalFX:true)
            p.changed=true
            hud.say(p.settings.renderModeLabel)
        case 223:
            let now=CACurrentMediaTime()
            if resetConfirm.press(.all,now:now) {
                p.settings.resetAll(to:defaultSettings())
                p.frozen=false;p.changed=true;applyQuality()
                hud.say(UXCopy.resetAllDone)
            }else{
                hud.say(UXCopy.resetAllArmed,duration:4)
            }
        case 225:window?.toggleFullScreen(nil)
        case 226:
            let touring=p.state.touring, available=p.canRest
            menu(0)
            if available {_=p.action("rest")}
            else {hud.say(touring ? UXCopy.seatTourHint:UXCopy.seatNoneHint)}
        case 227:
            p.frozen.toggle()
            hud.say(p.frozen ? UXCopy.pausedToast:UXCopy.resumedToast)
        case 228:takePhoto(wallpaper:false)
        case 229:
            p.settings.photoSize=1-p.settings.photoSize
            hud.say("照片尺寸："+(p.settings.photoSize==0 ? "4K":"8K"))
        case 230:menu(0);hud.clean=true;hud.focus = -1;hud.needsDisplay=true
        case 231:p.settings.resetDusk();hud.say(UXCopy.resetDuskDone)
        case 232:
            stats.toggle()
            frameStats?.resetHudWindow()
            timerStart=CACurrentMediaTime()
            hud.timing=""
            hud.statsOn=stats
            hud.say(stats ? "帧率读数已开启":"帧率读数已关闭")
        case 233:p.settings.resetMix();hud.say(UXCopy.resetMixDone)
        case 240...244:
            _=p.settings.selectResolution(id-240);applyQuality()
        case 250...253:
            guard id==250 || hud.metalFX else{hud.say("当前设备不支持 MetalFX");return}
            _=p.settings.selectRenderMode(RenderMode(rawValue:id-250) ?? .native,metalFX:hud.metalFX)
            p.changed=true
            hud.say(p.settings.renderModeLabel)
        case 260...263:
            p.settings.photoSamples=8 << (id-260)
            hud.say("每张照片累积 \(p.settings.photoSamples) 次采样")
        default:break
        }
        if p.settings != prior {persist()}
        overlay(CACurrentMediaTime(),true)
    }
    // Apply a slider nudge (keyboard arrows or a VoiceOver increment/decrement)
    // through the same Adjustment policy as the mouse; persist immediately so a
    // keyboard-only user never loses a change on quit.
    @discardableResult
    private func applyAdjustment(_ id:Int,nudge:Int)->Bool {
        guard hud.mode>0,!photographing,!hud.failed,let p=player,let item=Adjustment(rawValue:id) else{return false}
        if resetConfirm.isArmed(.all,now:CACurrentMediaTime()) {resetConfirm.cancel();hud.resetArmed=false}
        item.nudge(&p.settings,by:nudge)
        dirtySettings=true
        persist()
        hud.announce("\(item.accessibilityLabel) \(item.accessibilityValue(p.settings))")
        overlay(CACurrentMediaTime(),true)
        hud.needsDisplay=true
        return true
    }
    // Keyboard model while a menu is open: Tab/Shift-Tab cycle, arrows move to
    // the nearest control (slider rows adjust with ←/→), Return/Space activate,
    // Esc closes. No gameplay shortcut is reachable from inside the menu.
    private func menuKey(_ event:NSEvent)->Bool {
        let k=event.keyCode
        let shift=event.modifierFlags.contains(.shift)
        let now=CACurrentMediaTime()
        switch k {
        case 48:
            resetConfirm.cancel()
            _=hud.cycleFocus(shift ? -1:1)
        case 53:
            resetConfirm.cancel();menu(0);return true
        case 36,76:
            // Key repeat must never re-activate the focused control: holding
            // Return/Space on "重置所有设置" would otherwise arm and confirm the
            // two-step reset within the 4 s window (and toggle other actions).
            if event.isARepeat {return true}
            if hud.focus >= 0 {perform(hud.focus)} else {menu(0)}
            return true
        case 49:
            if event.isARepeat {return true}
            if hud.focus >= 0 {perform(hud.focus)}
            return true
        case 123,124:
            let dir = k==124 ? 1 : -1
            resetConfirm.cancel()
            if let item=hud.focusedAdjustment() {
                _=applyAdjustment(item.rawValue,nudge:dir)
                return true
            }
            _=hud.moveFocus(dir,0)
        case 125,126:
            resetConfirm.cancel()
            _=hud.moveFocus(0,k==125 ? 1 : -1)
        default:
            return false
        }
        overlay(now,true)
        return true
    }
    override func keyDown(with event:NSEvent){
        let mods=event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // The menu bar owns ⌘L/⌘1–4/⌘0/⌘Q etc.; every other ⌘/⌥/⌃ combination
        // (⌘P, ⌘V, ⌘R, ⌘Z, ⌘S, ⌘A, ⌘D, ⌘X, ⌘I, ⌘B, ⌘F, ⌘5…) is swallowed here
        // instead of triggering gameplay, movement or a photo. Shift still
        // selects fast walking.
        if !mods.isDisjoint(with:[.command,.option,.control]) {return}
        if hud.failed {
            // Error page keyboard: R retries, L reveals the log, Tab/arrows move
            // the focus ring between Retry/Log/Quit, Return/Space activates.
            let k=event.keyCode
            if event.isARepeat {return}
            switch k {
            case 15: perform(900)
            case 37: perform(901)
            case 48:
                _=hud.cycleFocus(event.modifierFlags.contains(.shift) ? -1:1)
                overlay(CACurrentMediaTime(),true)
            case 123,124:
                _=hud.moveFocus(k==124 ? 1:-1,0)
                overlay(CACurrentMediaTime(),true)
            case 125,126:
                _=hud.moveFocus(0,k==125 ? 1:-1)
                overlay(CACurrentMediaTime(),true)
            case 36,49,76:
                if hud.focus>=0 {perform(hud.focus)}
            default: break
            }
            return
        }
        guard let p=player else{return}
        if photographing {
            // Only Esc or P cancel; H, Tab, 1–9, T/R/G… are ignored so the
            // frozen snapshot, clean state and progress line stay intact.
            if !event.isARepeat && [53,35].contains(event.keyCode) {cancelPhoto()}
            return
        }
        if hud.mode != 0 {_=menuKey(event);return}
        if !hud.clean {hud.show()}
        let k=event.keyCode
        if [0,1,2,13,123,124,125,126].contains(k){
            keys.insert(k);fast=event.modifierFlags.contains(.shift)
            return
        }
        if event.isARepeat {return}
        if k==48 || k==53 || k==36 {perform(80);return}
        if let j=([18,19,20,21,23,22,26,28,25] as [UInt16]).firstIndex(of:k){
            perform(j)
            return
        }
        switch k{
        case 3:perform(225)
        case 6:perform(226)
        case 49:perform(227)
        case 4:
            hud.clean.toggle()
            if !hud.clean {hud.show();hud.say("已显示全部界面",duration:1.8)}
            else {hud.needsDisplay=true}
        case 34:perform(232)
        case 7:perform(224)
        case 46:perform(83)
        case 17:perform(82)
        case 11:perform(221)
        case 35:takePhoto(wallpaper:false)
        case 9:takePhoto(wallpaper:true)
        case 5:perform(19)
        case 15:perform(0)
        case 12,14:p.action("next",k==12 ? -1:1);menu(0)
        default:return
        }
        overlay(CACurrentMediaTime(),true)
    }
    override func keyUp(with event:NSEvent){keys.remove(event.keyCode)}
    override func flagsChanged(with event:NSEvent){fast=event.modifierFlags.contains(.shift)}
    override func scrollWheel(with event:NSEvent){
        guard hud.mode==0,!photographing,!hud.failed else{return}
        player?.action("zoom",-event.scrollingDeltaY*(event.hasPreciseScrollingDeltas ? 1.0:10))
    }
    override func magnify(with event:NSEvent){
        guard hud.mode==0,!photographing,!hud.failed else{return}
        player?.action("zoom",-event.magnification*240)
    }
    override func mouseMoved(with event:NSEvent){
        guard !photographing,activeGame || smokeTest || hud.failed else{return}
        let pos=hud.convert(event.locationInWindow,from:nil)
        if hud.failed {
            let id=hud.id(at:pos)
            if id != hud.hover {hud.hover=id;hud.needsDisplay=true}
            return
        }
        if hud.mode==0 {
            if pointerLocked {look(event.deltaX,event.deltaY);return}
            // With a free cursor the Tab pill is a real control: hover it and
            // click it; elsewhere a move still turns the camera.
            let id=hud.id(at:pos)
            if id != hud.hover {hud.hover=id;hud.needsDisplay=true}
            if id < 0 && bounds.contains(pos) {look(event.deltaX,event.deltaY)}
            return
        }
        let id=hud.id(at:pos)
        if id != hud.hover {hud.hover=id;hud.needsDisplay=true}
    }
    private func slider(_ id:Int,_ cursor:NSPoint) {
        guard hud.mode>0,!photographing,!hud.failed,let p=player,
              let track=hud.clicks.first(where:{$0.1==id})?.0 else{return}
        let v=Float(max(0,min(1,(cursor.x-track.minX-7)/(track.width-14))))
        guard let item=Adjustment(rawValue:id) else{return}
        item.apply(v,to:&p.settings)
        dirtySettings=true
        overlay(CACurrentMediaTime(),true)
    }
    override func mouseDown(with event:NSEvent){
        dragStart=hud.convert(event.locationInWindow,from:nil)
        if hud.failed {dragID=hud.id(at:dragStart);distance=0;return}
        guard !photographing else{dragID = -1;distance=0;return}
        dragID=pointerLocked ? -1:hud.id(at:dragStart);distance=0
        if hud.mode>0 {
            // Any click on something other than the armed reset button (slider,
            // other control, panel blank) disarms the confirmation.
            if dragID != 223, resetConfirm.isArmed(.all,now:CACurrentMediaTime()) {
                resetConfirm.cancel();hud.resetArmed=false;hud.needsDisplay=true
            }
            if hud.focus != dragID {hud.focus=dragID;hud.needsDisplay=true}
        }
        slider(dragID,dragStart)
    }
    override func mouseDragged(with event:NSEvent) {
        let loc=hud.convert(event.locationInWindow,from:nil)
        distance+=abs(event.deltaX)+abs(event.deltaY)
        guard !hud.failed,!photographing else{return}
        if Adjustment(rawValue:dragID) != nil{slider(dragID,loc);return}
        if dragID<0 {look(event.deltaX,event.deltaY)}
    }
    override func mouseUp(with event:NSEvent){
        let loc=hud.convert(event.locationInWindow,from:nil)
        defer {dragID = -1;distance=0}
        if hud.failed {
            if distance<6,dragID>=0,dragID==hud.id(at:loc) {perform(dragID)}
            return
        }
        guard !photographing else{return}
        if dirtySettings {persist()}
        guard distance<6 else{return}
        if dragID>=0 && dragID==hud.id(at:loc) {perform(dragID);return}
        if hud.mode != 0 {return}
        guard let p=player else{return}
        let origin=p.state.position
        let uv=pointerLocked ? SIMD2<Float>(repeating:0.5) : SIMD2<Float>(Float(loc.x/bounds.width),Float(loc.y/bounds.height))
        let inv=p.state.matrix(Int(bounds.width),Int(bounds.height),.zero).inverse
        let h=inv*Vec4(uv.x*2-1,1-uv.y*2,0.89,1)
        let ray=normalize(Vec3(h.x,h.y,h.z)/h.w-origin)
        if ray.y < -0.01 {
            let point=origin-ray*(origin.y/ray.y)
            let lane=point.x+0.49*point.z
            if point.z>=0 && point.z<=8.76 && lane>0 && lane<8.25 && length(point-origin)<27 && p.state.air.y < 0.1 {
                p.disturb(point.x,point.z,0.43);return
            }
        }
        hud.show()
    }
}
