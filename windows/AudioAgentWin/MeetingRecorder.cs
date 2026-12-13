using System.IO;
using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace AudioAgentWin
{
    /// <summary>
    /// Meeting recording (Windows counterpart of the macOS AudioCaptureManager / ScreenCaptureKit flow):
    /// captures the system audio (WASAPI loopback of the default render device - catches Tencent Meeting,
    /// VoIP calls, browser audio, everything being played) together with the microphone, and mixes both
    /// into a single AAC .m4a. If no microphone is available it falls back to system-only.
    ///
    /// Both captures are normalized on the fly to 48kHz stereo float32 (see StereoFloat48kConverter),
    /// so the final mix is a simple streaming sum with bounded memory.
    /// Pause drops incoming samples on both captures (mirrors the mic recorder semantics).
    /// </summary>
    public sealed class MeetingRecorder
    {
        private const int TargetRate = 48000;
        private const int TargetChannels = 2;

        private WasapiCapture _mic;
        private IWaveIn _loopback;
        private WaveFormat _loopbackFormat;
        private WaveFileWriter _micWriter;
        private WaveFileWriter _sysWriter;
        private StereoFloat48kConverter _micConverter;
        private StereoFloat48kConverter _sysConverter;
        private string _micWav;
        private string _sysWav;
        private string _finalPath;
        private readonly object _micLock = new();
        private readonly object _sysLock = new();
        private volatile bool _paused;
        private volatile bool _micActive;
        private int _pendingStops;
        private DateTime _lastLevelAt = DateTime.MinValue;
        private double _micLevel;
        private double _sysLevel;

        private readonly float[] _micScratch = new float[TargetRate * TargetChannels];   // 1s output scratch
        private readonly float[] _sysScratch = new float[TargetRate * TargetChannels];

        public bool MicActive => _micActive;

        public event Action<string> Finished;
        public event Action<string> Failed;
        public event Action<double, double> LevelsChanged; // system, microphone

        /// <summary>
        /// Starts loopback with optional microphone capture. Throws if system capture cannot start.
        /// A positive processId captures that process tree only and never opens the microphone.
        /// </summary>
        public void Start(string finalPath, bool includeMicrophone = true, int processId = 0)
        {
            if (_loopback != null || _mic != null)
            {
                throw new InvalidOperationException("Meeting recording already in progress");
            }

            if (processId > 0) includeMicrophone = false;

            _finalPath = finalPath;
            _micWav = MicRecorder.TempPathFor(finalPath, ".mic.wav");
            _sysWav = MicRecorder.TempPathFor(finalPath, ".sys.wav");
            _paused = false;
            _micActive = false;
            _micLevel = 0;
            _sysLevel = 0;
            _lastLevelAt = DateTime.MinValue;
            _pendingStops = 1; // loopback is mandatory
            try { File.Delete(_micWav); File.Delete(_sysWav); } catch { }

            // Device loopback records the whole default output. A process id records that process tree only.
            IWaveIn loopback = processId > 0
                ? new ProcessLoopbackCapture(processId)
                : new WasapiLoopbackCapture();
            _loopback = loopback;
            _loopbackFormat = loopback.WaveFormat;
            _sysWriter = new WaveFileWriter(_sysWav, WaveFormat.CreateIeeeFloatWaveFormat(TargetRate, TargetChannels));
            _sysConverter = new StereoFloat48kConverter(_loopbackFormat);
            loopback.DataAvailable += OnLoopbackData;
            loopback.RecordingStopped += OnLoopbackStopped;

            // 2) microphone - only when explicitly requested; best effort in meeting mode
            if (includeMicrophone)
            {
                try
                {
                    var mic = new WasapiCapture();
                    _mic = mic;
                    _micWriter = new WaveFileWriter(_micWav, WaveFormat.CreateIeeeFloatWaveFormat(TargetRate, TargetChannels));
                    _micConverter = new StereoFloat48kConverter(mic.WaveFormat);
                    mic.DataAvailable += OnMicData;
                    mic.RecordingStopped += OnMicStopped;
                    _micActive = true;
                    _pendingStops = 2;
                    mic.StartRecording();
                }
                catch (Exception ex)
                {
                    Logger.Log($"[meeting] microphone unavailable, recording system audio only: {ex.Message}");
                    TeardownMic();
                }
            }

            try
            {
                loopback.StartRecording();
            }
            catch (Exception ex)
            {
                // Loopback failed: stop the mic if it was started, clean up, and surface the failure.
                TeardownMic();
                CleanupWriters();
                try { loopback.Dispose(); } catch { }
                _loopback = null;
                _loopbackFormat = null;
                _mic = null;
                _finalPath = null;
                throw new InvalidOperationException($"无法启动系统声音采集：{ex.Message}");
            }

            Logger.Log($"[meeting] capture started: loopback format={loopback.WaveFormat}, micActive={_micActive}");
        }

        public void Pause()
        {
            _paused = true;
            _sysLevel = 0;
            _micLevel = 0;
            LevelsChanged?.Invoke(0, 0);
            Logger.Log("[meeting] paused");
        }

        public void Resume()
        {
            _paused = false;
            Logger.Log("[meeting] resumed");
        }

        public void Stop()
        {
            try
            {
                _loopback?.StopRecording();
            }
            catch (Exception ex)
            {
                Logger.Log($"[meeting] loopback stop failed: {ex.Message}");
                OnLoopbackStopped(null, new StoppedEventArgs(ex));
            }
            if (_micActive)
            {
                try
                {
                    _mic?.StopRecording();
                }
                catch (Exception ex)
                {
                    Logger.Log($"[meeting] mic stop failed: {ex.Message}");
                    OnMicStopped(null, new StoppedEventArgs(ex));
                }
            }
        }

        // ---------------------------------------------------------------- capture callbacks

        private void OnLoopbackData(object sender, WaveInEventArgs e)
        {
            if (_paused) return;
            lock (_sysLock)
            {
                WriteConverted(_sysConverter, e, _sysWriter, _sysScratch);
            }
            _sysLevel = AudioLevelMeter.ComputePeak(_loopbackFormat, e.Buffer, 0, e.BytesRecorded);
            EmitLevels();
        }

        private void OnMicData(object sender, WaveInEventArgs e)
        {
            if (_paused || !_micActive) return;
            lock (_micLock)
            {
                WriteConverted(_micConverter, e, _micWriter, _micScratch);
            }
            _micLevel = AudioLevelMeter.ComputePeak(((WasapiCapture)sender).WaveFormat, e.Buffer, 0, e.BytesRecorded);
            EmitLevels();
        }

        private void EmitLevels()
        {
            var now = DateTime.UtcNow;
            if ((now - _lastLevelAt).TotalMilliseconds < 90) return;
            _lastLevelAt = now;
            LevelsChanged?.Invoke(_sysLevel, _micActive ? _micLevel : 0);
        }

        private static void WriteConverted(StereoFloat48kConverter converter, WaveInEventArgs e,
            WaveFileWriter writer, float[] scratch)
        {
            if (converter == null || writer == null) return;
            try
            {
                lock (converter)
                {
                    converter.Feed(e.Buffer, 0, e.BytesRecorded);
                    int frames;
                    while ((frames = converter.Drain(scratch, scratch.Length / TargetChannels)) > 0)
                    {
                        writer.WriteSamples(scratch, 0, frames * TargetChannels);
                    }
                }
            }
            catch (Exception ex)
            {
                Logger.Log($"[meeting] write failed: {ex.Message}");
            }
        }

        private void OnLoopbackStopped(object sender, StoppedEventArgs e)
        {
            var loopback = _loopback;
            _loopback = null;
            if (loopback != null)
            {
                loopback.DataAvailable -= OnLoopbackData;
                loopback.RecordingStopped -= OnLoopbackStopped;
                try { loopback.Dispose(); } catch { }
            }
            lock (_sysLock)
            {
                lock (_sysConverter)
                {
                    try
                    {
                        int frames;
                        while ((frames = _sysConverter.FlushTail(_sysScratch, _sysScratch.Length / TargetChannels)) > 0)
                        {
                            _sysWriter?.WriteSamples(_sysScratch, 0, frames * TargetChannels);
                        }
                    }
                    catch { }
                }
                try { _sysWriter?.Dispose(); } catch { }
                _sysWriter = null;
            }
            if (!string.IsNullOrEmpty(e?.Exception?.Message))
            {
                Logger.Log($"[meeting] loopback stopped with error: {e.Exception.Message}");
            }
            SignalSourceStopped();
        }

        private void OnMicStopped(object sender, StoppedEventArgs e)
        {
            var mic = _mic;
            _mic = null;
            _micActive = false;
            if (mic != null)
            {
                mic.DataAvailable -= OnMicData;
                mic.RecordingStopped -= OnMicStopped;
                try { mic.Dispose(); } catch { }
            }
            lock (_micLock)
            {
                lock (_micConverter)
                {
                    try
                    {
                        int frames;
                        while ((frames = _micConverter?.FlushTail(_micScratch, _micScratch.Length / TargetChannels) ?? 0) > 0)
                        {
                            _micWriter?.WriteSamples(_micScratch, 0, frames * TargetChannels);
                        }
                    }
                    catch { }
                }
                try { _micWriter?.Dispose(); } catch { }
                _micWriter = null;
            }
            SignalSourceStopped();
        }

        private void TeardownMic()
        {
            var mic = _mic;
            _mic = null;
            _micActive = false;
            if (mic != null)
            {
                try
                {
                    mic.DataAvailable -= OnMicData;
                    mic.RecordingStopped -= OnMicStopped;
                    mic.Dispose();
                }
                catch { }
            }
            lock (_micLock)
            {
                try { _micWriter?.Dispose(); } catch { }
                _micWriter = null;
            }
            try { File.Delete(_micWav); } catch { }
            _micWav = null;
        }

        private void CleanupWriters()
        {
            lock (_sysLock) { try { _sysWriter?.Dispose(); } catch { } _sysWriter = null; }
            lock (_micLock) { try { _micWriter?.Dispose(); } catch { } _micWriter = null; }
        }

        private void SignalSourceStopped()
        {
            if (Interlocked.Decrement(ref _pendingStops) == 0)
            {
                Task.Run(DoFinish);
            }
        }

        // ---------------------------------------------------------------- finish: mix + encode

        private void DoFinish()
        {
            var sysWav = _sysWav;
            var micWav = (_micWav != null && File.Exists(_micWav) && new FileInfo(_micWav).Length >= 2048) ? _micWav : null;
            var finalPath = _finalPath;
            _sysWav = null;
            _micWav = null;
            _finalPath = null;

            try
            {
                if (string.IsNullOrEmpty(sysWav) || !File.Exists(sysWav) || new FileInfo(sysWav).Length < 2048)
                {
                    TryDelete(sysWav);
                    TryDelete(micWav);
                    Failed?.Invoke("未采集到系统声音，请确认有声音正在播放且默认输出设备可用");
                    return;
                }

                var directory = Path.GetDirectoryName(Path.GetFullPath(finalPath));
                if (!string.IsNullOrEmpty(directory)) Directory.CreateDirectory(directory);

                try
                {
                    if (micWav != null)
                    {
                        var mixedWav = MicRecorder.TempPathFor(finalPath, ".mix.wav");
                        MixStereoFloat48k(micWav, sysWav, mixedWav);
                        MicRecorder.EncodeToM4a(mixedWav, finalPath);
                        TryDelete(mixedWav);
                    }
                    else
                    {
                        MicRecorder.EncodeToM4a(sysWav, finalPath);
                    }
                    TryDelete(sysWav);
                    TryDelete(micWav);
                    Logger.Log($"[meeting] finished: {finalPath} ({new FileInfo(finalPath).Length} bytes)");
                    Finished?.Invoke(finalPath);
                }
                catch (Exception ex)
                {
                    // 只交付 M4A；原始采集文件留在应用私有临时目录，避免数据丢失和 WAV 假成品。
                    Logger.Log($"[meeting] mix/encode failed: {ex}; raw captures retained: sys={sysWav}, mic={micWav}");
                    Failed?.Invoke($"会议录音保存为 M4A 失败：{ex.Message}。原始采集数据已保留，未生成 WAV 成品。");
                }
            }
            catch (Exception ex)
            {
                TryDelete(sysWav);
                TryDelete(micWav);
                Failed?.Invoke($"会议录音收尾失败：{ex.Message}");
            }
        }

        /// <summary>Streams both 48kHz stereo float WAVs through a bounded-memory sum into outWav.</summary>
        private static void MixStereoFloat48k(string micWav, string sysWav, string outWav)
        {
            using var micReader = new WaveFileReader(micWav);
            using var sysReader = new WaveFileReader(sysWav);
            using var writer = new WaveFileWriter(outWav, WaveFormat.CreateIeeeFloatWaveFormat(TargetRate, TargetChannels));

            var bufferA = new byte[TargetRate * TargetChannels * 4];   // 1s chunks
            var bufferB = new byte[TargetRate * TargetChannels * 4];
            var floatsA = new float[TargetRate * TargetChannels];
            var floatsB = new float[TargetRate * TargetChannels];
            var mixed = new float[TargetRate * TargetChannels];

            while (true)
            {
                int readA = micReader.Read(bufferA, 0, bufferA.Length);
                int readB = sysReader.Read(bufferB, 0, bufferB.Length);
                if (readA <= 0 && readB <= 0) break;

                int countA = readA / 4;
                int countB = readB / 4;
                if (countA > 0) Buffer.BlockCopy(bufferA, 0, floatsA, 0, readA);
                if (countB > 0) Buffer.BlockCopy(bufferB, 0, floatsB, 0, readB);

                int n = Math.Max(countA, countB);
                for (int i = 0; i < n; i++)
                {
                    float a = i < countA ? floatsA[i] : 0f;
                    float b = i < countB ? floatsB[i] : 0f;
                    float sum = a + b;
                    if (sum > 1f) sum = 1f; else if (sum < -1f) sum = -1f;
                    mixed[i] = sum;
                }
                if (n > 0)
                {
                    writer.WriteSamples(mixed, 0, n);
                }
                if (readA < bufferA.Length && readB < bufferB.Length) break; // both drained
            }
            Logger.Log($"[meeting] mixed mic + system audio -> {outWav}");
        }

        private static void TryDelete(string path)
        {
            if (string.IsNullOrEmpty(path)) return;
            try { File.Delete(path); } catch { }
        }

        // ---------------------------------------------------------------- chunk converter

        /// <summary>
        /// Streaming converter: contiguous float32 source chunks (srcChannels @ srcRate) in, interleaved
        /// stereo float32 frames @ 48kHz out, linear-interpolation resampling with channel down/up-mix.
        /// Keeps pending frames between Feed() calls so the output is continuous across chunk boundaries;
        /// call FlushTail() after the last chunk to drain the tail.
        /// Fast path (48kHz stereo source) reduces to a pass-through.
        /// </summary>
        private sealed class StereoFloat48kConverter
        {
            private readonly double _srcPerOutput;   // src frames per output frame = srcRate / 48000
            private readonly int _srcChannels;
            private readonly List<float> _pending = new(); // interleaved source frames, starting at absolute index _base
            private double _base;                    // absolute source-frame index of _pending[0]
            private double _outputCount;            // output frames produced so far
            private bool _finished;

            public StereoFloat48kConverter(WaveFormat sourceFormat)
            {
                _srcChannels = Math.Max(1, sourceFormat.Channels);
                var srcRate = sourceFormat.SampleRate > 0 ? sourceFormat.SampleRate : 48000;
                _srcPerOutput = srcRate / 48000.0;
            }

            public void Feed(byte[] input, int offset, int count)
            {
                int frames = count / (_srcChannels * 4);
                for (int f = 0; f < frames; f++)
                {
                    int baseIndex = offset + f * _srcChannels * 4;
                    for (int c = 0; c < _srcChannels; c++)
                    {
                        _pending.Add(BitConverter.ToSingle(input, baseIndex + c * 4));
                    }
                }
            }

            public int Drain(float[] output, int maxOutputFrames)
            {
                int written = 0;
                while (written < maxOutputFrames)
                {
                    double position = _outputCount * _srcPerOutput;  // absolute source-frame position
                    long i0 = (long)position;
                    long i1 = i0 + 1;
                    int pendingFrames = _pending.Count / _srcChannels;

                    long highestNeeded = _finished ? i0 : i1;
                    if (i0 < _base || highestNeeded - _base >= pendingFrames)
                    {
                        break;
                    }

                    long rel0 = i0 - (long)_base;
                    long rel1 = Math.Min(i1 - (long)_base, pendingFrames - 1); // at finish, clamp to last frame

                    float l0 = Sample(rel0, 0);
                    float r0s = Sample(rel0, _srcChannels > 1 ? 1 : 0);
                    float l1 = Sample(rel1, 0);
                    float r1s = Sample(rel1, _srcChannels > 1 ? 1 : 0);
                    double t = position - i0;

                    output[written * 2] = (float)(l0 + (l1 - l0) * t);
                    output[written * 2 + 1] = (float)(r0s + (r1s - r0s) * t);
                    written++;
                    _outputCount++;

                    // discard frames below i0 - they can never be needed again
                    long discard = i0 - (long)_base;
                    if (discard > 0)
                    {
                        _pending.RemoveRange(0, (int)(discard * _srcChannels));
                        _base = i0;
                    }
                }
                return written;
            }

            public int FlushTail(float[] output, int maxOutputFrames)
            {
                _finished = true;
                return Drain(output, maxOutputFrames);
            }

            private float Sample(long relativeFrame, int channel)
            {
                int index = (int)(relativeFrame * _srcChannels + Math.Min(channel, _srcChannels - 1));
                if (index < 0 || index >= _pending.Count) return 0f;
                return _pending[index];
            }
        }
    }
}
