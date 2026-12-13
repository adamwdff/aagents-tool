using System.IO;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Windows.Threading;
using Microsoft.Web.WebView2.Core;
using NAudio.CoreAudioApi;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;

namespace AudioAgentWin
{
    /// <summary>
    /// The native host, Windows counterpart of the macOS AppDelegate in M4BToolApp.swift.
    /// Hosts the shared web UI inside WebView2 and speaks the exact same JS bridge contract:
    ///  - JS -> native: message envelope { __handler, ...payload } via chrome.webview.postMessage
    ///  - native -> JS: window.__nativeBridgeResolve(requestId, payload) and direct callbacks
    ///    (onRecordingStatus / onRecordingPause / onImportFinished / onDirectorySelected /
    ///     onDefaultRecordDirectoryChanged / onAnalysisRecordUpdated)
    /// </summary>
    public partial class NativeHost
    {
        public const string AppVersion = "2.3.5-win";

        private readonly MainWindow _window;
        public ConfigStore Config { get; }
        private readonly MicRecorder _mic;
        private readonly ImaLauncher _ima;
        private readonly Dispatcher _dispatcher;

        public NativeHost(MainWindow window)
        {
            _window = window;
            _dispatcher = window.Dispatcher;
            Config = new ConfigStore();
            _mic = new MicRecorder();
            _ima = new ImaLauncher(Config);
        }

        public async Task InitializeAsync()
        {
            try
            {
                var userDataFolder = Path.Combine(ConfigStore.AppDataDir, "WebView2Data");
                Directory.CreateDirectory(userDataFolder);
                var environment = await CoreWebView2Environment.CreateAsync(null, userDataFolder);
                await _window.webView.EnsureCoreWebView2Async(environment);
                var core = _window.webView.CoreWebView2;

                var webRoot = ResolveWebRoot();
                Logger.Log($"[host] web root: {webRoot}");
                core.SetVirtualHostNameToFolderMapping(
                    "app.local", webRoot, CoreWebView2HostResourceAccessKind.Allow);

                var preload = BuildPreloadScript();
                await core.AddScriptToExecuteOnDocumentCreatedAsync(preload);

                core.WebMessageReceived += OnWebMessageReceived;

                core.Navigate("https://app.local/index.html");
                Logger.Log("[host] navigated to https://app.local/index.html");

                if (App.StartupArguments.Contains("--selftest-record", StringComparer.OrdinalIgnoreCase))
                {
                    _ = SelfTestRecordAsync();
                }
                else if (App.StartupArguments.Length >= 2 &&
                         App.StartupArguments[0].Equals("--selftest-ima", StringComparison.OrdinalIgnoreCase))
                {
                    _ = SelfTestImaAsync(App.StartupArguments[1]);
                }
                else if (App.StartupArguments.Contains("--selftest-meeting", StringComparer.OrdinalIgnoreCase))
                {
                    _ = SelfTestMeetingAsync();
                }
                else if (App.StartupArguments.Contains("--selftest-system", StringComparer.OrdinalIgnoreCase))
                {
                    _ = SelfTestSystemOnlyAsync();
                }
            }
            catch (Exception ex)
            {
                Logger.Log($"[host] init failed: {ex}");
                System.Windows.MessageBox.Show(
                    $"初始化界面失败：{ex.Message}\r\n\r\n如果提示缺少 WebView2 运行时，请安装：https://developer.microsoft.com/microsoft-edge/webview2/",
                    "AudioAgent", System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Error);
            }
        }

        /// <summary>Unattended smoke test: record ~5s, stop, transcode, then exit. Result lands in the log.</summary>
        private async Task SelfTestRecordAsync()
        {
            try
            {
                Logger.Log("[selftest] record selftest starts in 3s");
                await Task.Delay(2500);
                ReportDomState();
                await Task.Delay(500);
                StartStandardRecording();
                await Task.Delay(5000);
                Logger.Log("[selftest] stopping recording with 5 idempotent stop requests");
                for (var i = 0; i < 5; i++) StopRecording();
                await Task.Delay(8000);
                Logger.Log("[selftest] record selftest finished");
            }
            catch (Exception ex)
            {
                Logger.Log($"[selftest] record selftest failed: {ex}");
            }
            finally
            {
                ShutdownFromSelfTest();
            }
        }

        /// <summary>Asks the loaded page to report its rendered state back through the bridge.</summary>
        private void ReportDomState()
        {
            RunJs(@"
if (window.chrome && window.chrome.webview) {
    var fileList = document.getElementById('recordings-file-list');
    window.chrome.webview.postMessage({
        __handler: 'selftest-dom',
        title: document.title,
        bodyChildren: document.body ? document.body.children.length : -1,
        fileRows: fileList ? fileList.children.length : -1,
        recordPath: window.recordPath || '',
        hotkeysSupported: Boolean(window.webkit && window.webkit.messageHandlers),
        language: (window.i18n && window.i18n.currentLang) || '',
        settingsCards: document.querySelectorAll('.settings-card').length
    });
}");
        }

        /// <summary>Unattended smoke test: run the IMA launch chain against a given file, then exit.</summary>
        private async Task SelfTestImaAsync(string filePath)
        {
            try
            {
                Logger.Log($"[selftest] ima selftest on {filePath} in 2s");
                await Task.Delay(2000);
                TriggerAnalysis(filePath, "ima", requestId: null, initiatedByUser: false);
                await Task.Delay(6000);
                Logger.Log("[selftest] ima selftest finished");
            }
            catch (Exception ex)
            {
                Logger.Log($"[selftest] ima selftest failed: {ex}");
            }
            finally
            {
                ShutdownFromSelfTest();
            }
        }

        private void ShutdownFromSelfTest()
        {
            _dispatcher.BeginInvoke(() =>
            {
                _window.AllowRealClose = true;
                System.Windows.Application.Current.Shutdown();
            });
        }

        /// <summary>
        /// Unattended smoke test for meeting recording: start loopback(+mic) capture, play a 4s tone
        /// through the default output (the loopback must catch it), stop, mix+transcode, verify peak level.
        /// </summary>
        private async Task SelfTestMeetingAsync()
        {
            try
            {
                Logger.Log("[selftest] meeting selftest starts in 2.5s");
                await Task.Delay(2500);
                ReportDomState();
                await Task.Delay(300);
                StartMeetingRecording();
                await Task.Delay(1500);
                Logger.Log("[selftest] playing 4s 440Hz test tone through default output (loopback should capture it)");
                await PlayTestTone(4000);
                await Task.Delay(1000);
                Logger.Log("[selftest] stopping meeting recording");
                StopRecording();
                await Task.Delay(9000);
                VerifyMeetingResult();
                Logger.Log("[selftest] meeting selftest finished");
            }
            catch (Exception ex)
            {
                Logger.Log($"[selftest] meeting selftest failed: {ex}");
            }
            finally
            {
                ShutdownFromSelfTest();
            }
        }

        private async Task SelfTestSystemOnlyAsync()
        {
            try
            {
                Logger.Log("[selftest] system-only selftest starts in 2.5s");
                await Task.Delay(2500);
                StartSystemOnlyRecording();
                await Task.Delay(1200);
                await PlayTestTone(4000);
                await Task.Delay(800);
                Logger.Log("[selftest] stopping system-only recording");
                StopRecording();
                await Task.Delay(9000);
                VerifyMeetingResult("System_Record");
                Logger.Log("[selftest] system-only selftest finished");
            }
            catch (Exception ex)
            {
                Logger.Log($"[selftest] system-only selftest failed: {ex}");
            }
            finally
            {
                ShutdownFromSelfTest();
            }
        }

        private static async Task PlayTestTone(int milliseconds)
        {
            try
            {
                var generator = new SignalGenerator(48000, 2) { Gain = 0.25, Frequency = 440, Type = SignalGeneratorType.Sin };
                using var output = new WasapiOut(AudioClientShareMode.Shared, 100);
                output.Init(new SampleToWaveProvider(generator));
                output.Play();
                await Task.Delay(milliseconds);
                output.Stop();
            }
            catch (Exception ex)
            {
                Logger.Log($"[selftest] tone playback failed: {ex.Message}");
            }
        }

        private void VerifyMeetingResult(string prefix = "Meeting_Record")
        {
            try
            {
                var recordDir = Config.RecordDirectory;
                var file = new DirectoryInfo(recordDir)
                    .EnumerateFiles(prefix + "_*.m4a")
                    .OrderByDescending(f => f.LastWriteTime)
                    .FirstOrDefault();
                if (file == null)
                {
                    Logger.Log("[selftest] meeting verify: no Meeting_Record file found");
                    return;
                }
                using var reader = new AudioFileReader(file.FullName);
                var format = reader.WaveFormat;
                var buffer = new float[48000];
                float peak = 0;
                long totalSamples = 0;
                int read;
                while ((read = reader.Read(buffer, 0, buffer.Length)) > 0)
                {
                    for (int i = 0; i < read; i++)
                    {
                        var magnitude = Math.Abs(buffer[i]);
                        if (magnitude > peak) peak = magnitude;
                    }
                    totalSamples += read;
                }
                var duration = totalSamples / (double)format.SampleRate / format.Channels;
                Logger.Log($"[selftest] meeting verify: {file.Name} duration={duration:F2}s peak={peak:F3} => " +
                    (peak > 0.02 ? "SYSTEM-AUDIO-CAPTURED" : "SILENCE (loopback captured nothing)"));
            }
            catch (Exception ex)
            {
                Logger.Log($"[selftest] meeting verify failed: {ex.Message}");
            }
        }

        private static string ResolveWebRoot()
        {
            var bundled = Path.Combine(AppContext.BaseDirectory, "web");
            if (Directory.Exists(bundled)) return bundled;
            // Dev fallback: run from the repository's web folder.
            var repoWeb = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "web"));
            if (Directory.Exists(repoWeb)) return repoWeb;
            return bundled;
        }

        private string BuildPreloadScript()
        {
            var recordDirJson = JsonSerializer.Serialize(Config.RecordDirectory, ConfigStore.JsonOptions);
            return PreloadScriptTemplate.Replace("__RECORD_DIR_JSON__", recordDirJson);
        }

        private const string PreloadScriptTemplate = """
(function () {
  var webview = window.chrome && window.chrome.webview;
  if (!webview) { return; }
  window.__audioagentWindows = true;
  window.__audioagentAppListen = true;
  window.recordPath = __RECORD_DIR_JSON__;
  window.nativeAnalysisTargets = ['ima'];

  // Windows bridge shim: emulate window.webkit.messageHandlers.<name>.postMessage
  // so the shared web UI (written for WKWebView) runs unmodified.
  if (!window.webkit) {
    var makeHandler = function (name) {
      return { postMessage: function (payload) {
        var message = { __handler: name };
        if (payload && typeof payload === 'object') {
          for (var key in payload) {
            if (Object.prototype.hasOwnProperty.call(payload, key)) { message[key] = payload[key]; }
          }
        }
        webview.postMessage(message);
      } };
    };
    var proxy = new Proxy({}, {
      get: function (target, name) {
        if (typeof name !== 'string') { return undefined; }
        return makeHandler(name);
      }
    });
    window.webkit = { messageHandlers: proxy };
  }

  document.addEventListener('DOMContentLoaded', function () {
    // Hide the macOS-only desktop-executor settings card.
    var executorInput = document.getElementById('desktop-executor-command-path');
    if (executorInput) {
      var card = executorInput.closest('.settings-card');
      if (card) { card.style.display = 'none'; }
    }
    // Windows v1 ships the IMA channel only.
    var targetSelect = document.getElementById('analysis-default-target');
    if (targetSelect) {
      ['api', 'model', 'claw'].forEach(function (value) {
        var option = targetSelect.querySelector('option[value="' + value + '"]');
        if (option) { option.remove(); }
      });
    }
  });
})();
""";

        // ------------------------------------------------------------------ bridge

        private void OnWebMessageReceived(object sender, CoreWebView2WebMessageReceivedEventArgs e)
        {
            try
            {
                HandleWebMessage(e.WebMessageAsJson);
            }
            catch (Exception ex)
            {
                Logger.Log($"[bridge] handler error: {ex}");
            }
        }

        private void HandleWebMessage(string messageJson)
        {
            if (string.IsNullOrEmpty(messageJson)) return;
            using var doc = JsonDocument.Parse(messageJson);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return;

            var handler = root.TryGetProperty("__handler", out var handlerElement) ? handlerElement.GetString() : "";
            var requestId = root.TryGetProperty("requestId", out var requestElement) ? requestElement.GetString() : null;
            Logger.Log($"[bridge] {handler ?? ""} requestId={requestId ?? "-"}");

            switch (handler)
            {
                case "directoryPicker":
                    PickDirectoryAndNotify();
                    break;
                case "changeRecordDirectory":
                    PickRecordDirectory();
                    break;
                case "openDirectory":
                    {
                        var path = GetString(root, "path");
                        if (path != null) RevealPath(path);
                        break;
                    }
                case "previewFile":
                    {
                        var path = GetString(root, "path");
                        if (path != null) PreviewFile(path);
                        break;
                    }
                case "startRecording":
                    StartStandardRecording();
                    break;
                case "startMeetingRecording":
                    StartMeetingRecording();
                    break;
                case "startSystemRecording":
                    WatchAudioSources();
                    break;
                case "watchAudioSources":
                    WatchAudioSources();
                    break;
                case "unwatchAudioSources":
                    UnwatchAudioSources();
                    break;
                case "startAppListen":
                    StartAppListen(GetInt(root, "pid"));
                    break;
                case "stopAppListen":
                    StopAppListen(GetInt(root, "pid"));
                    break;
                case "stopAllAppListen":
                    StopAllAppListens();
                    break;
                case "stopRecording":
                    StopRecording();
                    break;
                case "pauseRecording":
                    TogglePauseRecording();
                    break;
                case "importFiles":
                    {
                        var directories = GetStringList(root, "directories");
                        ImportFiles(directories);
                        break;
                    }
                case "listRecordings":
                    {
                        var path = GetString(root, "path");
                        ListRecordings(path, requestId);
                        break;
                    }
                case "renameRecording":
                    {
                        var oldPath = GetString(root, "oldPath");
                        var newName = GetString(root, "newName");
                        RenameRecording(oldPath, newName, requestId);
                        break;
                    }
                case "deleteRecordings":
                    {
                        var paths = GetStringList(root, "paths");
                        DeleteRecordings(paths, requestId);
                        break;
                    }
                case "getAnalysisConfig":
                    Respond(requestId, new Dictionary<string, object>
                    {
                        ["success"] = true,
                        ["config"] = Config.AnalysisConfigPayload()
                    });
                    break;
                case "saveAnalysisConfig":
                    {
                        if (root.TryGetProperty("config", out var configElement) &&
                            JsonNode.Parse(configElement.GetRawText()) is JsonObject configObject)
                        {
                            Config.ReplaceAnalysisConfig(configObject);
                        }
                        Respond(requestId, new Dictionary<string, object>
                        {
                            ["success"] = true,
                            ["config"] = Config.AnalysisConfigPayload()
                        });
                        break;
                    }
                case "getDisplayConfig":
                    Respond(requestId, new Dictionary<string, object>
                    {
                        ["success"] = true,
                        ["config"] = Config.DisplayConfigObject.DeepClone()
                    });
                    break;
                case "saveDisplayConfig":
                    {
                        if (root.TryGetProperty("config", out var configElement) &&
                            JsonNode.Parse(configElement.GetRawText()) is JsonObject configObject)
                        {
                            Config.ReplaceDisplayConfig(configObject);
                        }
                        Respond(requestId, new Dictionary<string, object>
                        {
                            ["success"] = true,
                            ["config"] = Config.DisplayConfigObject.DeepClone()
                        });
                        break;
                    }
                case "getDesktopExecutorConfig":
                    Respond(requestId, new Dictionary<string, object>
                    {
                        ["success"] = true,
                        ["config"] = Config.DesktopExecutorConfigObject.DeepClone()
                    });
                    break;
                case "saveDesktopExecutorConfig":
                    {
                        if (root.TryGetProperty("config", out var configElement) &&
                            JsonNode.Parse(configElement.GetRawText()) is JsonObject configObject)
                        {
                            Config.ReplaceDesktopExecutorConfig(configObject);
                        }
                        Respond(requestId, new Dictionary<string, object>
                        {
                            ["success"] = true,
                            ["config"] = Config.DesktopExecutorConfigObject.DeepClone()
                        });
                        break;
                    }
                case "testDesktopExecutorConnection":
                    Respond(requestId, new Dictionary<string, object>
                    {
                        ["success"] = false,
                        ["error"] = "Windows 版一期暂未接入桌面执行器连接测试。"
                    });
                    break;
                case "runAnalysis":
                    {
                        var path = GetString(root, "path");
                        var target = GetString(root, "target") ?? Config.AnalysisDefaultTarget;
                        TriggerAnalysis(path, target, requestId, initiatedByUser: true);
                        break;
                    }
                default:
                    if (handler == "selftest-dom")
                    {
                        Logger.Log($"[selftest] dom report: {root.GetRawText()}");
                        break;
                    }
                    Logger.Log($"[bridge] unknown handler: {handler}");
                    if (requestId != null)
                    {
                        Respond(requestId, new Dictionary<string, object>
                        {
                            ["success"] = false,
                            ["error"] = $"Windows 版暂不支持的调用: {handler}"
                        });
                    }
                    break;
            }
        }

        private static int GetInt(JsonElement root, string name)
        {
            if (!root.TryGetProperty(name, out var element)) return 0;
            if (element.ValueKind == JsonValueKind.Number && element.TryGetInt32(out var value)) return value;
            return 0;
        }

        private static string GetString(JsonElement root, string name)
        {
            return root.TryGetProperty(name, out var element) && element.ValueKind == JsonValueKind.String
                ? element.GetString()
                : null;
        }

        private static List<string> GetStringList(JsonElement root, string name)
        {
            var result = new List<string>();
            if (root.TryGetProperty(name, out var element) && element.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in element.EnumerateArray())
                {
                    if (item.ValueKind == JsonValueKind.String)
                    {
                        result.Add(item.GetString());
                    }
                }
            }
            return result;
        }

        // ------------------------------------------------------------------ JS helpers

        public void RunJs(string script)
        {
            if (string.IsNullOrEmpty(script)) return;
            _ = _dispatcher.InvokeAsync(async () =>
            {
                try
                {
                    await _window.webView.CoreWebView2.ExecuteScriptAsync(script);
                }
                catch (Exception ex)
                {
                    Logger.Log($"[js-eval] failed: {ex.Message}");
                }
            });
        }

        public static string JsString(string value)
        {
            return JsonSerializer.Serialize(value ?? "", ConfigStore.JsonOptions);
        }

        public void Respond(string requestId, object payload)
        {
            if (string.IsNullOrEmpty(requestId)) return;
            var json = JsonSerializer.Serialize(payload, ConfigStore.JsonOptions);
            RunJs($"if(window.__nativeBridgeResolve){{window.__nativeBridgeResolve({JsString(requestId)}, {json});}}");
        }

        public void RespondError(string requestId, string error, JsonNode analysis = null)
        {
            var payload = new Dictionary<string, object>
            {
                ["success"] = false,
                ["error"] = error
            };
            if (analysis != null)
            {
                payload["analysis"] = analysis;
            }
            Respond(requestId, payload);
        }

        public void Shutdown()
        {
            try { StopRecording(); } catch { }
            TeardownGlobalHotkeys();
            TeardownTray();
            Logger.Log("[host] shutdown complete");
        }
    }
}
