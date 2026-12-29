import Foundation
import os
import PadFlowCore

private let mediaLog = Logger(subsystem: "local.padflow", category: "MediaBar")

/// Outcome reported back to `ZoneRouter` for honest HUD feedback.
enum MediaRemoteOutcome: Equatable, Sendable {
    case ok(label: String)
    case noActiveMedia
    case unavailable(label: String)
    case droppedStale
    case cancelled
}

private struct AdapterCommandInfo: Decodable, Sendable {
    let id: Int
    let name: String?
    let enabled: Bool?
}

/// Decodes only non-PII metadata needed for routing, seek math, and categorical logging.
/// Track titles, artist names, album names, and artwork are intentionally omitted.
private struct AdapterPayload: Decodable, Sendable {
    let bundleIdentifier: String?
    let parentApplicationBundleIdentifier: String?
    let playing: Bool?
    let playbackRate: Double?
    let durationMicros: Double?
    let elapsedTimeMicros: Double?
    let elapsedTimeNowMicros: Double?
    let timestampEpochMicros: Double?
    let supportedCommands: [AdapterCommandInfo]?
}

private struct ChainSnapshot: Sendable {
    let chainID: Int
    let bundleLabel: String
    let parentBundleLabel: String?
    let playing: Bool
    let baseMicros: Double?
    let durationMicros: Double?
    let rate: Double
    let capturedUptime: Double
    let supportedCommands: [AdapterCommandInfo]
}

private struct ProcessResult: Sendable {
    let exitCode: Int32
    let stdout: Data
    let timedOut: Bool
    let cancelled: Bool
}

private final class DataAccumulator: Sendable {
    private let buffer = OSAllocatedUnfairLock(initialState: Data())

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        buffer.withLock { $0.append(data) }
    }

    func snapshot() -> Data {
        buffer.withLock { $0 }
    }
}

private final class ProcessHandle: Sendable {
    let id = UUID()
    let process: Process
    private let state = OSAllocatedUnfairLock(initialState: (cancelled: false, timedOut: false))

    init(process: Process) {
        self.process = process
    }

    func markCancelledAndTerminate() {
        let shouldTerminate = state.withLock { s -> Bool in
            if s.cancelled { return false }
            s.cancelled = true
            return true
        }
        if shouldTerminate {
            Self.terminateWithKillFallback(process)
        }
    }

    func markTimedOutAndTerminate() {
        let shouldTerminate = state.withLock { s -> Bool in
            if s.timedOut || s.cancelled { return false }
            s.timedOut = true
            return true
        }
        if shouldTerminate {
            Self.terminateWithKillFallback(process)
        }
    }

    var flags: (cancelled: Bool, timedOut: Bool) {
        state.withLock { $0 }
    }

    private static func terminateWithKillFallback(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        if pid > 0 {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) {
                if process.isRunning {
                    kill(pid, SIGKILL)
                }
            }
        }
    }
}

private enum HelperRole: Sendable {
    case seekGet
    case skipGet
    case seek
    case send
}

/// Off-main-thread actor wrapping the bundled `mediaremote-adapter` via `/usr/bin/perl`.
/// - Never invokes a shell.
/// - Zero `nonisolated(unsafe)`.
/// - Logs categorical status only (never titles, artists, albums, or coordinates).
actor MediaRemoteController {
    static let shared = MediaRemoteController()

    // Verified against Vendor/mediaremote-adapter/src/private/MediaRemote.h.
    private static let commandNextTrack = 4
    private static let commandPreviousTrack = 5
    // Verified against runtime macOS 27.2.1 supportedCommands output ("SeekToPlaybackPosition").
    private static let commandSeekToPlaybackPosition = 24

    private static let perlExecutable = URL(fileURLWithPath: "/usr/bin/perl")
    private static let commandTimeoutSeconds: TimeInterval = 3.0

    private var cancelGeneration: UInt64 = 0
    private var minValidEpoch: UInt64 = 0
    private var latestSeekChainID: Int = 0
    // Monotonic across both seek and skip so delayed seek Tasks cannot run after a newer skip.
    private var latestActionSeq: Int = 0
    private var cachedSnapshot: ChainSnapshot?
    private var pendingGetChainID: Int?
    private var pendingGetTask: Task<ChainSnapshot?, Never>?
    private var activeSeekGetHandleID: UUID?
    private var activeSeekHandleID: UUID?
    private var inFlightHandles: [UUID: ProcessHandle] = [:]

    private init() {}

    /// Immediately cancels any pending seek/skip operations and terminates all running `/usr/bin/perl` helpers.
    /// Passing `minValidEpoch` also rejects pre-reset `Task`s that have not entered the actor yet.
    func cancelInFlight(minValidEpoch epoch: UInt64? = nil) {
        cancelGeneration &+= 1
        if let epoch, epoch > minValidEpoch {
            minValidEpoch = epoch
        }
        invalidateSeekChainState()

        let handles = Array(inFlightHandles.values)
        inFlightHandles.removeAll()
        for handle in handles {
            handle.markCancelledAndTerminate()
        }
        if !handles.isEmpty {
            mediaLog.info("[mr] cancelled-inflight count=\(handles.count)")
        }
    }

    /// Invalidates the active seek chain (e.g., when switching to a swipe skip) and terminates stale seek helpers.
    func endSeekChain() {
        invalidateSeekChainState()
    }

    /// Performs a relative seek for the given `SeekChain` ID.
    /// Captures a single `get --micros --no-artwork --now` snapshot per chain and drops stale requests.
    func seek(epoch: UInt64, chainID: Int, signedTotalSeconds: Int, requestSeq: Int) async -> MediaRemoteOutcome {
        let startGeneration = cancelGeneration
        guard epoch >= minValidEpoch else { return .cancelled }

        if requestSeq < latestActionSeq || chainID < latestSeekChainID {
            return .droppedStale
        }

        if chainID > latestSeekChainID {
            // Immediately stop any earlier chain's in-flight get/seek subprocesses.
            invalidateSeekChainState()
            latestSeekChainID = chainID
        }
        if requestSeq > latestActionSeq {
            latestActionSeq = requestSeq
        }

        guard let snapshot = await snapshotForChain(chainID, epoch: epoch, generation: startGeneration) else {
            guard isValid(epoch: epoch, generation: startGeneration) else { return .cancelled }
            guard isCurrentSeek(chainID: chainID, requestSeq: requestSeq) else { return .droppedStale }
            mediaLog.info("[mr] action=seek seekDelta=\(signedTotalSeconds) playerBundle=none supported=none outcome=noActiveMedia")
            return .noActiveMedia
        }

        guard isValid(epoch: epoch, generation: startGeneration) else { return .cancelled }
        let bundleLog = formatBundleLog(snapshot)
        guard isCurrentSeek(chainID: chainID, requestSeq: requestSeq) else {
            mediaLog.info("[mr] action=seek seekDelta=\(signedTotalSeconds) playerBundle=\(bundleLog, privacy: .public) outcome=droppedStale")
            return .droppedStale
        }

        let supportedStatus = seekSupportStatus(snapshot.supportedCommands)
        let idsSummary = formatCommandIDs(snapshot.supportedCommands)
        if supportedStatus == "disabled" || supportedStatus == "missing" {
            mediaLog.info("[mr] action=seek seekDelta=\(signedTotalSeconds) playerBundle=\(bundleLog, privacy: .public) playing=\(snapshot.playing) supported=\(supportedStatus, privacy: .public) supportedIDs=\(idsSummary, privacy: .public) outcome=seekUnavailable")
            return .unavailable(label: "Seek unavailable")
        }

        guard let baseMicros = snapshot.baseMicros else {
            mediaLog.info("[mr] action=seek seekDelta=\(signedTotalSeconds) playerBundle=\(bundleLog, privacy: .public) playing=\(snapshot.playing) supported=\(supportedStatus, privacy: .public) supportedIDs=\(idsSummary, privacy: .public) outcome=missingElapsed")
            return .unavailable(label: "Seek unavailable")
        }

        let elapsedSinceCapture = max(0.0, ProcessInfo.processInfo.systemUptime - snapshot.capturedUptime)
        let targetMicros = SeekMath.computeTargetMicros(
            baseMicros: baseMicros,
            elapsedSinceCaptureSeconds: elapsedSinceCapture,
            rate: snapshot.rate,
            signedTotalSeconds: signedTotalSeconds,
            durationMicros: snapshot.durationMicros
        )

        // Terminate any earlier in-flight seek so an older position cannot overwrite this newer tap.
        terminateActiveSeekHandle()

        let result = await runAdapter(
            args: ["seek", String(targetMicros)],
            epoch: epoch,
            generation: startGeneration,
            role: .seek
        )
        guard isValid(epoch: epoch, generation: startGeneration) else { return .cancelled }
        guard isCurrentSeek(chainID: chainID, requestSeq: requestSeq) else { return .droppedStale }
        guard !result.cancelled else { return .cancelled }

        if result.exitCode == 0 && !result.timedOut {
            let label = signedTotalSeconds >= 0 ? "+\(signedTotalSeconds)s" : "−\(abs(signedTotalSeconds))s"
            mediaLog.info("[mr] action=seek seekDelta=\(signedTotalSeconds) playerBundle=\(bundleLog, privacy: .public) playing=\(snapshot.playing) supported=\(supportedStatus, privacy: .public) exitCode=0 outcome=ok")
            return .ok(label: label)
        }

        mediaLog.info("[mr] action=seek seekDelta=\(signedTotalSeconds) playerBundle=\(bundleLog, privacy: .public) playing=\(snapshot.playing) supported=\(supportedStatus, privacy: .public) exitCode=\(result.exitCode) timedOut=\(result.timedOut) outcome=seekUnavailable")
        return .unavailable(label: "Seek unavailable")
    }

    /// Sends Next (`kMRNextTrack = 4`) or Previous (`kMRPreviousTrack = 5`) in the background.
    func skip(epoch: UInt64, seq: Int, forward: Bool) async -> MediaRemoteOutcome {
        let startGeneration = cancelGeneration
        guard epoch >= minValidEpoch else { return .cancelled }

        if seq > latestActionSeq {
            latestActionSeq = seq
        }
        invalidateSeekChainState()

        let actionName = forward ? "next" : "prev"
        let cmdID = forward ? Self.commandNextTrack : Self.commandPreviousTrack
        let okLabel = forward ? "Next" : "Prev"
        let unavailableLabel = forward ? "Next unavailable" : "Prev unavailable"

        guard let snapshot = await fetchSnapshot(chainID: -1, epoch: epoch, generation: startGeneration, role: .skipGet) else {
            guard isValid(epoch: epoch, generation: startGeneration) else { return .cancelled }
            mediaLog.info("[mr] action=\(actionName, privacy: .public) playerBundle=none supported=none outcome=noActiveMedia")
            return .noActiveMedia
        }

        guard isValid(epoch: epoch, generation: startGeneration) else { return .cancelled }

        let bundleLog = formatBundleLog(snapshot)
        let idsSummary = formatCommandIDs(snapshot.supportedCommands)
        let support = commandSupportStatus(id: cmdID, commands: snapshot.supportedCommands)

        switch support {
        case "enabled", "unknown":
            let sendResult = await runAdapter(args: ["send", String(cmdID)], epoch: epoch, generation: startGeneration, role: .send)
            guard isValid(epoch: epoch, generation: startGeneration), !sendResult.cancelled else { return .cancelled }
            if sendResult.exitCode == 0 && !sendResult.timedOut {
                mediaLog.info("[mr] action=\(actionName, privacy: .public) playerBundle=\(bundleLog, privacy: .public) playing=\(snapshot.playing) supported=\(support, privacy: .public) supportedIDs=\(idsSummary, privacy: .public) exitCode=0 outcome=ok")
                return .ok(label: okLabel)
            }

            let forceResult = await runAdapter(args: ["send", "--force", String(cmdID)], epoch: epoch, generation: startGeneration, role: .send)
            guard isValid(epoch: epoch, generation: startGeneration), !forceResult.cancelled else { return .cancelled }
            if forceResult.exitCode == 0 && !forceResult.timedOut {
                mediaLog.info("[mr] action=\(actionName, privacy: .public) playerBundle=\(bundleLog, privacy: .public) playing=\(snapshot.playing) supported=\(support, privacy: .public) supportedIDs=\(idsSummary, privacy: .public) exitCode=0 fallback=force outcome=ok")
                return .ok(label: okLabel)
            }

            // Final fallback: NX_KEYTYPE_NEXT (17) / NX_KEYTYPE_PREVIOUS (18) posted on MainActor for AppKit safety.
            guard isValid(epoch: epoch, generation: startGeneration) else { return .cancelled }
            await MainActor.run {
                if forward {
                    SyntheticEvents.nextTrack()
                } else {
                    SyntheticEvents.previousTrack()
                }
            }
            mediaLog.info("[mr] action=\(actionName, privacy: .public) playerBundle=\(bundleLog, privacy: .public) playing=\(snapshot.playing) supported=\(support, privacy: .public) supportedIDs=\(idsSummary, privacy: .public) exitCode=\(forceResult.exitCode) timedOut=\(forceResult.timedOut) fallback=mediaKey outcome=ok")
            return .ok(label: okLabel)

        case "disabled":
            mediaLog.info("[mr] action=\(actionName, privacy: .public) playerBundle=\(bundleLog, privacy: .public) playing=\(snapshot.playing) supported=disabled supportedIDs=\(idsSummary, privacy: .public) outcome=unavailable")
            return .unavailable(label: unavailableLabel)

        default: // "missing" (e.g., Chrome standalone single video): respect supportedCommands and stay honest.
            mediaLog.info("[mr] action=\(actionName, privacy: .public) playerBundle=\(bundleLog, privacy: .public) playing=\(snapshot.playing) supported=missing supportedIDs=\(idsSummary, privacy: .public) outcome=unavailable")
            return .unavailable(label: unavailableLabel)
        }
    }

    // MARK: - Snapshot & Helpers

    private func isValid(epoch: UInt64, generation: UInt64) -> Bool {
        epoch >= minValidEpoch && cancelGeneration == generation
    }

    private func isCurrentSeek(chainID: Int, requestSeq: Int) -> Bool {
        chainID == latestSeekChainID && requestSeq == latestActionSeq
    }

    private func invalidateSeekChainState() {
        latestSeekChainID = 0
        cachedSnapshot = nil
        pendingGetChainID = nil
        pendingGetTask?.cancel()
        pendingGetTask = nil
        terminateActiveSeekGetHandle()
        terminateActiveSeekHandle()
    }

    private func snapshotForChain(_ chainID: Int, epoch: UInt64, generation: UInt64) async -> ChainSnapshot? {
        if let cached = cachedSnapshot, cached.chainID == chainID {
            return cached
        }
        if pendingGetChainID == chainID, let existingTask = pendingGetTask {
            return await existingTask.value
        }

        let task = Task<ChainSnapshot?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.fetchSnapshot(chainID: chainID, epoch: epoch, generation: generation, role: .seekGet)
        }
        pendingGetChainID = chainID
        pendingGetTask = task
        let result = await task.value

        if pendingGetChainID == chainID {
            pendingGetChainID = nil
            pendingGetTask = nil
        }
        if let result, isValid(epoch: epoch, generation: generation), latestSeekChainID == chainID {
            cachedSnapshot = result
        }
        return result
    }

    private func fetchSnapshot(chainID: Int, epoch: UInt64, generation: UInt64, role: HelperRole) async -> ChainSnapshot? {
        let result = await runAdapter(
            args: ["get", "--micros", "--no-artwork", "--now"],
            epoch: epoch,
            generation: generation,
            role: role
        )
        guard isValid(epoch: epoch, generation: generation), !result.cancelled else { return nil }
        guard result.exitCode == 0, !result.timedOut else {
            mediaLog.info("[mr] action=get exitCode=\(result.exitCode) timedOut=\(result.timedOut) outcome=error")
            return nil
        }

        let trimmed = String(data: result.stdout, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed == "null" {
            return nil
        }

        guard let payload = try? JSONDecoder().decode(AdapterPayload.self, from: result.stdout) else {
            mediaLog.info("[mr] action=get exitCode=0 outcome=decodeFailed")
            return nil
        }

        let bundleLabel = payload.bundleIdentifier
            ?? payload.parentApplicationBundleIdentifier
            ?? "unknown"
        let playing = payload.playing ?? false
        let rate = SeekMath.effectiveRate(playing: playing, playbackRate: payload.playbackRate)
        let baseMicros = SeekMath.captureBaseMicros(
            elapsedTimeMicros: payload.elapsedTimeMicros,
            elapsedTimeNowMicros: payload.elapsedTimeNowMicros,
            timestampEpochMicros: payload.timestampEpochMicros,
            durationMicros: payload.durationMicros,
            playing: playing,
            playbackRate: payload.playbackRate,
            captureEpochSeconds: Date().timeIntervalSince1970
        )

        return ChainSnapshot(
            chainID: chainID,
            bundleLabel: bundleLabel,
            parentBundleLabel: payload.parentApplicationBundleIdentifier,
            playing: playing,
            baseMicros: baseMicros,
            durationMicros: payload.durationMicros,
            rate: rate,
            capturedUptime: ProcessInfo.processInfo.systemUptime,
            supportedCommands: payload.supportedCommands ?? []
        )
    }

    private func formatBundleLog(_ snapshot: ChainSnapshot) -> String {
        if let parent = snapshot.parentBundleLabel, !parent.isEmpty, parent != snapshot.bundleLabel {
            return "\(snapshot.bundleLabel)(parent=\(parent))"
        }
        return snapshot.bundleLabel
    }

    private func commandSupportStatus(id: Int, commands: [AdapterCommandInfo]) -> String {
        guard !commands.isEmpty else { return "unknown" }
        guard let info = commands.first(where: { $0.id == id }) else {
            return "missing"
        }
        return (info.enabled ?? false) ? "enabled" : "disabled"
    }

    private func seekSupportStatus(_ commands: [AdapterCommandInfo]) -> String {
        guard !commands.isEmpty else { return "unknown" }
        guard let info = commands.first(where: {
            $0.id == Self.commandSeekToPlaybackPosition || $0.name == "SeekToPlaybackPosition"
        }) else {
            return "missing"
        }
        return (info.enabled ?? false) ? "enabled" : "disabled"
    }

    private func formatCommandIDs(_ commands: [AdapterCommandInfo]) -> String {
        guard !commands.isEmpty else { return "none" }
        return commands.map { "\($0.id):\($0.enabled == true ? 1 : 0)" }.joined(separator: ",")
    }

    private func terminateActiveSeekGetHandle() {
        guard let id = activeSeekGetHandleID else { return }
        activeSeekGetHandleID = nil
        if let handle = inFlightHandles.removeValue(forKey: id) {
            handle.markCancelledAndTerminate()
        }
    }

    private func terminateActiveSeekHandle() {
        guard let id = activeSeekHandleID else { return }
        activeSeekHandleID = nil
        if let handle = inFlightHandles.removeValue(forKey: id) {
            handle.markCancelledAndTerminate()
        }
    }

    private func unregisterHandle(_ id: UUID) {
        inFlightHandles.removeValue(forKey: id)
        if activeSeekGetHandleID == id {
            activeSeekGetHandleID = nil
        }
        if activeSeekHandleID == id {
            activeSeekHandleID = nil
        }
    }

    private func adapterPaths() -> (script: String, framework: String)? {
        let bundleURL = Bundle.main.bundleURL
        let scriptURL = bundleURL.appendingPathComponent("Contents/Resources/mediaremote-adapter.pl")
        let frameworkURL = bundleURL.appendingPathComponent("Contents/Frameworks/MediaRemoteAdapter.framework")
        let fm = FileManager.default
        guard fm.fileExists(atPath: scriptURL.path),
              fm.fileExists(atPath: frameworkURL.path) else {
            mediaLog.error("[mr] bundled-adapter-missing scriptExists=\(fm.fileExists(atPath: scriptURL.path)) frameworkExists=\(fm.fileExists(atPath: frameworkURL.path))")
            return nil
        }
        return (scriptURL.path, frameworkURL.path)
    }

    private func runAdapter(args: [String], epoch: UInt64, generation: UInt64, role: HelperRole) async -> ProcessResult {
        guard isValid(epoch: epoch, generation: generation) else {
            return ProcessResult(exitCode: -1, stdout: Data(), timedOut: false, cancelled: true)
        }
        guard let paths = adapterPaths() else {
            return ProcessResult(exitCode: 127, stdout: Data(), timedOut: false, cancelled: false)
        }

        let process = Process()
        process.executableURL = Self.perlExecutable
        process.arguments = [paths.script, paths.framework] + args

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let handle = ProcessHandle(process: process)
        inFlightHandles[handle.id] = handle
        switch role {
        case .seekGet:
            activeSeekGetHandleID = handle.id
        case .seek:
            activeSeekHandleID = handle.id
        case .skipGet, .send:
            break
        }

        let result = await withCheckedContinuation { (continuation: CheckedContinuation<ProcessResult, Never>) in
            let group = DispatchGroup()
            let stdoutData = DataAccumulator()
            let exitCodeBox = OSAllocatedUnfairLock(initialState: Int32(-1))
            let finished = OSAllocatedUnfairLock(initialState: false)

            let stdoutHandle = stdoutPipe.fileHandleForReading
            let stderrHandle = stderrPipe.fileHandleForReading

            group.enter()
            DispatchQueue.global(qos: .utility).async {
                if let data = try? stdoutHandle.readToEnd() {
                    stdoutData.append(data)
                }
                try? stdoutHandle.close()
                group.leave()
            }

            group.enter()
            DispatchQueue.global(qos: .utility).async {
                // Drain stderr completely to prevent pipe deadlocks; discard content so no track metadata leaks.
                _ = try? stderrHandle.readToEnd()
                try? stderrHandle.close()
                group.leave()
            }

            group.enter()
            process.terminationHandler = { proc in
                finished.withLock { $0 = true }
                let status: Int32 = proc.terminationReason == .exit
                    ? proc.terminationStatus
                    : -proc.terminationStatus
                exitCodeBox.withLock { $0 = status }
                group.leave()
            }

            group.notify(queue: .global(qos: .utility)) {
                let flags = handle.flags
                continuation.resume(returning: ProcessResult(
                    exitCode: exitCodeBox.withLock { $0 },
                    stdout: stdoutData.snapshot(),
                    timedOut: flags.timedOut,
                    cancelled: flags.cancelled
                ))
            }

            if handle.flags.cancelled {
                finished.withLock { $0 = true }
                try? stdoutPipe.fileHandleForWriting.close()
                try? stderrPipe.fileHandleForWriting.close()
                group.leave() // balance terminationHandler enter
                return
            }

            do {
                try process.run()
                DispatchQueue.global(qos: .utility).asyncAfter(
                    deadline: .now() + Self.commandTimeoutSeconds
                ) {
                    if finished.withLock({ !$0 }) {
                        handle.markTimedOutAndTerminate()
                    }
                }
            } catch {
                finished.withLock { $0 = true }
                try? stdoutPipe.fileHandleForWriting.close()
                try? stderrPipe.fileHandleForWriting.close()
                group.leave() // balance terminationHandler enter
            }
        }

        unregisterHandle(handle.id)
        return result
    }
}
