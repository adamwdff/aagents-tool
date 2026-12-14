#!/usr/bin/env swift

import Cocoa
import WebKit
import AVFoundation
import ScreenCaptureKit
import CoreMedia
import Carbon
import Quartz
import MultipeerConnectivity

func defaultMacOSMCPCommandPath() -> String {
    let candidates = [
        "/opt/homebrew/bin/macos-mcp",
        "/usr/local/bin/macos-mcp"
    ]

    for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
        return path
    }

    return "macos-mcp"
}

func expandUserPath(_ path: String) -> String {
    NSString(string: path).expandingTildeInPath
}

func commonMacOSMCPExecutableCandidates(for path: String) -> [String] {
    let expandedPath = expandUserPath(path)
    return [
        expandedPath,
        (expandedPath as NSString).appendingPathComponent("macos-mcp"),
        (expandedPath as NSString).appendingPathComponent("bin/macos-mcp"),
        (expandedPath as NSString).appendingPathComponent(".venv/bin/macos-mcp"),
        (expandedPath as NSString).appendingPathComponent("venv/bin/macos-mcp")
    ]
}

func resolveMacOSMCPExecutablePath(from rawPath: String) -> String? {
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    if !trimmed.contains("/") && !trimmed.hasPrefix("~") {
        return trimmed
    }

    for candidate in commonMacOSMCPExecutableCandidates(for: trimmed) {
        if FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
    }

    return nil
}

func looksLikeMacOSMCPPermissionError(_ text: String) -> Bool {
    let normalized = text.lowercased()
    return (normalized.contains("missing permissions") || normalized.contains("required permissions not granted"))
        && (normalized.contains("accessibility") || normalized.contains("screen recording"))
}

func desktopExecutorPermissionGuidance(for executablePath: String) -> String {
    let executableName = URL(fileURLWithPath: executablePath).lastPathComponent
    return "macos-mcp 缺少系统权限，未能启动。请前往 系统设置 > 隐私与安全性 > 辅助功能，为 AudioAgent 以及 `\(executableName)`（或其实际宿主进程，例如 `python3.11`）开启权限，然后重试。"
}

func desktopExecutorAccessibilityPreflightError() -> DesktopExecutorProbeError? {
    if AXIsProcessTrusted() {
        return nil
    }

    let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
    return .permissionDenied("AudioAgent 当前没有辅助功能权限。请前往 系统设置 > 隐私与安全性 > 辅助功能，为 `AudioAgent` 开启权限后重试。")
}

func splitShellArguments(_ rawValue: String) -> [String] {
    let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }

    var arguments: [String] = []
    var current = ""
    var quote: Character?
    var escaping = false

    for character in trimmed {
        if escaping {
            current.append(character)
            escaping = false
            continue
        }

        if character == "\\" {
            escaping = true
            continue
        }

        if let activeQuote = quote {
            if character == activeQuote {
                quote = nil
            } else {
                current.append(character)
            }
            continue
        }

        if character == "\"" || character == "'" {
            quote = character
            continue
        }

        if character.isWhitespace {
            if !current.isEmpty {
                arguments.append(current)
                current = ""
            }
            continue
        }

        current.append(character)
    }

    if !current.isEmpty {
        arguments.append(current)
    }

    return arguments
}

// #region debug-point B:swift-runtime
func reportMacOSMCPDebug(_ hypothesisId: String, location: String, message: String, data: [String: Any] = [:]) {
    guard let url = URL(string: "http://127.0.0.1:7777/event") else { return }
    let payload: [String: Any] = [
        "sessionId": "macos-mcp-loading",
        "runId": "pre-fix",
        "hypothesisId": hypothesisId,
        "location": location,
        "msg": "[DEBUG] \(message)",
        "data": data,
        "ts": Int(Date().timeIntervalSince1970 * 1000)
    ]
    guard let body = try? JSONSerialization.data(withJSONObject: payload, options: []) else { return }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.httpBody = body
    URLSession.shared.dataTask(with: request) { _, _, _ in }.resume()
}
// #endregion

// --- 1. 标准录音引擎 (仅麦克风 - 使用 AVAudioRecorder) ---
class SimpleAudioRecorder: NSObject, AVAudioRecorderDelegate {
    private var recorder: AVAudioRecorder?
    private var engine: AVAudioEngine?
    private var file: AVAudioFile?
    private var paused = false
    private let writeLock = NSLock()
    private var activePath: String?
    var onFinish: ((String) -> Void)?
    var onError: ((String) -> Void)?
    
    func start(outputPath: String) {
        paused = false
        activePath = outputPath
        if startVoiceProcessed(outputPath: outputPath) {
            print("标准录音启动（语音增强）: \(outputPath)")
            return
        }
        startLegacy(outputPath: outputPath)
    }

    private func startVoiceProcessed(outputPath: String) -> Bool {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        do {
            try input.setVoiceProcessingEnabled(true)
        } catch {
            print("[mic] voice processing unavailable: \(error.localizedDescription)")
            return false
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            engine.stop()
            try? input.setVoiceProcessingEnabled(false)
            return false
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64000
        ]
        do {
            let file = try AVAudioFile(forWriting: URL(fileURLWithPath: outputPath), settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            engine.connect(input, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = 0
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
                self?.writeCentered(buffer, to: file)
            }
            engine.prepare()
            try engine.start()
            input.isVoiceProcessingAGCEnabled = true
            self.engine = engine
            self.file = file
            return true
        } catch {
            input.removeTap(onBus: 0)
            engine.stop()
            try? input.setVoiceProcessingEnabled(false)
            print("[mic] voice engine failed: \(error.localizedDescription)")
            return false
        }
    }

    private func writeCentered(_ buffer: AVAudioPCMBuffer, to file: AVAudioFile) {
        writeLock.lock()
        let skip = paused
        writeLock.unlock()
        guard !skip, buffer.frameLength > 0, buffer.format.commonFormat == .pcmFormatFloat32 else { return }
        guard let mono = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: buffer.frameLength),
              let destination = mono.floatChannelData else { return }
        mono.frameLength = buffer.frameLength
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        if !buffer.format.isInterleaved, let data = buffer.floatChannelData {
            for frame in 0..<frames {
                var sum: Float = 0
                let count = max(1, channels)
                for channel in 0..<count { sum += data[channel][frame] }
                destination[0][frame] = sum / Float(count)
            }
        } else if let samples = buffer.audioBufferList.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self), channels > 0 {
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<channels { sum += samples[frame * channels + channel] }
                destination[0][frame] = sum / Float(channels)
            }
        } else {
            return
        }
        writeLock.lock()
        defer { writeLock.unlock() }
        if !paused { try? file.write(from: mono) }
    }

    private func startLegacy(outputPath: String) {
        let url = URL(fileURLWithPath: outputPath)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        do {
            recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder?.delegate = self
            recorder?.record()
            print("标准录音启动: \(outputPath)")
        } catch {
            onError?("AVAudioRecorder Error: \(error.localizedDescription)")
        }
    }
    
    func pause() {
        writeLock.lock()
        paused = true
        writeLock.unlock()
        recorder?.pause()
    }

    func resume() {
        writeLock.lock()
        paused = false
        writeLock.unlock()
        recorder?.record()
    }

    func stop() {
        if engine != nil {
            let engine = self.engine
            let path = activePath
            self.engine = nil
            writeLock.lock()
            file = nil
            writeLock.unlock()
            engine?.inputNode.removeTap(onBus: 0)
            engine?.stop()
            try? engine?.inputNode.setVoiceProcessingEnabled(false)
            if let path { onFinish?(path) }
            return
        }
        recorder?.stop()
    }

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        if flag {
            onFinish?(recorder.url.path)
        } else {
            onError?("Recording failed to save correctly.")
        }
    }
}

// --- 2. 会议录音引擎 (系统+麦克风 - 使用 ScreenCaptureKit) ---
@available(macOS 12.3, *)
class AudioCaptureManager: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private var assetWriter: AVAssetWriter?
    private var audioInput: AVAssetWriterInput?
    private var isWriting = false
    private var firstSampleTime: CMTime?
    
    var onFinish: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onStarted: (() -> Void)?
    
    func startCapture(outputPath: String) {
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, error in
            guard let self = self else { return }
            if let error = error {
                self.onError?("Failed to get shareable content: \(error.localizedDescription)")
                return
            }
            
            guard let content = content else { return }
            let config = SCStreamConfiguration()
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = false 
            
            if #available(macOS 15.0, *) {
                config.captureMicrophone = true
            }

            let filter = SCContentFilter(display: content.displays[0], excludingWindows: [])
            
            do {
                self.assetWriter = try AVAssetWriter(outputURL: URL(fileURLWithPath: outputPath), fileType: .m4a)
                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 44100,
                    AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 128000
                ]
                self.audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
                self.audioInput?.expectsMediaDataInRealTime = true
                if let input = self.audioInput, self.assetWriter?.canAdd(input) == true {
                    self.assetWriter?.add(input)
                }
                self.assetWriter?.startWriting()
                self.isWriting = true
                
                self.stream = SCStream(filter: filter, configuration: config, delegate: self)
                try self.stream?.addStreamOutput(self, type: .audio, sampleHandlerQueue: DispatchQueue(label: "audio-capture-queue"))
                self.stream?.startCapture { error in
                    if let error = error {
                        self.isWriting = false
                        self.onError?(error.localizedDescription)
                    } else {
                        DispatchQueue.main.async { self.onStarted?() }
                    }
                }
            } catch {
                self.onError?("Setup error: \(error.localizedDescription)")
            }
        }
    }
    
    func stopCapture() {
        stream?.stopCapture { [weak self] _ in
            guard let self = self else { return }
            self.isWriting = false
            self.audioInput?.markAsFinished()
            self.assetWriter?.finishWriting {
                if let url = self.assetWriter?.outputURL {
                    self.onFinish?(url.path)
                }
            }
        }
    }
    
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, isWriting, CMSampleBufferDataIsReady(sampleBuffer) else { return }
        if firstSampleTime == nil {
            firstSampleTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            assetWriter?.startSession(atSourceTime: firstSampleTime!)
        }
        if let input = audioInput, input.isReadyForMoreMediaData {
            input.append(sampleBuffer)
        }
    }
}

// --- 3. 手机端无线传输管理 (Multipeer Connectivity) ---
class WirelessTransferManager: NSObject, MCSessionDelegate, MCNearbyServiceBrowserDelegate {
    private let serviceType = "audioagent-xfer"
    private let myPeerId = MCPeerID(displayName: Host.current().localizedName ?? "Mac Studio")
    private var session: MCSession?
    private var browser: MCNearbyServiceBrowser?
    
    var onFileReceived: ((String) -> Void)?
    
    override init() {
        super.init()
        session = MCSession(peer: myPeerId, securityIdentity: nil, encryptionPreference: .required)
        session?.delegate = self
        
        browser = MCNearbyServiceBrowser(peer: myPeerId, serviceType: serviceType)
        browser?.delegate = self
    }
    
    func start() {
        browser?.startBrowsingForPeers()
        print("无线传输服务已启动，正在搜索 iPhone...")
    }
    
    func stop() {
        browser?.stopBrowsingForPeers()
        session?.disconnect()
    }
    
    // MARK: - MCNearbyServiceBrowserDelegate
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String : String]?) {
        print("发现设备: \(peerID.displayName), 正在邀请...")
        browser.invitePeer(peerID, to: session!, withContext: nil, timeout: 30)
    }
    
    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        print("失去设备连接: \(peerID.displayName)")
    }
    
    // MARK: - MCSessionDelegate
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        switch state {
        case .connected: print("已连接到 iPhone: \(peerID.displayName)")
        case .connecting: print("正在连接 iPhone...")
        case .notConnected: print("与 iPhone 断开连接")
        @unknown default: break
        }
    }
    
    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {
        print("正在接收来自 \(peerID.displayName) 的文件: \(resourceName)...")
    }
    
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        if let error = error {
            print("接收文件失败: \(error.localizedDescription)")
            return
        }
        
        guard let tempURL = localURL else { return }
        
        // 确保文件名有后缀
        var finalName = resourceName
        if !finalName.contains(".") {
            finalName += ".m4a"
        }
        
        onFileReceived?(tempURL.path)
    }
}

enum AnalysisTarget: String, Codable {
    case ima
    case api
    case model
    case claw
}

enum APIProvider: String, Codable {
    case volcengineOpenSpeech = "volcengine-openspeech"
    case volcengineArk = "volcengine-ark"
    case custom = "custom"

    static func normalize(_ rawValue: String) -> APIProvider {
        let normalized = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "", "volcengine", "volcengine-openspeech":
            return .volcengineOpenSpeech
        case "volcengine-ark", "ark":
            return .volcengineArk
        case "custom":
            return .custom
        default:
            return .custom
        }
    }

    var displayName: String {
        switch self {
        case .volcengineOpenSpeech:
            return "Volcengine OpenSpeech"
        case .volcengineArk:
            return "Volcengine Ark"
        case .custom:
            return "Custom"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .volcengineOpenSpeech:
            return "https://openspeech.bytedance.com"
        case .volcengineArk:
            return "https://ark.cn-beijing.volces.com/api/v3"
        case .custom:
            return ""
        }
    }
}

enum ClawProvider: String, Codable {
    case hermes
    case openclaw
    case custom

    static func normalize(_ rawValue: String) -> ClawProvider {
        let normalized = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "", "hermes":
            return .hermes
        case "openclaw":
            return .openclaw
        case "custom":
            return .custom
        default:
            return .custom
        }
    }

    var displayName: String {
        switch self {
        case .hermes:
            return "Hermes"
        case .openclaw:
            return "OpenClaw"
        case .custom:
            return "Custom"
        }
    }
}

enum ClawAuthMode: String, Codable {
    case none
    case pairCode = "pair_code"
    case appIDSecret = "app_id_secret"

    static func normalize(_ rawValue: String) -> ClawAuthMode {
        let normalized = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "", "none":
            return .none
        case "pair_code", "paircode":
            return .pairCode
        case "app_id_secret", "appid_secret", "app-id-secret":
            return .appIDSecret
        default:
            return .none
        }
    }
}

enum DisplayMode: String, Codable {
    case system
    case light
    case dark

    static func normalize(_ rawValue: String) -> DisplayMode {
        DisplayMode(rawValue: rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .system
    }
}

struct DisplayConfig: Codable {
    var language: String
    var appearanceMode: DisplayMode

    static let `default` = DisplayConfig(language: "en", appearanceMode: .system)

    init(language: String = "en", appearanceMode: DisplayMode) {
        self.language = language
        self.appearanceMode = appearanceMode
    }

    enum CodingKeys: String, CodingKey {
        case language
        case appearanceMode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedLang = try container.decodeIfPresent(String.self, forKey: .language) ?? DisplayConfig.default.language
        language = (decodedLang == "zh") ? "zh" : "en"
        let decodedMode = try container.decodeIfPresent(String.self, forKey: .appearanceMode) ?? DisplayConfig.default.appearanceMode.rawValue
        appearanceMode = DisplayMode.normalize(decodedMode)
    }
}

struct DesktopExecutorConfig: Codable {
    var commandPath: String
    var commandArgs: String

    static let `default` = DesktopExecutorConfig(
        commandPath: defaultMacOSMCPCommandPath(),
        commandArgs: "serve"
    )

    init(commandPath: String, commandArgs: String) {
        self.commandPath = commandPath
        self.commandArgs = commandArgs
    }

    enum CodingKeys: String, CodingKey {
        case commandPath
        case commandArgs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = DesktopExecutorConfig.default
        let decodedCommandPath = try container.decodeIfPresent(String.self, forKey: .commandPath) ?? fallback.commandPath
        let decodedCommandArgs = try container.decodeIfPresent(String.self, forKey: .commandArgs) ?? fallback.commandArgs
        commandPath = decodedCommandPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback.commandPath : decodedCommandPath
        commandArgs = decodedCommandArgs
    }
}

struct AnalysisConfig: Codable {
    var defaultTarget: AnalysisTarget
    var autoAnalyzeAfterRecording: Bool
    var imaLaunchURL: String
    var apiProvider: String
    var apiAppKey: String
    var apiBaseURL: String
    var apiKey: String
    var apiResourceID: String
    var apiLanguage: String
    var apiEnablePunctuation: Bool
    var apiEnableITN: Bool
    var apiEnableSpeakerDiarization: Bool
    var apiUploadServiceURL: String
    var apiUploadServiceToken: String
    var modelProvider: String
    var modelBaseURL: String
    var modelAPIKey: String
    var modelName: String
    var clawProvider: String
    var clawWebSocketURL: String
    var clawProtocol: String
    var clawAuthMode: String
    var clawPairCode: String
    var clawAppID: String
    var clawAppSecret: String
    var clawAccessToken: String
    var clawPromptTemplate: String
    var clawConnectTimeoutSeconds: Int
    var clawTaskTimeoutSeconds: Int

    static let `default` = AnalysisConfig(
        defaultTarget: .ima,
        autoAnalyzeAfterRecording: false,
        imaLaunchURL: "",
        apiProvider: APIProvider.volcengineOpenSpeech.rawValue,
        apiAppKey: "",
        apiBaseURL: APIProvider.volcengineOpenSpeech.defaultBaseURL,
        apiKey: "",
        apiResourceID: "",
        apiLanguage: "",
        apiEnablePunctuation: true,
        apiEnableITN: true,
        apiEnableSpeakerDiarization: false,
        apiUploadServiceURL: "",
        apiUploadServiceToken: "",
        modelProvider: "Hermes",
        modelBaseURL: "",
        modelAPIKey: "",
        modelName: "",
        clawProvider: ClawProvider.hermes.rawValue,
        clawWebSocketURL: "",
        clawProtocol: "hermes-jsonrpc",
        clawAuthMode: ClawAuthMode.none.rawValue,
        clawPairCode: "",
        clawAppID: "",
        clawAppSecret: "",
        clawAccessToken: "",
        clawPromptTemplate: "请转写这段音频，并输出摘要、关键结论和待办事项。",
        clawConnectTimeoutSeconds: 8,
        clawTaskTimeoutSeconds: 600
    )

    init(
        defaultTarget: AnalysisTarget,
        autoAnalyzeAfterRecording: Bool,
        imaLaunchURL: String,
        apiProvider: String,
        apiAppKey: String,
        apiBaseURL: String,
        apiKey: String,
        apiResourceID: String,
        apiLanguage: String,
        apiEnablePunctuation: Bool,
        apiEnableITN: Bool,
        apiEnableSpeakerDiarization: Bool,
        apiUploadServiceURL: String,
        apiUploadServiceToken: String,
        modelProvider: String,
        modelBaseURL: String,
        modelAPIKey: String,
        modelName: String,
        clawProvider: String,
        clawWebSocketURL: String,
        clawProtocol: String,
        clawAuthMode: String,
        clawPairCode: String,
        clawAppID: String,
        clawAppSecret: String,
        clawAccessToken: String,
        clawPromptTemplate: String,
        clawConnectTimeoutSeconds: Int,
        clawTaskTimeoutSeconds: Int
    ) {
        self.defaultTarget = defaultTarget
        self.autoAnalyzeAfterRecording = autoAnalyzeAfterRecording
        self.imaLaunchURL = imaLaunchURL
        self.apiProvider = apiProvider
        self.apiAppKey = apiAppKey
        self.apiBaseURL = apiBaseURL
        self.apiKey = apiKey
        self.apiResourceID = apiResourceID
        self.apiLanguage = apiLanguage
        self.apiEnablePunctuation = apiEnablePunctuation
        self.apiEnableITN = apiEnableITN
        self.apiEnableSpeakerDiarization = apiEnableSpeakerDiarization
        self.apiUploadServiceURL = apiUploadServiceURL
        self.apiUploadServiceToken = apiUploadServiceToken
        self.modelProvider = modelProvider
        self.modelBaseURL = modelBaseURL
        self.modelAPIKey = modelAPIKey
        self.modelName = modelName
        self.clawProvider = clawProvider
        self.clawWebSocketURL = clawWebSocketURL
        self.clawProtocol = clawProtocol
        self.clawAuthMode = clawAuthMode
        self.clawPairCode = clawPairCode
        self.clawAppID = clawAppID
        self.clawAppSecret = clawAppSecret
        self.clawAccessToken = clawAccessToken
        self.clawPromptTemplate = clawPromptTemplate
        self.clawConnectTimeoutSeconds = clawConnectTimeoutSeconds
        self.clawTaskTimeoutSeconds = clawTaskTimeoutSeconds
    }

    enum CodingKeys: String, CodingKey {
        case defaultTarget
        case autoAnalyzeAfterRecording
        case imaLaunchURL
        case apiProvider
        case apiAppKey
        case apiBaseURL
        case apiKey
        case apiResourceID
        case apiLanguage
        case apiEnablePunctuation
        case apiEnableITN
        case apiEnableSpeakerDiarization
        case apiUploadServiceURL
        case apiUploadServiceToken
        case modelProvider
        case modelBaseURL
        case modelAPIKey
        case modelName
        case clawProvider
        case clawWebSocketURL
        case clawProtocol
        case clawAuthMode
        case clawPairCode
        case clawAppID
        case clawAppSecret
        case clawAccessToken
        case clawPromptTemplate
        case clawConnectTimeoutSeconds
        case clawTaskTimeoutSeconds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AnalysisConfig.default
        defaultTarget = try container.decodeIfPresent(AnalysisTarget.self, forKey: .defaultTarget) ?? fallback.defaultTarget
        autoAnalyzeAfterRecording = try container.decodeIfPresent(Bool.self, forKey: .autoAnalyzeAfterRecording) ?? fallback.autoAnalyzeAfterRecording
        imaLaunchURL = try container.decodeIfPresent(String.self, forKey: .imaLaunchURL) ?? fallback.imaLaunchURL
        let decodedProvider = try container.decodeIfPresent(String.self, forKey: .apiProvider) ?? fallback.apiProvider
        let normalizedProvider = APIProvider.normalize(decodedProvider)
        apiProvider = normalizedProvider.rawValue
        apiAppKey = try container.decodeIfPresent(String.self, forKey: .apiAppKey) ?? fallback.apiAppKey
        let decodedBaseURL = try container.decodeIfPresent(String.self, forKey: .apiBaseURL) ?? fallback.apiBaseURL
        apiBaseURL = decodedBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? normalizedProvider.defaultBaseURL : decodedBaseURL
        apiKey = try container.decodeIfPresent(String.self, forKey: .apiKey) ?? fallback.apiKey
        apiResourceID = try container.decodeIfPresent(String.self, forKey: .apiResourceID) ?? fallback.apiResourceID
        apiLanguage = try container.decodeIfPresent(String.self, forKey: .apiLanguage) ?? fallback.apiLanguage
        apiEnablePunctuation = try container.decodeIfPresent(Bool.self, forKey: .apiEnablePunctuation) ?? fallback.apiEnablePunctuation
        apiEnableITN = try container.decodeIfPresent(Bool.self, forKey: .apiEnableITN) ?? fallback.apiEnableITN
        apiEnableSpeakerDiarization = try container.decodeIfPresent(Bool.self, forKey: .apiEnableSpeakerDiarization) ?? fallback.apiEnableSpeakerDiarization
        apiUploadServiceURL = try container.decodeIfPresent(String.self, forKey: .apiUploadServiceURL) ?? fallback.apiUploadServiceURL
        apiUploadServiceToken = try container.decodeIfPresent(String.self, forKey: .apiUploadServiceToken) ?? fallback.apiUploadServiceToken
        modelProvider = try container.decodeIfPresent(String.self, forKey: .modelProvider) ?? fallback.modelProvider
        modelBaseURL = try container.decodeIfPresent(String.self, forKey: .modelBaseURL) ?? fallback.modelBaseURL
        modelAPIKey = try container.decodeIfPresent(String.self, forKey: .modelAPIKey) ?? fallback.modelAPIKey
        modelName = try container.decodeIfPresent(String.self, forKey: .modelName) ?? fallback.modelName
        clawProvider = ClawProvider.normalize(try container.decodeIfPresent(String.self, forKey: .clawProvider) ?? fallback.clawProvider).rawValue
        clawWebSocketURL = try container.decodeIfPresent(String.self, forKey: .clawWebSocketURL) ?? fallback.clawWebSocketURL
        clawProtocol = try container.decodeIfPresent(String.self, forKey: .clawProtocol) ?? fallback.clawProtocol
        clawAuthMode = ClawAuthMode.normalize(try container.decodeIfPresent(String.self, forKey: .clawAuthMode) ?? fallback.clawAuthMode).rawValue
        clawPairCode = try container.decodeIfPresent(String.self, forKey: .clawPairCode) ?? fallback.clawPairCode
        clawAppID = try container.decodeIfPresent(String.self, forKey: .clawAppID) ?? fallback.clawAppID
        clawAppSecret = try container.decodeIfPresent(String.self, forKey: .clawAppSecret) ?? fallback.clawAppSecret
        clawAccessToken = try container.decodeIfPresent(String.self, forKey: .clawAccessToken) ?? fallback.clawAccessToken
        clawPromptTemplate = try container.decodeIfPresent(String.self, forKey: .clawPromptTemplate) ?? fallback.clawPromptTemplate
        clawConnectTimeoutSeconds = max(1, try container.decodeIfPresent(Int.self, forKey: .clawConnectTimeoutSeconds) ?? fallback.clawConnectTimeoutSeconds)
        clawTaskTimeoutSeconds = max(1, try container.decodeIfPresent(Int.self, forKey: .clawTaskTimeoutSeconds) ?? fallback.clawTaskTimeoutSeconds)
    }
}

struct AnalysisRecord: Codable {
    var path: String
    var target: AnalysisTarget
    var status: String
    var provider: String?
    var updatedAt: Double
    var message: String?
    var taskID: String?
    var transcriptPath: String?
}

struct DesktopExecutorProbeResult {
    var serverName: String
    var serverVersion: String
    var toolNames: [String]
}

enum DesktopExecutorProbeError: LocalizedError {
    case commandMissing
    case invalidCommandPath(String)
    case permissionDenied(String)
    case invalidServerResponse
    case timeout
    case serverError(String)
    case processExited(String)

    var errorDescription: String? {
        switch self {
        case .commandMissing:
            return "未找到 macos-mcp 可执行文件，请检查命令路径。"
        case .invalidCommandPath(let message):
            return message
        case .permissionDenied(let message):
            return message
        case .invalidServerResponse:
            return "macos-mcp 返回的数据格式异常。"
        case .timeout:
            return "连接 macos-mcp 超时，请确认命令可正常启动。"
        case .serverError(let message):
            return message
        case .processExited(let message):
            return message
        }
    }
}

final class MacOSMCPConnectionProbe {
    private static let retentionQueue = DispatchQueue(label: "audioagent.macos-mcp.probe-retention")
    private static var retainedProbes: [UUID: MacOSMCPConnectionProbe] = [:]

    private static func retain(_ probe: MacOSMCPConnectionProbe) {
        retentionQueue.sync {
            retainedProbes[probe.probeID] = probe
        }
    }

    private static func release(_ probe: MacOSMCPConnectionProbe) {
        _ = retentionQueue.sync {
            retainedProbes.removeValue(forKey: probe.probeID)
        }
    }

    private let config: DesktopExecutorConfig
    private let appVersion: String
    private let completion: (Result<DesktopExecutorProbeResult, Error>) -> Void
    private let queue = DispatchQueue(label: "audioagent.macos-mcp.probe")
    private let probeID = UUID()
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private var stdoutBuffer = Data()
    private var stderrBuffer = Data()
    private var initializeRequestID = 1
    private var listToolsRequestID = 2
    private var serverName = "macos-mcp"
    private var serverVersion = ""
    private var resolvedCommandPath = ""
    private var completed = false
    private var timeoutWorkItem: DispatchWorkItem?

    static func run(config: DesktopExecutorConfig, appVersion: String, completion: @escaping (Result<DesktopExecutorProbeResult, Error>) -> Void) {
        let probe = MacOSMCPConnectionProbe(config: config, appVersion: appVersion, completion: completion)
        retain(probe)
        probe.start()
    }

    private init(config: DesktopExecutorConfig, appVersion: String, completion: @escaping (Result<DesktopExecutorProbeResult, Error>) -> Void) {
        self.config = config
        self.appVersion = appVersion
        self.completion = completion
    }

    deinit {
        // #region debug-point C:probe-deinit
        reportMacOSMCPDebug("C", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.deinit", message: "probe deinitialized", data: [
            "probeID": probeID.uuidString,
            "resolvedCommandPath": resolvedCommandPath,
            "completed": completed,
            "stdoutBytes": stdoutBuffer.count,
            "stderrBytes": stderrBuffer.count
        ])
        // #endregion
    }

    private func start() {
        queue.async {
            let rawCommandPath = self.config.commandPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawCommandPath.isEmpty else {
                self.finish(.failure(DesktopExecutorProbeError.invalidCommandPath("桌面执行器命令路径不能为空。请填写 `macos-mcp` 可执行文件路径，而不是安装目录。")))
                return
            }

            guard let resolvedCommandPath = resolveMacOSMCPExecutablePath(from: rawCommandPath) else {
                let expandedPath = expandUserPath(rawCommandPath)
                let hint: String
                var isDirectory = ObjCBool(false)
                if FileManager.default.fileExists(atPath: expandedPath, isDirectory: &isDirectory), isDirectory.boolValue {
                    hint = "当前填写的是目录 `\(rawCommandPath)`，请改成可执行文件路径，例如 `\(expandedPath)/.venv/bin/macos-mcp`、`\(expandedPath)/bin/macos-mcp`，或直接填 `/opt/homebrew/bin/macos-mcp`。"
                } else {
                    hint = "未找到可执行的 `macos-mcp`：`\(rawCommandPath)`。如果你安装在 `~/macmcp` 这类目录，请填写里面真正的可执行文件路径，而不是目录本身。"
                }
                self.finish(.failure(DesktopExecutorProbeError.invalidCommandPath(hint)))
                return
            }
            self.resolvedCommandPath = resolvedCommandPath

            let resolvedExecutableURL: URL
            if resolvedCommandPath.contains("/") {
                resolvedExecutableURL = URL(fileURLWithPath: resolvedCommandPath)
            } else {
                resolvedExecutableURL = URL(fileURLWithPath: "/usr/bin/env")
            }

            let commandArguments = splitShellArguments(self.config.commandArgs)
            self.process.executableURL = resolvedExecutableURL
            self.process.arguments = resolvedCommandPath.contains("/") ? commandArguments : [resolvedCommandPath] + commandArguments
            self.process.standardInput = self.stdinPipe
            self.process.standardOutput = self.stdoutPipe
            self.process.standardError = self.stderrPipe

            self.stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                self?.queue.async {
                    self?.consumeStdout(handle.availableData)
                }
            }
            self.stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                self?.queue.async {
                    self?.consumeStderr(handle.availableData)
                }
            }
            self.process.terminationHandler = { [weak self] process in
                self?.queue.async {
                    self?.handleTermination(process)
                }
            }

            let timeout = max(4, min(20, 8))
            let timeoutWorkItem = DispatchWorkItem { [weak self] in
                reportMacOSMCPDebug("C", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.timeout", message: "probe timed out", data: [
                    "resolvedCommandPath": self?.resolvedCommandPath ?? "",
                    "stderrBytes": self?.stderrBuffer.count ?? 0,
                    "stdoutBytes": self?.stdoutBuffer.count ?? 0
                ])
                self?.finish(.failure(DesktopExecutorProbeError.timeout))
            }
            self.timeoutWorkItem = timeoutWorkItem
            self.queue.asyncAfter(deadline: .now() + .seconds(timeout), execute: timeoutWorkItem)

            do {
                try self.process.run()
                // #region debug-point C:probe-process-start
                reportMacOSMCPDebug("C", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.start", message: "probe process started", data: [
                    "probeID": self.probeID.uuidString,
                    "executable": self.process.executableURL?.path ?? "",
                    "arguments": self.process.arguments ?? [],
                    "resolvedCommandPath": self.resolvedCommandPath,
                    "pid": self.process.processIdentifier
                ])
                // #endregion
                // #region debug-point C:probe-send-initialize
                reportMacOSMCPDebug("C", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.start", message: "sending initialize request", data: [
                    "probeID": self.probeID.uuidString,
                    "initializeRequestID": self.initializeRequestID,
                    "resolvedCommandPath": self.resolvedCommandPath
                ])
                // #endregion
                try self.sendInitialize()
            } catch {
                self.finish(.failure(error))
            }
        }
    }

    private func sendInitialize() throws {
        let request: [String: Any] = [
            "jsonrpc": "2.0",
            "id": initializeRequestID,
            "method": "initialize",
            "params": [
                "protocolVersion": "2025-06-18",
                "capabilities": [:],
                "clientInfo": [
                    "name": "AudioAgent",
                    "version": appVersion
                ]
            ]
        ]
        try send(message: request)
    }

    private func sendInitializedNotification() throws {
        // #region debug-point C:probe-send-initialized
        reportMacOSMCPDebug("C", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.sendInitializedNotification", message: "sending initialized notification")
        // #endregion
        try send(message: [
            "jsonrpc": "2.0",
            "method": "notifications/initialized"
        ])
    }

    private func sendListTools() throws {
        // #region debug-point C:probe-send-tools-list
        reportMacOSMCPDebug("C", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.sendListTools", message: "sending tools/list request", data: [
            "probeID": probeID.uuidString,
            "listToolsRequestID": listToolsRequestID
        ])
        // #endregion
        try send(message: [
            "jsonrpc": "2.0",
            "id": listToolsRequestID,
            "method": "tools/list"
        ])
    }

    private func send(message: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: message, options: [])
        var payload = data
        payload.append(0x0A)
        // #region debug-point C:probe-send-message
        reportMacOSMCPDebug("C", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.send", message: "writing message to stdin", data: [
            "probeID": probeID.uuidString,
            "payload": String(data: data, encoding: .utf8) ?? "",
            "bytes": payload.count
        ])
        // #endregion
        stdinPipe.fileHandleForWriting.write(payload)
    }

    private func consumeStdout(_ data: Data) {
        guard !completed else { return }
        guard !data.isEmpty else { return }

        // #region debug-point C:probe-stdout-chunk
        reportMacOSMCPDebug("C", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.consumeStdout", message: "received stdout chunk", data: [
            "probeID": probeID.uuidString,
            "bytes": data.count,
            "preview": String(data: data.prefix(400), encoding: .utf8) ?? ""
        ])
        // #endregion
        stdoutBuffer.append(data)
        while let newlineRange = stdoutBuffer.range(of: Data([0x0A])) {
            let lineData = stdoutBuffer.subdata(in: 0..<newlineRange.lowerBound)
            stdoutBuffer.removeSubrange(0...newlineRange.lowerBound)

            guard !lineData.isEmpty else { continue }
            do {
                let object = try JSONSerialization.jsonObject(with: lineData, options: [])
                guard let message = object as? [String: Any] else {
                    throw DesktopExecutorProbeError.invalidServerResponse
                }
                try handleMessage(message)
            } catch {
                finish(.failure(error))
                return
            }
        }
    }

    private func consumeStderr(_ data: Data) {
        guard !completed else { return }
        guard !data.isEmpty else { return }
        // #region debug-point C:probe-stderr-chunk
        reportMacOSMCPDebug("C", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.consumeStderr", message: "received stderr chunk", data: [
            "probeID": probeID.uuidString,
            "bytes": data.count,
            "preview": String(data: data.prefix(400), encoding: .utf8) ?? ""
        ])
        // #endregion
        stderrBuffer.append(data)

        if let stderrText = String(data: stderrBuffer, encoding: .utf8) {
            let trimmed = stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
            if looksLikeMacOSMCPPermissionError(trimmed) {
                reportMacOSMCPDebug("D", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.consumeStderr", message: "probe stderr permission failure detected", data: [
                    "stderr": trimmed,
                    "resolvedCommandPath": resolvedCommandPath
                ])
                finish(.failure(DesktopExecutorProbeError.permissionDenied(desktopExecutorPermissionGuidance(for: resolvedCommandPath.isEmpty ? config.commandPath : resolvedCommandPath))))
            }
        }
    }

    private func handleMessage(_ message: [String: Any]) throws {
        if let id = message["id"] as? Int {
            if let errorPayload = message["error"] as? [String: Any] {
                let serverMessage = errorPayload["message"] as? String ?? "macos-mcp 返回错误"
                throw DesktopExecutorProbeError.serverError(serverMessage)
            }

            guard let result = message["result"] as? [String: Any] else {
                throw DesktopExecutorProbeError.invalidServerResponse
            }

            if id == initializeRequestID {
                if let serverInfo = result["serverInfo"] as? [String: Any] {
                    serverName = serverInfo["name"] as? String ?? serverName
                    serverVersion = serverInfo["version"] as? String ?? serverVersion
                }
                // #region debug-point C:probe-initialize
                reportMacOSMCPDebug("C", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.handleMessage:initialize", message: "probe initialize response received", data: [
                    "probeID": probeID.uuidString,
                    "serverName": serverName,
                    "serverVersion": serverVersion
                ])
                // #endregion
                try sendInitializedNotification()
                try sendListTools()
                return
            }

            if id == listToolsRequestID {
                let tools = (result["tools"] as? [[String: Any]] ?? [])
                    .compactMap { $0["name"] as? String }
                // #region debug-point C:probe-tools
                reportMacOSMCPDebug("C", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.handleMessage:tools", message: "probe tools list received", data: [
                    "probeID": probeID.uuidString,
                    "toolCount": tools.count,
                    "sampleTools": Array(tools.prefix(8))
                ])
                // #endregion
                finish(.success(DesktopExecutorProbeResult(serverName: serverName, serverVersion: serverVersion, toolNames: tools)))
            }
            return
        }
    }

    private func handleTermination(_ process: Process) {
        guard !completed else { return }

        let stderrText = String(data: stderrBuffer, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let message = stderrText.isEmpty
            ? "macos-mcp 进程已退出（code: \(process.terminationStatus)）。"
            : stderrText
        // #region debug-point D:probe-termination
        reportMacOSMCPDebug("D", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.handleTermination", message: "probe process terminated", data: [
            "probeID": probeID.uuidString,
            "terminationStatus": process.terminationStatus,
            "reason": process.terminationReason.rawValue,
            "stderr": message
        ])
        // #endregion
        if looksLikeMacOSMCPPermissionError(message) {
            finish(.failure(DesktopExecutorProbeError.permissionDenied(desktopExecutorPermissionGuidance(for: resolvedCommandPath.isEmpty ? config.commandPath : resolvedCommandPath))))
            return
        }
        finish(.failure(DesktopExecutorProbeError.processExited(message)))
    }

    private func finish(_ result: Result<DesktopExecutorProbeResult, Error>) {
        guard !completed else { return }
        completed = true
        // #region debug-point C:probe-finish
        let outcome: [String: Any]
        switch result {
        case .success(let probe):
            outcome = [
                "status": "success",
                "serverName": probe.serverName,
                "serverVersion": probe.serverVersion,
                "toolCount": probe.toolNames.count
            ]
        case .failure(let error):
            outcome = [
                "status": "failure",
                "error": error.localizedDescription
            ]
        }
        reportMacOSMCPDebug("C", location: "M4BToolApp.swift:MacOSMCPConnectionProbe.finish", message: "probe finishing", data: outcome)
        // #endregion
        timeoutWorkItem?.cancel()
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        try? stdinPipe.fileHandleForWriting.close()
        try? stdoutPipe.fileHandleForReading.close()
        try? stderrPipe.fileHandleForReading.close()

        if process.isRunning {
            process.terminate()
        }

        MacOSMCPConnectionProbe.release(self)

        DispatchQueue.main.async {
            self.completion(result)
        }
    }
}

struct HermesSubmissionResult {
    let sessionID: String
    let storedSessionID: String?
    let status: String
}

enum HermesGatewayError: LocalizedError {
    case invalidURL(String)
    case connectionTimeout(String)
    case requestTimeout(String)
    case invalidResponse(String)
    case serverError(String)
    case websocketError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let message),
             .connectionTimeout(let message),
             .requestTimeout(let message),
             .invalidResponse(let message),
             .serverError(let message),
             .websocketError(let message):
            return message
        }
    }
}

final class HermesGatewayClient {
    private let session: URLSession
    private let websocketTask: URLSessionWebSocketTask
    private let connectTimeout: TimeInterval
    private let taskTimeout: TimeInterval
    private var nextRequestID = 1
    private var bufferedMessages: [[String: Any]] = []

    init(url: URL, accessToken: String?, connectTimeout: TimeInterval, taskTimeout: TimeInterval) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = max(connectTimeout, 10)
        configuration.timeoutIntervalForResource = max(taskTimeout, 30)
        session = URLSession(configuration: configuration)

        let requestURL = HermesGatewayClient.requestURL(baseURL: url, accessToken: accessToken)
        let request = URLRequest(url: requestURL)
        websocketTask = session.webSocketTask(with: request)
        self.connectTimeout = connectTimeout
        self.taskTimeout = taskTimeout
    }

    deinit {
        close()
    }

    func submitLocalAudioPathPrompt(audioPath: String, promptTemplate: String) throws -> HermesSubmissionResult {
        websocketTask.resume()
        try waitForGatewayReady()

        let sessionTitle = "AudioAgent \(URL(fileURLWithPath: audioPath).lastPathComponent)"
        let sessionResult = try sendRequest(
            method: "session.create",
            params: [
                "title": sessionTitle,
                "cwd": URL(fileURLWithPath: audioPath).deletingLastPathComponent().path,
                "close_on_disconnect": false
            ],
            timeout: connectTimeout
        )

        guard let sessionID = sessionResult["session_id"] as? String, !sessionID.isEmpty else {
            throw HermesGatewayError.invalidResponse("Hermes 未返回 session_id")
        }

        let promptText = buildPromptText(audioPath: audioPath, promptTemplate: promptTemplate)
        let submitResult = try sendRequest(
            method: "prompt.submit",
            params: [
                "session_id": sessionID,
                "text": promptText
            ],
            timeout: taskTimeout
        )

        let status = (submitResult["status"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "streaming"
        let storedSessionID = sessionResult["stored_session_id"] as? String
        return HermesSubmissionResult(sessionID: sessionID, storedSessionID: storedSessionID, status: status)
    }

    func close() {
        websocketTask.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }

    private func buildPromptText(audioPath: String, promptTemplate: String) -> String {
        let resolvedTemplate = promptTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? AnalysisConfig.default.clawPromptTemplate
            : promptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)

        return """
        \(resolvedTemplate)

        当前来自 AudioAgent 的本机录音文件路径如下，请直接读取并分析该音频文件：
        \(audioPath)

        说明：
        - 当前集成版本先走本机路径引用，不通过 WebSocket 上传文件内容
        - 如果路径可访问，请继续完成转写或分析
        - 若需要远程文件上传，将在下一版补充 file.attach / data_url 方案
        """
    }

    private func waitForGatewayReady() throws {
        let deadline = Date().addingTimeInterval(connectTimeout)
        while deadline.timeIntervalSinceNow > 0 {
            let message = try readNextMessage(timeout: max(0.2, deadline.timeIntervalSinceNow))
            if let method = message["method"] as? String,
               method == "event",
               let params = message["params"] as? [String: Any],
               let eventType = params["type"] as? String,
               eventType == "gateway.ready" {
                return
            }
        }
        throw HermesGatewayError.connectionTimeout("连接 Hermes 超时，未收到 gateway.ready")
    }

    private func sendRequest(method: String, params: [String: Any], timeout: TimeInterval) throws -> [String: Any] {
        let requestID = nextRequestID
        nextRequestID += 1

        try sendObject([
            "jsonrpc": "2.0",
            "id": requestID,
            "method": method,
            "params": params
        ])

        let deadline = Date().addingTimeInterval(timeout)
        while deadline.timeIntervalSinceNow > 0 {
            let message = try readNextMessage(timeout: max(0.2, deadline.timeIntervalSinceNow))
            guard matchesRequestID(message, requestID: requestID) else {
                continue
            }

            if let errorPayload = message["error"] as? [String: Any] {
                let serverMessage = errorPayload["message"] as? String ?? "\(method) 调用失败"
                throw HermesGatewayError.serverError("Hermes 返回错误：\(serverMessage)")
            }

            guard let result = message["result"] as? [String: Any] else {
                throw HermesGatewayError.invalidResponse("Hermes 的 \(method) 返回格式无效")
            }
            return result
        }

        throw HermesGatewayError.requestTimeout("等待 Hermes 的 \(method) 响应超时")
    }

    private func matchesRequestID(_ message: [String: Any], requestID: Int) -> Bool {
        if let id = message["id"] as? Int {
            return id == requestID
        }
        if let id = message["id"] as? String, let parsed = Int(id) {
            return parsed == requestID
        }
        return false
    }

    private func sendObject(_ object: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [])
        guard let text = String(data: data, encoding: .utf8) else {
            throw HermesGatewayError.invalidResponse("无法序列化 Hermes 请求")
        }

        let semaphore = DispatchSemaphore(value: 0)
        var sendError: Error?
        websocketTask.send(.string(text)) { error in
            sendError = error
            semaphore.signal()
        }

        if semaphore.wait(timeout: .now() + max(connectTimeout, 5)) == .timedOut {
            throw HermesGatewayError.requestTimeout("向 Hermes 发送请求超时")
        }
        if let sendError {
            throw HermesGatewayError.websocketError("发送 Hermes 请求失败：\(sendError.localizedDescription)")
        }
    }

    private func readNextMessage(timeout: TimeInterval) throws -> [String: Any] {
        if !bufferedMessages.isEmpty {
            return bufferedMessages.removeFirst()
        }

        let semaphore = DispatchSemaphore(value: 0)
        var receivedObject: [String: Any]?
        var receiveError: Error?

        websocketTask.receive { result in
            defer { semaphore.signal() }

            switch result {
            case .failure(let error):
                receiveError = error
            case .success(let message):
                do {
                    let payloads = try HermesGatewayClient.decodeObjects(from: message)
                    if payloads.isEmpty {
                        receiveError = HermesGatewayError.invalidResponse("Hermes 返回了空消息")
                    } else {
                        receivedObject = payloads.first
                        if payloads.count > 1 {
                            self.bufferedMessages.append(contentsOf: payloads.dropFirst())
                        }
                    }
                } catch {
                    receiveError = error
                }
            }
        }

        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            throw HermesGatewayError.requestTimeout("等待 Hermes 返回消息超时")
        }
        if let receiveError {
            throw HermesGatewayError.websocketError("接收 Hermes 消息失败：\(receiveError.localizedDescription)")
        }
        guard let receivedObject else {
            throw HermesGatewayError.invalidResponse("Hermes 返回了无法识别的消息")
        }
        return receivedObject
    }

    private static func decodeObjects(from message: URLSessionWebSocketTask.Message) throws -> [[String: Any]] {
        let rawText: String
        switch message {
        case .string(let text):
            rawText = text
        case .data(let data):
            guard let text = String(data: data, encoding: .utf8) else {
                throw HermesGatewayError.invalidResponse("Hermes 返回了无法解析的二进制消息")
            }
            rawText = text
        @unknown default:
            throw HermesGatewayError.invalidResponse("Hermes 返回了未知消息类型")
        }

        let lines = rawText
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let payloads = lines.isEmpty ? [rawText.trimmingCharacters(in: .whitespacesAndNewlines)] : lines

        return try payloads.map { line in
            guard let data = line.data(using: .utf8),
                  let object = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
                throw HermesGatewayError.invalidResponse("Hermes 返回了无效 JSON：\(line.prefix(120))")
            }
            return object
        }
    }

    private static func requestURL(baseURL: URL, accessToken: String?) -> URL {
        let trimmedToken = accessToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedToken.isEmpty,
              var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return baseURL
        }

        let existingNames = Set((components.queryItems ?? []).map { $0.name.lowercased() })
        if existingNames.contains("token") || existingNames.contains("ticket") || existingNames.contains("internal") {
            return components.url ?? baseURL
        }

        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: "token", value: trimmedToken))
        components.queryItems = items
        return components.url ?? baseURL
    }
}


class AppDelegate: NSResponder, NSApplicationDelegate, NSWindowDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    var window: NSWindow!
    var webView: WKWebView!
    let supportedAudioExtensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "ogg", "flac", "wav", "wma", "opus", "aiff", "aif", "aifc", "caf", "mp4"]
    
    // Status Bar & Recording State
    var statusItem: NSStatusItem!
    var wirelessManager: WirelessTransferManager?
    var isRecording = false
    var isRecordingPaused = false
    var recordingMode: String? // "standard" or "meeting"
    
    // Recorders
    var standardRecorder = SimpleAudioRecorder()
    var meetingRecorder: Any? // AudioCaptureManager
    var appListenBox: Any?
    
    var blinkTimer: Timer?
    let appVersion = "2.2.0"
    var previewURL: URL?
    static let recordDirDefaultsKey = "audioagent.record-directory"
    static let analysisConfigDefaultsKey = "audioagent.analysis-config"
    static let analysisRecordsDefaultsKey = "audioagent.analysis-records"
    static let displayConfigDefaultsKey = "audioagent.display-config"
    static let desktopExecutorConfigDefaultsKey = "audioagent.desktop-executor-config"
    var recordDir: String = AppDelegate.initialRecordDirectory()
    var analysisConfig: AnalysisConfig = AppDelegate.initialAnalysisConfig()
    var analysisRecords: [String: AnalysisRecord] = AppDelegate.initialAnalysisRecords()
    var displayConfig: DisplayConfig = AppDelegate.initialDisplayConfig()
    var desktopExecutorConfig: DesktopExecutorConfig = AppDelegate.initialDesktopExecutorConfig()

    static func initialRecordDirectory() -> String {
        if let storedPath = UserDefaults.standard.string(forKey: recordDirDefaultsKey), !storedPath.isEmpty {
            ensureDirectoryExists(path: storedPath)
            return storedPath
        }

        let paths = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
        let dir = paths[0].appendingPathComponent("recordfile").path
        ensureDirectoryExists(path: dir)
        return dir
    }

    static func ensureDirectoryExists(path: String) {
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: nil)
    }

    static func initialAnalysisConfig() -> AnalysisConfig {
        guard let data = UserDefaults.standard.data(forKey: analysisConfigDefaultsKey),
              let config = try? JSONDecoder().decode(AnalysisConfig.self, from: data) else {
            return .default
        }
        return config
    }

    static func initialAnalysisRecords() -> [String: AnalysisRecord] {
        guard let data = UserDefaults.standard.data(forKey: analysisRecordsDefaultsKey),
              let records = try? JSONDecoder().decode([String: AnalysisRecord].self, from: data) else {
            return [:]
        }
        return records
    }

    static func initialDisplayConfig() -> DisplayConfig {
        guard let data = UserDefaults.standard.data(forKey: displayConfigDefaultsKey),
              let config = try? JSONDecoder().decode(DisplayConfig.self, from: data) else {
            return .default
        }
        return config
    }

    static func initialDesktopExecutorConfig() -> DesktopExecutorConfig {
        guard let data = UserDefaults.standard.data(forKey: desktopExecutorConfigDefaultsKey),
              let config = try? JSONDecoder().decode(DesktopExecutorConfig.self, from: data) else {
            return .default
        }
        return config
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        print("AudioAgent v\(appVersion) 启动中...")
        setupStatusBar()
        setupGlobalHotkeys()
        
        // Setup Wireless Transfer
        wirelessManager = WirelessTransferManager()
        wirelessManager?.onFileReceived = { [weak self] tempPath in
            guard let self = self else { return }
            let fileName = "iPhone_\(Int(Date().timeIntervalSince1970)).m4a"
            let destinationPath = (self.recordDir as NSString).appendingPathComponent(fileName)
            
            do {
                if FileManager.default.fileExists(atPath: destinationPath) {
                    try? FileManager.default.removeItem(atPath: destinationPath)
                }
                try FileManager.default.moveItem(atPath: tempPath, toPath: destinationPath)
                print("手机录音已同步: \(destinationPath)")
                
                // Refresh WebView
                DispatchQueue.main.async {
                    self.webView.evaluateJavaScript("if(window.loadAllFiles) window.loadAllFiles(true);", completionHandler: nil)
                }
            } catch {
                print("搬移同步文件失败: \(error.localizedDescription)")
            }
        }
        wirelessManager?.start()
        
        // Window Setup
        let rect = NSRect(x: 0, y: 0, width: 1200, height: 800)
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.delegate = self; window.center(); window.title = "AudioAgent"
        window.setFrameAutosaveName("MainWindow"); window.isReleasedWhenClosed = false 

        let webConfiguration = WKWebViewConfiguration()
        let contentController = WKUserContentController()
        contentController.add(self, name: "directoryPicker")
        contentController.add(self, name: "changeRecordDirectory")
        contentController.add(self, name: "openDirectory")
        contentController.add(self, name: "previewFile")
        contentController.add(self, name: "startRecording")
        if #available(macOS 12.3, *) {
            contentController.add(self, name: "startMeetingRecording")
        }
        contentController.add(self, name: "stopRecording")
        contentController.add(self, name: "pauseRecording")
        contentController.add(self, name: "importFiles")
        contentController.add(self, name: "listRecordings")
        contentController.add(self, name: "renameRecording")
        contentController.add(self, name: "deleteRecordings")
        contentController.add(self, name: "getAnalysisConfig")
        contentController.add(self, name: "saveAnalysisConfig")
        contentController.add(self, name: "getDisplayConfig")
        contentController.add(self, name: "saveDisplayConfig")
        contentController.add(self, name: "getDesktopExecutorConfig")
        contentController.add(self, name: "saveDesktopExecutorConfig")
        contentController.add(self, name: "testDesktopExecutorConnection")
        contentController.add(self, name: "runAnalysis")
        if #available(macOS 14.2, *) {
            contentController.add(self, name: "startSystemRecording")
            contentController.add(self, name: "watchAudioSources")
            contentController.add(self, name: "unwatchAudioSources")
            contentController.add(self, name: "startAppListen")
            contentController.add(self, name: "stopAppListen")
            contentController.add(self, name: "stopAllAppListen")
        }
        
        var varsScript = "window.recordPath='\(self.recordDir.replacingOccurrences(of:"'",with:"\\'"))';"
        if #available(macOS 14.2, *) {
            varsScript += "window.__audioagentAppListen=true;"
        }
        contentController.addUserScript(WKUserScript(source: varsScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webConfiguration.userContentController = contentController

        webView = WKWebView(frame: window.contentView!.bounds, configuration: webConfiguration)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self; webView.uiDelegate = self
        window.contentView?.addSubview(webView)
        
        // Add Cmd+R local listener for refresh
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { (event) -> NSEvent? in
            if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "r" {
                self.webView.reload()
                return nil
            }
            return event
        }
        
        setupMenuBar()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        DispatchQueue.global(qos: .userInitiated).async { self.prepareEnvironment() }
        
        // Setup Standard Recorder
        standardRecorder.onFinish = { [weak self] path in self?.handleRecordingFinished(path: path) }
        standardRecorder.onError = { [weak self] error in DispatchQueue.main.async { self?.showAlert(message: error) } }
        
        // Setup Meeting Recorder (Lazy initialisation inside action if needed, but we can set callback here)
        if #available(macOS 12.3, *) {
            let manager = AudioCaptureManager()
            manager.onFinish = { [weak self] path in self?.handleRecordingFinished(path: path) }
            manager.onError = { [weak self] error in
                DispatchQueue.main.async { self?.abortFailedRecording(message: error) }
            }
            self.meetingRecorder = manager
        }
        if #available(macOS 14.2, *) {
            appListenController = AppListenController(owner: self)
        }
    }

    @available(macOS 14.2, *)
    var appListenController: AppListenController? {
        get { appListenBox as? AppListenController }
        set { appListenBox = newValue }
    }

    func setAppListenActive(_ active: Bool) {
        guard !isRecording, let button = statusItem?.button else { return }
        button.title = active ? "🎧" : "🎙️"
    }

    func notifyWebRecordingMode(_ mode: String?) {
        let script: String
        if let mode = mode {
            let escaped = mode.replacingOccurrences(of: "'", with: "\\'")
            script = "if(window.onRecordingMode){window.onRecordingMode('\(escaped)');}"
        } else {
            script = "if(window.onRecordingMode){window.onRecordingMode(null);}"
        }
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    func notifyWebRecordingStarted(mode: String) {
        notifyWebRecordingMode(mode)
        webView.evaluateJavaScript("if(window.onRecordingStatus) window.onRecordingStatus(true);", completionHandler: nil)
    }

    func handleRecordingFinished(path: String) {
        DispatchQueue.main.async {
            self.isRecording = false
            self.recordingMode = nil
            self.stopBlinking()
            self.notifyWebRecordingMode(nil)
            self.webView.evaluateJavaScript("if(window.onRecordingStatus) window.onRecordingStatus(false, '\(path.replacingOccurrences(of: "'", with: "\\'"))');", completionHandler: nil)
            self.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if self.analysisConfig.autoAnalyzeAfterRecording {
                self.triggerAnalysis(for: path, target: self.analysisConfig.defaultTarget, requestId: nil, initiatedByUser: false)
            }
        }
    }

    func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.title = "🎙️"
            button.action = #selector(statusBarClicked)
        }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Open AudioAgent", action: #selector(showMainWindow), keyEquivalent: "a"))
        menu.addItem(NSMenuItem.separator())
        
        // Standard Recording (^R)
        let startStandard = NSMenuItem(title: "Start Recording (^R)", action: #selector(startStandardRecording), keyEquivalent: "r")
        startStandard.keyEquivalentModifierMask = .control
        menu.addItem(startStandard)
        
        if #available(macOS 12.3, *) {
            let meetingTitle = displayConfig.language == "zh" ? "会议录音（系统 + 麦克风）" : "Meeting (System + Mic)"
            let startMeeting = NSMenuItem(title: meetingTitle, action: #selector(startMeetingRecording), keyEquivalent: "m")
            startMeeting.keyEquivalentModifierMask = .control
            menu.addItem(startMeeting)
        }
        
        let pauseItem = NSMenuItem(title: "Pause / Resume Recording (^P)", action: #selector(togglePauseRecordingAction), keyEquivalent: "p")
        pauseItem.keyEquivalentModifierMask = .control
        menu.addItem(pauseItem)

        let stopItem = NSMenuItem(title: "Stop Recording (^S)", action: #selector(stopRecordingAction), keyEquivalent: "s")
        stopItem.keyEquivalentModifierMask = .control
        menu.addItem(stopItem)

        if #available(macOS 14.2, *) {
            let listenTitle = displayConfig.language == "zh" ? "监听程序声音" : "Listen to App Audio"
            menu.addItem(NSMenuItem(title: listenTitle, action: #selector(showAppListen), keyEquivalent: ""))
        }
        
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    @objc func statusBarClicked() { showMainWindow() }
    @objc func showMainWindow() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showAppListen() {
        showMainWindow()
        webView?.evaluateJavaScript("if(window.setRecordMode){window.setRecordMode('system');}", completionHandler: nil)
    }

    @objc func startStandardRecording() {
        if #available(macOS 14.2, *), appListenController?.blockIfListening() == true { return }
        if isRecording { return }
        let filename = "Simple_Record_\(Int(Date().timeIntervalSince1970)).m4a"
        let path = URL(fileURLWithPath: recordDir).appendingPathComponent(filename).path
        isRecording = true
        isRecordingPaused = false
        recordingMode = "standard"
        startBlinking()
        standardRecorder.start(outputPath: path)
        notifyWebRecordingStarted(mode: "mic")
    }

    func openPrivacySettings(_ anchor: String) {
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?\(anchor)",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(anchor)"
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) { return }
        }
    }

    func screenCapturePermissionGuidance() -> String {
        if displayConfig.language == "zh" {
            return "会议模式需要「录屏与系统音频录音」权限。按应用监听用的是系统音频，和这项不是同一次授权。系统提示「用户拒绝 TCC」时，设置里的开关仍可能显示为打开：这份程序每次重新编译后签名都会变，旧授权对不上当前正在运行的 AudioAgent。请先关掉列表中的 AudioAgent，完全退出应用，再重新打开开关。若有多条，只保留当前这份。"
        }
        return "Meeting mode needs Screen & System Audio Recording. Per-app listen uses a different grant. A “user declined TCC” error can appear while the switch still looks on, because each rebuild changes the app signature and the old grant no longer matches this AudioAgent. Turn AudioAgent off, quit the app, then turn it back on. If several entries exist, keep only this copy."
    }

    func abortFailedRecording(message: String) {
        let normalized = message.lowercased()
        let tccDenied = normalized.contains("tcc") || normalized.contains("declined") || normalized.contains("permission")
        if isRecording {
            let mode = recordingMode
            isRecording = false
            isRecordingPaused = false
            recordingMode = nil
            stopBlinking()
            notifyWebRecordingMode(nil)
            webView.evaluateJavaScript("if(window.onRecordingStatus) window.onRecordingStatus(false);", completionHandler: nil)
            if mode == "meeting" {
                if #available(macOS 14.2, *), let mixer = meetingRecorder as? MeetingMixRecorder {
                    mixer.stop()
                } else if #available(macOS 12.3, *), let manager = meetingRecorder as? AudioCaptureManager {
                    manager.stopCapture()
                }
            } else if mode == "standard" {
                standardRecorder.stop()
            }
        }
        if tccDenied {
            showAlert(message: screenCapturePermissionGuidance())
            openPrivacySettings("Privacy_ScreenCapture")
        } else {
            showAlert(message: message)
        }
    }

    func beginMeetingMix(path: String) {
        guard #available(macOS 14.2, *) else { return }
        let mixer = MeetingMixRecorder()
        let chinese = displayConfig.language == "zh"
        mixer.onFinish = { [weak self] path in self?.handleRecordingFinished(path: path) }
        mixer.onError = { [weak self] error in
            DispatchQueue.main.async { self?.abortFailedRecording(message: error) }
        }
        do {
            try mixer.start(outputPath: path, includeMicrophone: true, chinese: chinese)
        } catch {
            showAlert(message: error.localizedDescription)
            return
        }
        meetingRecorder = mixer
        isRecording = true
        isRecordingPaused = false
        recordingMode = "meeting"
        startBlinking()
        notifyWebRecordingStarted(mode: "system")
    }

    func beginMeetingCapture(path: String, uiMode: String) {
        guard #available(macOS 12.3, *), let manager = meetingRecorder as? AudioCaptureManager else { return }
        manager.onStarted = { [weak self] in
            guard let self = self, !self.isRecording else { return }
            self.isRecording = true
            self.isRecordingPaused = false
            self.recordingMode = "meeting"
            self.startBlinking()
            self.notifyWebRecordingStarted(mode: uiMode)
        }
        manager.startCapture(outputPath: path)
    }

    @objc func startMeetingRecording() {
        if #available(macOS 14.2, *), appListenController?.blockIfListening() == true { return }
        if isRecording { return }
        let filename = "Meeting_Record_\(Int(Date().timeIntervalSince1970)).m4a"
        let path = URL(fileURLWithPath: recordDir).appendingPathComponent(filename).path

        guard #available(macOS 12.3, *) else {
            showAlert(message: displayConfig.language == "zh"
                ? "会议录音需要 macOS 12.3 或更高版本。"
                : "Meeting recording requires macOS 12.3 or newer.")
            return
        }

        let startAfterPermissions = { [weak self] in
            guard let self = self else { return }
            if #available(macOS 14.2, *) {
                self.beginMeetingMix(path: path)
                return
            }
            let uiMode = "system_only"
            self.showAlert(message: self.displayConfig.language == "zh"
                ? "当前系统版本会议模式仅录制系统声音；macOS 14.2 及以上才会同时混入麦克风。"
                : "On this macOS version meeting mode captures system audio only; microphone mix requires macOS 14.2 or newer.")
            self.beginMeetingCapture(path: path, uiMode: uiMode)
        }

        if #available(macOS 15.0, *) {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if !granted {
                        let message = self.displayConfig.language == "zh"
                            ? "会议模式还需要麦克风权限。请到系统设置 → 隐私与安全性 → 麦克风，允许 AudioAgent。"
                            : "Meeting mode also needs microphone access. Allow AudioAgent in System Settings → Privacy & Security → Microphone."
                        self.showAlert(message: message)
                        self.openPrivacySettings("Privacy_Microphone")
                        return
                    }
                    startAfterPermissions()
                }
            }
        } else {
            startAfterPermissions()
        }
    }

    @objc func togglePauseRecordingAction() {
        guard isRecording, recordingMode == "standard" else { return }
        isRecordingPaused.toggle()
        if isRecordingPaused {
            standardRecorder.pause()
            pauseBlinking()
        } else {
            standardRecorder.resume()
            startBlinking()
        }
        webView.evaluateJavaScript("if(window.onRecordingPause) window.onRecordingPause(\(isRecordingPaused));", completionHandler: nil)
    }

    @objc func stopRecordingAction() {
        if !isRecording {
            if #available(macOS 14.2, *) {
                appListenController?.stopAll()
            }
            return
        }
        let mode = recordingMode
        isRecording = false
        isRecordingPaused = false
        recordingMode = nil
        stopBlinking()

        if mode == "standard" {
            standardRecorder.stop()
        } else if mode == "meeting" {
            webView.evaluateJavaScript("if(window.onRecordingStopping) window.onRecordingStopping();", completionHandler: nil)
            if #available(macOS 14.2, *), let mixer = meetingRecorder as? MeetingMixRecorder {
                mixer.stop()
            } else if #available(macOS 12.3, *), let manager = meetingRecorder as? AudioCaptureManager {
                manager.stopCapture()
            }
        }
    }

    func startBlinking() {
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let button = self?.statusItem.button else { return }
            button.title = (button.title == "🎙️") ? "🔴" : "🎙️"
        }
    }

    func stopBlinking() {
        blinkTimer?.invalidate(); blinkTimer = nil
        statusItem.button?.title = "🎙️"
    }

    func pauseBlinking() {
        blinkTimer?.invalidate(); blinkTimer = nil
        statusItem.button?.title = "⏸️"
    }

    func setupGlobalHotkeys() {
        var startHotKeyRef: EventHotKeyRef?
        var stopHotKeyRef: EventHotKeyRef?
        var pauseHotKeyRef: EventHotKeyRef?
        let gStart = EventHotKeyID(signature: OSType(0x52454353), id: 1)
        let gStop = EventHotKeyID(signature: OSType(0x52454354), id: 2)
        let gPause = EventHotKeyID(signature: OSType(0x52454350), id: 3)
        RegisterEventHotKey(UInt32(kVK_ANSI_R), UInt32(controlKey), gStart, GetApplicationEventTarget(), 0, &startHotKeyRef)
        RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(controlKey), gStop, GetApplicationEventTarget(), 0, &stopHotKeyRef)
        RegisterEventHotKey(UInt32(kVK_ANSI_P), UInt32(controlKey), gPause, GetApplicationEventTarget(), 0, &pauseHotKeyRef)

        let handler: EventHandlerUPP = { (_, event, nil) -> OSStatus in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let d = NSApp.delegate as? AppDelegate
            if hk.id == 1 { d?.startStandardRecording() }
            else if hk.id == 2 { d?.stopRecordingAction() }
            else if hk.id == 3 { d?.togglePauseRecordingAction() }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), handler, 1, [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))], nil, nil)
    }

    func prepareEnvironment() {
        DispatchQueue.main.async {
            self.loadBundledInterface()
        }
    }

    func loadBundledInterface() {
        let webDir = URL(fileURLWithPath: Bundle.main.resourcePath!, isDirectory: true).appendingPathComponent("web", isDirectory: true)
        let indexURL = webDir.appendingPathComponent("index.html")
        webView.loadFileURL(indexURL, allowingReadAccessTo: webDir)
    }

    func setupMenuBar() {
        let m = NSMenu(); let am = NSMenuItem(); m.addItem(am); let appM = NSMenu()
        appM.addItem(withTitle: "About AudioAgent", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appM.addItem(NSMenuItem.separator()); appM.addItem(withTitle: "Quit AudioAgent", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        am.submenu = appM; let wm = NSMenuItem(); m.addItem(wm); let winM = NSMenu(title: "Window")
        winM.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        winM.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")); wm.submenu = winM; NSApp.mainMenu = m
    }
    func showAlert(message m: String) { let a = NSAlert(); a.messageText = "AudioAgent"; a.informativeText = m; a.addButton(withTitle: "OK"); a.runModal() }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { return true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.delegate = self; panel.dataSource = self }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { return false }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows f: Bool) -> Bool { if !f { window?.makeKeyAndOrderFront(nil) }; NSApp.activate(ignoringOtherApps: true); return true }
}

extension AppDelegate: WKNavigationDelegate {
    func webView(_ wv: WKWebView, didFinish n: WKNavigation!) { }
}

extension AppDelegate: WKScriptMessageHandler {
    func userContentController(_ uc: WKUserContentController, didReceive m: WKScriptMessage) {
        print("WEB_DEBUG: Received message '\(m.name)'")
        if m.name == "directoryPicker" { showDirectoryPicker() }
        else if m.name == "changeRecordDirectory" { showRecordDirectoryPicker() }
        else if m.name == "openDirectory", let b = m.body as? [String: Any], let p = b["path"] as? String { openInFinder(path: p) }
        else if m.name == "previewFile", let b = m.body as? [String: Any], let p = b["path"] as? String { previewFile(path: p) }
        else if m.name == "startRecording" { startStandardRecording() }
        else if m.name == "startMeetingRecording" { startMeetingRecording() }
        else if m.name == "stopRecording" { stopRecordingAction() }
        else if m.name == "pauseRecording" { togglePauseRecordingAction() }
        else if m.name == "startSystemRecording" || m.name == "watchAudioSources" {
            if #available(macOS 14.2, *) { appListenController?.watch() }
        }
        else if m.name == "unwatchAudioSources" {
            if #available(macOS 14.2, *) { appListenController?.unwatch() }
        }
        else if m.name == "startAppListen" {
            if #available(macOS 14.2, *) { appListenController?.start(pid: scriptPid(m.body)) }
        }
        else if m.name == "stopAppListen" {
            if #available(macOS 14.2, *) { appListenController?.stop(pid: scriptPid(m.body)) }
        }
        else if m.name == "stopAllAppListen" {
            if #available(macOS 14.2, *) { appListenController?.stopAll() }
        }
        else if m.name == "importFiles", let b = m.body as? [String: Any], let dirs = b["directories"] as? [String] { importFiles(knownDirs: dirs) }
        else if m.name == "listRecordings", let b = m.body as? [String: Any], let p = b["path"] as? String, let requestId = b["requestId"] as? String { listRecordings(in: p, requestId: requestId) }
        else if m.name == "renameRecording", let b = m.body as? [String: Any], let oldPath = b["oldPath"] as? String, let newName = b["newName"] as? String, let requestId = b["requestId"] as? String { renameRecording(oldPath: oldPath, newName: newName, requestId: requestId) }
        else if m.name == "deleteRecordings", let b = m.body as? [String: Any], let paths = b["paths"] as? [String], let requestId = b["requestId"] as? String { deleteRecordings(paths: paths, requestId: requestId) }
        else if m.name == "getAnalysisConfig", let b = m.body as? [String: Any], let requestId = b["requestId"] as? String { respondToNativeRequest(requestId: requestId, payload: ["success": true, "config": analysisConfigPayload()]) }
        else if m.name == "saveAnalysisConfig", let b = m.body as? [String: Any], let config = b["config"] as? [String: Any], let requestId = b["requestId"] as? String { saveAnalysisConfig(from: config, requestId: requestId) }
        else if m.name == "getDisplayConfig", let b = m.body as? [String: Any], let requestId = b["requestId"] as? String { respondToNativeRequest(requestId: requestId, payload: ["success": true, "config": displayConfigPayload()]) }
        else if m.name == "saveDisplayConfig", let b = m.body as? [String: Any], let config = b["config"] as? [String: Any], let requestId = b["requestId"] as? String { saveDisplayConfig(from: config, requestId: requestId) }
        else if m.name == "getDesktopExecutorConfig", let b = m.body as? [String: Any], let requestId = b["requestId"] as? String { respondToNativeRequest(requestId: requestId, payload: ["success": true, "config": desktopExecutorConfigPayload()]) }
        else if m.name == "saveDesktopExecutorConfig", let b = m.body as? [String: Any], let config = b["config"] as? [String: Any], let requestId = b["requestId"] as? String { saveDesktopExecutorConfig(from: config, requestId: requestId) }
        else if m.name == "testDesktopExecutorConnection", let b = m.body as? [String: Any], let requestId = b["requestId"] as? String {
            // #region debug-point B:webview-handler
            reportMacOSMCPDebug("B", location: "M4BToolApp.swift:didReceive:testDesktopExecutorConnection", message: "received testDesktopExecutorConnection from webview", data: [
                "requestId": requestId
            ])
            // #endregion
            testDesktopExecutorConnection(requestId: requestId)
        }
        else if m.name == "runAnalysis", let b = m.body as? [String: Any], let path = b["path"] as? String, let requestId = b["requestId"] as? String {
            let target = (b["target"] as? String).flatMap(AnalysisTarget.init(rawValue:))
            triggerAnalysis(for: path, target: target ?? analysisConfig.defaultTarget, requestId: requestId, initiatedByUser: true)
        }
    }
    
    func importFiles(knownDirs: [String]) {
        let op = NSOpenPanel()
        op.allowsMultipleSelection = true
        op.canChooseDirectories = false
        op.canChooseFiles = true
        op.allowedFileTypes = Array(supportedAudioExtensions).sorted()
        
        op.begin { [weak self] res in
            guard let self = self, res == .OK else { return }
            
            var importedCount = 0
            var skippedCount = 0
            let recordDirURL = URL(fileURLWithPath: self.recordDir)
            
            for url in op.urls {
                let path = url.path
                // Check if file is in known directories
                var alreadyExists = false
                for dir in knownDirs {
                    if path.hasPrefix(dir) {
                        alreadyExists = true
                        break
                    }
                }
                
                // Also check if strictly equal to recordDir (though checking prefix covers it usually, but let's be safe)
                if !alreadyExists && path.hasPrefix(self.recordDir) {
                    alreadyExists = true
                }
                
                if alreadyExists {
                    skippedCount += 1
                    continue
                }
                
                // Copy to official directory
                let fileName = url.lastPathComponent
                var destURL = recordDirURL.appendingPathComponent(fileName)
                
                // Handle Name Collision
                if FileManager.default.fileExists(atPath: destURL.path) {
                    let name = url.deletingPathExtension().lastPathComponent
                    let ext = url.pathExtension
                    let timestamp = Int(Date().timeIntervalSince1970)
                    destURL = recordDirURL.appendingPathComponent("\(name)_\(timestamp).\(ext)")
                }
                
                do {
                    try FileManager.default.copyItem(at: url, to: destURL)
                    importedCount += 1
                } catch {
                    print("Error copying file \(url.path): \(error)")
                }
            }
            
            DispatchQueue.main.async {
                self.webView.evaluateJavaScript("window.onImportFinished(\(importedCount), \(skippedCount));", completionHandler: nil)
            }
        }
    }

    func listRecordings(in directory: String, requestId: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard FileManager.default.fileExists(atPath: directory) else {
                self.respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": "目录不存在或无效"])
                return
            }

            let rootURL = URL(fileURLWithPath: directory, isDirectory: true)
            guard let enumerator = FileManager.default.enumerator(at: rootURL, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey], options: [.skipsHiddenFiles]) else {
                self.respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": "读取目录失败"])
                return
            }

            var files: [[String: Any]] = []
            for case let fileURL as URL in enumerator {
                let ext = fileURL.pathExtension.lowercased()
                if !self.supportedAudioExtensions.contains(ext) { continue }
                let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey])
                if values?.isRegularFile != true { continue }

                let asset = AVURLAsset(url: fileURL)
                let durationSeconds = CMTimeGetSeconds(asset.duration)
                let safeDuration = durationSeconds.isFinite && durationSeconds > 0 ? durationSeconds : 0
                let modifiedAt = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
                let createdAt = values?.creationDate?.timeIntervalSince1970 ?? modifiedAt

                var filePayload: [String: Any] = [
                    "name": fileURL.lastPathComponent,
                    "path": fileURL.path,
                    "size": values?.fileSize ?? 0,
                    "mtime": modifiedAt,
                    "birthtime": createdAt,
                    "duration": safeDuration,
                    "durationStr": self.formatDuration(safeDuration)
                ]
                if let analysisRecord = self.analysisRecords[fileURL.path] {
                    filePayload["analysis"] = self.analysisRecordPayload(analysisRecord)
                }
                files.append(filePayload)
            }

            files.sort { (left, right) in
                let leftMTime = left["mtime"] as? Double ?? 0
                let rightMTime = right["mtime"] as? Double ?? 0
                return leftMTime > rightMTime
            }

            self.respondToNativeRequest(requestId: requestId, payload: [
                "success": true,
                "directory": directory,
                "files": files,
                "count": files.count
            ])
        }
    }

    func renameRecording(oldPath: String, newName: String, requestId: String) {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: oldPath) else {
            respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": "原始文件不存在"])
            return
        }

        let oldURL = URL(fileURLWithPath: oldPath)
        let sanitizedBase = ((newName as NSString).deletingPathExtension)
            .components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|"))
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !sanitizedBase.isEmpty else {
            respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": "无效的文件名"])
            return
        }

        let newFilename = oldURL.pathExtension.isEmpty ? sanitizedBase : "\(sanitizedBase).\(oldURL.pathExtension)"
        let newURL = oldURL.deletingLastPathComponent().appendingPathComponent(newFilename)

        if newURL.path != oldURL.path && fileManager.fileExists(atPath: newURL.path) {
            respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": "目标文件名已存在"])
            return
        }

        do {
            try fileManager.moveItem(at: oldURL, to: newURL)
            if var record = analysisRecords.removeValue(forKey: oldURL.path) {
                record.path = newURL.path
                record.updatedAt = Date().timeIntervalSince1970
                analysisRecords[newURL.path] = record
                persistAnalysisRecords()
            }
            respondToNativeRequest(requestId: requestId, payload: [
                "success": true,
                "newPath": newURL.path,
                "newName": newURL.lastPathComponent
            ])
        } catch {
            respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": "重命名失败"])
        }
    }

    func deleteRecordings(paths: [String], requestId: String) {
        guard !paths.isEmpty else {
            respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": "未指定要删除的文件"])
            return
        }

        let fileManager = FileManager.default
        var deletedCount = 0
        var errors: [String] = []

        for path in paths {
            guard !path.isEmpty else {
                errors.append("非法路径")
                continue
            }
            guard fileManager.fileExists(atPath: path) else {
                errors.append("文件不存在: \(path)")
                continue
            }

            do {
                try fileManager.removeItem(atPath: path)
                if analysisRecords.removeValue(forKey: path) != nil {
                    persistAnalysisRecords()
                }
                deletedCount += 1
            } catch {
                errors.append("无法删除: \(path)")
            }
        }

        respondToNativeRequest(requestId: requestId, payload: [
            "success": deletedCount > 0,
            "deleted_count": deletedCount,
            "errors": errors
        ])
    }

    func currentAPIProvider() -> APIProvider {
        APIProvider.normalize(analysisConfig.apiProvider)
    }

    func currentClawProvider() -> ClawProvider {
        ClawProvider.normalize(analysisConfig.clawProvider)
    }

    func currentClawAuthMode() -> ClawAuthMode {
        ClawAuthMode.normalize(analysisConfig.clawAuthMode)
    }

    func normalizedClawWebSocketURLString() -> String {
        let raw = analysisConfig.clawWebSocketURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "" }

        let prefixed = raw.contains("://") ? raw : "ws://\(raw)"
        guard var components = URLComponents(string: prefixed) else {
            return prefixed
        }

        if components.scheme == "http" {
            components.scheme = "ws"
        } else if components.scheme == "https" {
            components.scheme = "wss"
        }

        let isHermesProtocol = currentClawProvider() == .hermes
            && analysisConfig.clawProtocol.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "hermes-jsonrpc"
        if isHermesProtocol && (components.path.isEmpty || components.path == "/") {
            components.path = "/api/ws"
        }

        return components.string ?? prefixed
    }

    func normalizedAPIBaseURL(for provider: APIProvider) -> String {
        let current = analysisConfig.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return current.isEmpty ? provider.defaultBaseURL : current
    }

    func analysisConfigPayload() -> [String: Any] {
        let provider = currentAPIProvider()
        return [
            "defaultTarget": analysisConfig.defaultTarget.rawValue,
            "autoAnalyzeAfterRecording": analysisConfig.autoAnalyzeAfterRecording,
            "imaLaunchURL": analysisConfig.imaLaunchURL,
            "apiProvider": provider.rawValue,
            "apiAppKey": analysisConfig.apiAppKey,
            "apiBaseURL": normalizedAPIBaseURL(for: provider),
            "apiKey": analysisConfig.apiKey,
            "apiResourceID": analysisConfig.apiResourceID,
            "apiLanguage": analysisConfig.apiLanguage,
            "apiEnablePunctuation": analysisConfig.apiEnablePunctuation,
            "apiEnableITN": analysisConfig.apiEnableITN,
            "apiEnableSpeakerDiarization": analysisConfig.apiEnableSpeakerDiarization,
            "apiUploadServiceURL": analysisConfig.apiUploadServiceURL,
            "apiUploadServiceToken": analysisConfig.apiUploadServiceToken,
            "modelProvider": analysisConfig.modelProvider,
            "modelBaseURL": analysisConfig.modelBaseURL,
            "modelAPIKey": analysisConfig.modelAPIKey,
            "modelName": analysisConfig.modelName,
            "clawProvider": currentClawProvider().rawValue,
            "clawWebSocketURL": analysisConfig.clawWebSocketURL,
            "clawProtocol": analysisConfig.clawProtocol,
            "clawAuthMode": currentClawAuthMode().rawValue,
            "clawPairCode": analysisConfig.clawPairCode,
            "clawAppID": analysisConfig.clawAppID,
            "clawAppSecret": analysisConfig.clawAppSecret,
            "clawAccessToken": analysisConfig.clawAccessToken,
            "clawPromptTemplate": analysisConfig.clawPromptTemplate,
            "clawConnectTimeoutSeconds": analysisConfig.clawConnectTimeoutSeconds,
            "clawTaskTimeoutSeconds": analysisConfig.clawTaskTimeoutSeconds
        ]
    }

    func displayConfigPayload() -> [String: Any] {
        [
            "language": displayConfig.language,
            "appearanceMode": displayConfig.appearanceMode.rawValue
        ]
    }

    func desktopExecutorConfigPayload() -> [String: Any] {
        [
            "commandPath": desktopExecutorConfig.commandPath,
            "commandArgs": desktopExecutorConfig.commandArgs
        ]
    }

    func analysisRecordPayload(_ record: AnalysisRecord) -> [String: Any] {
        [
            "path": record.path,
            "target": record.target.rawValue,
            "status": record.status,
            "provider": record.provider ?? "",
            "updatedAt": record.updatedAt,
            "message": record.message ?? "",
            "taskID": record.taskID ?? "",
            "transcriptPath": record.transcriptPath ?? ""
        ]
    }

    func persistAnalysisConfig() {
        guard let data = try? JSONEncoder().encode(analysisConfig) else { return }
        UserDefaults.standard.set(data, forKey: AppDelegate.analysisConfigDefaultsKey)
    }

    func persistAnalysisRecords() {
        guard let data = try? JSONEncoder().encode(analysisRecords) else { return }
        UserDefaults.standard.set(data, forKey: AppDelegate.analysisRecordsDefaultsKey)
    }

    func persistDisplayConfig() {
        guard let data = try? JSONEncoder().encode(displayConfig) else { return }
        UserDefaults.standard.set(data, forKey: AppDelegate.displayConfigDefaultsKey)
    }

    func persistDesktopExecutorConfig() {
        guard let data = try? JSONEncoder().encode(desktopExecutorConfig) else { return }
        UserDefaults.standard.set(data, forKey: AppDelegate.desktopExecutorConfigDefaultsKey)
    }

    func saveAnalysisConfig(from rawConfig: [String: Any], requestId: String) {
        let defaultTarget = (rawConfig["defaultTarget"] as? String).flatMap(AnalysisTarget.init(rawValue:)) ?? .ima
        let autoAnalyzeAfterRecording = rawConfig["autoAnalyzeAfterRecording"] as? Bool ?? false
        let imaLaunchURL = (rawConfig["imaLaunchURL"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let apiProvider = APIProvider.normalize(rawConfig["apiProvider"] as? String ?? "")
        let apiAppKey = (rawConfig["apiAppKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let apiBaseURL = (rawConfig["apiBaseURL"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey = (rawConfig["apiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let apiResourceID = (rawConfig["apiResourceID"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let apiLanguage = (rawConfig["apiLanguage"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let apiEnablePunctuation = rawConfig["apiEnablePunctuation"] as? Bool ?? true
        let apiEnableITN = rawConfig["apiEnableITN"] as? Bool ?? true
        let apiEnableSpeakerDiarization = rawConfig["apiEnableSpeakerDiarization"] as? Bool ?? false
        let apiUploadServiceURL = (rawConfig["apiUploadServiceURL"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let apiUploadServiceToken = (rawConfig["apiUploadServiceToken"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let modelProvider = (rawConfig["modelProvider"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let modelBaseURL = (rawConfig["modelBaseURL"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let modelAPIKey = (rawConfig["modelAPIKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let modelName = (rawConfig["modelName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let clawProvider = ClawProvider.normalize(rawConfig["clawProvider"] as? String ?? "")
        let clawWebSocketURL = (rawConfig["clawWebSocketURL"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let clawProtocol = (rawConfig["clawProtocol"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let clawAuthMode = ClawAuthMode.normalize(rawConfig["clawAuthMode"] as? String ?? "")
        let clawPairCode = (rawConfig["clawPairCode"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let clawAppID = (rawConfig["clawAppID"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let clawAppSecret = (rawConfig["clawAppSecret"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let clawAccessToken = (rawConfig["clawAccessToken"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let clawPromptTemplate = (rawConfig["clawPromptTemplate"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let clawConnectTimeoutSeconds = max(1, rawConfig["clawConnectTimeoutSeconds"] as? Int ?? AnalysisConfig.default.clawConnectTimeoutSeconds)
        let clawTaskTimeoutSeconds = max(1, rawConfig["clawTaskTimeoutSeconds"] as? Int ?? AnalysisConfig.default.clawTaskTimeoutSeconds)

        analysisConfig = AnalysisConfig(
            defaultTarget: defaultTarget,
            autoAnalyzeAfterRecording: autoAnalyzeAfterRecording,
            imaLaunchURL: imaLaunchURL,
            apiProvider: apiProvider.rawValue,
            apiAppKey: apiAppKey,
            apiBaseURL: apiBaseURL.isEmpty ? apiProvider.defaultBaseURL : apiBaseURL,
            apiKey: apiKey,
            apiResourceID: apiResourceID,
            apiLanguage: apiLanguage,
            apiEnablePunctuation: apiEnablePunctuation,
            apiEnableITN: apiEnableITN,
            apiEnableSpeakerDiarization: apiEnableSpeakerDiarization,
            apiUploadServiceURL: apiUploadServiceURL,
            apiUploadServiceToken: apiUploadServiceToken,
            modelProvider: modelProvider,
            modelBaseURL: modelBaseURL,
            modelAPIKey: modelAPIKey,
            modelName: modelName,
            clawProvider: clawProvider.rawValue,
            clawWebSocketURL: clawWebSocketURL,
            clawProtocol: clawProtocol.isEmpty ? AnalysisConfig.default.clawProtocol : clawProtocol,
            clawAuthMode: clawAuthMode.rawValue,
            clawPairCode: clawPairCode,
            clawAppID: clawAppID,
            clawAppSecret: clawAppSecret,
            clawAccessToken: clawAccessToken,
            clawPromptTemplate: clawPromptTemplate.isEmpty ? AnalysisConfig.default.clawPromptTemplate : clawPromptTemplate,
            clawConnectTimeoutSeconds: clawConnectTimeoutSeconds,
            clawTaskTimeoutSeconds: clawTaskTimeoutSeconds
        )
        persistAnalysisConfig()
        respondToNativeRequest(requestId: requestId, payload: ["success": true, "config": analysisConfigPayload()])
    }

    func saveDisplayConfig(from rawConfig: [String: Any], requestId: String) {
        let appearanceMode = DisplayMode.normalize(rawConfig["appearanceMode"] as? String ?? "")
        let rawLang = (rawConfig["language"] as? String ?? "en")
        let language = (rawLang == "zh") ? "zh" : "en"
        displayConfig = DisplayConfig(language: language, appearanceMode: appearanceMode)
        persistDisplayConfig()
        respondToNativeRequest(requestId: requestId, payload: ["success": true, "config": displayConfigPayload()])
    }

    func saveDesktopExecutorConfig(from rawConfig: [String: Any], requestId: String) {
        let commandPath = (rawConfig["commandPath"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let commandArgs = (rawConfig["commandArgs"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        desktopExecutorConfig = DesktopExecutorConfig(
            commandPath: commandPath.isEmpty ? defaultMacOSMCPCommandPath() : commandPath,
            commandArgs: commandArgs.isEmpty ? DesktopExecutorConfig.default.commandArgs : commandArgs
        )
        persistDesktopExecutorConfig()
        respondToNativeRequest(requestId: requestId, payload: ["success": true, "config": desktopExecutorConfigPayload()])
    }

    func testDesktopExecutorConnection(requestId: String) {
        // #region debug-point B:test-entry
        reportMacOSMCPDebug("B", location: "M4BToolApp.swift:testDesktopExecutorConnection", message: "starting desktop executor connection test", data: [
            "requestId": requestId,
            "commandPath": desktopExecutorConfig.commandPath,
            "commandArgs": desktopExecutorConfig.commandArgs
        ])
        // #endregion
        if let permissionError = desktopExecutorAccessibilityPreflightError() {
            reportMacOSMCPDebug("B", location: "M4BToolApp.swift:testDesktopExecutorConnection:preflight", message: "desktop executor accessibility preflight failed", data: [
                "requestId": requestId,
                "error": permissionError.localizedDescription
            ])
            respondToNativeRequest(requestId: requestId, payload: [
                "success": false,
                "error": permissionError.localizedDescription
            ])
            return
        }
        MacOSMCPConnectionProbe.run(config: desktopExecutorConfig, appVersion: appVersion) { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success(let probe):
                // #region debug-point B:test-success
                reportMacOSMCPDebug("B", location: "M4BToolApp.swift:testDesktopExecutorConnection:success", message: "desktop executor probe succeeded", data: [
                    "requestId": requestId,
                    "serverName": probe.serverName,
                    "serverVersion": probe.serverVersion,
                    "toolCount": probe.toolNames.count
                ])
                // #endregion
                let sampleTools = Array(probe.toolNames.prefix(8))
                let message = "已连接到 \(probe.serverName)\(probe.serverVersion.isEmpty ? "" : " \(probe.serverVersion)")，共发现 \(probe.toolNames.count) 个工具。"
                self.respondToNativeRequest(requestId: requestId, payload: [
                    "success": true,
                    "message": message,
                    "serverName": probe.serverName,
                    "serverVersion": probe.serverVersion,
                    "toolCount": probe.toolNames.count,
                    "toolNames": sampleTools
                ])
            case .failure(let error):
                // #region debug-point B:test-failure
                reportMacOSMCPDebug("B", location: "M4BToolApp.swift:testDesktopExecutorConnection:failure", message: "desktop executor probe failed", data: [
                    "requestId": requestId,
                    "error": error.localizedDescription
                ])
                // #endregion
                self.respondToNativeRequest(requestId: requestId, payload: [
                    "success": false,
                    "error": error.localizedDescription
                ])
            }
        }
    }

    func triggerAnalysis(for path: String, target: AnalysisTarget, requestId: String?, initiatedByUser: Bool) {
        guard FileManager.default.fileExists(atPath: path) else {
            if let requestId {
                respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": "录音文件不存在"])
            }
            return
        }

        switch target {
        case .ima:
            triggerIMAAnalysis(for: path, requestId: requestId)
        case .api:
            triggerAPIAnalysis(for: path, requestId: requestId, initiatedByUser: initiatedByUser)
        case .model:
            triggerModelAnalysis(for: path, requestId: requestId, initiatedByUser: initiatedByUser)
        case .claw:
            triggerClawAnalysis(for: path, requestId: requestId, initiatedByUser: initiatedByUser)
        }
    }

    func triggerIMAAnalysis(for path: String, requestId: String?) {
        if let appURL = findIMAApplicationURL() {
            openFileInIMA(path: path, appURL: appURL, requestId: requestId)
            return
        }

        let template = analysisConfig.imaLaunchURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !template.isEmpty else {
            upsertAnalysisRecord(path: path, target: .ima, status: "failed", provider: "IMA", message: "未找到本地 IMA 应用")
            if let requestId {
                respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": "未找到本地 IMA 应用，请先安装腾讯 ima。", "analysis": analysisRecordPayload(analysisRecords[path]!)])
            }
            return
        }

        guard let url = buildIMAURL(from: template, filePath: path) else {
            upsertAnalysisRecord(path: path, target: .ima, status: "failed", provider: "IMA", message: "IMA 地址无效")
            if let requestId {
                respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": "IMA 地址无效", "analysis": analysisRecordPayload(analysisRecords[path]!)])
            }
            return
        }

        let opened = NSWorkspace.shared.open(url)
        if opened {
            upsertAnalysisRecord(path: path, target: .ima, status: "submitted", provider: "IMA", message: "已发送到 IMA")
            if let requestId {
                respondToNativeRequest(requestId: requestId, payload: ["success": true, "message": "已发送到 IMA", "analysis": analysisRecordPayload(analysisRecords[path]!)])
            }
        } else {
            upsertAnalysisRecord(path: path, target: .ima, status: "failed", provider: "IMA", message: "无法打开 IMA")
            if let requestId {
                respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": "无法打开 IMA", "analysis": analysisRecordPayload(analysisRecords[path]!)])
            }
        }
    }

    func triggerModelAnalysis(for path: String, requestId: String?, initiatedByUser: Bool) {
        let hasConfiguration = !analysisConfig.modelProvider.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !analysisConfig.modelAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !analysisConfig.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if !hasConfiguration {
            upsertAnalysisRecord(path: path, target: .model, status: "unconfigured", provider: analysisConfig.modelProvider, message: "请先完成模型分析配置")
            if let requestId {
                respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": "请先完成模型分析配置", "analysis": analysisRecordPayload(analysisRecords[path]!)])
            }
            return
        }

        upsertAnalysisRecord(path: path, target: .model, status: "placeholder", provider: analysisConfig.modelProvider, message: "模型分析入口已预留")
        if let requestId {
            respondToNativeRequest(requestId: requestId, payload: [
                "success": true,
                "message": initiatedByUser ? "模型分析入口已预留，当前版本暂未执行真实调用。" : "模型分析入口已预留。",
                "analysis": analysisRecordPayload(analysisRecords[path]!)
            ])
        }
    }

    func validateClawConfiguration() -> String? {
        let websocketURL = normalizedClawWebSocketURLString()
        let protocolName = analysisConfig.clawProtocol.trimmingCharacters(in: .whitespacesAndNewlines)
        let provider = currentClawProvider()
        let authMode = currentClawAuthMode()

        guard !websocketURL.isEmpty else {
            return "请先填写 Claw WebSocket 地址"
        }
        guard websocketURL.hasPrefix("ws://") || websocketURL.hasPrefix("wss://") else {
            return "Claw WebSocket 地址需以 ws:// 或 wss:// 开头"
        }
        guard !protocolName.isEmpty else {
            return "请先填写 Claw 协议类型"
        }

        switch authMode {
        case .none:
            return nil
        case .pairCode:
            if provider == .hermes && analysisConfig.clawAccessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "当前 Hermes 首版直连仅支持免认证或直接填写访问票据 / Token"
            }
            let pairCode = analysisConfig.clawPairCode.trimmingCharacters(in: .whitespacesAndNewlines)
            return pairCode.isEmpty ? "请先填写 Claw 配对码" : nil
        case .appIDSecret:
            if provider == .hermes && analysisConfig.clawAccessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "当前 Hermes 首版直连仅支持免认证或直接填写访问票据 / Token"
            }
            let appID = analysisConfig.clawAppID.trimmingCharacters(in: .whitespacesAndNewlines)
            let appSecret = analysisConfig.clawAppSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            return appID.isEmpty || appSecret.isEmpty ? "请先填写 Claw App ID 与 App Secret" : nil
        }
    }

    func triggerClawAnalysis(for path: String, requestId: String?, initiatedByUser: Bool) {
        let provider = currentClawProvider()
        if let validationMessage = validateClawConfiguration() {
            upsertAnalysisRecord(path: path, target: .claw, status: "unconfigured", provider: provider.displayName, message: validationMessage)
            if let requestId {
                respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": validationMessage, "analysis": analysisRecordPayload(analysisRecords[path]!)])
            }
            return
        }

        let protocolName = analysisConfig.clawProtocol.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if provider != .hermes || protocolName != "hermes-jsonrpc" {
            let message = "\(provider.displayName) / \(analysisConfig.clawProtocol) 已配置，但当前版本仅先打通 Hermes JSON-RPC。"
            upsertAnalysisRecord(path: path, target: .claw, status: "placeholder", provider: provider.displayName, message: message)
            if let requestId {
                respondToNativeRequest(requestId: requestId, payload: [
                    "success": false,
                    "error": message,
                    "analysis": analysisRecordPayload(analysisRecords[path]!)
                ])
            }
            return
        }

        upsertAnalysisRecord(path: path, target: .claw, status: "submitted", provider: provider.displayName, message: "正在连接 Hermes")
        if let requestId {
            respondToNativeRequest(requestId: requestId, payload: [
                "success": true,
                "message": initiatedByUser ? "Hermes 分析已开始连接，将按本机路径把录音交给 Hermes 处理。" : "Hermes 自动分析已开始。",
                "analysis": analysisRecordPayload(analysisRecords[path]!)
            ])
        }

        DispatchQueue.global(qos: .userInitiated).async {
            self.runHermesClawAnalysis(for: path)
        }
    }

    func runHermesClawAnalysis(for path: String) {
        let providerName = ClawProvider.hermes.displayName
        do {
            let websocketURLString = normalizedClawWebSocketURLString()
            guard let websocketURL = URL(string: websocketURLString) else {
                throw HermesGatewayError.invalidURL("Hermes WebSocket 地址无效：\(websocketURLString)")
            }

            let accessToken = analysisConfig.clawAccessToken.trimmingCharacters(in: .whitespacesAndNewlines)
            upsertAnalysisRecord(path: path, target: .claw, status: "submitted", provider: providerName, message: "等待 Hermes 网关就绪")

            let client = HermesGatewayClient(
                url: websocketURL,
                accessToken: accessToken.isEmpty ? nil : accessToken,
                connectTimeout: TimeInterval(analysisConfig.clawConnectTimeoutSeconds),
                taskTimeout: TimeInterval(analysisConfig.clawTaskTimeoutSeconds)
            )
            defer {
                client.close()
            }

            let result = try client.submitLocalAudioPathPrompt(
                audioPath: path,
                promptTemplate: analysisConfig.clawPromptTemplate
            )

            let message = "已连接 Hermes 并提交任务，当前通过本机文件路径引用录音；文件经 WS 上传与结果回收将在下一版补充。"
            upsertAnalysisRecord(
                path: path,
                target: .claw,
                status: "submitted",
                provider: providerName,
                message: message,
                taskID: result.sessionID
            )
        } catch {
            upsertAnalysisRecord(path: path, target: .claw, status: "failed", provider: providerName, message: error.localizedDescription)
        }
    }

    func validateAPIConfiguration(for provider: APIProvider) -> String? {
        let baseURL = normalizedAPIBaseURL(for: provider)
        let apiKey = analysisConfig.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let resourceID = analysisConfig.apiResourceID.trimmingCharacters(in: .whitespacesAndNewlines)

        switch provider {
        case .volcengineOpenSpeech:
            let appKey = analysisConfig.apiAppKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let uploadServiceURL = analysisConfig.apiUploadServiceURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !appKey.isEmpty, !baseURL.isEmpty, !apiKey.isEmpty, !resourceID.isEmpty, !uploadServiceURL.isEmpty else {
                return "请先完成 OpenSpeech API 配置"
            }
            return nil
        case .volcengineArk:
            guard !baseURL.isEmpty, !apiKey.isEmpty, !resourceID.isEmpty else {
                return "请先完成 Ark API 配置"
            }
            return nil
        case .custom:
            guard !baseURL.isEmpty else {
                return "请先填写 Custom API 地址"
            }
            return nil
        }
    }

    func triggerAPIAnalysis(for path: String, requestId: String?, initiatedByUser: Bool) {
        let provider = currentAPIProvider()
        let providerName = provider.displayName

        if let validationMessage = validateAPIConfiguration(for: provider) {
            upsertAnalysisRecord(path: path, target: .api, status: "unconfigured", provider: providerName, message: validationMessage)
            if let requestId {
                respondToNativeRequest(requestId: requestId, payload: ["success": false, "error": validationMessage, "analysis": analysisRecordPayload(analysisRecords[path]!)])
            }
            return
        }

        switch provider {
        case .volcengineOpenSpeech:
            upsertAnalysisRecord(path: path, target: .api, status: "submitted", provider: providerName, message: "API 分析已开始")
            if let requestId {
                respondToNativeRequest(requestId: requestId, payload: [
                    "success": true,
                    "message": initiatedByUser ? "OpenSpeech API 分析已开始，请稍候。" : "OpenSpeech 自动分析已开始。",
                    "analysis": analysisRecordPayload(analysisRecords[path]!)
                ])
            }

            DispatchQueue.global(qos: .userInitiated).async {
                self.runOpenSpeechAPIAnalysis(for: path)
            }
        case .volcengineArk:
            let message = "Ark API 已独立配置，但当前版本尚未接入已确认可用的文件转写 HTTP 协议。"
            upsertAnalysisRecord(path: path, target: .api, status: "placeholder", provider: providerName, message: message)
            if let requestId {
                respondToNativeRequest(requestId: requestId, payload: [
                    "success": false,
                    "error": message,
                    "analysis": analysisRecordPayload(analysisRecords[path]!)
                ])
            }
        case .custom:
            let message = "Custom API 配置已保存，当前版本尚未执行真实调用。"
            upsertAnalysisRecord(path: path, target: .api, status: "placeholder", provider: providerName, message: message)
            if let requestId {
                respondToNativeRequest(requestId: requestId, payload: [
                    "success": false,
                    "error": message,
                    "analysis": analysisRecordPayload(analysisRecords[path]!)
                ])
            }
        }
    }

    func runOpenSpeechAPIAnalysis(for path: String) {
        let providerName = APIProvider.volcengineOpenSpeech.displayName
        do {
            upsertAnalysisRecord(path: path, target: .api, status: "submitted", provider: providerName, message: "准备音频")
            let preparedAudio = try prepareAudioForOpenSpeech(from: path)
            defer {
                if let cleanupURL = preparedAudio.cleanupURL {
                    try? FileManager.default.removeItem(at: cleanupURL)
                }
            }

            upsertAnalysisRecord(path: path, target: .api, status: "submitted", provider: providerName, message: "请求上传凭证")
            let uploadTicket = try requestUploadTicket(for: preparedAudio)

            upsertAnalysisRecord(path: path, target: .api, status: "submitted", provider: providerName, message: "上传音频中")
            try uploadAudio(preparedAudio, with: uploadTicket)

            let taskID = UUID().uuidString.lowercased()
            upsertAnalysisRecord(path: path, target: .api, status: "submitted", provider: providerName, message: "提交识别任务", taskID: taskID)
            try submitOpenSpeechRecognition(audioURL: uploadTicket.fileURL, preparedAudio: preparedAudio, taskID: taskID)

            upsertAnalysisRecord(path: path, target: .api, status: "submitted", provider: providerName, message: "识别处理中", taskID: taskID)
            let result = try queryOpenSpeechRecognition(taskID: taskID)
            let transcriptURL = try persistTranscript(for: path, result: result)
            let transcriptPreview = (result["result"] as? [String: Any]).flatMap { $0["text"] as? String }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "识别完成"
            let message = transcriptPreview.isEmpty ? "识别完成" : String(transcriptPreview.prefix(120))

            upsertAnalysisRecord(
                path: path,
                target: .api,
                status: "completed",
                provider: providerName,
                message: message,
                taskID: taskID,
                transcriptPath: transcriptURL.path
            )
        } catch {
            upsertAnalysisRecord(path: path, target: .api, status: "failed", provider: providerName, message: error.localizedDescription)
        }
    }

    func upsertAnalysisRecord(path: String, target: AnalysisTarget, status: String, provider: String?, message: String?, taskID: String? = nil, transcriptPath: String? = nil) {
        analysisRecords[path] = AnalysisRecord(
            path: path,
            target: target,
            status: status,
            provider: provider,
            updatedAt: Date().timeIntervalSince1970,
            message: message,
            taskID: taskID,
            transcriptPath: transcriptPath
        )
        persistAnalysisRecords()
        notifyAnalysisRecordChanged(path: path)
    }

    func prepareAudioForOpenSpeech(from path: String) throws -> (fileURL: URL, uploadFileName: String, format: String, contentType: String, cleanupURL: URL?) {
        let sourceURL = URL(fileURLWithPath: path)
        let ext = sourceURL.pathExtension.lowercased()
        if ["wav", "mp3", "ogg"].contains(ext) {
            let contentType: String
            switch ext {
            case "wav":
                contentType = "audio/wav"
            case "mp3":
                contentType = "audio/mpeg"
            default:
                contentType = "audio/ogg"
            }
            return (sourceURL, sourceURL.lastPathComponent, ext, contentType, nil)
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("wav")
        try convertAudioToWav(sourceURL: sourceURL, destinationURL: outputURL)
        let uploadName = sourceURL.deletingPathExtension().lastPathComponent + ".wav"
        return (outputURL, uploadName, "wav", "audio/wav", outputURL)
    }

    func convertAudioToWav(sourceURL: URL, destinationURL: URL) throws {
        let inputFile = try AVAudioFile(forReading: sourceURL)
        guard let processingFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 16000,
            channels: 1,
            interleaved: false
        ) else {
            throw NSError(domain: "AudioAgent.Analysis", code: 1001, userInfo: [NSLocalizedDescriptionKey: "无法创建 WAV 输出格式"])
        }

        let outputFile = try AVAudioFile(forWriting: destinationURL, settings: processingFormat.settings)
        let converter = AVAudioConverter(from: inputFile.processingFormat, to: processingFormat)
        guard let converter else {
            throw NSError(domain: "AudioAgent.Analysis", code: 1002, userInfo: [NSLocalizedDescriptionKey: "无法创建音频转换器"])
        }

        let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFile.processingFormat, frameCapacity: 4096)!
        let outputBuffer = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: 4096)!
        var reachedEnd = false

        while !reachedEnd {
            outputBuffer.frameLength = 0
            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                if reachedEnd {
                    outStatus.pointee = .endOfStream
                    return nil
                }

                do {
                    try inputFile.read(into: inputBuffer, frameCount: 4096)
                } catch let readError as NSError {
                    conversionError = readError
                    outStatus.pointee = .noDataNow
                    return nil
                }

                if inputBuffer.frameLength == 0 {
                    reachedEnd = true
                    outStatus.pointee = .endOfStream
                    return nil
                }

                outStatus.pointee = .haveData
                return inputBuffer
            }

            if let conversionError {
                throw conversionError
            }

            switch status {
            case .haveData:
                try outputFile.write(from: outputBuffer)
            case .inputRanDry:
                continue
            case .endOfStream:
                if outputBuffer.frameLength > 0 {
                    try outputFile.write(from: outputBuffer)
                }
                reachedEnd = true
            case .error:
                throw NSError(domain: "AudioAgent.Analysis", code: 1003, userInfo: [NSLocalizedDescriptionKey: "音频转换失败"])
            @unknown default:
                throw NSError(domain: "AudioAgent.Analysis", code: 1004, userInfo: [NSLocalizedDescriptionKey: "遇到未知的音频转换状态"])
            }
        }
    }

    func requestUploadTicket(for preparedAudio: (fileURL: URL, uploadFileName: String, format: String, contentType: String, cleanupURL: URL?)) throws -> (uploadURL: URL, fileURL: URL, headers: [String: String]) {
        let endpoint = analysisConfig.apiUploadServiceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: endpoint) else {
            throw NSError(domain: "AudioAgent.Analysis", code: 1005, userInfo: [NSLocalizedDescriptionKey: "签名服务地址无效"])
        }

        let attributes = try FileManager.default.attributesOfItem(atPath: preparedAudio.fileURL.path)
        let fileSize = attributes[.size] as? NSNumber
        let payload: [String: Any] = [
            "fileName": preparedAudio.uploadFileName,
            "contentType": preparedAudio.contentType,
            "fileSize": fileSize?.intValue ?? 0,
            "source": "audioagent",
            "format": preparedAudio.format
        ]

        var headers = ["Content-Type": "application/json"]
        let token = analysisConfig.apiUploadServiceToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            headers["Authorization"] = "Bearer \(token)"
        }

        let body = try JSONSerialization.data(withJSONObject: payload, options: [])
        let (data, _) = try sendHTTPRequest(url: url, method: "POST", headers: headers, body: body)
        guard let json = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            throw NSError(domain: "AudioAgent.Analysis", code: 1006, userInfo: [NSLocalizedDescriptionKey: "签名服务返回格式无效"])
        }

        let uploadURLString = (json["uploadUrl"] as? String) ?? (json["uploadURL"] as? String) ?? ""
        let fileURLString = (json["fileUrl"] as? String) ?? (json["fileURL"] as? String) ?? ""
        guard let uploadURL = URL(string: uploadURLString), !uploadURLString.isEmpty else {
            throw NSError(domain: "AudioAgent.Analysis", code: 1007, userInfo: [NSLocalizedDescriptionKey: "签名服务未返回 uploadUrl"])
        }

        let publicURL: URL
        if let url = URL(string: fileURLString), !fileURLString.isEmpty {
            publicURL = url
        } else if var components = URLComponents(url: uploadURL, resolvingAgainstBaseURL: false) {
            components.query = nil
            guard let derivedURL = components.url else {
                throw NSError(domain: "AudioAgent.Analysis", code: 1008, userInfo: [NSLocalizedDescriptionKey: "无法从 uploadUrl 推导 fileUrl"])
            }
            publicURL = derivedURL
        } else {
            throw NSError(domain: "AudioAgent.Analysis", code: 1008, userInfo: [NSLocalizedDescriptionKey: "无法从 uploadUrl 推导 fileUrl"])
        }

        var signedHeaders: [String: String] = [:]
        if let rawHeaders = json["headers"] as? [String: Any] {
            for (key, value) in rawHeaders {
                signedHeaders[key] = String(describing: value)
            }
        }
        return (uploadURL, publicURL, signedHeaders)
    }

    func uploadAudio(_ preparedAudio: (fileURL: URL, uploadFileName: String, format: String, contentType: String, cleanupURL: URL?), with ticket: (uploadURL: URL, fileURL: URL, headers: [String: String])) throws {
        let data = try Data(contentsOf: preparedAudio.fileURL)
        var headers = ticket.headers
        if headers["Content-Type"] == nil && headers["content-type"] == nil {
            headers["Content-Type"] = preparedAudio.contentType
        }
        _ = try sendHTTPRequest(url: ticket.uploadURL, method: "PUT", headers: headers, body: data, acceptedStatusCodes: 200..<300)
    }

    func submitOpenSpeechRecognition(audioURL: URL, preparedAudio: (fileURL: URL, uploadFileName: String, format: String, contentType: String, cleanupURL: URL?), taskID: String) throws {
        let endpoint = buildOpenSpeechEndpoint(path: "/api/v3/auc/bigmodel/submit")
        var audioPayload: [String: Any] = [
            "url": audioURL.absoluteString,
            "format": preparedAudio.format
        ]
        let language = analysisConfig.apiLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
        if !language.isEmpty {
            audioPayload["language"] = language
        }

        let payload: [String: Any] = [
            "user": [
                "uid": ProcessInfo.processInfo.hostName
            ],
            "audio": audioPayload,
            "request": [
                "model_name": "bigmodel",
                "enable_itn": analysisConfig.apiEnableITN,
                "enable_punc": analysisConfig.apiEnablePunctuation,
                "enable_speaker_info": analysisConfig.apiEnableSpeakerDiarization,
                "show_utterances": true
            ]
        ]

        let body = try JSONSerialization.data(withJSONObject: payload, options: [])
        let (_, response) = try sendHTTPRequest(url: endpoint, method: "POST", headers: openSpeechHeaders(taskID: taskID), body: body)
        let statusCode = response.value(forHTTPHeaderField: "X-Api-Status-Code") ?? ""
        if statusCode != "20000000" {
            let message = response.value(forHTTPHeaderField: "X-Api-Message") ?? "火山识别任务提交失败"
            throw NSError(domain: "AudioAgent.Analysis", code: 1009, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    func queryOpenSpeechRecognition(taskID: String) throws -> [String: Any] {
        let endpoint = buildOpenSpeechEndpoint(path: "/api/v3/auc/bigmodel/query")
        let body = try JSONSerialization.data(withJSONObject: [:], options: [])

        for _ in 0..<40 {
            let (data, response) = try sendHTTPRequest(url: endpoint, method: "POST", headers: openSpeechHeaders(taskID: taskID), body: body)
            let statusCode = response.value(forHTTPHeaderField: "X-Api-Status-Code") ?? ""
            let message = response.value(forHTTPHeaderField: "X-Api-Message") ?? "识别任务查询失败"

            if statusCode == "20000000" {
                guard let json = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
                    throw NSError(domain: "AudioAgent.Analysis", code: 1010, userInfo: [NSLocalizedDescriptionKey: "火山识别结果格式无效"])
                }
                return json
            }

            if statusCode == "20000001" || statusCode == "20000002" {
                Thread.sleep(forTimeInterval: 3)
                continue
            }

            throw NSError(domain: "AudioAgent.Analysis", code: 1011, userInfo: [NSLocalizedDescriptionKey: message])
        }

        throw NSError(domain: "AudioAgent.Analysis", code: 1012, userInfo: [NSLocalizedDescriptionKey: "识别任务超时，请稍后重试"])
    }

    func persistTranscript(for audioPath: String, result: [String: Any]) throws -> URL {
        let audioURL = URL(fileURLWithPath: audioPath)
        let baseURL = audioURL.deletingPathExtension()
        let jsonURL = baseURL.appendingPathExtension("transcript.json")
        let txtURL = baseURL.appendingPathExtension("transcript.txt")

        let jsonData = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted])
        try jsonData.write(to: jsonURL, options: .atomic)

        let transcript = ((result["result"] as? [String: Any])?["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        try transcript.write(to: txtURL, atomically: true, encoding: .utf8)
        return jsonURL
    }

    func buildOpenSpeechEndpoint(path: String) -> URL {
        let base = normalizedAPIBaseURL(for: .volcengineOpenSpeech).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return URL(string: "\(base)\(path)")!
    }

    func openSpeechHeaders(taskID: String) -> [String: String] {
        [
            "Content-Type": "application/json",
            "X-Api-App-Key": analysisConfig.apiAppKey,
            "X-Api-Access-Key": analysisConfig.apiKey,
            "X-Api-Resource-Id": analysisConfig.apiResourceID,
            "X-Api-Request-Id": taskID,
            "X-Api-Sequence": "-1"
        ]
    }

    func sendHTTPRequest(
        url: URL,
        method: String,
        headers: [String: String],
        body: Data?,
        acceptedStatusCodes: Range<Int> = 200..<300
    ) throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 120
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }

        let semaphore = DispatchSemaphore(value: 0)
        var responseData: Data?
        var responseError: Error?
        var httpResponse: HTTPURLResponse?

        URLSession.shared.dataTask(with: request) { data, response, error in
            responseData = data
            responseError = error
            httpResponse = response as? HTTPURLResponse
            semaphore.signal()
        }.resume()

        semaphore.wait()

        if let responseError {
            throw responseError
        }

        guard let httpResponse else {
            throw NSError(domain: "AudioAgent.Analysis", code: 1013, userInfo: [NSLocalizedDescriptionKey: "网络请求未返回响应"])
        }

        guard acceptedStatusCodes.contains(httpResponse.statusCode) else {
            let message = responseData.flatMap { String(data: $0, encoding: .utf8) } ?? HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode)
            throw NSError(domain: "AudioAgent.Analysis", code: httpResponse.statusCode, userInfo: [NSLocalizedDescriptionKey: message])
        }

        return (responseData ?? Data(), httpResponse)
    }

    func notifyAnalysisRecordChanged(path: String) {
        let escapedPath = path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        DispatchQueue.main.async {
            self.webView.evaluateJavaScript("if(window.onAnalysisRecordUpdated){window.onAnalysisRecordUpdated('\(escapedPath)');}", completionHandler: nil)
        }
    }

    func buildIMAURL(from template: String, filePath: String) -> URL? {
        let fileURL = URL(fileURLWithPath: filePath)
        let encodedPath = filePath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? filePath
        let encodedName = fileURL.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? fileURL.lastPathComponent
        let resolved = template
            .replacingOccurrences(of: "{file_path}", with: encodedPath)
            .replacingOccurrences(of: "{file_name}", with: encodedName)
        return URL(string: resolved)
    }

    func findIMAApplicationURL() -> URL? {
        let candidateBundleIdentifiers = [
            "com.tencent.imamac",
            "com.tencent.ima",
            "com.tencent.ima.copilot"
        ]

        for bundleIdentifier in candidateBundleIdentifiers {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
                return appURL
            }
        }

        let candidatePaths = [
            "/Applications/ima.app",
            "/Applications/ima.copilot.app",
            NSString(string: "~/Applications/ima.app").expandingTildeInPath,
            NSString(string: "~/Applications/ima.copilot.app").expandingTildeInPath
        ]

        for path in candidatePaths where FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }

        return nil
    }

    func openFileInIMA(path: String, appURL: URL, requestId: String?) {
        let bundleIdentifier = Bundle(url: appURL)?.bundleIdentifier ?? ""
        let escapedPath = path.replacingOccurrences(of: "\"", with: "\\\"")
        // 用 AppleScript 以 POSIX path 传文件，避免 NSWorkspace 的 file:// URL 对中文/空格做百分号编码后 IMA 无法解析
        let appleScript: String
        if bundleIdentifier.isEmpty {
            appleScript = """
            on run
                tell application "\(appURL.deletingLastPathComponent().lastPathComponent)"
                    open POSIX file "\(escapedPath)"
                end tell
            end run
            """
        } else {
            appleScript = """
            on run
                tell application id "\(bundleIdentifier)"
                    open POSIX file "\(escapedPath)"
                end tell
            end run
            """
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let error = self.executeAppleScript(appleScript)

            DispatchQueue.main.async {
                if let error {
                    self.upsertAnalysisRecord(path: path, target: .ima, status: "failed", provider: "IMA", message: "无法打开 IMA")
                    if let requestId {
                        self.respondToNativeRequest(requestId: requestId, payload: [
                            "success": false,
                            "error": "无法用 IMA 打开录音：\(error)",
                            "analysis": self.analysisRecordPayload(self.analysisRecords[path]!)
                        ])
                    }
                    return
                }

                self.upsertAnalysisRecord(path: path, target: .ima, status: "submitted", provider: "IMA", message: "已在 IMA 中打开")
                if let requestId {
                    self.respondToNativeRequest(requestId: requestId, payload: [
                        "success": true,
                        "message": "已在 IMA 中打开",
                        "analysis": self.analysisRecordPayload(self.analysisRecords[path]!)
                    ])
                }
            }
        }
    }

    private func executeAppleScript(_ source: String) -> String? {
        var errorInfo: NSDictionary?
        if let script = NSAppleScript(source: source) {
            script.executeAndReturnError(&errorInfo)
            if let errorInfo {
                return (errorInfo[NSAppleScript.errorMessage] as? String) ?? "AppleScript 执行失败"
            }
        }
        return nil
    }

    func respondToNativeRequest(requestId: String, payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
              let payloadString = String(data: data, encoding: .utf8) else {
            return
        }
        let escapedRequestId = requestId
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")

        DispatchQueue.main.async {
            self.webView.evaluateJavaScript("if(window.__nativeBridgeResolve){window.__nativeBridgeResolve('\(escapedRequestId)', \(payloadString));}", completionHandler: nil)
        }
    }

    func formatDuration(_ seconds: Double) -> String {
        let totalSeconds = Int(seconds.rounded(.down))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}


extension AppDelegate {
    func openInFinder(path: String) {
        NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
    }
    func previewFile(path: String) {
        let url = URL(fileURLWithPath: path)
        self.previewURL = url
        
        DispatchQueue.main.async { [weak self] in
             guard let self = self else { return }
            if let panel = QLPreviewPanel.shared() {
                if QLPreviewPanel.sharedPreviewPanelExists() && panel.isVisible {
                    panel.orderOut(nil)
                } else {
                    panel.dataSource = self
                    panel.delegate = self
                    panel.makeKeyAndOrderFront(nil)
                }
            }
        }
    }

    // --- QuickLook Data Source ---
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        return previewURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        return previewURL as QLPreviewItem?
    }

    func updateRecordDirectory(to path: String) {
        let sanitizedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitizedPath.isEmpty else { return }
        AppDelegate.ensureDirectoryExists(path: sanitizedPath)
        recordDir = sanitizedPath
        UserDefaults.standard.set(sanitizedPath, forKey: AppDelegate.recordDirDefaultsKey)
        let escapedPath = sanitizedPath.replacingOccurrences(of: "'", with: "\\'")
        webView.evaluateJavaScript("if(window.onDefaultRecordDirectoryChanged){window.onDefaultRecordDirectoryChanged('\(escapedPath)');}", completionHandler: nil)
    }

    func showDirectoryPicker() {
        let op = NSOpenPanel(); op.canChooseDirectories = true; op.canChooseFiles = false
        op.begin { [weak self] res in guard let self = self, res == .OK, let u = op.url else { return }; self.webView.evaluateJavaScript("if(window.onDirectorySelected){window.onDirectorySelected('\(u.path.replacingOccurrences(of:"'",with:"\\'"))');}", completionHandler: nil) }
    }

    func showRecordDirectoryPicker() {
        let op = NSOpenPanel()
        op.canChooseDirectories = true
        op.canChooseFiles = false
        op.prompt = "设为默认文件夹"
        op.begin { [weak self] res in
            guard let self = self, res == .OK, let u = op.url else { return }
            self.updateRecordDirectory(to: u.path)
        }
    }
}


extension AppDelegate: WKUIDelegate {
    func webView(_ wv: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures wf: WKWindowFeatures) -> WKWebView? { if let url = a.request.url { if url.host?.contains("google.com") == true { let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 700), styleMask: [.titled, .closable], backing: .buffered, defer: false); win.center(); win.title = "Google Login"; win.isReleasedWhenClosed = false; let wv = WKWebView(frame: win.contentView!.bounds, configuration: c); wv.uiDelegate = self; wv.navigationDelegate = self; win.contentView?.addSubview(wv); win.makeKeyAndOrderFront(nil); return wv }; NSWorkspace.shared.open(url) }; return nil }
    func webView(_ wv: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler ch: @escaping () -> Void) { let a = NSAlert(); a.messageText = "AudioAgent"; a.informativeText = m; a.addButton(withTitle: "OK"); a.runModal(); ch() }
    func webView(_ wv: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler ch: @escaping (Bool) -> Void) { let a = NSAlert(); a.messageText = "AudioAgent"; a.informativeText = m; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel"); ch(a.runModal() == .alertFirstButtonReturn) }
    func webView(_ wv: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = "AudioAgent"
        alert.informativeText = prompt
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")

        let inputField = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        inputField.stringValue = defaultText ?? ""
        inputField.placeholderString = "请输入内容"
        alert.accessoryView = inputField

        let response = alert.runModal()
        completionHandler(response == .alertFirstButtonReturn ? inputField.stringValue : nil)
    }
    func webViewDidClose(_ wv: WKWebView) { wv.window?.close() }
}







let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
