using System;
using System.IO;
using System.Reflection;

namespace AntigravitySplashLauncher
{
    internal static class Paths
    {
        public static readonly string RuntimeDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\', '/');

        public static readonly string DataDir = Environment.GetEnvironmentVariable("AG_SPLASH_DATA_DIR") ?? Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "AntigravitySplash");

        public static readonly string LogsDir = Path.Combine(DataDir, "logs");
        public static readonly string LastRunLogPath = Path.Combine(LogsDir, "last-run.log");
        public static readonly string McpLogPath = Path.Combine(LogsDir, "mcp.log");
        public static readonly string RunsJsonlPath = Path.Combine(LogsDir, "runs.jsonl");
        public static readonly string UserConfigPath = Path.Combine(DataDir, "splash-config.json");
        public static readonly string StatePath = Path.Combine(DataDir, "state.json");
        public static readonly string InstallInfoPath = Path.Combine(DataDir, "install-info.json");
        public static readonly string WebView2DataDir = Path.Combine(DataDir, "WebView2");
        public static readonly string UserAnimationsDir = Path.Combine(DataDir, "animations");
        public static readonly string LintCachePath = Path.Combine(UserAnimationsDir, ".lint-cache.json");
        public static readonly string DiagnosticsDir = Path.Combine(DataDir, "diagnostics");

        public static readonly string AntigravityUserDataDir = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
            "Antigravity");

        public static readonly string PluginDir = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
            ".gemini", "config", "plugins", "antigravity-splash");

        public static string AssetsDir
        {
            get { return Path.Combine(RuntimeDir, "assets"); }
        }

        public static string RuntimeAssetsDir
        {
            get { return Path.Combine(AssetsDir, "runtime"); }
        }

        public static string BuiltInAnimationsDir
        {
            get { return Path.Combine(AssetsDir, "animations"); }
        }

        public static string UiHtmlPath
        {
            get
            {
                string envPath = Environment.GetEnvironmentVariable("AG_SPLASH_UI_HTML");
                if (!string.IsNullOrWhiteSpace(envPath)) return envPath.Trim();
                string p = Path.Combine(RuntimeDir, "ui", "manager.html");
                if (File.Exists(p)) return p;
                string devDist = Path.Combine(RuntimeDir, "ui", "dist", "manager.html");
                if (File.Exists(devDist)) return devDist;
                return p;
            }
        }

        public static string ToolsDir
        {
            get { return Path.Combine(RuntimeDir, "tools"); }
        }

        public static string LauncherExePath
        {
            get { return Path.Combine(RuntimeDir, "AntigravitySplash.exe"); }
        }

        public static string McpExePath
        {
            get { return Path.Combine(RuntimeDir, "AntigravitySplashMcp.exe"); }
        }

        public static string VersionFilePath
        {
            get { return Path.Combine(RuntimeDir, "VERSION"); }
        }

        public static string SchemaPath
        {
            get { return Path.Combine(RuntimeDir, "config.schema.json"); }
        }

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
            get
            {
                string local = Path.Combine(RuntimeDir, "splash-config.json");
                // Upgrades keep the previous app directory. Read its legacy config until the
                // normal configuration transaction has migrated it to the user data directory.
                return File.Exists(local) ? local : Path.Combine(DataDir, "app", "splash-config.json");
            }
        }

        public static string LegacyHtmlPath
        {
            get
            {
                string p = Path.Combine(RuntimeDir, "assets", "splash.html");
                if (File.Exists(p)) return p;
                return Path.Combine(RuntimeDir, "splash.html");
            }
        }

        public static string HostHtmlPath
        {
            get { return Path.Combine(RuntimeAssetsDir, "host.html"); }
        }

        public static string DevHtmlPath
        {
            get { return Path.Combine(RuntimeAssetsDir, "dev.html"); }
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
                    if (ver != null && ver.Major > 0)
                        return string.Format("{0}.{1}.{2}", ver.Major, ver.Minor, ver.Build);
                }
                catch { }
                return "3.1.0";
            }
        }

        public static string ResolveAntigravityExe(string configuredPath)
        {
            if (!string.IsNullOrWhiteSpace(configuredPath))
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
