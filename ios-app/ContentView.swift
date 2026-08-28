import SwiftUI

struct ContentView: View {
    @StateObject var recorder = AudioRecorder()
    @StateObject var sender = WirelessSenderManager()

    var body: some View {
        VStack(spacing: 0) {
            // ===== 上半部分：录音计时区 =====
            VStack(spacing: 16) {
                Text("AudioAgent iPhone")
                    .font(.title2)
                    .bold()
                    .padding(.top, 24)

                HStack(spacing: 8) {
                    Circle()
                        .fill(sender.isConnected ? Color.green : Color.red)
                        .frame(width: 10, height: 10)
                    Text(sender.isConnected ? "已通过蓝牙连接到 Mac" : "正在寻找 Mac App...")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                // 状态胶囊
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                        .opacity(recorder.isRecording && !recorder.isPaused ? pulse : 1)
                    Text(statusText)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundColor(statusColor)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(statusColor.opacity(0.12))
                )

                // 大号计时器
                Text(formatDuration(recorder.elapsedSeconds))
                    .font(.system(size: 64, weight: .semibold, design: .monospaced))
                    .foregroundColor(recorder.isRecording ? .primary : .secondary)
                    .animation(.easeInOut(duration: 0.2), value: recorder.elapsedSeconds)

                if let error = sender.lastError {
                    Text(error)
                        .foregroundColor(.red)
                        .font(.caption)
                        .padding(.horizontal)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 32)

            Spacer()

            // ===== 下半部分：操作按钮区 =====
            VStack(spacing: 28) {
                // 暂停/继续按钮（仅录音中显示）
                if recorder.isRecording {
                    Button(action: {
                        if recorder.isPaused {
                            recorder.resumeRecording()
                        } else {
                            recorder.pauseRecording()
                        }
                    }) {
                        HStack(spacing: 8) {
                            Image(systemName: recorder.isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 18))
                            Text(recorder.isPaused ? "继续录音" : "暂停录音")
                                .font(.headline)
                        }
                        .foregroundColor(.orange)
                        .frame(width: 220, height: 52)
                        .background(
                            Capsule().fill(Color.orange.opacity(0.14))
                        )
                    }
                }

                // 录音/停止主按钮
                Button(action: {
                    if recorder.isRecording {
                        recorder.stopRecording()
                        // 录音一结束即尝试发送
                        if let url = recorder.recordedURL {
                            sender.sendFile(at: url)
                        }
                    } else {
                        recorder.startRecording()
                    }
                }) {
                    ZStack {
                        Circle()
                            .fill(recorder.isRecording ? Color.red : Color.blue)
                            .frame(width: 96, height: 96)
                            .shadow(color: (recorder.isRecording ? Color.red : Color.blue).opacity(0.35), radius: 10, y: 4)
                        Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 38))
                            .foregroundColor(.white)
                    }
                }

                Text(recorder.isRecording
                     ? (recorder.isPaused ? "已暂停，点击“继续录音”恢复采集" : "录音中，暂停或停止后自动传回 Mac")
                     : "点击按钮录音，停止后将自动极速传回 Mac")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundColor(.gray)
                    .padding(.bottom, 32)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal)
        .onAppear {
            sender.start()
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                pulse = 0.3
            }
        }
    }

    // MARK: - 状态展示

    private var statusText: String {
        if !recorder.isRecording { return "准备就绪" }
        return recorder.isPaused ? "已暂停" : "正在录音"
    }

    private var statusColor: Color {
        if !recorder.isRecording { return .gray }
        return recorder.isPaused ? .orange : .red
    }

    @State private var pulse: Double = 1.0

    private func formatDuration(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
