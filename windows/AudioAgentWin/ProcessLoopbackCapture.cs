using System.Runtime.InteropServices;
using NAudio.Wave;

namespace AudioAgentWin
{
    /// <summary>
    /// WASAPI process-tree loopback (Windows 10 20348+). One capture hears the target process
    /// and its children, and nothing else. Samples are IEEE float so MeetingRecorder can write them as-is.
    /// </summary>
    internal sealed class ProcessLoopbackCapture : IWaveIn
    {
        private const uint LoopbackFlag = 0x00020000;
        private const uint EventCallbackFlag = 0x00040000;
        private const uint AutoConvertFlag = 0x80000000;
        private const uint SrcDefaultQualityFlag = 0x08000000;
        private const uint SilentFlag = 0x2;

        private readonly int _processId;
        private readonly Thread _thread;
        private readonly ManualResetEvent _ready = new(false);
        private readonly ManualResetEvent _start = new(false);
        private readonly EventWaitHandle _bufferEvent = new(false, EventResetMode.AutoReset);
        private volatile bool _stop;
        private Exception _activateError;
        private WaveFormat _format;
        private bool _started;

        public ProcessLoopbackCapture(int processId)
        {
            if (processId <= 0) throw new ArgumentOutOfRangeException(nameof(processId));
            _processId = processId;
            _thread = new Thread(ThreadMain) { IsBackground = true, Name = "process-loopback" };
            _thread.Start();
            if (!_ready.WaitOne(8000))
            {
                _stop = true;
                _start.Set();
                throw new InvalidOperationException("系统声音接口没有在时限内就绪");
            }

            if (_activateError != null)
            {
                _stop = true;
                _start.Set();
                _thread.Join(2000);
                throw _activateError;
            }
        }

        public WaveFormat WaveFormat
        {
            get => _format;
            set { }
        }

        public event EventHandler<WaveInEventArgs> DataAvailable;
        public event EventHandler<StoppedEventArgs> RecordingStopped;

        public void StartRecording()
        {
            _started = true;
            _start.Set();
        }

        public void StopRecording()
        {
            _stop = true;
            _start.Set();
            try { _bufferEvent.Set(); } catch { }
        }

        public void Dispose()
        {
            StopRecording();
            if (_thread != null && Thread.CurrentThread != _thread)
            {
                _thread.Join(3000);
            }
            _ready.Dispose();
            _start.Dispose();
            try { _bufferEvent.Dispose(); } catch { }
        }

        private void ThreadMain()
        {
            IAudioClient client = null;
            IAudioCaptureClient capture = null;
            IntPtr mixFormat = IntPtr.Zero;
            IntPtr requestedFormat = IntPtr.Zero;
            Exception runError = null;
            var started = false;
            try
            {
                (client, mixFormat) = Activate(_processId);
                var managed = WaveFormat.MarshalFromPtr(mixFormat);
                var useMix = managed.Encoding == WaveFormatEncoding.IeeeFloat && managed.BitsPerSample == 32;
                IntPtr formatPtr;
                if (useMix)
                {
                    _format = managed;
                    formatPtr = mixFormat;
                }
                else
                {
                    _format = WaveFormat.CreateIeeeFloatWaveFormat(managed.SampleRate > 0 ? managed.SampleRate : 48000, Math.Max(1, managed.Channels));
                    requestedFormat = AllocFloatFormat(_format.SampleRate, _format.Channels);
                    formatPtr = requestedFormat;
                }

                var flags = LoopbackFlag | EventCallbackFlag;
                if (!useMix) flags |= AutoConvertFlag | SrcDefaultQualityFlag;
                var hr = client.Initialize(0, flags, 0, 0, formatPtr, IntPtr.Zero);
                if (hr < 0) throw new InvalidOperationException($"无法初始化进程声音采集：{Marshal.GetExceptionForHR(hr).Message}");

                hr = client.SetEventHandle(_bufferEvent.SafeWaitHandle.DangerousGetHandle());
                if (hr < 0) throw new InvalidOperationException($"无法等待进程声音数据：{Marshal.GetExceptionForHR(hr).Message}");

                var iid = new Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317");
                hr = client.GetService(ref iid, out capture);
                if (hr < 0 || capture == null) throw new InvalidOperationException($"无法取得进程声音缓冲：{Marshal.GetExceptionForHR(hr).Message}");

                _ready.Set();
                _start.WaitOne();
                if (_stop) return;

                hr = client.Start();
                if (hr < 0) throw new InvalidOperationException($"无法开始进程声音采集：{Marshal.GetExceptionForHR(hr).Message}");
                started = true;
                Logger.Log($"[loopback] process {_processId} format={_format}");
                DrainUntilStopped(capture);
            }
            catch (Exception ex)
            {
                _activateError ??= ex;
                runError = ex;
                Logger.Log($"[loopback] process {_processId} failed: {ex.Message}");
            }
            finally
            {
                if (started)
                {
                    try { client?.Stop(); } catch { }
                }
                if (mixFormat != IntPtr.Zero) Marshal.FreeCoTaskMem(mixFormat);
                if (requestedFormat != IntPtr.Zero) Marshal.FreeHGlobal(requestedFormat);
                capture = null;
                if (client != null)
                {
                    try { Marshal.ReleaseComObject(client); } catch { }
                }
                _ready.Set();
                if (_started)
                {
                    RecordingStopped?.Invoke(this, new StoppedEventArgs(runError));
                }
            }
        }

        private void DrainUntilStopped(IAudioCaptureClient capture)
        {
            var blockAlign = Math.Max(1, _format.BlockAlign);
            while (!_stop)
            {
                _bufferEvent.WaitOne(200);
                while (!_stop)
                {
                    var hr = capture.GetNextPacketSize(out var packet);
                    if (hr < 0)
                    {
                        _stop = true;
                        break;
                    }
                    if (packet == 0) break;
                    hr = capture.GetBuffer(out var data, out var frames, out var flags, out _, out _);
                    if (hr < 0)
                    {
                        _stop = true;
                        break;
                    }
                    try
                    {
                        var bytes = (int)frames * blockAlign;
                        if (bytes > 0 && bytes < 1024 * 1024)
                        {
                            var buffer = new byte[bytes];
                            if (data != IntPtr.Zero && (flags & SilentFlag) == 0)
                            {
                                Marshal.Copy(data, buffer, 0, bytes);
                            }
                            DataAvailable?.Invoke(this, new WaveInEventArgs(buffer, bytes));
                        }
                    }
                    finally
                    {
                        capture.ReleaseBuffer(frames);
                    }
                }
            }
        }

        private static (IAudioClient client, IntPtr mixFormat) Activate(int processId)
        {
            var activation = new AudioClientActivationParams
            {
                ActivationType = 1,
                TargetProcessId = (uint)processId,
                ProcessLoopbackMode = 0
            };
            var activationSize = Marshal.SizeOf<AudioClientActivationParams>();
            var activationPtr = Marshal.AllocHGlobal(activationSize);
            var variantPtr = Marshal.AllocHGlobal(64);
            try
            {
                Marshal.StructureToPtr(activation, activationPtr, false);
                for (var i = 0; i < 64; i++) Marshal.WriteByte(variantPtr, i, 0);
                var hr = NativeMethods.InitPropVariantFromBuffer(activationPtr, (uint)activationSize, variantPtr);
                if (hr < 0) throw new InvalidOperationException($"无法准备进程声音参数：{Marshal.GetExceptionForHR(hr).Message}");

                var iid = new Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2");
                var handler = new ActivateHandler();
                hr = NativeMethods.ActivateAudioInterfaceAsync(@"VAD\Process_Loopback", ref iid, variantPtr, handler, out _);
                if (hr < 0) throw new InvalidOperationException($"无法打开进程声音：{Marshal.GetExceptionForHR(hr).Message}");
                if (!handler.Done.WaitOne(8000)) throw new InvalidOperationException("进程声音接口没有响应");
                if (handler.Hr < 0 || handler.Client == null)
                {
                    var code = handler.Hr < 0 ? handler.Hr : unchecked((int)0x80004002);
                    throw new InvalidOperationException($"无法打开进程声音：{Marshal.GetExceptionForHR(code).Message}");
                }

                hr = handler.Client.GetMixFormat(out var mixFormat);
                if (hr < 0 || mixFormat == IntPtr.Zero)
                {
                    throw new InvalidOperationException($"无法读取进程声音格式：{Marshal.GetExceptionForHR(hr).Message}");
                }
                return (handler.Client, mixFormat);
            }
            finally
            {
                NativeMethods.PropVariantClear(variantPtr);
                Marshal.FreeHGlobal(variantPtr);
                Marshal.FreeHGlobal(activationPtr);
            }
        }

        private static IntPtr AllocFloatFormat(int sampleRate, int channels)
        {
            var block = channels * 4;
            var ptr = Marshal.AllocHGlobal(18);
            Marshal.WriteInt16(ptr, 0, 3);
            Marshal.WriteInt16(ptr, 2, (short)channels);
            Marshal.WriteInt32(ptr, 4, sampleRate);
            Marshal.WriteInt32(ptr, 8, sampleRate * block);
            Marshal.WriteInt16(ptr, 12, (short)block);
            Marshal.WriteInt16(ptr, 14, 32);
            Marshal.WriteInt16(ptr, 16, 0);
            return ptr;
        }

        [StructLayout(LayoutKind.Sequential, Pack = 4)]
        private struct AudioClientActivationParams
        {
            public int ActivationType;
            public uint TargetProcessId;
            public int ProcessLoopbackMode;
        }

        private sealed class ActivateHandler : IActivateAudioInterfaceCompletionHandler
        {
            public readonly ManualResetEvent Done = new(false);
            public IAudioClient Client;
            public int Hr;

            public void ActivateCompleted(IActivateAudioInterfaceAsyncOperation operation)
            {
                try
                {
                    Hr = operation.GetActivateResult(out var code, out var activated);
                    if (Hr >= 0) Hr = code;
                    Client = activated as IAudioClient;
                }
                catch (Exception ex)
                {
                    Hr = ex.HResult < 0 ? ex.HResult : unchecked((int)0x80004005);
                }
                finally
                {
                    Done.Set();
                }
            }
        }

        [ComImport]
        [Guid("41D94985-9867-4446-8083-1B43D5077E2C")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IActivateAudioInterfaceCompletionHandler
        {
            void ActivateCompleted(IActivateAudioInterfaceAsyncOperation activateOperation);
        }

        [ComImport]
        [Guid("72A22D78-CDE4-431D-B8CC-843A71199B6D")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IActivateAudioInterfaceAsyncOperation
        {
            [PreserveSig]
            int GetActivateResult(out int activateResult, [MarshalAs(UnmanagedType.IUnknown)] out object activatedInterface);
        }

        [ComImport]
        [Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IAudioClient
        {
            [PreserveSig] int Initialize(int shareMode, uint streamFlags, long bufferDuration, long periodicity, IntPtr format, IntPtr sessionGuid);
            [PreserveSig] int GetBufferSize(out uint bufferFrames);
            [PreserveSig] int GetStreamLatency(out long latency);
            [PreserveSig] int GetCurrentPadding(out uint paddingFrames);
            [PreserveSig] int IsFormatSupported(int shareMode, IntPtr format, out IntPtr closest);
            [PreserveSig] int GetMixFormat(out IntPtr deviceFormat);
            [PreserveSig] int GetDevicePeriod(out long defaultPeriod, out long minimumPeriod);
            [PreserveSig] int Start();
            [PreserveSig] int Stop();
            [PreserveSig] int Reset();
            [PreserveSig] int SetEventHandle(IntPtr eventHandle);
            [PreserveSig] int GetService(ref Guid iid, out IAudioCaptureClient service);
        }

        [ComImport]
        [Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IAudioCaptureClient
        {
            [PreserveSig] int GetBuffer(out IntPtr data, out uint frames, out uint flags, out ulong devicePosition, out ulong qpcPosition);
            [PreserveSig] int ReleaseBuffer(uint frames);
            [PreserveSig] int GetNextPacketSize(out uint frames);
        }

        private static class NativeMethods
        {
            [DllImport("Mmdevapi.dll", ExactSpelling = true, PreserveSig = true)]
            public static extern int ActivateAudioInterfaceAsync(
                [MarshalAs(UnmanagedType.LPWStr)] string deviceInterfacePath,
                ref Guid iid,
                IntPtr activationParams,
                IActivateAudioInterfaceCompletionHandler handler,
                out IActivateAudioInterfaceAsyncOperation operation);

            [DllImport("propsys.dll", ExactSpelling = true, PreserveSig = true)]
            public static extern int InitPropVariantFromBuffer(IntPtr buffer, uint size, IntPtr propVariant);

            [DllImport("ole32.dll", ExactSpelling = true, PreserveSig = true)]
            public static extern int PropVariantClear(IntPtr propVariant);
        }
    }
}
