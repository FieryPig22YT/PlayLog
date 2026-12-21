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
}
'@
    Add-Type -TypeDefinition $code -Language CSharp
    $script:NativeReady = $true
}
