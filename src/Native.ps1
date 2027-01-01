$script:NativeReady = $false

function Initialize-Native {
    if ($script:NativeReady) { return }
    $code = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace Playlog
{
    public static class Vdf
    {
        public static Dictionary<string, object> Parse(string text)
        {
            int i = 0;
            int n = text == null ? 0 : text.Length;
            Skip(text, ref i, n);
            if (i < n && text[i] == '"')
            {
                string key = ReadString(text, ref i, n);
                Skip(text, ref i, n);
                var root = new Dictionary<string, object>(StringComparer.OrdinalIgnoreCase);
                root[key] = ReadNode(text, ref i, n);
                return root;
            }
            return (Dictionary<string, object>)ReadNode(text, ref i, n);
        }

        static void Skip(string s, ref int i, int n)
        {
            while (i < n)
            {
                char c = s[i];
                if (c == ' ' || c == '\t' || c == '\r' || c == '\n') { i++; continue; }
                if (c == '/' && i + 1 < n && s[i + 1] == '/')
                {
                    while (i < n && s[i] != '\n') i++;
                    continue;
                }
                break;
            }
        }

        static string ReadString(string s, ref int i, int n)
        {
            if (s == null || i >= n || s[i] != '"') return "";
            i++;
            var sb = new StringBuilder();
            while (i < n)
            {
                char c = s[i++];
                if (c == '"') break;
                if (c == '\\' && i < n)
                {
                    char e = s[i++];
                    if (e == 'n') sb.Append('\n');
                    else if (e == 't') sb.Append('\t');
                    else sb.Append(e);
                }
                else sb.Append(c);
            }
            return sb.ToString();
        }

        static object ReadNode(string s, ref int i, int n)
        {
            var map = new Dictionary<string, object>(StringComparer.OrdinalIgnoreCase);
            Skip(s, ref i, n);
            if (i < n && s[i] == '{') i++;
            while (i < n)
            {
                Skip(s, ref i, n);
                if (i >= n) break;
                if (s[i] == '}') { i++; break; }
                if (s[i] != '"') { i++; continue; }
                string key = ReadString(s, ref i, n);
                Skip(s, ref i, n);
                if (i >= n) break;
                if (s[i] == '"') map[key] = ReadString(s, ref i, n);
                else if (s[i] == '{') map[key] = ReadNode(s, ref i, n);
                else break;
            }
            return map;
        }
    }

    public static class WinForeground
    {
        [DllImport("user32.dll")]
        static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

        public static uint Pid()
        {
            uint pid;
            GetWindowThreadProcessId(GetForegroundWindow(), out pid);
            return pid;
        }
    }

    public sealed class SteamApp
    {
        public uint AppId;
        public string Name;
        public string Type;
    }

    public static class SteamAppInfo
    {
        public static List<SteamApp> Read(string path, uint[] wanted)
        {
            var found = new List<SteamApp>();
            if (string.IsNullOrEmpty(path) || !File.Exists(path)) return found;
            byte[] bytes = File.ReadAllBytes(path);
            if (bytes.Length < 32) return found;
            long table = BitConverter.ToInt64(bytes, 8);
            if (table < 20 || table + 4 >= bytes.Length) return found;
            int count = BitConverter.ToInt32(bytes, (int)table);
            if (count < 1 || count > 200000) return found;
            var strings = new string[count];
            int cursor = (int)table + 4;
            for (int i = 0; i < count; i++)
            {
                int start = cursor;
                while (cursor < bytes.Length && bytes[cursor] != 0) cursor++;
                strings[i] = Encoding.UTF8.GetString(bytes, start, Math.Max(0, cursor - start));
                cursor++;
            }
            int commonIndex = IndexOf(strings, "common");
            int nameIndex = IndexOf(strings, "name");
            int typeIndex = IndexOf(strings, "type");
            if (nameIndex < 0) return found;
            var need = new HashSet<uint>();
            if (wanted != null)
            {
                foreach (uint id in wanted) need.Add(id);
            }
            int pos = 16;
            int limit = (int)table;
            while (pos + 8 < limit)
            {
                uint appId = BitConverter.ToUInt32(bytes, pos);
                int size = BitConverter.ToInt32(bytes, pos + 4);
                if (appId == 0 || size <= 0 || pos + 8 + size > bytes.Length) break;
                int payload = pos + 8;
                if (need.Count == 0 || need.Contains(appId))
                {
                    string name = ReadName(bytes, payload, payload + size, commonIndex, nameIndex);
                    string type = typeIndex >= 0 ? ReadField(bytes, payload, payload + size, typeIndex) : "";
                    if (!string.IsNullOrEmpty(name))
                    {
                        var hit = new SteamApp();
                        hit.AppId = appId;
                        hit.Name = name;
                        hit.Type = type ?? "";
                        found.Add(hit);
                    }
                }
                pos += 8 + size;
            }
            return found;
        }

        static int IndexOf(string[] values, string needle)
        {
            for (int i = 0; i < values.Length; i++)
            {
                if (string.Equals(values[i], needle, StringComparison.Ordinal)) return i;
            }
            return -1;
        }

        static string ReadName(byte[] bytes, int start, int end, int commonIndex, int nameIndex)
        {
            if (commonIndex < 0) return ReadField(bytes, start, end, nameIndex);
            for (int i = start; i + 10 < end; i++)
            {
                if (bytes[i] != 0x00) continue;
                if (BitConverter.ToUInt32(bytes, i + 1) != (uint)commonIndex) continue;
                if (bytes[i + 5] != 0x01) continue;
                if (BitConverter.ToUInt32(bytes, i + 6) != (uint)nameIndex) continue;
                return CString(bytes, i + 10, end);
            }
            return "";
        }

        static string ReadField(byte[] bytes, int start, int end, int key)
        {
            for (int i = start; i + 6 < end; i++)
            {
                if (bytes[i] != 0x01) continue;
                if (BitConverter.ToUInt32(bytes, i + 1) != (uint)key) continue;
                return CString(bytes, i + 5, end);
            }
            return "";
        }

        static string CString(byte[] bytes, int pos, int end)
        {
            int start = pos;
            while (pos < end && bytes[pos] != 0) pos++;
            if (pos == start) return "";
            return Encoding.UTF8.GetString(bytes, start, pos - start);
        }
    }

    public static class DiscordIpc
    {
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern IntPtr CreateFile(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool PeekNamedPipe(SafeFileHandle handle, IntPtr buffer, int size, IntPtr read, out int available, IntPtr left);

        public static SafeFileHandle Open(string pipeName)
        {
            IntPtr handle = CreateFile(@"\\.\pipe\" + pipeName, 0xC0000000, 0, IntPtr.Zero, 3, 0x80, IntPtr.Zero);
            if (handle == IntPtr.Zero || handle.ToInt64() == -1) return null;
            return new SafeFileHandle(handle, true);
        }

        public static int Available(SafeFileHandle handle)
        {
            int available;
            if (handle == null || handle.IsInvalid) return 0;
            if (!PeekNamedPipe(handle, IntPtr.Zero, 0, IntPtr.Zero, out available, IntPtr.Zero)) return 0;
            return available;
        }

        public static bool Alive(SafeFileHandle handle)
        {
            int available;
            if (handle == null || handle.IsInvalid || handle.IsClosed) return false;
            return PeekNamedPipe(handle, IntPtr.Zero, 0, IntPtr.Zero, out available, IntPtr.Zero);
        }
    }

    public sealed class TrackProc
    {
        public int ProcessId;
        public string Name;
        public string ExecutablePath;
        public DateTime? CreationDate;
        public string CommandLine;
    }

    public static class ProcessScan
    {
        const uint Th32csSnapProcess = 0x00000002;
        const uint ProcessQueryLimitedInformation = 0x1000;
        const int ProcessCommandLineInformation = 60;

        static readonly Dictionary<int, TrackProc> Cache = new Dictionary<int, TrackProc>();
        static readonly HashSet<int> LastSeen = new HashSet<int>();
        static readonly Dictionary<int, DateTime> FirstSeenAt = new Dictionary<int, DateTime>();

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct ProcessEntry32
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

        [StructLayout(LayoutKind.Sequential)]
        struct FileTime
        {
            public uint dwLowDateTime;
            public uint dwHighDateTime;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct UnicodeString
        {
            public ushort Length;
            public ushort MaximumLength;
            public IntPtr Buffer;
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint processId);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern bool Process32First(IntPtr snapshot, ref ProcessEntry32 entry);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern bool Process32Next(IntPtr snapshot, ref ProcessEntry32 entry);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern IntPtr OpenProcess(uint access, bool inherit, int processId);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool CloseHandle(IntPtr handle);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern bool QueryFullProcessImageName(IntPtr process, int flags, StringBuilder name, ref int size);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetProcessTimes(IntPtr process, out FileTime creation, out FileTime exit, out FileTime kernel, out FileTime user);

        [DllImport("ntdll.dll")]
        static extern int NtQueryInformationProcess(IntPtr process, int infoClass, IntPtr info, int length, out int returned);

        public static TrackProc[] Snapshot()
        {
            IntPtr snap = CreateToolhelp32Snapshot(Th32csSnapProcess, 0);
            if (snap == IntPtr.Zero || snap.ToInt64() == -1)
            {
                throw new InvalidOperationException("CreateToolhelp32Snapshot failed.");
            }
            var found = new List<TrackProc>();
            var seen = new HashSet<int>();
            try
            {
                ProcessEntry32 entry = new ProcessEntry32();
                entry.dwSize = (uint)Marshal.SizeOf(typeof(ProcessEntry32));
                if (!Process32First(snap, ref entry))
                {
                    throw new InvalidOperationException("Process32First failed.");
                }
                do
                {
                    int pid = (int)entry.th32ProcessID;
                    string name = entry.szExeFile ?? "";
                    if (pid <= 0) continue;
                    seen.Add(pid);
                    DateTime first;
                    if (!FirstSeenAt.TryGetValue(pid, out first))
                    {
                        first = DateTime.UtcNow;
                        FirstSeenAt[pid] = first;
                    }
                    TrackProc cached;
                    if (LastSeen.Contains(pid) && Cache.TryGetValue(pid, out cached) && cached != null && string.Equals(cached.Name, name, StringComparison.OrdinalIgnoreCase))
                    {
                        // Java command lines can fill in after launch. Retry only while the
                        // first read was empty, and only for a short window. Later ticks
                        // reuse the cache and do not open javaw again.
                        if (NeedsCommandLine(name) && string.IsNullOrEmpty(cached.CommandLine) && (DateTime.UtcNow - first).TotalSeconds < 20)
                        {
                            TrackProc refreshed = ReadProcess(pid, name);
                            Cache[pid] = refreshed;
                            found.Add(refreshed);
                            continue;
                        }
                        found.Add(cached);
                        continue;
                    }
                    TrackProc row = ReadProcess(pid, name);
                    Cache[pid] = row;
                    found.Add(row);
                } while (Process32Next(snap, ref entry));
            }
            finally
            {
                CloseHandle(snap);
            }
            List<int> stale = new List<int>();
            foreach (int pid in Cache.Keys)
            {
                if (!seen.Contains(pid)) stale.Add(pid);
            }
            for (int i = 0; i < stale.Count; i++)
            {
                Cache.Remove(stale[i]);
                FirstSeenAt.Remove(stale[i]);
            }
            LastSeen.Clear();
            foreach (int pid in seen) LastSeen.Add(pid);
            return found.ToArray();
        }

        public static bool AllAlive(int[] pids)
        {
            if (pids == null || pids.Length == 0) return false;
            HashSet<int> want = new HashSet<int>();
            for (int i = 0; i < pids.Length; i++)
            {
                if (pids[i] > 0) want.Add(pids[i]);
            }
            if (want.Count == 0) return false;
            IntPtr snap = CreateToolhelp32Snapshot(Th32csSnapProcess, 0);
            if (snap == IntPtr.Zero || snap.ToInt64() == -1) return false;
            try
            {
                ProcessEntry32 entry = new ProcessEntry32();
                entry.dwSize = (uint)Marshal.SizeOf(typeof(ProcessEntry32));
                if (!Process32First(snap, ref entry)) return false;
                do
                {
                    want.Remove((int)entry.th32ProcessID);
                    if (want.Count == 0) return true;
                } while (Process32Next(snap, ref entry));
            }
            finally
            {
                CloseHandle(snap);
            }
            return want.Count == 0;
        }

        static TrackProc ReadProcess(int pid, string name)
        {
            TrackProc row = new TrackProc();
            row.ProcessId = pid;
            row.Name = name ?? "";
            row.ExecutablePath = "";
            row.CreationDate = null;
            row.CommandLine = "";
            if (SkipHandle(row.Name)) return row;
            IntPtr handle = OpenProcess(ProcessQueryLimitedInformation, false, pid);
            if (handle == IntPtr.Zero) return row;
            try
            {
                StringBuilder path = new StringBuilder(1024);
                int size = path.Capacity;
                if (QueryFullProcessImageName(handle, 0, path, ref size) && size > 0)
                {
                    row.ExecutablePath = path.ToString();
                }
                FileTime created, exited, kernel, user;
                if (GetProcessTimes(handle, out created, out exited, out kernel, out user))
                {
                    long stamp = ((long)created.dwHighDateTime << 32) | created.dwLowDateTime;
                    if (stamp > 0)
                    {
                        try { row.CreationDate = DateTime.FromFileTime(stamp); } catch { }
                    }
                }
                if (NeedsCommandLine(row.Name))
                {
                    row.CommandLine = ReadCommandLine(handle);
                }
            }
            finally
            {
                CloseHandle(handle);
            }
            return row;
        }

        static bool NeedsCommandLine(string name)
        {
            if (string.IsNullOrEmpty(name)) return false;
            return string.Equals(name, "java.exe", StringComparison.OrdinalIgnoreCase) || string.Equals(name, "javaw.exe", StringComparison.OrdinalIgnoreCase);
        }

        static bool SkipHandle(string name)
        {
            if (string.IsNullOrEmpty(name)) return true;
            string lower = name.ToLowerInvariant();
            if (lower == "installer.exe" || lower == "uninstall.exe" || lower == "setup.exe" || lower == "unins000.exe") return true;
            string[] parts = new string[] {
                "uninstall", "unins000", "crashpad", "crashhandler", "crashreporter",
                "unitycrash", "vcredist", "dxsetup", "easyanti", "eac_", "beservice",
                "battleye", "qcexternal", "touchup", "modorganizer", "creationkit",
                "redist", "dotnetfx", "physx"
            };
            for (int i = 0; i < parts.Length; i++)
            {
                if (lower.IndexOf(parts[i], StringComparison.Ordinal) >= 0) return true;
            }
            return false;
        }

        static string ReadCommandLine(IntPtr handle)
        {
            int returned;
            NtQueryInformationProcess(handle, ProcessCommandLineInformation, IntPtr.Zero, 0, out returned);
            if (returned <= 0 || returned > 1024 * 1024) return "";
            IntPtr buffer = Marshal.AllocHGlobal(returned);
            try
            {
                int status = NtQueryInformationProcess(handle, ProcessCommandLineInformation, buffer, returned, out returned);
                if (status != 0) return "";
                UnicodeString text = (UnicodeString)Marshal.PtrToStructure(buffer, typeof(UnicodeString));
                if (text.Buffer == IntPtr.Zero || text.Length == 0) return "";
                return Marshal.PtrToStringUni(text.Buffer, text.Length / 2) ?? "";
            }
            catch
            {
                return "";
            }
            finally
            {
                Marshal.FreeHGlobal(buffer);
            }
        }
    }

    public sealed class MatchGame
    {
        public string Hosted;
        public string InstallDir;
        public string UnderPrefix;
        public string ExePath;
        public string ExeFull;
        public bool ExeFullOk;
        public string ExeLeaf;
        public string[] ExeNames;
        public string GameKey;
    }

    public sealed class MatchProc
    {
        public string Name;
        public string Lower;
        public string Path;
        public string FullPath;
        public bool FullOk;
        public string PathNorm;
        public bool HostedLauncher;
        public bool LauncherInstall;
        public bool JavaEvidence;
        public bool Generic;
        public bool Noise;
        public string Stem;
        public int ProcessId;
        public DateTime? Started;
    }

    public sealed class MatchHit
    {
        public int GameIndex;
        public bool HasForeground;
        public DateTime? Started;
    }

    public static class TrackMatch
    {
        public static MatchHit[] Find(MatchGame[] games, MatchProc[] procs, int foreground)
        {
            var hits = new List<MatchHit>();
            if (games == null || procs == null) return hits.ToArray();
            for (int g = 0; g < games.Length; g++)
            {
                MatchGame game = games[g];
                if (game == null) continue;
                bool matched = false;
                bool hasForeground = false;
                DateTime? earliest = null;
                for (int p = 0; p < procs.Length; p++)
                {
                    MatchProc proc = procs[p];
                    if (!IsMatch(game, proc)) continue;
                    matched = true;
                    if (proc.ProcessId == foreground) hasForeground = true;
                    if (proc.Started.HasValue && (!earliest.HasValue || proc.Started.Value < earliest.Value))
                    {
                        earliest = proc.Started;
                    }
                }
                if (!matched) continue;
                MatchHit hit = new MatchHit();
                hit.GameIndex = g;
                hit.HasForeground = hasForeground;
                hit.Started = earliest;
                hits.Add(hit);
            }
            return hits.ToArray();
        }

        static bool IsMatch(MatchGame game, MatchProc proc)
        {
            if (game == null || proc == null || string.IsNullOrEmpty(proc.Name)) return false;
            string hosted = game.Hosted ?? "";
            if (hosted.Length > 0) return HostedMatch(game, proc, hosted);
            if (!string.IsNullOrEmpty(proc.Path))
            {
                if (!string.IsNullOrEmpty(game.UnderPrefix) && proc.FullOk && !string.IsNullOrEmpty(proc.FullPath) && proc.FullPath.StartsWith(game.UnderPrefix, StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
                if (!string.IsNullOrEmpty(game.ExePath))
                {
                    if (proc.FullOk && game.ExeFullOk)
                    {
                        if (!string.IsNullOrEmpty(proc.FullPath) && proc.FullPath.Equals(game.ExeFull ?? "", StringComparison.OrdinalIgnoreCase)) return true;
                    }
                    else if (string.Equals(proc.Path, game.ExePath, StringComparison.OrdinalIgnoreCase))
                    {
                        return true;
                    }
                }
            }
            if (proc.Generic || proc.Noise) return false;
            if (!string.IsNullOrEmpty(game.ExeLeaf) && string.Equals(proc.Name, game.ExeLeaf, StringComparison.OrdinalIgnoreCase)) return true;
            if (!string.IsNullOrEmpty(proc.Lower) && game.ExeNames != null)
            {
                for (int i = 0; i < game.ExeNames.Length; i++)
                {
                    if (string.Equals(proc.Lower, game.ExeNames[i], StringComparison.OrdinalIgnoreCase)) return true;
                }
            }
            if (!string.IsNullOrEmpty(proc.Stem) && proc.Stem.Length >= 4 && proc.Stem == (game.GameKey ?? "")) return true;
            if ((game.GameKey ?? "") == "fivem" && proc.Name.StartsWith("FiveM", StringComparison.OrdinalIgnoreCase) && FiveMName(proc.Name)) return true;
            if ((game.GameKey ?? "") == "counterstrike2" && (string.Equals(proc.Name, "cs2.exe", StringComparison.OrdinalIgnoreCase) || string.Equals(proc.Name, "csgo.exe", StringComparison.OrdinalIgnoreCase))) return true;
            return false;
        }

        static bool HostedMatch(MatchGame game, MatchProc proc, string hosted)
        {
            if (proc.HostedLauncher) return false;
            string lowerName = proc.Lower ?? "";
            string path = proc.Path ?? "";
            if (hosted == "minecraft")
            {
                if (lowerName == "gamelaunchhelper.exe") return false;
                if (path.Length > 0 && proc.LauncherInstall && lowerName != "java.exe" && lowerName != "javaw.exe" && lowerName != "minecraft.windows.exe" && lowerName != "lunar client.exe" && lowerName != "badlion client.exe" && lowerName != "feather client.exe")
                {
                    return false;
                }
                if (lowerName == "minecraft.windows.exe" || lowerName == "lunar client.exe" || lowerName == "badlion client.exe" || lowerName == "feather client.exe") return true;
                if (lowerName == "java.exe" || lowerName == "javaw.exe") return proc.JavaEvidence;
                if (path.Length > 0)
                {
                    string norm = proc.PathNorm ?? "";
                    bool minecraftXbox = System.Text.RegularExpressions.Regex.IsMatch(norm, @"\\xboxgames\\minecraft( for windows| preview for windows| launcher)?(\\|$)");
                    bool minecraftStore = System.Text.RegularExpressions.Regex.IsMatch(norm, @"\\windowsapps\\microsoft\.minecraft(uwp|windowsbeta)");
                    if (minecraftXbox && lowerName == "minecraft.windows.exe") return true;
                    if ((minecraftStore || minecraftXbox) && lowerName.StartsWith("minecraft") && lowerName.EndsWith(".exe")) return true;
                }
                if (!string.IsNullOrEmpty(game.InstallDir) && path.Length > 0 && !string.IsNullOrEmpty(game.UnderPrefix) && proc.FullOk && !string.IsNullOrEmpty(proc.FullPath) && proc.FullPath.StartsWith(game.UnderPrefix, StringComparison.OrdinalIgnoreCase) && lowerName == "minecraft.windows.exe")
                {
                    return true;
                }
                return false;
            }
            if (hosted == "roblox")
            {
                if (lowerName == "robloxplayerbeta.exe") return true;
                if (lowerName == "windows10universal.exe")
                {
                    if (path.Length == 0) return true;
                    string norm = proc.PathNorm ?? "";
                    return norm.IndexOf("\\roblox", StringComparison.Ordinal) >= 0 || norm.IndexOf("robloxcorporation.roblox", StringComparison.Ordinal) >= 0;
                }
            }
            return false;
        }

        static bool FiveMName(string name)
        {
            // FiveM_GTAProcess.exe or FiveM_b1234_GTAProcess.exe
            if (string.IsNullOrEmpty(name)) return false;
            string lower = name.ToLowerInvariant();
            if (!lower.StartsWith("fivem")) return false;
            if (lower.StartsWith("fivem_b"))
            {
                int i = 7;
                if (i >= lower.Length || !char.IsDigit(lower[i])) return false;
                while (i < lower.Length && char.IsDigit(lower[i])) i++;
                return i < lower.Length && lower[i] == '_';
            }
            return lower.Length > 6 && lower[5] == '_';
        }
    }
}
'@
    Add-Type -TypeDefinition $code -Language CSharp
    $script:NativeReady = $true
}
