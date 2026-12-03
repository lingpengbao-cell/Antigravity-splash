using System;
using System.IO;
using System.Text;

namespace AntigravitySplashLauncher
{
    internal static class Log
    {
        private static readonly object Sync = new object();

        public static void Init()
        {
            lock (Sync)
            {
                try
                {
                    Directory.CreateDirectory(Paths.LogsDir);
                    string header = string.Format(
                        "=== AntigravitySplash v{0} {1} ==={2}",
                        Paths.AppVersion,
                        DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"),
                        Environment.NewLine);
                    File.WriteAllText(Paths.LastRunLogPath, header, Encoding.UTF8);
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
                try
                {
                    Directory.CreateDirectory(Paths.LogsDir);
                    string line = string.Format(
                        "{0} [{1}] {2}{3}",
                        DateTime.Now.ToString("HH:mm:ss.fff"),
                        level,
                        message ?? "",
                        Environment.NewLine);
                    File.AppendAllText(Paths.LastRunLogPath, line, Encoding.UTF8);
                }
                catch { }
            }
        }
    }
}
