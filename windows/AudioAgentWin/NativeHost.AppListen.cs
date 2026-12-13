using System.IO;
using System.Text.Json;
using System.Windows.Threading;

namespace AudioAgentWin
{
    public partial class NativeHost
    {
        private readonly Dictionary<int, AppListen> _listens = new();
        private DispatcherTimer _sourceTimer;
        private bool _watchSources;
        private bool _sourcePollBusy;
        private List<AudioSource> _latestSources = new();

        private sealed class AppListen
        {
            public MeetingRecorder Recorder;
            public string Name;
            public long StartedAt;
            public bool Stopping;
        }

        private bool BlockedByAppListen()
        {
            if (_listens.Count == 0) return false;
            RunJs("if(window.showAlert){window.showAlert('请先停止正在监听的程序，再开始其他录音。', 'warning');}");
            return true;
        }

        public void WatchAudioSources()
        {
            _ = _dispatcher.InvokeAsync(() =>
            {
                _watchSources = true;
                _sourceTimer ??= new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(400) };
                _sourceTimer.Tick -= OnSourceTick;
                _sourceTimer.Tick += OnSourceTick;
                _sourceTimer.Start();
                OnSourceTick(null, EventArgs.Empty);
            });
        }

        public void UnwatchAudioSources()
        {
            _ = _dispatcher.InvokeAsync(() =>
            {
                if (_listens.Count > 0) return;
                _watchSources = false;
                _sourceTimer?.Stop();
            });
        }

        public void StartAppListen(int pid)
        {
            _ = _dispatcher.InvokeAsync(() =>
            {
                if (pid <= 0 || _listens.ContainsKey(pid)) return;
                if (_isRecording || _isStopping)
                {
                    RunJs("if(window.showAlert){window.showAlert('请先停止当前录音，再监听其他程序。', 'warning');}");
                    return;
                }

                var recordDir = Config.RecordDirectory;
                try { Directory.CreateDirectory(recordDir); } catch { }
                var known = _latestSources.Find(source => source.Pid == pid);
                var name = known?.Name;
                if (string.IsNullOrWhiteSpace(name)) name = "App";
                var path = Path.Combine(recordDir, $"{SafeFileToken(name)}_{pid}_{DateTimeOffset.UtcNow.ToUnixTimeSeconds()}.m4a");

                var recorder = new MeetingRecorder();
                var listen = new AppListen
                {
                    Recorder = recorder,
                    Name = name,
                    StartedAt = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()
                };
                recorder.Finished += finalPath => FinishAppListen(pid, finalPath, null);
                recorder.Failed += message => FinishAppListen(pid, null, message);
                try
                {
                    recorder.Start(path, includeMicrophone: false, processId: pid);
                }
                catch (Exception ex)
                {
                    Logger.Log($"[listen] start failed pid={pid}: {ex.Message}");
                    RunJs($"if(window.showAlert){{window.showAlert({JsString(ex.Message)}, 'danger');}}");
                    return;
                }

                _listens[pid] = listen;
                Logger.Log($"[listen] started pid={pid} {name} -> {path}");
                PublishSources(_latestSources);
                UpdateListenTray();
            });
        }

        public void StopAppListen(int pid)
        {
            _ = _dispatcher.InvokeAsync(() => StopAppListenCore(pid));
        }

        public void StopAllAppListens()
        {
            _ = _dispatcher.InvokeAsync(() =>
            {
                foreach (var pid in _listens.Keys.ToArray()) StopAppListenCore(pid);
            });
        }

        private void StopAppListenCore(int pid)
        {
            if (!_listens.TryGetValue(pid, out var listen) || listen.Stopping) return;
            listen.Stopping = true;
            try
            {
                listen.Recorder.Stop();
            }
            catch (Exception ex)
            {
                Logger.Log($"[listen] stop failed pid={pid}: {ex.Message}");
                FinishAppListen(pid, null, ex.Message);
                return;
            }
            PublishSources(_latestSources);
            UpdateListenTray();
        }

        private void FinishAppListen(int pid, string finalPath, string error)
        {
            _ = _dispatcher.InvokeAsync(() =>
            {
                if (!_listens.Remove(pid)) return;
                PublishSources(_latestSources);
                UpdateListenTray();
                if (!string.IsNullOrEmpty(error))
                {
                    Logger.Log($"[listen] failed pid={pid}: {error}");
                    RunJs($"if(window.showAlert){{window.showAlert({JsString(error)}, 'danger');}}");
                    return;
                }

                Logger.Log($"[listen] finished pid={pid} -> {finalPath}");
                RunJs($"if(window.onAppListenFinished){{window.onAppListenFinished({JsString(finalPath)});}}");
                if (!string.IsNullOrEmpty(finalPath) && Config.AutoAnalyzeAfterRecording)
                {
                    TriggerAnalysis(finalPath, Config.AnalysisDefaultTarget, requestId: null, initiatedByUser: false);
                }
            });
        }

        private void OnSourceTick(object sender, EventArgs e)
        {
            if (!_watchSources && _listens.Count == 0)
            {
                _sourceTimer?.Stop();
                return;
            }
            if (_sourcePollBusy) return;
            _sourcePollBusy = true;
            Task.Run(() =>
            {
                List<AudioSource> sources;
                try
                {
                    sources = AudioSources.List();
                }
                catch (Exception ex)
                {
                    Logger.Log($"[sources] poll failed: {ex.Message}");
                    sources = new List<AudioSource>();
                }
                _ = _dispatcher.InvokeAsync(() =>
                {
                    _sourcePollBusy = false;
                    if (!_watchSources && _listens.Count == 0) return;
                    PublishSources(sources);
                });
            });
        }

        private void PublishSources(List<AudioSource> sources)
        {
            _latestSources = sources ?? new List<AudioSource>();
            var seen = new HashSet<int>();
            var payload = new List<Dictionary<string, object>>();
            foreach (var source in _latestSources)
            {
                seen.Add(source.Pid);
                payload.Add(SourcePayload(source.Pid, source.Name, source.Title, source.Peak));
            }

            foreach (var pair in _listens)
            {
                if (seen.Contains(pair.Key)) continue;
                payload.Insert(0, SourcePayload(pair.Key, pair.Value.Name, "", 0));
            }

            var json = JsonSerializer.Serialize(payload, ConfigStore.JsonOptions);
            RunJs($"if(window.onAudioSources){{window.onAudioSources({json});}}");
        }

        private Dictionary<string, object> SourcePayload(int pid, string name, string title, double peak)
        {
            _listens.TryGetValue(pid, out var listen);
            return new Dictionary<string, object>
            {
                ["pid"] = pid,
                ["name"] = name ?? "",
                ["title"] = title ?? "",
                ["peak"] = Math.Round(Math.Max(0, peak), 4),
                ["listening"] = listen != null,
                ["stopping"] = listen?.Stopping == true,
                ["startedAt"] = listen?.StartedAt ?? 0L
            };
        }

        private void UpdateListenTray()
        {
            if (_isRecording) return;
            SetTrayRecordingState(_listens.Count > 0, paused: false);
        }

        private static string SafeFileToken(string name)
        {
            var invalid = Path.GetInvalidFileNameChars();
            var chars = name.Select(ch => invalid.Contains(ch) ? '_' : ch).ToArray();
            var text = new string(chars).Trim();
            if (text.Length == 0) text = "App";
            return text.Length > 32 ? text[..32] : text;
        }
    }
}
