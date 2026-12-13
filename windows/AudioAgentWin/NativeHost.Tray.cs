using System.IO;
using System.Windows.Interop;
using System.Windows.Threading;
using WinForms = System.Windows.Forms;
using Drawing = System.Drawing;

namespace AudioAgentWin
{
    // Tray icon (NotifyIcon) + Ctrl+Alt+R/S/P global hotkeys, the Windows counterpart of
    // NSStatusItem and the Carbon hotkeys in the macOS app.
    public partial class NativeHost
    {
        private WinForms.NotifyIcon _notifyIcon;
        private WinForms.ContextMenuStrip _trayMenu;
        private readonly List<IntPtr> _iconHandles = new();
        private Drawing.Icon _idleIcon;
        private Drawing.Icon _recordingIcon;
        private Drawing.Icon _recordingDimIcon;
        private Drawing.Icon _pausedIcon;
        private DispatcherTimer _blinkTimer;
        private bool _blinkOn;
        private HwndSource _hwndSource;

        private const int HotkeyStartId = 1;
        private const int HotkeyStopId = 2;
        private const int HotkeyPauseId = 3;
        private const int HotkeyMeetingId = 4;
        private const uint VK_R = 0x52;
        private const uint VK_S = 0x53;
        private const uint VK_P = 0x50;
        private const uint VK_M = 0x4D;
        private const uint HotkeyModifiers = Win32Interop.MOD_CONTROL | Win32Interop.MOD_ALT;

        // ------------------------------------------------------------------ tray

        public void SetupTray()
        {
            _idleIcon = LoadAppIcon() ?? CreateDotIcon(Drawing.Color.FromArgb(100, 116, 139));
            _recordingIcon = CreateDotIcon(Drawing.Color.FromArgb(239, 68, 68));
            _recordingDimIcon = CreateDotIcon(Drawing.Color.FromArgb(127, 29, 29));
            _pausedIcon = CreateDotIcon(Drawing.Color.FromArgb(245, 158, 11));

            _trayMenu = new WinForms.ContextMenuStrip();
            _trayMenu.Items.Add("打开 AudioAgent", null, (s, e) => _window.RestoreAndActivate());
            _trayMenu.Items.Add(new WinForms.ToolStripSeparator());
            _trayMenu.Items.Add("开始录音（麦克风） (Ctrl+Alt+R)", null, (s, e) => StartStandardRecording());
            _trayMenu.Items.Add("会议录音（系统声音 + 麦克风） (Ctrl+Alt+M)", null, (s, e) => StartMeetingRecording());
            _trayMenu.Items.Add("监听程序声音", null, (s, e) =>
            {
                _window.RestoreAndActivate();
                RunJs("if(window.setRecordMode){window.setRecordMode('system');}");
            });
            _trayMenu.Items.Add("暂停 / 继续录音 (Ctrl+Alt+P)", null, (s, e) => TogglePauseRecording());
            _trayMenu.Items.Add("停止录音 (Ctrl+Alt+S)", null, (s, e) => StopRecording());
            _trayMenu.Items.Add(new WinForms.ToolStripSeparator());
            _trayMenu.Items.Add("退出", null, (s, e) =>
            {
                _window.AllowRealClose = true;
                System.Windows.Application.Current.Shutdown();
            });

            _notifyIcon = new WinForms.NotifyIcon
            {
                Text = "AudioAgent",
                Icon = _idleIcon,
                Visible = true,
                ContextMenuStrip = _trayMenu
            };
            _notifyIcon.DoubleClick += (s, e) => _window.RestoreAndActivate();

            _blinkTimer = new DispatcherTimer(DispatcherPriority.Background)
            {
                Interval = TimeSpan.FromMilliseconds(500)
            };
            _blinkTimer.Tick += (s, e) =>
            {
                _blinkOn = !_blinkOn;
                _notifyIcon.Icon = _blinkOn ? _recordingDimIcon : _recordingIcon;
            };

            Logger.Log("[tray] initialized");
        }

        private void SetTrayRecordingState(bool recording, bool paused)
        {
            _ = _dispatcher.InvokeAsync(() =>
            {
                if (_notifyIcon == null) return;
                _blinkTimer?.Stop();
                if (recording && paused)
                {
                    _notifyIcon.Icon = _pausedIcon;
                    _notifyIcon.Text = "AudioAgent - 录音已暂停";
                }
                else if (recording)
                {
                    _notifyIcon.Icon = _recordingIcon;
                    _notifyIcon.Text = _listens.Count > 0 && !_isRecording
                        ? "AudioAgent - 正在监听"
                        : _recordingMode switch
                        {
                            "system" => "AudioAgent - 录音中（系统声音+麦克风）",
                            "system_only" => "AudioAgent - 录音中（系统声音）",
                            _ => "AudioAgent - 录音中（麦克风）",
                        };
                    _blinkOn = false;
                    _blinkTimer?.Start();
                }
                else
                {
                    _notifyIcon.Icon = _idleIcon;
                    _notifyIcon.Text = "AudioAgent";
                }
            });
        }

        private static Drawing.Icon LoadAppIcon()
        {
            try
            {
                var resource = System.Windows.Application.GetResourceStream(
                    new Uri("pack://application:,,,/app.ico"));
                if (resource?.Stream != null)
                {
                    using var stream = resource.Stream;
                    return new Drawing.Icon(stream, new Drawing.Size(16, 16));
                }
                Logger.Log("[tray] embedded app.ico resource not found, using fallback dot");
            }
            catch (Exception ex)
            {
                Logger.Log($"[tray] app icon load failed: {ex.Message}");
            }
            return null;
        }

        private Drawing.Icon CreateDotIcon(Drawing.Color color)
        {
            using var bitmap = new Drawing.Bitmap(16, 16);
            using (var g = Drawing.Graphics.FromImage(bitmap))
            {
                g.SmoothingMode = Drawing.Drawing2D.SmoothingMode.AntiAlias;
                g.Clear(Drawing.Color.Transparent);
                using var brush = new Drawing.SolidBrush(color);
                g.FillEllipse(brush, 3, 3, 10, 10);
                using var white = new Drawing.SolidBrush(Drawing.Color.White);
                g.FillEllipse(white, 6, 6, 4, 4);
            }
            var handle = bitmap.GetHicon();
            _iconHandles.Add(handle);
            return Drawing.Icon.FromHandle(handle);
        }

        private void TeardownTray()
        {
            _dispatcher.Invoke(() =>
            {
                try
                {
                    _blinkTimer?.Stop();
                    if (_notifyIcon != null)
                    {
                        _notifyIcon.Visible = false;
                        _notifyIcon.Dispose();
                        _notifyIcon = null;
                    }
                    _trayMenu?.Dispose();
                    _trayMenu = null;
                }
                catch { }
            });
        }

        // ------------------------------------------------------------------ global hotkeys

        public void SetupGlobalHotkeys()
        {
            try
            {
                var handle = new WindowInteropHelper(_window).Handle;
                _hwndSource = HwndSource.FromHwnd(handle);
                _hwndSource?.AddHook(WndProc);

                var registeredStart = Win32Interop.RegisterHotKey(handle, HotkeyStartId, HotkeyModifiers, VK_R);
                var registeredStop = Win32Interop.RegisterHotKey(handle, HotkeyStopId, HotkeyModifiers, VK_S);
                var registeredPause = Win32Interop.RegisterHotKey(handle, HotkeyPauseId, HotkeyModifiers, VK_P);
                var registeredMeeting = Win32Interop.RegisterHotKey(handle, HotkeyMeetingId, HotkeyModifiers, VK_M);
                Logger.Log($"[hotkeys] Ctrl+Alt+R={registeredStart} Ctrl+Alt+S={registeredStop} Ctrl+Alt+P={registeredPause} Ctrl+Alt+M={registeredMeeting}");
            }
            catch (Exception ex)
            {
                Logger.Log($"[hotkeys] setup failed: {ex.Message}");
            }
        }

        private void TeardownGlobalHotkeys()
        {
            try
            {
                _hwndSource?.RemoveHook(WndProc);
                var handle = new WindowInteropHelper(_window).Handle;
                if (handle != IntPtr.Zero)
                {
                    Win32Interop.UnregisterHotKey(handle, HotkeyStartId);
                    Win32Interop.UnregisterHotKey(handle, HotkeyStopId);
                    Win32Interop.UnregisterHotKey(handle, HotkeyPauseId);
                    Win32Interop.UnregisterHotKey(handle, HotkeyMeetingId);
                }
                foreach (var iconHandle in _iconHandles)
                {
                    Win32Interop.DestroyIcon(iconHandle);
                }
                _iconHandles.Clear();
            }
            catch { }
        }

        private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
        {
            if (msg != Win32Interop.WM_HOTKEY) return IntPtr.Zero;

            var id = wParam.ToInt32();
            switch (id)
            {
                case HotkeyStartId:
                    Logger.Log("[hotkeys] Ctrl+Alt+R -> start recording");
                    StartStandardRecording();
                    handled = true;
                    break;
                case HotkeyStopId:
                    Logger.Log("[hotkeys] Ctrl+Alt+S -> stop recording");
                    StopRecording();
                    handled = true;
                    break;
                case HotkeyPauseId:
                    Logger.Log("[hotkeys] Ctrl+Alt+P -> toggle pause");
                    TogglePauseRecording();
                    handled = true;
                    break;
                case HotkeyMeetingId:
                    Logger.Log("[hotkeys] Ctrl+Alt+M -> start meeting recording");
                    StartMeetingRecording();
                    handled = true;
                    break;
            }
            return IntPtr.Zero;
        }
    }
}
