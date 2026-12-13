using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;

namespace AudioAgentWin
{
    internal sealed class AudioSource
    {
        public int Pid;
        public string Name = "";
        public string Title = "";
        public double Peak;
    }

    /// <summary>
    /// Apps that currently hold a playback session on the default render device.
    /// One row is one process tree: a process plus children running the same executable.
    /// </summary>
    internal static class AudioSources
    {
        private static readonly HashSet<string> SkipExe = new(StringComparer.OrdinalIgnoreCase)
        {
            "audiodg.exe", "dwm.exe", "csrss.exe", "lsass.exe", "svchost.exe", "wininit.exe",
            "services.exe", "explorer.exe", "searchhost.exe", "startmenuexperiencehost.exe",
            "textinputhost.exe", "shellexperiencehost.exe", "lockapp.exe", "applicationframehost.exe",
            "runtimebroker.exe", "sihost.exe", "taskhostw.exe", "audioagent.exe", "system", "idle", "registry"
        };

        private static readonly Dictionary<string, string> Descriptions = new(StringComparer.OrdinalIgnoreCase);

        public static List<AudioSource> List()
        {
            var snapshot = ProcessSnapshot.Take();
            var grouped = new Dictionary<int, AudioSource>();
            var self = RootOf(Environment.ProcessId, snapshot);
            try
            {
                using var enumerator = new MMDeviceEnumerator();
                using var device = enumerator.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
                var sessions = device.AudioSessionManager.Sessions;
                for (var i = 0; i < sessions.Count; i++)
                {
                    var session = sessions[i];
                    if (session == null || session.IsSystemSoundsSession) continue;
                    if (session.State == AudioSessionState.AudioSessionStateExpired) continue;

                    int pid;
                    try { pid = unchecked((int)session.GetProcessID); }
                    catch { continue; }
                    if (pid <= 0) continue;

                    var root = RootOf(pid, snapshot);
                    if (root <= 0 || root == self) continue;
                    var exe = snapshot.Exe(root);
                    if (SkipExe.Contains(exe)) continue;

                    if (!grouped.TryGetValue(root, out var source))
                    {
                        source = new AudioSource
                        {
                            Pid = root,
                            Name = Describe(root, exe)
                        };
                        grouped[root] = source;
                    }

                    try
                    {
                        var peak = session.AudioMeterInformation.MasterPeakValue;
                        if (peak > source.Peak) source.Peak = peak;
                    }
                    catch { }
                }
            }
            catch (Exception ex)
            {
                Logger.Log($"[sources] enumerate failed: {ex.Message}");
                return new List<AudioSource>();
            }

            var titles = WindowTitles.Collect(snapshot, grouped.Keys);
            foreach (var source in grouped.Values)
            {
                if (titles.TryGetValue(source.Pid, out var title)) source.Title = title;
            }

            var list = grouped.Values.ToList();
            foreach (var group in list.GroupBy(source => source.Name + "\n" + source.Title).Where(group => group.Count() > 1))
            {
                foreach (var source in group)
                {
                    source.Title = string.IsNullOrEmpty(source.Title)
                        ? source.Pid.ToString()
                        : source.Title + " · " + source.Pid;
                }
            }

            list.Sort((a, b) =>
            {
                var peak = b.Peak.CompareTo(a.Peak);
                return peak != 0 ? peak : string.Compare(a.Name, b.Name, StringComparison.CurrentCulture);
            });
            return list;
        }

        private static int RootOf(int pid, ProcessSnapshot snapshot)
        {
            var current = pid;
            var name = snapshot.Exe(current);
            var seen = new HashSet<int>();
            for (var hop = 0; hop < 8 && seen.Add(current); hop++)
            {
                var parent = snapshot.Parent(current);
                if (parent <= 0 || parent == current) break;
                var parentName = snapshot.Exe(parent);
                if (parentName.Length == 0 || !parentName.Equals(name, StringComparison.OrdinalIgnoreCase)) break;
                current = parent;
            }
            return current;
        }

        private static string Describe(int pid, string exe)
        {
            var key = pid + "|" + exe;
            lock (Descriptions)
            {
                if (Descriptions.TryGetValue(key, out var cached)) return cached;
            }

            var name = Pretty(exe);
            try
            {
                using var process = Process.GetProcessById(pid);
                var path = process.MainModule?.FileName;
                if (!string.IsNullOrEmpty(path))
                {
                    var description = FileVersionInfo.GetVersionInfo(path).FileDescription;
                    if (!string.IsNullOrWhiteSpace(description)) name = description.Trim();
                }
            }
            catch { }

            lock (Descriptions)
            {
                if (Descriptions.Count > 300) Descriptions.Clear();
                Descriptions[key] = name;
            }
            return name;
        }

        private static string Pretty(string exe)
        {
            if (exe.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) return exe[..^4];
            return exe;
        }

        private sealed class ProcessSnapshot
        {
            private readonly Dictionary<int, int> _parent = new();
            private readonly Dictionary<int, string> _exe = new();

            public static ProcessSnapshot Take()
            {
                var snapshot = new ProcessSnapshot();
                var handle = Native.CreateToolhelp32Snapshot(2, 0);
                if (handle == IntPtr.Zero || handle == new IntPtr(-1)) return snapshot;
                try
                {
                    var entry = new Native.PROCESSENTRY32 { dwSize = (uint)Marshal.SizeOf<Native.PROCESSENTRY32>() };
                    if (!Native.Process32First(handle, ref entry)) return snapshot;
                    do
                    {
                        var pid = unchecked((int)entry.th32ProcessID);
                        snapshot._parent[pid] = unchecked((int)entry.th32ParentProcessID);
                        snapshot._exe[pid] = entry.szExeFile ?? "";
                    }
                    while (Native.Process32Next(handle, ref entry));
                }
                finally
                {
                    Native.CloseHandle(handle);
                }
                return snapshot;
            }

            public int Parent(int pid) => _parent.TryGetValue(pid, out var parent) ? parent : 0;

            public string Exe(int pid) => _exe.TryGetValue(pid, out var exe) ? exe : "";
        }

        private static class WindowTitles
        {
            public static Dictionary<int, string> Collect(ProcessSnapshot snapshot, IEnumerable<int> roots)
            {
                var wanted = new HashSet<int>(roots);
                var titles = new Dictionary<int, string>();
                var foreground = Native.GetForegroundWindow();
                Native.EnumWindows((hwnd, _) =>
                {
                    if (!Native.IsWindowVisible(hwnd)) return true;
                    if ((Native.GetWindowLong(hwnd, -20) & 0x80) != 0) return true;
                    Native.GetWindowThreadProcessId(hwnd, out var windowPid);
                    var root = RootOf(unchecked((int)windowPid), snapshot);
                    if (!wanted.Contains(root)) return true;
                    var length = Native.GetWindowTextLength(hwnd);
                    if (length <= 0) return true;
                    var buffer = new StringBuilder(length + 1);
                    Native.GetWindowText(hwnd, buffer, buffer.Capacity);
                    var title = buffer.ToString().Trim();
                    if (title.Length == 0) return true;
                    if (title.Length > 80) title = title[..80];
                    if (hwnd == foreground || !titles.ContainsKey(root)) titles[root] = title;
                    return true;
                }, IntPtr.Zero);
                return titles;
            }
        }

        private static class Native
        {
            public delegate bool EnumProc(IntPtr hwnd, IntPtr lParam);

            [DllImport("kernel32.dll", SetLastError = true)]
            public static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint processId);

            [DllImport("kernel32.dll", SetLastError = true)]
            public static extern bool CloseHandle(IntPtr handle);

            [DllImport("kernel32.dll", CharSet = CharSet.Unicode, EntryPoint = "Process32FirstW", SetLastError = true)]
            public static extern bool Process32First(IntPtr snapshot, ref PROCESSENTRY32 entry);

            [DllImport("kernel32.dll", CharSet = CharSet.Unicode, EntryPoint = "Process32NextW", SetLastError = true)]
            public static extern bool Process32Next(IntPtr snapshot, ref PROCESSENTRY32 entry);

            [DllImport("user32.dll")]
            public static extern bool EnumWindows(EnumProc callback, IntPtr lParam);

            [DllImport("user32.dll")]
            public static extern bool IsWindowVisible(IntPtr hwnd);

            [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW", SetLastError = true)]
            public static extern nint GetWindowLongPtr(IntPtr hwnd, int index);

            [DllImport("user32.dll", EntryPoint = "GetWindowLong", SetLastError = true)]
            public static extern int GetWindowLong32(IntPtr hwnd, int index);

            public static int GetWindowLong(IntPtr hwnd, int index)
            {
                return IntPtr.Size == 8 ? (int)GetWindowLongPtr(hwnd, index) : GetWindowLong32(hwnd, index);
            }

            [DllImport("user32.dll")]
            public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);

            [DllImport("user32.dll", CharSet = CharSet.Unicode)]
            public static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int count);

            [DllImport("user32.dll")]
            public static extern int GetWindowTextLength(IntPtr hwnd);

            [DllImport("user32.dll")]
            public static extern IntPtr GetForegroundWindow();

            [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
            public struct PROCESSENTRY32
            {
                public uint dwSize;
                public uint cntUsage;
                public uint th32ProcessID;
                public IntPtr th32DefaultHeapID;
                public uint th32ModuleID;
                public uint cntThreads;
                public uint th32ParentProcessID;
                public int pcPriClassBase;
                public uint dwFlags;
                [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
                public string szExeFile;
            }
        }
    }
}
