using System;
using System.IO;
using System.Reflection;

namespace AntigravitySplashLauncher
{
    internal static class Paths
    {
        public static readonly string RuntimeDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\', '/');

        public static readonly string DataDir = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "AntigravitySplash");

        public static readonly string LogsDir = Path.Combine(DataDir, "logs");
        public static readonly string LastRunLogPath = Path.Combine(LogsDir, "last-run.log");
        public static readonly string RunsJsonlPath = Path.Combine(LogsDir, "runs.jsonl");
        public static readonly string UserConfigPath = Path.Combine(DataDir, "splash-config.json");
        public static readonly string StatePath = Path.Combine(DataDir, "state.json");
        public static readonly string InstallInfoPath = Path.Combine(DataDir, "install-info.json");
        public static readonly string WebView2DataDir = Path.Combine(DataDir, "WebView2");

        public static readonly string AntigravityUserDataDir = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
            "Antigravity");

        public static string DefaultConfigPath
        {
            get
            {
                string p = Path.Combine(RuntimeDir, "splash-config.default.json");
                if (File.Exists(p)) return p;
                return Path.Combine(RuntimeDir, "splash-config.json");
            }
        }

        public static string LegacyRuntimeConfigPath
        {
            get { return Path.Combine(RuntimeDir, "splash-config.json"); }
        }

        public static string HtmlPath
        {
            get
            {
                string p = Path.Combine(RuntimeDir, "assets", "splash.html");
                if (File.Exists(p)) return p;
                return Path.Combine(RuntimeDir, "splash.html");
            }
        }

        public static string AppVersion
        {
            get
            {
                try
                {
                    var asm = Assembly.GetExecutingAssembly();
                    var attrs = asm.GetCustomAttributes(typeof(AssemblyInformationalVersionAttribute), false);
                    if (attrs != null && attrs.Length > 0)
                    {
                        var info = (AssemblyInformationalVersionAttribute)attrs[0];
                        if (!string.IsNullOrEmpty(info.InformationalVersion))
                            return info.InformationalVersion;
                    }
                    var ver = asm.GetName().Version;
                    if (ver != null)
                        return string.Format("{0}.{1}.{2}", ver.Major, ver.Minor, ver.Build);
                }
                catch { }
                return "2.0.0";
            }
        }

        public static string ResolveAntigravityExe(string configuredPath)
        {
            if (!string.IsNullOrEmpty(configuredPath) && File.Exists(configuredPath))
            {
                return NormalizeFullPath(configuredPath);
            }

            string[] candidates =
            {
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "antigravity", "Antigravity.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Antigravity", "Antigravity.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "Antigravity", "Antigravity.exe")
            };

            foreach (var p in candidates)
            {
                if (File.Exists(p)) return NormalizeFullPath(p);
            }

            return NormalizeFullPath(candidates[0]);
        }

        public static string NormalizeFullPath(string path)
        {
            if (string.IsNullOrEmpty(path)) return "";
            try { return Path.GetFullPath(path); }
            catch { return path; }
        }
    }
}
