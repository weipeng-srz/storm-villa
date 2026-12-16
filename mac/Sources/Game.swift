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
    private var pointerLocked=false
    private var activeGame=false
    private var heldDraw=false
    private var frameStats:FrameStats?
    private var terminateObserver:NSObjectProtocol?
    private let presentation=PresentationGate()
    private var pausedDrawing=PausedDrawing()
    private var dirtySettings=false
    deinit {
        if let terminateObserver {NotificationCenter.default.removeObserver(terminateObserver)}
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
        guard hud.mode==0,let p=player else{return}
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
        delegate=self
    }
    func install(world:World,engine:Renderer) throws{
        let p=try Player(at:world.path)
        player=p;renderer=engine
        if !smokeTest {
            p.settings=GameOptions.saved() ?? defaultSettings()
            if !engine.supportsMetalFX {p.settings.renderScale=1;p.settings.dynamicScale=false}
            p.setTime(0);p.advance(0)
            let recorder=FrameStats(build:buildID,gpu:engine.device.name,smoke:smokeTest)
            frameStats=recorder
            engine.onFrame={ [recorder] event in recorder.record(event) }
            terminateObserver=NotificationCenter.default.addObserver(
                forName:NSApplication.willTerminateNotification,object:nil,queue:.main
            ){ [recorder] _ in recorder.finish() }
        }
        hud.metalFX=engine.supportsMetalFX
        hud.choices=world.config.locations.map{$0.name}
        sound.onStateChange={ [weak self] state in
            guard let self else {return}
            self.audioRunning = state == .running
            if state == .unavailable {
                self.hud.say("音频设备不可用")
                self.hud.needsDisplay=true
                NSLog("Audio device unavailable")
            }
        }
        hud.loading="";hud.show()
        applyQuality()
        window?.makeFirstResponder(self)
        if !smokeTest {
            presentation.ready()
            if p.settings.fullScreen && window?.styleMask.contains(.fullScreen)==false {
                window?.toggleFullScreen(nil)
            }
        }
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
        isPaused = !focused
        if focused && !audioRunning {
            do {try sound.start(); audioRunning=true}
            catch {audioRunning=false;hud.say("音频设备不可用");NSLog("Audio %@",String(describing:error))}
        }else if !focused {
            sound.stop();audioRunning=false
        }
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
        let fading=hud.mode==0 && !hud.clean && t>hud.tipUntil-0.4 && lastOverlay<=hud.tipUntil
        if force || fading || t-lastOverlay>0.16 {
            let moved=hud.state.place != p.state.place
            hud.state=p.state;hud.settings=p.settings
            hud.canRest=p.canRest;hud.frozen=p.frozen
            if fading || (lastOverlay<=hud.messageUntil && t>hud.messageUntil) || stats || force ||
               hud.mode>0 || (t<hud.tipUntil && moved) {hud.needsDisplay=true}
            lastOverlay=t
        }
    }
    func draw(in view:MTKView){
        guard (smokeTest || presentation.isRunning),!photographing,let p=player,let engine=renderer else{return}
        let callbackStart=CACurrentMediaTime(),now=callbackStart
        let dt:Float=last==0 ? 0:min(0.093,Float(now-last))
        last=now
        frameStats?.drawCallback()
        func down(_ a:UInt16,_ b:UInt16)->Float{keys.contains(a)||keys.contains(b) ? 1:0}
        p.input.x=down(2,124)-down(0,123)
        p.input.z=down(1,125)-down(13,126)
        p.input.fast=fast
        p.advance(dt)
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
            presentation.stop();pointer(false)
            isPaused=true;sound.stop();audioRunning=false
            hud.failed=true;hud.loading=String(describing:error);hud.needsDisplay=true
        }
    }
    func exercise()throws{
        let engine=try checked(renderer,"No renderer")
        let p=try checked(player,"No player")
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
        let destination=CommandLine.arguments.count>2 ? URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true):nil
        if let destination{try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:true)}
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
                let expected=[0,1,30,21,23][i]
                guard hud.clicks.count>=expected else{throw Failure("Menu missing at \(i)")}
                if let destination {try bitmap.representation(using:.png,properties:[:])?.write(to:destination.appendingPathComponent("ui\(i).png"))}
            }
        }
        guard p.state.place==19 && !p.settings.headBob && p.settings.quality==2 else{
            throw Failure("Gym, head motion or quality setting")
        }
        for tab in 4...7 {
            menu(tab);draw();hud.displayIfNeeded()
            guard let bitmap=hud.bitmapImageRepForCachingDisplay(in:hud.bounds),
                  hud.clicks.count>=[16,17,21,8][tab-4] else{throw Failure("Missing advanced controls")}
            hud.cacheDisplay(in:hud.bounds,to:bitmap)
            if let destination {
                try bitmap.representation(using:.png,properties:[:])?.write(to:destination.appendingPathComponent("ui\(tab+1).png"))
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
        perform(229);perform(263)
        guard p.settings.longEdge==7680,p.settings.photoSamples==64 else{throw Failure("Photography controls")}
        print("Seven panels, sitting, resume, clock and 8K photo controls OK")
        print("AppKit MTKView: \(engine.frame) frames, mouseMoved, menus, resize, MetalFX, orchids and gym OK")
        NSApp.terminate(nil)
    }
    private func takePhoto(wallpaper:Bool){
        guard !photographing,let p=player,let engine=renderer else{return}
        let size=p.settings.longEdge,short=size*9/16
        let h=wallpaper ? size:short,w=wallpaper ? short:size
        let count=p.settings.photoSamples,caption="正在渲染 "+p.settings.photoLabel+" 照片"
        guard let shot=try? p.still(at:engine.world.path,wallpaper:wallpaper) else{
            hud.say("相机暂时不可用");return
        }
        let folder=FileManager.default.urls(for:.picturesDirectory,in:.userDomainMask)[0].appendingPathComponent("岬雨",isDirectory:true)
        let fmt=DateFormatter();fmt.dateFormat="yyyy-MM-dd HH.mm.ss.SSS"
        let file=folder.appendingPathComponent((wallpaper ? "海岬 · ":"")+fmt.string(from:Date())+".png")
        // Capture work is serial with respect to display rendering. AppKit
        // remains responsive and Esc can release the mouse between samples.
        photographing=true
        frameStats?.markGap()
        let clean=hud.clean
        menu(0);hud.clean=false
        hud.say(caption,duration:300)
        DispatchQueue.global(qos:.userInitiated).async {
            var result="已保存到「图片 / 岬雨」"
            do {
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let target=try texture(engine.device,w,h,.bgra8Unorm,"Photo",usage:[.shaderRead,.shaderWrite],shared:true)
                for i in 0..<count {
                    _ = try engine.draw(shot,0,to:target,sync:true)
                    let step=i+1
                    DispatchQueue.main.async {self.hud.say(caption+"    "+String(step)+" / "+String(count),duration:300)}
                }
                try saveFrame(target,to:file)
            }catch{
                NSLog("Photo %@",String(describing:error));result="照片未能保存，请检查图片目录权限"
            }
            let message=result
            DispatchQueue.main.async {
                engine.attachments=nil
                self.photographing=false
                self.last=0;p.changed=true
                self.frameStats?.markGap()
                self.frameStats?.resetHudWindow()
                self.heldDraw=false
                self.hud.clean=clean;self.hud.say(message)
            }
        }
    }
    func menu(_ target:Int){
        guard let p=player else{return}
        keys.removeAll();fast=false;p.input=Inputs()
        if dirtySettings {persist()}
        hud.mode=target
        pointer(target==0)
        hud.paused=target != 0
        hud.hover = -1
        if target != 0 {hud.clean=false}
        else{hud.show()}
        overlay(CACurrentMediaTime(),true)
    }
    private func perform(_ id:Int){
        guard let p=player else{return}
        let prior=p.settings
        switch id {
        case 0...19: p.action("goto",id);menu(0)
        case 80:menu(hud.mode==0 ? 1:0)
        case 82:p.action("tour");menu(0)
        case 84:takePhoto(wallpaper:true)
        case 83,222:
            p.settings.muted.toggle()
            hud.say(p.settings.muted ? "已静音":"环境声已开启")
        case 100...106:menu(id-99)
        case 210...213:
            p.settings.quality=id-210
            p.settings.dynamicScale=id==210 && hud.metalFX
            p.settings.renderScale=1
            p.changed=true;applyQuality()
        case 220:
            p.settings.lightning.toggle()
            if p.settings.lightning && p.settings.lightningRate==0 {p.settings.lightningRate=1}
        case 221:p.settings.headBob.toggle();hud.say(p.settings.headBob ? "步行起伏已开启":"步行起伏已关闭")
        case 224:
            guard hud.metalFX else{hud.say("当前设备不支持 MetalFX");return}
            let scale=p.settings.renderScale
            p.settings.dynamicScale=false
            p.settings.renderScale=scale>0.9 ? 0.75 : scale>0.7 ? 2.0/3.0 : 1
            p.changed=true
            hud.say(p.settings.resolutionName)
        case 223:
            p.settings=defaultSettings()
            p.settings.fullScreen=prior.fullScreen
            p.frozen=false;p.changed=true;applyQuality()
        case 225:window?.toggleFullScreen(nil)
        case 226:
            let available=p.canRest
            menu(0)
            if available {_=p.action("rest")}
            else {hud.say("走近沙发或座椅，再按 Z 坐下")}
        case 227:
            p.frozen.toggle()
            hud.say(p.frozen ? "风雨已暂停，仍可调整取景":"风雨已恢复")
        case 228:takePhoto(wallpaper:false)
        case 229:p.settings.photoSize=1-p.settings.photoSize
        case 230:menu(0);hud.clean=true
        case 231:
            for item in [Adjustment.hour,.rain,.wind,.windAngle,.swell,.mist,.clouds,.lamplight,.daylight,.lightningRate] {
                let path=item.control.path
                p.settings[keyPath:path]=GameOptions()[keyPath:path]
            }
            p.settings.lightning=false
        case 232:
            stats.toggle()
            frameStats?.resetHudWindow()
            timerStart=CACurrentMediaTime()
            hud.timing=""
        case 233:
            for item in [Adjustment.master,.ocean,.rainfall,.gusts,.room,.steps,.thunder] {
                let path=item.control.path
                p.settings[keyPath:path]=GameOptions()[keyPath:path]
            }
            p.settings.muted=false
        case 240...244:p.settings.resolution=id-240;applyQuality()
        case 250...253:
            guard id==250 || hud.metalFX else{return}
            p.settings.dynamicScale=id==253
            p.settings.renderScale=[1,0.75,2.0/3.0,1][id-250]
            p.changed=true
        case 260...263:p.settings.photoSamples=8 << (id-260)
        default:break
        }
        if p.settings != prior {persist()}
        overlay(CACurrentMediaTime(),true)
    }
    override func keyDown(with event:NSEvent){
        guard let p=player else{return}
        if hud.mode==0 && !hud.clean {hud.show()}
        let k=event.keyCode
        if [0,1,2,13,123,124,125,126].contains(k){
            if hud.mode==0 {keys.insert(k);fast=event.modifierFlags.contains(.shift)}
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
        case 4:hud.clean.toggle();if !hud.clean{hud.show()}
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
        default:super.keyDown(with:event)
        }
        overlay(CACurrentMediaTime(),true)
    }
    override func keyUp(with event:NSEvent){keys.remove(event.keyCode)}
    override func flagsChanged(with event:NSEvent){fast=event.modifierFlags.contains(.shift)}
    override func scrollWheel(with event:NSEvent){
        guard hud.mode==0 else{return}
        player?.action("zoom",-event.scrollingDeltaY*(event.hasPreciseScrollingDeltas ? 1.0:10))
    }
    override func magnify(with event:NSEvent){if hud.mode==0 {player?.action("zoom",-event.magnification*240)}}
    override func mouseMoved(with event:NSEvent){
        guard activeGame || smokeTest else{return}
        let pos=hud.convert(event.locationInWindow,from:nil)
        if hud.mode==0 {
            if pointerLocked || bounds.contains(pos){look(event.deltaX,event.deltaY)}
            return
        }
        let id=hud.id(at:pos)
        if id != hud.hover {hud.hover=id;hud.needsDisplay=true}
    }
    private func slider(_ id:Int,_ cursor:NSPoint) {
        guard let p=player,let track=hud.clicks.first(where:{$0.1==id})?.0 else{return}
        let v=Float(max(0,min(1,(cursor.x-track.minX-7)/(track.width-14))))
        guard let item=Adjustment(rawValue:id) else{return}
        item.apply(v,to:&p.settings)
        dirtySettings=true
        overlay(CACurrentMediaTime(),true)
    }
    override func mouseDown(with event:NSEvent){
        dragStart=hud.convert(event.locationInWindow,from:nil)
        dragID=pointerLocked ? -1:hud.id(at:dragStart);distance=0
        slider(dragID,dragStart)
    }
    override func mouseDragged(with event:NSEvent) {
        let loc=hud.convert(event.locationInWindow,from:nil)
        distance+=abs(event.deltaX)+abs(event.deltaY)
        if Adjustment(rawValue:dragID) != nil{slider(dragID,loc);return}
        if dragID<0 {look(event.deltaX,event.deltaY)}
    }
    override func mouseUp(with event:NSEvent){
        let loc=hud.convert(event.locationInWindow,from:nil)
        defer {dragID = -1;distance=0}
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
