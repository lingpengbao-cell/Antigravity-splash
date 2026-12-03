using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Web.Script.Serialization;
using Microsoft.Win32;

namespace AntigravitySplashLauncher
{
    internal static class ThemeProbe
    {
        public static bool DetectReducedMotion()
        {
            try
            {
                bool animationsEnabled = true;
                if (NativeMethods.SystemParametersInfo(NativeMethods.SPI_GETCLIENTAREAANIMATION, 0, out animationsEnabled, 0))
                {
                    return !animationsEnabled;
                }
            }
            catch (Exception ex)
            {
                Log.Warn("DetectReducedMotion failed: " + ex.Message);
            }
            return false;
        }

        public static string ResolveExitTheme(string configuredExitTheme)
        {
            if (string.Equals(configuredExitTheme, "light", StringComparison.OrdinalIgnoreCase))
                return "light";
            if (string.Equals(configuredExitTheme, "dark", StringComparison.OrdinalIgnoreCase))
                return "dark";

            // 1. Antigravity 2.0: %APPDATA%\Antigravity\app_storage.json -> hubSurfaceBackgroundColor
            string fromAppStorage = TryReadAntigravityAppStorageTheme();
            if (!string.IsNullOrEmpty(fromAppStorage))
            {
                Log.Info("Theme resolved from app_storage.json: " + fromAppStorage);
                return fromAppStorage;
            }

            // 2. VS Code-compatible fallback: %APPDATA%\Antigravity\User\settings.json
            bool followSystem = false;
            string fromSettings = TryReadVsCodeSettingsTheme(out followSystem);
            if (!string.IsNullOrEmpty(fromSettings))
            {
                Log.Info("Theme resolved from User/settings.json: " + fromSettings);
                return fromSettings;
            }

            // 3. Windows system theme
            string fromOs = TryReadWindowsSystemTheme();
            if (!string.IsNullOrEmpty(fromOs))
            {
                Log.Info("Theme resolved from Windows AppsUseLightTheme: " + fromOs);
                return fromOs;
            }

            // 4. Fallback default (Antigravity 2.0 default light UI)
            Log.Info("Theme resolved via fallback default: light");
            return "light";
        }

        private static string TryReadAntigravityAppStorageTheme()
        {
            try
            {
                string path = Path.Combine(Paths.AntigravityUserDataDir, "app_storage.json");
                if (!File.Exists(path)) return null;

                string raw = File.ReadAllText(path, Encoding.UTF8);
                var serializer = new JavaScriptSerializer();
                var dict = serializer.Deserialize<Dictionary<string, object>>(raw);
                if (dict == null) return null;

                object bgObj;
                if (dict.TryGetValue("hubSurfaceBackgroundColor", out bgObj) && bgObj != null)
                {
                    string hex = bgObj.ToString().Trim();
                    double luminance;
                    if (TryComputeHexLuminance(hex, out luminance))
                    {
                        return luminance < 0.5 ? "dark" : "light";
                    }
                }
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to read app_storage.json for theme: " + ex.Message);
            }
            return null;
        }

        private static string TryReadVsCodeSettingsTheme(out bool followSystem)
        {
            followSystem = false;
            try
            {
                string path = Path.Combine(Paths.AntigravityUserDataDir, "User", "settings.json");
                if (!File.Exists(path)) return null;

                string raw = File.ReadAllText(path, Encoding.UTF8);
                var serializer = new JavaScriptSerializer();
                var dict = serializer.Deserialize<Dictionary<string, object>>(raw);
                if (dict == null) return null;

                object autoDetectObj;
                if (dict.TryGetValue("window.autoDetectColorScheme", out autoDetectObj) && autoDetectObj is bool && (bool)autoDetectObj)
                {
                    followSystem = true;
                    return null;
                }

                object colorThemeObj;
                if (dict.TryGetValue("workbench.colorTheme", out colorThemeObj) && colorThemeObj != null)
                {
                    string name = colorThemeObj.ToString();
                    if (name.IndexOf("Dark", StringComparison.OrdinalIgnoreCase) >= 0 ||
                        name.IndexOf("Black", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        return "dark";
                    }
                    if (name.IndexOf("Light", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        return "light";
                    }
                }
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to read User/settings.json for theme: " + ex.Message);
            }
            return null;
        }

        private static string TryReadWindowsSystemTheme()
        {
            try
            {
                using (var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"))
                {
                    if (key != null)
                    {
                        object val = key.GetValue("AppsUseLightTheme");
                        if (val != null)
                        {
                            int n = Convert.ToInt32(val, CultureInfo.InvariantCulture);
                            return n == 0 ? "dark" : "light";
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to read Windows AppsUseLightTheme: " + ex.Message);
            }
            return null;
        }

        private static bool TryComputeHexLuminance(string hex, out double luminance)
        {
            luminance = 1.0;
            if (string.IsNullOrEmpty(hex)) return false;
            if (hex[0] == '#') hex = hex.Substring(1);
            if (hex.Length == 3)
            {
                hex = new string(new[] { hex[0], hex[0], hex[1], hex[1], hex[2], hex[2] });
            }
            if (hex.Length < 6) return false;

            int r, g, b;
            if (!int.TryParse(hex.Substring(0, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out r)) return false;
            if (!int.TryParse(hex.Substring(2, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out g)) return false;
            if (!int.TryParse(hex.Substring(4, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out b)) return false;

            luminance = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
            return true;
        }
    }
}
