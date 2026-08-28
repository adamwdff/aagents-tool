import Foundation
import AVFoundation

class AudioRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    private var audioRecorder: AVAudioRecorder?
    @Published var isRecording = false
    @Published var isPaused = false
    @Published var recordedURL: URL?
    @Published var elapsedSeconds: Int = 0

    private var timer: Timer?
    private var accumulatedSeconds: Int = 0
    private var segmentStartDate: Date?

    // MARK: - 录音控制

    func startRecording() {
        let settings = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        let documentPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let audioFilename = documentPath.appendingPathComponent("iPhoneRecord_\(Int(Date().timeIntervalSince1970)).m4a")

        do {
            audioRecorder = try AVAudioRecorder(url: audioFilename, settings: settings)
            audioRecorder?.delegate = self
            audioRecorder?.record()
            isRecording = true
            isPaused = false
            recordedURL = audioFilename
            accumulatedSeconds = 0
            elapsedSeconds = 0
            startTimer()
        } catch {
            print("录音启动失败: \(error.localizedDescription)")
        }
    }

    func pauseRecording() {
        guard isRecording, !isPaused else { return }
        audioRecorder?.pause()
        isPaused = true
        stopTimer()
    }

    func resumeRecording() {
        guard isRecording, isPaused else { return }
        audioRecorder?.record()
        isPaused = false
        startTimer()
    }

    func stopRecording() {
        audioRecorder?.stop()
        isRecording = false
        isPaused = false
        stopTimer()
        elapsedSeconds = 0
    }

    // MARK: - 计时（暂停冻结，恢复后接着走）

    private func startTimer() {
        segmentStartDate = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer!, forMode: .common)
        tick()
    }

    private func stopTimer() {
        // 暂停/停止时把本段走的时间并入累计值
        if let start = segmentStartDate {
            accumulatedSeconds += Int(Date().timeIntervalSince(start))
        }
        timer?.invalidate()
        timer = nil
        segmentStartDate = nil
    }

    private func tick() {
        guard let start = segmentStartDate else { return }
        let current = accumulatedSeconds + Int(Date().timeIntervalSince(start))
        if current != elapsedSeconds {
            elapsedSeconds = current
        }
    }
}
