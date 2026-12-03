using System;
using System.IO;
using System.Text;

namespace AntigravitySplashLauncher
{
    internal static class Log
    {
        private static readonly object Sync = new object();
        private static string _logPath = Paths.LastRunLogPath;
        private static bool _mirrorStderr = false;
        private static long _maxBytes = 0; // 0 = no rolling cap (overwritten each launcher run)

        public static void Init()
        {
            lock (Sync)
            {
                _logPath = Paths.LastRunLogPath;
                _mirrorStderr = false;
                _maxBytes = 0;
                try
                {
                    Directory.CreateDirectory(Paths.LogsDir);
                    string header = string.Format(
                        "=== AntigravitySplash v{0} {1} ==={2}",
                        Paths.AppVersion,
                        DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"),
                        Environment.NewLine);
                    File.WriteAllText(_logPath, header, new UTF8Encoding(false));
                }
                catch { }
            }
        }

        public static void InitMcp()
        {
            lock (Sync)
            {
                _logPath = Paths.McpLogPath;
                _mirrorStderr = true;
                _maxBytes = 1024 * 1024; // 1MB cap per SPEC §2.3
                try
                {
                    Directory.CreateDirectory(Paths.LogsDir);
                    TrimIfNeeded();
                    WriteLocked("INFO", string.Format("=== AntigravitySplashMcp v{0} started ===", Paths.AppVersion));
                }
                catch { }
            }
        }

        public static void Info(string message)
        {
            Write("INFO", message);
        }

        public static void Warn(string message)
        {
            Write("WARN", message);
        }

        public static void Error(string message)
        {
            Write("ERROR", message);
        }

        private static void Write(string level, string message)
        {
            lock (Sync)
            {
                WriteLocked(level, message);
            }
        }

        private static void WriteLocked(string level, string message)
        {
            string line = string.Format(
                "{0} [{1}] {2}{3}",
                DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff"),
                level,
                message ?? "",
                Environment.NewLine);

            if (_mirrorStderr)
            {
                try { Console.Error.Write(line); } catch { }
            }

            try
            {
                Directory.CreateDirectory(Paths.LogsDir);
                TrimIfNeeded();
                File.AppendAllText(_logPath, line, new UTF8Encoding(false));
            }
            catch { }
        }

        private static void TrimIfNeeded()
        {
            if (_maxBytes <= 0 || !File.Exists(_logPath)) return;
            try
            {
                var fi = new FileInfo(_logPath);
                if (fi.Length <= _maxBytes) return;
                // Keep the last ~768KB
                int keep = (int)(_maxBytes * 3 / 4);
                byte[] buf = new byte[keep];
                using (var fs = new FileStream(_logPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                {
                    fs.Seek(-keep, SeekOrigin.End);
                    int read = fs.Read(buf, 0, keep);
                    string tail = Encoding.UTF8.GetString(buf, 0, read);
                    int nl = tail.IndexOf('\n');
                    if (nl >= 0 && nl + 1 < tail.Length) tail = tail.Substring(nl + 1);
                    File.WriteAllText(_logPath, tail, new UTF8Encoding(false));
                }
            }
            catch { }
        }
    }
}
