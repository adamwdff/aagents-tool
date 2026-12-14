import AVFoundation
import Cocoa
import CoreAudio
import Darwin
import os

func scriptPid(_ body: Any) -> Int {
    guard let dict = body as? [String: Any] else { return 0 }
    if let value = dict["pid"] as? Int { return value }
    if let value = dict["pid"] as? Double { return Int(value) }
    if let value = dict["pid"] as? NSNumber { return value.intValue }
    return 0
}

private struct AudioSourceRow {
    var pid: Int
    var name: String
    var title: String
    var peak: Double
    var objectIDs: [AudioObjectID]
}

private enum ListenFailure: Error {
    case status(OSStatus)
    case noAudio
    case unsupportedFormat
    case text(String)
}

private let skipExe: Set<String> = [
    "coreaudiod", "windowserver", "loginwindow", "distnoted", "syslogd",
    "usereventagent", "controlcenter", "systemuiserver", "notificationcenter",
    "universalaccessd", "airplayuiagent", "audioagent", "bluetoothd",
    "bluetoothaudiod", "audioanalyticsd", "audiocomponentregistrar",
    "dock", "finder", "textinputmenuagent", "talagent", "powerchime"
]

private let skipBundlePrefixes = [
    "com.apple.audio.",
    "com.apple.coreaudio",
    "com.apple.windowserver",
    "com.apple.controlcenter",
    "com.apple.systemuiserver",
    "com.apple.notificationcenterui",
    "com.apple.dock",
    "com.apple.finder",
    "com.apple.loginwindow",
    "com.apple.audiocomponentregistrar",
    "com.apple.universalaccess",
    "com.apple.bluetooth.",
    "com.apple.airplay"
]

private func responsiblePid(_ pid: Int32) -> Int32 {
    struct Holder {
        static let fn: (@convention(c) (Int32, UnsafeMutablePointer<Int32>) -> Int32)? = {
            guard let symbol = dlsym(dlopen(nil, RTLD_LAZY), "responsibility_get_pid_responsible_for_pid") else { return nil }
            return unsafeBitCast(symbol, to: (@convention(c) (Int32, UnsafeMutablePointer<Int32>) -> Int32).self)
        }()
    }
    guard let fn = Holder.fn else { return 0 }
    var responsible: Int32 = 0
    if fn(pid, &responsible) != 0 { return 0 }
    return responsible
}

private func parentPid(_ pid: Int32) -> Int32 {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
    if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) <= 0 { return 0 }
    return Int32(info.pbi_ppid)
}

private func exePath(_ pid: Int32) -> String {
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    if proc_pidpath(pid, &buffer, UInt32(buffer.count)) <= 0 { return "" }
    return String(cString: buffer)
}

private func bundleContainer(_ path: String) -> String? {
    let parts = path.split(separator: "/")
    guard let index = parts.lastIndex(where: { $0.hasSuffix(".app") }) else { return nil }
    return "/" + parts.prefix(through: index).joined(separator: "/")
}

private func sameApp(_ child: Int32, _ parent: Int32) -> Bool {
    let childPath = exePath(child)
    let parentPath = exePath(parent)
    if childPath.isEmpty || parentPath.isEmpty { return false }
    let childName = (childPath as NSString).lastPathComponent
    let parentName = (parentPath as NSString).lastPathComponent
    if childName.caseInsensitiveCompare(parentName) == .orderedSame { return true }
    if let childBundle = bundleContainer(childPath), let parentBundle = bundleContainer(parentPath), childBundle == parentBundle {
        return true
    }
    return false
}

private func isAncestor(_ ancestor: Int32, of pid: Int32) -> Bool {
    var current = pid
    var seen = Set<Int32>()
    for _ in 0..<16 {
        if !seen.insert(current).inserted { return false }
        let parent = parentPid(current)
        if parent <= 1 || parent == current { return false }
        if parent == ancestor { return true }
        current = parent
    }
    return false
}

private func parentWalkRoot(_ pid: Int32) -> Int32 {
    var current = pid
    var seen = Set<Int32>()
    for _ in 0..<8 {
        if !seen.insert(current).inserted { break }
        let parent = parentPid(current)
        if parent <= 1 || parent == current { break }
        if !sameApp(current, parent) { break }
        current = parent
    }
    return current
}

private func groupRoot(_ pid: Int32) -> Int32 {
    let responsible = responsiblePid(pid)
    if responsible > 1 && (responsible == pid || isAncestor(responsible, of: pid)) {
        return responsible
    }
    return parentWalkRoot(pid)
}

private func shouldSkip(root: Int32) -> Bool {
    let exe = (exePath(root) as NSString).lastPathComponent.lowercased()
    if skipExe.contains(exe) { return true }
    let bundle = NSRunningApplication(processIdentifier: root)?.bundleIdentifier?.lowercased() ?? ""
    return skipBundlePrefixes.contains { bundle.hasPrefix($0) }
}

private func safeFileToken(_ name: String) -> String {
    let invalid = CharacterSet(charactersIn: "\\/:*?\"<>|\n\r")
    let cleaned = String(name.unicodeScalars.map { invalid.contains($0) ? "_" : Character($0) })
        .trimmingCharacters(in: .whitespacesAndNewlines)
    if cleaned.isEmpty { return "App" }
    return String(cleaned.prefix(32))
}

private func windowTitles(for groups: [Int32: Set<Int32>]) -> [Int32: String] {
    guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
        return [:]
    }
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
    var result: [Int32: String] = [:]
    for (root, members) in groups {
        let pids = members.union([root])
        var preferred = ""
        var fallback = ""
        for window in windows {
            guard let owner = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pids.contains(owner) else { continue }
            let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            if layer != 0 { continue }
            let name = (window[kCGWindowName as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if name.isEmpty { continue }
            if fallback.isEmpty { fallback = name }
            if pids.contains(front) && owner == front && preferred.isEmpty { preferred = name }
        }
        let title = preferred.isEmpty ? fallback : preferred
        if !title.isEmpty { result[root] = title }
    }
    return result
}

@available(macOS 14.2, *)
private func readObjectList(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
    var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
    let count = Int(size) / MemoryLayout<AudioObjectID>.size
    var values = [AudioObjectID](repeating: 0, count: count)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &values) == noErr else { return [] }
    return values
}

@available(macOS 14.2, *)
private func readInt32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Int32? {
    var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    var value: Int32 = 0
    var size = UInt32(MemoryLayout<Int32>.size)
    let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
    return status == noErr ? value : nil
}

@available(macOS 14.2, *)
private func readUInt32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
    var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    var value: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
    return status == noErr ? value : nil
}

@available(macOS 14.2, *)
private func streamFormat(of object: AudioObjectID, scope: AudioObjectPropertyScope, selector: AudioObjectPropertySelector) -> AVAudioFormat? {
    var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: scope,
        mElement: kAudioObjectPropertyElementMain)
    var asbd = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &asbd) == noErr else { return nil }
    return withUnsafePointer(to: asbd) { AVAudioFormat(streamDescription: $0) }
}

@available(macOS 14.2, *)
private func currentAudioSources() -> [AudioSourceRow] {
    let objects = readObjectList(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
    let selfPid = Int32(ProcessInfo.processInfo.processIdentifier)
    var objectIDs: [Int32: [AudioObjectID]] = [:]
    var members: [Int32: Set<Int32>] = [:]
    var running: [Int32: Bool] = [:]

    for object in objects {
        guard let pid = readInt32(object, kAudioProcessPropertyPID), pid > 0 else { continue }
        let root = groupRoot(pid)
        if root <= 1 || root == selfPid || shouldSkip(root: root) { continue }
        objectIDs[root, default: []].append(object)
        members[root, default: []].insert(pid)
        if (readUInt32(object, kAudioProcessPropertyIsRunningOutput) ?? 0) != 0 {
            running[root] = true
        }
    }

    let titles = windowTitles(for: members)
    var rows: [AudioSourceRow] = []
    for (root, ids) in objectIDs {
        let app = NSRunningApplication(processIdentifier: root)
        let exe = (exePath(root) as NSString).lastPathComponent
        let name = app?.localizedName ?? (exe.isEmpty ? "App" : exe)
        rows.append(AudioSourceRow(
            pid: Int(root),
            name: name,
            title: titles[root] ?? "",
            peak: running[root] == true ? 0.12 : 0,
            objectIDs: ids
        ))
    }

    var counts: [String: Int] = [:]
    for row in rows {
        counts[row.name + "\n" + row.title, default: 0] += 1
    }
    for index in rows.indices {
        let key = rows[index].name + "\n" + rows[index].title
        guard (counts[key] ?? 0) > 1 else { continue }
        let suffix = String(rows[index].pid)
        rows[index].title = rows[index].title.isEmpty ? suffix : rows[index].title + " · " + suffix
    }
    rows.sort { lhs, rhs in
        if lhs.peak != rhs.peak { return lhs.peak > rhs.peak }
        return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
    }
    return rows
}

@available(macOS 14.2, *)
private final class ProcessListenRecorder {
    let outputURL: URL
    var onComplete: ((String?, String?) -> Void)?
    var beforeWrite: ((AVAudioPCMBuffer) -> Void)?
    var captureSampleRate: Double { sourceFormat?.sampleRate ?? 48_000 }

    private let ioQueue = DispatchQueue(label: "audioagent.listen.io")
    private let accepting = OSAllocatedUnfairLock(initialState: false)
    private let silenceHold = OSAllocatedUnfairLock(initialState: false)
    private let peakLock = NSLock()
    private var measuredPeak: Double = 0
    private var file: AVAudioFile?
    private var sourceFormat: AVAudioFormat?
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let stopLock = NSLock()
    private var prepared = false
    private var didStop = false

    init(path: String) {
        outputURL = URL(fileURLWithPath: path)
    }

    func currentPeak() -> Double {
        peakLock.lock()
        defer { peakLock.unlock() }
        return measuredPeak
    }

    func setSilenceHold(_ hold: Bool) {
        silenceHold.withLock { $0 = hold }
    }

    func open(objectIDs: [AudioObjectID]) throws {
        if objectIDs.isEmpty { throw ListenFailure.noAudio }
        let description = CATapDescription(stereoMixdownOfProcesses: objectIDs)
        description.name = "AudioAgent"
        try open(description: description)
    }

    func openGlobal() throws {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.name = "AudioAgent Meeting"
        try open(description: description, compressed: true)
    }

    func openGlobalPCM() throws {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.name = "AudioAgent Meeting"
        try open(description: description, compressed: false)
    }

    func open(description: CATapDescription) throws {
        try open(description: description, compressed: true)
    }

    func open(description: CATapDescription, compressed: Bool) throws {
        var createdTap = AudioObjectID(kAudioObjectUnknown)
        var createdAggregate = AudioObjectID(kAudioObjectUnknown)
        var createdProc: AudioDeviceIOProcID?
        var createdFile: AVAudioFile?
        do {
            description.uuid = UUID()
            description.isPrivate = true
            description.muteBehavior = .unmuted

            var tap = AudioObjectID(kAudioObjectUnknown)
            let tapStatus = AudioHardwareCreateProcessTap(description, &tap)
            guard tapStatus == noErr, tap != AudioObjectID(kAudioObjectUnknown) else { throw ListenFailure.status(tapStatus) }
            createdTap = tap

            let aggregateUID = UUID().uuidString
            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey as String: "AudioAgent Tap",
                kAudioAggregateDeviceUIDKey as String: aggregateUID,
                kAudioAggregateDeviceIsPrivateKey as String: true,
                kAudioAggregateDeviceIsStackedKey as String: false,
                kAudioAggregateDeviceTapAutoStartKey as String: false,
                kAudioAggregateDeviceTapListKey as String: [[
                    kAudioSubTapDriftCompensationKey as String: true,
                    kAudioSubTapUIDKey as String: description.uuid.uuidString
                ]]
            ]
            var aggregateID = AudioObjectID(kAudioObjectUnknown)
            let aggregateStatus = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID)
            guard aggregateStatus == noErr, aggregateID != AudioObjectID(kAudioObjectUnknown) else {
                throw ListenFailure.status(aggregateStatus)
            }
            createdAggregate = aggregateID

            let format = streamFormat(of: aggregateID, scope: kAudioObjectPropertyScopeInput, selector: kAudioDevicePropertyStreamFormat)
                ?? streamFormat(of: aggregateID, scope: kAudioObjectPropertyScopeOutput, selector: kAudioDevicePropertyStreamFormat)
            guard let format, format.commonFormat == .pcmFormatFloat32, format.sampleRate > 0, format.channelCount > 0 else {
                throw ListenFailure.unsupportedFormat
            }

            let channels = max(1, min(2, Int(format.channelCount)))
            let audioFile: AVAudioFile
            if compressed {
                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: format.sampleRate,
                    AVNumberOfChannelsKey: channels,
                    AVEncoderBitRateKey: 128000
                ]
                audioFile = try AVAudioFile(forWriting: outputURL, settings: settings)
            } else {
                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: format.sampleRate,
                    AVNumberOfChannelsKey: format.channelCount,
                    AVLinearPCMBitDepthKey: 32,
                    AVLinearPCMIsFloatKey: true,
                    AVLinearPCMIsNonInterleaved: true
                ]
                audioFile = try AVAudioFile(forWriting: outputURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            }
            guard audioFile.processingFormat.commonFormat == .pcmFormatFloat32, !audioFile.processingFormat.isInterleaved else {
                throw ListenFailure.unsupportedFormat
            }
            createdFile = audioFile

            sourceFormat = format
            file = audioFile
            accepting.withLock { $0 = true }

            var proc: AudioDeviceIOProcID?
            let procStatus = AudioDeviceCreateIOProcIDWithBlock(&proc, AudioDeviceID(aggregateID), ioQueue) { [weak self] _, input, _, output, _ in
                self?.handleInput(input, output: output)
            }
            guard procStatus == noErr, let proc else { throw ListenFailure.status(procStatus) }
            createdProc = proc

            let startStatus = AudioDeviceStart(AudioDeviceID(aggregateID), proc)
            guard startStatus == noErr else { throw ListenFailure.status(startStatus) }

            self.tapID = tap
            self.aggregateID = aggregateID
            self.procID = proc
            prepared = true
        } catch {
            accepting.withLock { $0 = false }
            if let createdProc, createdAggregate != AudioObjectID(kAudioObjectUnknown) {
                AudioDeviceStop(AudioDeviceID(createdAggregate), createdProc)
                AudioDeviceDestroyIOProcID(AudioDeviceID(createdAggregate), createdProc)
            }
            if createdAggregate != AudioObjectID(kAudioObjectUnknown) {
                AudioHardwareDestroyAggregateDevice(createdAggregate)
            }
            if createdTap != AudioObjectID(kAudioObjectUnknown) {
                AudioHardwareDestroyProcessTap(createdTap)
            }
            createdFile = nil
            file = nil
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
    }

    func stop(deliver: Bool) {
        stopLock.lock()
        if didStop {
            stopLock.unlock()
            return
        }
        didStop = true
        stopLock.unlock()
        accepting.withLock { $0 = false }
        if aggregateID != AudioObjectID(kAudioObjectUnknown) {
            AudioDeviceStop(AudioDeviceID(aggregateID), procID)
            if let procID {
                AudioDeviceDestroyIOProcID(AudioDeviceID(aggregateID), procID)
                self.procID = nil
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        ioQueue.sync { self.file = nil }
        if deliver {
            let path = outputURL.path
            DispatchQueue.main.async { self.onComplete?(path, nil) }
        } else {
            try? FileManager.default.removeItem(at: outputURL)
        }
    }

    deinit {
        if prepared && !didStop {
            stop(deliver: false)
        }
    }

    private func handleInput(_ input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) {
        let outputBuffers = UnsafeMutableAudioBufferListPointer(output)
        for buffer in outputBuffers where buffer.mData != nil {
            memset(buffer.mData, 0, Int(buffer.mDataByteSize))
        }
        let write = accepting.withLock { $0 }
        guard write, let file, let sourceFormat else { return }

        let inputBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = inputBuffers.first else { return }
        let bytesPerFrame = Int(sourceFormat.streamDescription.pointee.mBytesPerFrame)
        guard bytesPerFrame > 0 else { return }
        let frames = Int(first.mDataByteSize) / bytesPerFrame
        guard frames > 0, frames < 100_000 else { return }

        let destination = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: destination, frameCapacity: AVAudioFrameCount(frames)),
              let destinationChannels = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        let channelCount = Int(destination.channelCount)
        var loudest: Float = 0

        if sourceFormat.isInterleaved || inputBuffers.count == 1 && Int(first.mNumberChannels) > 1 {
            guard let samples = first.mData?.assumingMemoryBound(to: Float.self) else { return }
            let sourceChannels = max(1, Int(first.mNumberChannels))
            for frame in 0..<frames {
                for channel in 0..<channelCount {
                    let sample = samples[frame * sourceChannels + min(channel, sourceChannels - 1)]
                    destinationChannels[channel][frame] = sample
                    loudest = max(loudest, abs(sample))
                }
            }
        } else {
            for channel in 0..<channelCount {
                let sourceBuffer = inputBuffers[min(channel, inputBuffers.count - 1)]
                guard let samples = sourceBuffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for frame in 0..<frames {
                    let sample = samples[frame]
                    destinationChannels[channel][frame] = sample
                    loudest = max(loudest, abs(sample))
                }
            }
        }

        let hold = silenceHold.withLock { $0 }
        if !hold {
            beforeWrite?(buffer)
            do {
                try file.write(from: buffer)
            } catch {
                print("[listen] write failed: \(error.localizedDescription)")
                return
            }
        }
        peakLock.lock()
        measuredPeak = Double(min(1, loudest))
        peakLock.unlock()
    }
}

@available(macOS 14.2, *)
final class AppListenController {
    weak var owner: AppDelegate?

    private final class Session {
        let recorder: ProcessListenRecorder
        let name: String
        let startedAt: Int64
        var lastAudibleAt: Int64
        var silencePausedAt: Int64 = 0
        var silenceHeldMs: Int64 = 0
        var silencePaused = false
        var stopping = false
        init(recorder: ProcessListenRecorder, name: String, startedAt: Int64) {
            self.recorder = recorder
            self.name = name
            self.startedAt = startedAt
            self.lastAudibleAt = startedAt
        }

        func recordedMs(now: Int64) -> Int64 {
            if silencePaused { return max(0, silencePausedAt - startedAt - silenceHeldMs) }
            return max(0, now - startedAt - silenceHeldMs)
        }
    }

    private var sessions: [Int: Session] = [:]
    private var latest: [AudioSourceRow] = []
    private var opening = Set<Int>()
    private var pendingStops = Set<Int>()
    private var watching = false
    private var polling = false
    private var timer: Timer?

    init(owner: AppDelegate) {
        self.owner = owner
    }

    func blockIfListening() -> Bool {
        if sessions.isEmpty && opening.isEmpty { return false }
        alertKey("listen.blocked")
        return true
    }

    func watch() {
        onMain {
            self.watching = true
            if self.timer == nil {
                let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in self?.tick() }
                RunLoop.main.add(timer, forMode: .common)
                self.timer = timer
            }
            self.tick()
        }
    }

    func unwatch() {
        onMain {
            if !self.sessions.isEmpty || !self.opening.isEmpty { return }
            self.watching = false
            self.timer?.invalidate()
            self.timer = nil
        }
    }

    func start(pid: Int) {
        onMain {
            guard pid > 0, self.sessions[pid] == nil, !self.opening.contains(pid) else { return }
            if self.owner?.isRecording == true {
                self.alertKey("listen.busy")
                return
            }
            let known = self.latest.first { $0.pid == pid }
            let name = (known?.name.isEmpty == false) ? known!.name : "App"
            let directory = self.owner?.recordDir ?? ""
            try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            let filename = "\(safeFileToken(name))_\(pid)_\(Int(Date().timeIntervalSince1970)).m4a"
            let path = URL(fileURLWithPath: directory).appendingPathComponent(filename).path
            self.opening.insert(pid)

            DispatchQueue.global(qos: .userInitiated).async {
                let outcome: Result<ProcessListenRecorder, ListenFailure>
                do {
                    let rows = currentAudioSources()
                    guard let row = rows.first(where: { $0.pid == pid }), !row.objectIDs.isEmpty else {
                        throw ListenFailure.noAudio
                    }
                    let recorder = ProcessListenRecorder(path: path)
                    try recorder.open(objectIDs: row.objectIDs)
                    outcome = .success(recorder)
                } catch let error as ListenFailure {
                    outcome = .failure(error)
                } catch {
                    outcome = .failure(.text(error.localizedDescription))
                }

                self.onMain {
                    self.opening.remove(pid)
                    switch outcome {
                    case .failure(let error):
                        self.report(error)
                        self.publish(self.latest)
                    case .success(let recorder):
                        recorder.onComplete = { [weak self] finalPath, error in
                            self?.onMain { self?.finish(pid: pid, path: finalPath, error: error) }
                        }
                        if self.pendingStops.remove(pid) != nil {
                            DispatchQueue.global(qos: .userInitiated).async { recorder.stop(deliver: false) }
                            self.publish(self.latest)
                            return
                        }
                        self.sessions[pid] = Session(
                            recorder: recorder,
                            name: name,
                            startedAt: Int64(Date().timeIntervalSince1970 * 1000)
                        )
                        print("[listen] started pid=\(pid) \(name) -> \(path)")
                        self.publish(self.latest)
                        self.owner?.setAppListenActive(true)
                    }
                }
            }
        }
    }

    func stop(pid: Int) {
        onMain {
            if self.opening.contains(pid) {
                self.pendingStops.insert(pid)
                return
            }
            guard let session = self.sessions[pid], !session.stopping else { return }
            session.stopping = true
            self.publish(self.latest)
            DispatchQueue.global(qos: .userInitiated).async {
                session.recorder.stop(deliver: true)
            }
        }
    }

    func stopAll() {
        onMain {
            for pid in self.opening { self.pendingStops.insert(pid) }
            for pid in Array(self.sessions.keys) { self.stop(pid: pid) }
        }
    }

    private func tick() {
        guard watching || !sessions.isEmpty || !opening.isEmpty else {
            timer?.invalidate()
            timer = nil
            return
        }
        if polling { return }
        polling = true
        DispatchQueue.global(qos: .utility).async {
            let rows = currentAudioSources()
            self.onMain {
                self.polling = false
                guard self.watching || !self.sessions.isEmpty || !self.opening.isEmpty else { return }
                self.latest = rows
                self.applySilenceGate()
                self.publish(rows)
            }
        }
    }

    private func finish(pid: Int, path: String?, error: String?) {
        guard sessions.removeValue(forKey: pid) != nil else { return }
        publish(latest)
        owner?.setAppListenActive(!sessions.isEmpty)
        if let error, !error.isEmpty {
            print("[listen] failed pid=\(pid): \(error)")
            alertText(error)
            return
        }
        guard let path, !path.isEmpty else { return }
        print("[listen] finished pid=\(pid) -> \(path)")
        guard let data = try? JSONSerialization.data(withJSONObject: ["path": path]),
              let json = String(data: data, encoding: .utf8) else { return }
        eval("if(window.onAppListenFinished){var p=\(json);window.onAppListenFinished(p.path);}")
        if owner?.analysisConfig.autoAnalyzeAfterRecording == true, let owner {
            owner.triggerAnalysis(for: path, target: owner.analysisConfig.defaultTarget, requestId: nil, initiatedByUser: false)
        }
    }

    private func applySilenceGate() {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        for (pid, session) in sessions where !session.stopping {
            let peak = session.recorder.currentPeak()
            if peak > 0.02 {
                session.lastAudibleAt = now
                if session.silencePaused {
                    session.silenceHeldMs += now - session.silencePausedAt
                    session.silencePaused = false
                    session.recorder.setSilenceHold(false)
                    print("[listen] resume on sound pid=\(pid)")
                }
                continue
            }
            if session.silencePaused || now - session.lastAudibleAt < 10_000 { continue }
            session.silencePaused = true
            session.silencePausedAt = now
            session.recorder.setSilenceHold(true)
            print("[listen] auto-pause after silence pid=\(pid)")
        }
    }

    private func publish(_ rows: [AudioSourceRow]) {
        var payload: [[String: Any]] = []
        var seen = Set<Int>()
        for row in rows {
            seen.insert(row.pid)
            payload.append(entry(pid: row.pid, name: row.name, title: row.title, peak: row.peak))
        }
        for (pid, session) in sessions where !seen.contains(pid) {
            payload.insert(entry(pid: pid, name: session.name, title: "", peak: 0), at: 0)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        eval("if(window.onAudioSources){window.onAudioSources(\(json));}")
    }

    private func entry(pid: Int, name: String, title: String, peak: Double) -> [String: Any] {
        let session = sessions[pid]
        let level = session == nil ? peak : session!.recorder.currentPeak()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        return [
            "pid": pid,
            "name": name,
            "title": title,
            "peak": (level * 10000).rounded() / 10000,
            "listening": session != nil,
            "stopping": session?.stopping == true,
            "silencePaused": session?.silencePaused == true,
            "recordedMs": session?.recordedMs(now: now) ?? 0,
            "startedAt": session?.startedAt ?? 0
        ]
    }

    private func report(_ error: ListenFailure) {
        let chinese = owner?.displayConfig.language == "zh"
        switch error {
        case .noAudio:
            alertKey("listen.no_audio")
        case .unsupportedFormat:
            alertText(chinese ? "这个程序的声音格式无法保存。" : "This app's audio format can't be saved.")
        case .status(let status):
            print("[listen] osstatus \(status)")
            if status == kAudioHardwareIllegalOperationError {
                alertText(chinese
                    ? "无法录制这个程序的声音。请到系统设置 → 隐私与安全性 → 录屏与系统音频录音，允许 AudioAgent。"
                    : "Can't record this app. Allow AudioAgent in System Settings → Privacy & Security → Screen & System Audio Recording.")
            } else {
                let ns = NSError(domain: NSOSStatusErrorDomain, code: Int(status))
                let lead = chinese ? "无法录制这个程序的声音" : "Can't record this app"
                alertText("\(lead)：\(ns.localizedDescription)")
            }
        case .text(let message):
            alertText(message)
        }
    }

    private func alertKey(_ key: String) {
        eval("if(window.showAlert&&window.i18n){window.showAlert(window.i18n.t('\(key)'),'warning');}")
    }

    private func alertText(_ message: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: ["message": message]),
              let json = String(data: data, encoding: .utf8) else { return }
        eval("if(window.showAlert){var p=\(json);window.showAlert(p.message,'danger');}")
    }

    private func eval(_ script: String) {
        let target = owner
        onMain {
            target?.webView?.evaluateJavaScript(script, completionHandler: nil)
        }
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}

@available(macOS 14.2, *)
final class MeetingMixRecorder {
    var onFinish: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private let queue = DispatchQueue(label: "audioagent.meeting.mix")
    private var systemRecorder: ProcessListenRecorder?
    private var micEngine: AVAudioEngine?
    private var outputURL: URL?
    private var stopped = false
    private let mixLock = NSLock()
    private var micRing: [Float] = []
    private var micRead = 0
    private var systemRate: Double = 48_000
    private var micPosition: Double = 0

    func start(outputPath: String, includeMicrophone: Bool, chinese: Bool) throws {
        let output = URL(fileURLWithPath: outputPath)
        let recorder = ProcessListenRecorder(path: output.path)
        recorder.beforeWrite = { [weak self] buffer in
            self?.mixMicrophone(into: buffer)
        }
        self.outputURL = output
        if includeMicrophone {
            try startMicrophone(chinese: chinese)
        }
        do {
            try recorder.openGlobal()
        } catch {
            stopMicrophone()
            throw NSError(domain: "AudioAgent", code: 1, userInfo: [
                NSLocalizedDescriptionKey: meetingStartMessage(error, chinese: chinese)
            ])
        }
        self.systemRecorder = recorder
        self.systemRate = recorder.captureSampleRate
    }

    private func startMicrophone(chinese: Bool) throws {
        if openMicEngine(voiceProcessing: true) { return }
        if openMicEngine(voiceProcessing: false) { return }
        let message = chinese
            ? "无法打开麦克风。语音增强初始化失败（-10875），请完全退出 AudioAgent 后再试。"
            : "Can't open the microphone. Voice processing failed to initialize (-10875). Quit AudioAgent completely and try again."
        throw NSError(domain: "AudioAgent", code: 3, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func openMicEngine(voiceProcessing: Bool) -> Bool {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if voiceProcessing {
            do {
                try input.setVoiceProcessingEnabled(true)
            } catch {
                print("[meeting] setVoiceProcessingEnabled: \(error.localizedDescription)")
                return false
            }
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            engine.stop()
            try? input.setVoiceProcessingEnabled(false)
            return false
        }
        engine.connect(input, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            self?.appendMicrophone(buffer)
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            print("[meeting] engine.start vp=\(voiceProcessing): \(error.localizedDescription)")
            releaseMicEngine(engine)
            return false
        }
        if voiceProcessing {
            input.isVoiceProcessingAGCEnabled = true
        }
        micEngine = engine
        return true
    }

    private func releaseMicEngine(_ engine: AVAudioEngine) {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? engine.inputNode.setVoiceProcessingEnabled(false)
    }

    private func stopMicrophone() {
        guard let engine = micEngine else { return }
        micEngine = nil
        let work = { self.releaseMicEngine(engine) }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.sync(execute: work)
        }
    }

    private func meetingStartMessage(_ error: Error, chinese: Bool) -> String {
        if case ListenFailure.status(let status) = error, status == kAudioHardwareIllegalOperationError {
            return chinese
                ? "无法开始会议录音。请到系统设置 → 隐私与安全性 → 录屏与系统音频录音，允许 AudioAgent，然后重新打开应用。"
                : "Can't start meeting recording. Allow AudioAgent in System Settings → Privacy & Security → Screen & System Audio Recording, then reopen the app."
        }
        return chinese ? "无法开始会议录音：\(error.localizedDescription)" : "Can't start meeting recording: \(error.localizedDescription)"
    }

    func stop() {
        queue.async { [weak self] in
            self?.finish()
        }
    }

    private func finish() {
        if stopped { return }
        stopped = true
        let system = systemRecorder
        systemRecorder = nil
        system?.onComplete = nil
        system?.beforeWrite = nil
        system?.stop(deliver: true)

        stopMicrophone()
        guard let outputURL else { return }
        let path = outputURL.path
        DispatchQueue.main.async { self.onFinish?(path) }
    }

    private func appendMicrophone(_ buffer: AVAudioPCMBuffer) {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        let inRate = buffer.format.sampleRate
        guard inRate > 0, buffer.format.commonFormat == .pcmFormatFloat32 else { return }
        var left = [Float](repeating: 0, count: frames)
        var right = [Float](repeating: 0, count: frames)
        guard copyStereo(buffer, left: &left, right: &right) else { return }
        let outRate = systemRate > 0 ? systemRate : inRate
        mixLock.lock()
        defer { mixLock.unlock() }
        left.withUnsafeMutableBufferPointer { leftBuf in
            right.withUnsafeMutableBufferPointer { rightBuf in
                guard let leftBase = leftBuf.baseAddress, let rightBase = rightBuf.baseAddress else { return }
                var channels = [leftBase, rightBase]
                channels.withUnsafeMutableBufferPointer { raw in
                    guard let base = raw.baseAddress else { return }
                    push(base, frames: frames, channels: 2, inRate: inRate, outRate: outRate)
                }
            }
        }
    }

    private func copyStereo(_ buffer: AVAudioPCMBuffer, left: inout [Float], right: inout [Float]) -> Bool {
        let frames = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        guard frames > 0, channelCount > 0 else { return false }
        if !buffer.format.isInterleaved, let data = buffer.floatChannelData {
            for frame in 0..<frames {
                left[frame] = data[0][frame]
                right[frame] = channelCount > 1 ? data[1][frame] : data[0][frame]
            }
            return true
        }
        guard let samples = buffer.audioBufferList.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self) else { return false }
        for frame in 0..<frames {
            left[frame] = samples[frame * channelCount]
            right[frame] = channelCount > 1 ? samples[frame * channelCount + 1] : left[frame]
        }
        return true
    }

    private func push(_ data: UnsafePointer<UnsafeMutablePointer<Float>>, frames: Int, channels: Int, inRate: Double, outRate: Double) {
        let ratio = inRate / outRate
        var position = micPosition
        while position < Double(frames) {
            let index = Int(position)
            let next = min(index + 1, frames - 1)
            let frac = Float(position - Double(index))
            let left = data[0][index] * (1 - frac) + data[0][next] * frac
            let rightSource = channels > 1 ? 1 : 0
            let right = data[rightSource][index] * (1 - frac) + data[rightSource][next] * frac
            micRing.append(left)
            micRing.append(right)
            position += ratio
        }
        micPosition = position - Double(frames)
        if micRead > 48_000 * 2 {
            micRing.removeFirst(micRead)
            micRead = 0
        }
    }

    private func mixMicrophone(into buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength)
        let outChannels = Int(buffer.format.channelCount)
        guard frames > 0, outChannels > 0 else { return }
        mixLock.lock()
        defer { mixLock.unlock() }
        let available = max(0, (micRing.count - micRead) / 2)
        let count = min(frames, available)
        for frame in 0..<count {
            let voice = (micRing[micRead + frame * 2] + micRing[micRead + frame * 2 + 1]) * 0.5
            for channel in 0..<outChannels {
                channels[channel][frame] += voice
            }
            for channel in 0..<outChannels {
                var sample = channels[channel][frame]
                if sample > 1 { sample = 1 }
                if sample < -1 { sample = -1 }
                channels[channel][frame] = sample
            }
        }
        micRead += count * 2
    }
}
