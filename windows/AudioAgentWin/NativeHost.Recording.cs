using System.IO;

namespace AudioAgentWin
{
    // Recording lifecycle orchestration with two mutually exclusive modes:
    //   mic         - microphone recording (Mac: "standard")
    //   system      - meeting recording: system audio (WASAPI loopback) + microphone mixed
    //   system_only - meeting recording fallback when no microphone is present
    public partial class NativeHost
    {
        private bool _isRecording;
        private bool _isRecordingPaused;
        private bool _isStopping;
        private bool _hasLoggedLiveLevel;
        private string _recordingMode;             // null | "mic" | "system" | "system_only"
        private MeetingRecorder _meeting;

        public bool IsRecording => _isRecording;
        public string RecordingMode => _recordingMode;

        // ---------------------------------------------------------------- standard (microphone)

        public void StartStandardRecording()
        {
            _ = _dispatcher.InvokeAsync(() =>
            {
                if (BlockedByAppListen() || _isRecording || _isStopping) return;
                var recordDir = Config.RecordDirectory;
                try { Directory.CreateDirectory(recordDir); } catch { }

                var filename = $"Simple_Record_{DateTimeOffset.UtcNow.ToUnixTimeSeconds()}.m4a";
                var path = Path.Combine(recordDir, filename);

                try
                {
                    _mic.Start(path);
                }
                catch (Exception ex)
                {
                    Logger.Log($"[record] start failed: {ex.Message}");
                    RunJs($"if(window.showAlert){{window.showAlert({JsString(ex.Message)}, 'danger');}}");
                    return;
                }

                _isRecording = true;
                _isRecordingPaused = false;
                _hasLoggedLiveLevel = false;
                _recordingMode = "mic";
                _mic.Finished -= OnRecordingFinished;
                _mic.Failed -= OnRecordingFailed;
                _mic.Finished += OnRecordingFinished;
                _mic.Failed += OnRecordingFailed;
                _mic.LevelChanged -= OnMicLevelChanged;
                _mic.LevelChanged += OnMicLevelChanged;
                SetTrayRecordingState(recording: true, paused: false);
                // 先带上录制模式再置为"录音中"，界面一次性渲染到位，
                // 否则 LIVE 文案会先显示通用文案、再被 mode 回调改成带来源的文案，看起来像闪一下
                RunJs($"if(window.onRecordingMode){{window.onRecordingMode({JsString(_recordingMode)});}}");
                RunJs("if(window.onRecordingStatus){window.onRecordingStatus(true);}");
                Logger.Log($"[record] started (mic): {path}");
            });
        }

        // ---------------------------------------------------------------- meeting (system audio + mic)

        public void StartMeetingRecording()
        {
            StartMeetingRecording(includeMicrophone: true);
        }

        public void StartSystemOnlyRecording()
        {
            StartMeetingRecording(includeMicrophone: false);
        }

        private void StartMeetingRecording(bool includeMicrophone)
        {
            _ = _dispatcher.InvokeAsync(() =>
            {
                if (BlockedByAppListen() || _isRecording || _isStopping) return;
                var recordDir = Config.RecordDirectory;
                try { Directory.CreateDirectory(recordDir); } catch { }

                var prefix = includeMicrophone ? "Meeting_Record" : "System_Record";
                var filename = $"{prefix}_{DateTimeOffset.UtcNow.ToUnixTimeSeconds()}.m4a";
                var path = Path.Combine(recordDir, filename);

                MeetingRecorder meeting;
                try
                {
                    meeting = _meeting ??= new MeetingRecorder();
                    meeting.Finished -= OnRecordingFinished;
                    meeting.Failed -= OnMeetingRecordingFailed;
                    meeting.Finished += OnRecordingFinished;
                    meeting.Failed += OnMeetingRecordingFailed;
                    meeting.LevelsChanged -= OnMeetingLevelsChanged;
                    meeting.LevelsChanged += OnMeetingLevelsChanged;
                    meeting.Start(path, includeMicrophone);
                }
                catch (Exception ex)
                {
                    Logger.Log($"[record] meeting start failed: {ex.Message}");
                    RunJs($"if(window.showAlert){{window.showAlert({JsString(ex.Message)}, 'danger');}}");
                    return;
                }

                _isRecording = true;
                _isRecordingPaused = false;
                _hasLoggedLiveLevel = false;
                _recordingMode = includeMicrophone && meeting.MicActive ? "system" : "system_only";
                SetTrayRecordingState(recording: true, paused: false);
                // 先带上录制模式再置为"录音中"，界面一次性渲染到位，
                // 否则 LIVE 文案会先显示通用文案、再被 mode 回调改成带来源的文案，看起来像闪一下
                RunJs($"if(window.onRecordingMode){{window.onRecordingMode({JsString(_recordingMode)});}}");
                RunJs("if(window.onRecordingStatus){window.onRecordingStatus(true);}");
                if (includeMicrophone && _recordingMode == "system_only")
                {
                    RunJs("if(window.showAlert){window.showAlert('未检测到麦克风，本次仅录制系统声音。', 'warning');}");
                }
                Logger.Log($"[record] started ({_recordingMode}): {path}");
            });
        }

        // ---------------------------------------------------------------- shared controls

        public void TogglePauseRecording()
        {
            _ = _dispatcher.InvokeAsync(() =>
            {
                if (!_isRecording) return;
                _isRecordingPaused = !_isRecordingPaused;
                if (_isRecordingPaused)
                {
                    _mic.Pause();
                    _meeting?.Pause();
                    SetTrayRecordingState(recording: true, paused: true);
                }
                else
                {
                    _mic.Resume();
                    _meeting?.Resume();
                    SetTrayRecordingState(recording: true, paused: false);
                }
                RunJs($"if(window.onRecordingPause){{window.onRecordingPause({(_isRecordingPaused ? "true" : "false")});}}");
            });
        }

        public void StopRecording()
        {
            _ = _dispatcher.InvokeAsync(() =>
            {
                if (_listens.Count > 0 && !_isRecording)
                {
                    StopAllAppListens();
                    return;
                }
                if (!_isRecording || _isStopping) return;
                _isRecording = false;
                _isRecordingPaused = false;
                _isStopping = true;
                SetTrayRecordingState(recording: false, paused: false);
                // 采集已停止，但长录音的混流/AAC 收尾可能仍需一段时间。
                // 立即让界面进入“正在保存”，重复点击停止在这里直接幂等返回。
                RunJs("if(window.onRecordingStopping){window.onRecordingStopping();}");
                if (_recordingMode == "system" || _recordingMode == "system_only")
                {
                    _meeting?.Stop();
                }
                else
                {
                    _mic.Stop();
                }
            });
        }

        // ---------------------------------------------------------------- live input level (one combined waveform)

        private void OnMicLevelChanged(double level)
        {
            PushRecordingLevel(level);
        }

        private void OnMeetingLevelsChanged(double systemLevel, double micLevel)
        {
            PushRecordingLevel(Math.Max(systemLevel, micLevel));
        }

        private void PushRecordingLevel(double level)
        {
            if (!_isRecording || _isRecordingPaused || _isStopping) return;
            var value = Math.Max(0, Math.Min(1, level)).ToString("0.####", System.Globalization.CultureInfo.InvariantCulture);
            if (!_hasLoggedLiveLevel && level > 0.0001)
            {
                _hasLoggedLiveLevel = true;
                Logger.Log($"[meter] live input level={value} mode={_recordingMode}");
            }
            RunJs($"if(window.onRecordingLevel){{window.onRecordingLevel({value});}}");
        }

        // ---------------------------------------------------------------- completion callbacks

        private void OnRecordingFinished(string finalPath)
        {
            _ = _dispatcher.InvokeAsync(() =>
            {
                _isRecording = false;
                _isRecordingPaused = false;
                _isStopping = false;
                _recordingMode = null;
                SetTrayRecordingState(recording: false, paused: false);
                RunJs("if(window.onRecordingMode){window.onRecordingMode(null);}");
                RunJs($"if(window.onRecordingStatus){{window.onRecordingStatus(false, {JsString(finalPath)});}}");
                Logger.Log($"[record] finished -> {finalPath}");

                if (Config.AutoAnalyzeAfterRecording)
                {
                    TriggerAnalysis(finalPath, Config.AnalysisDefaultTarget, requestId: null, initiatedByUser: false);
                }
            });
        }

        private void OnRecordingFailed(string message)
        {
            _ = _dispatcher.InvokeAsync(() =>
            {
                _isRecording = false;
                _isRecordingPaused = false;
                _isStopping = false;
                _recordingMode = null;
                SetTrayRecordingState(recording: false, paused: false);
                RunJs("if(window.onRecordingMode){window.onRecordingMode(null);}");
                RunJs("if(window.onRecordingStatus){window.onRecordingStatus(false);}");
                RunJs($"if(window.showAlert){{window.showAlert({JsString(message)}, 'danger');}}");
                Logger.Log($"[record] failed: {message}");
            });
        }

        private void OnMeetingRecordingFailed(string message)
        {
            OnRecordingFailed(message);
        }
    }
}
