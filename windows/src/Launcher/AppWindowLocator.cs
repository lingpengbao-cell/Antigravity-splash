using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace AntigravitySplashLauncher
{
    internal sealed class AppWindowInfo
    {
        public IntPtr Hwnd;
        public Rectangle Bounds;
        public bool IsMaximized;
        public bool IsFullScreen;
        public string MonitorId = "";
        public uint ProcessId;
    }

    internal sealed class InitialWindowPlacement
    {
        public Rectangle Bounds;
        public bool IsMaximized;
        public bool IsFullScreen;
        public string Source = "";
    }

    internal static class AppWindowLocator
    {
        private const int MinMainWindowWidth = 400;
        private const int MinMainWindowHeight = 300;

        public static string GetProcessImagePath(uint pid)
        {
            IntPtr hProc = NativeMethods.OpenProcess(NativeMethods.PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
            if (hProc == IntPtr.Zero) return null;
            try
            {
                var sb = new StringBuilder(1024);
                int size = sb.Capacity;
                if (NativeMethods.QueryFullProcessImageName(hProc, 0, sb, ref size))
                {
                    return Paths.NormalizeFullPath(sb.ToString());
                }
                return null;
            }
            catch
            {
                return null;
            }
            finally
            {
                NativeMethods.CloseHandle(hProc);
            }
        }

        // W7: Match full executable path using QueryFullProcessImageName rather than process name only
        public static bool IsAntigravityRunning(string targetExePath)
        {
            string normalizedTarget = Paths.NormalizeFullPath(targetExePath);
            if (string.IsNullOrEmpty(normalizedTarget)) return false;

            int myPid = Process.GetCurrentProcess().Id;
            try
            {
                var procs = Process.GetProcesses();
                foreach (var p in procs)
                {
                    try
                    {
                        if (p.Id == myPid) continue;
                        string imgPath = GetProcessImagePath((uint)p.Id);
                        if (!string.IsNullOrEmpty(imgPath) &&
                            string.Equals(imgPath, normalizedTarget, StringComparison.OrdinalIgnoreCase))
                        {
                            return true;
                        }
                    }
                    catch { }
                    finally
                    {
                        try { p.Dispose(); } catch { }
                    }
                }
            }
            catch (Exception ex)
            {
                Log.Warn("IsAntigravityRunning failed: " + ex.Message);
            }
            return false;
        }

        // §4.1: Strict main window readiness criteria
        public static AppWindowInfo FindAntigravityMainWindow(string targetExePath)
        {
            string normalizedTarget = Paths.NormalizeFullPath(targetExePath);
            if (string.IsNullOrEmpty(normalizedTarget)) return null;

            int myPid = Process.GetCurrentProcess().Id;
            var pidPathCache = new Dictionary<uint, bool>();
            AppWindowInfo best = null;
            long bestArea = 0;

            NativeMethods.EnumWindows((hWnd, lParam) =>
            {
                uint pid;
                NativeMethods.GetWindowThreadProcessId(hWnd, out pid);
                if ((int)pid == myPid) return true;

                bool matchesExe;
                if (!pidPathCache.TryGetValue(pid, out matchesExe))
                {
                    string imgPath = GetProcessImagePath(pid);
                    matchesExe = !string.IsNullOrEmpty(imgPath) &&
                                 string.Equals(imgPath, normalizedTarget, StringComparison.OrdinalIgnoreCase);
                    pidPathCache[pid] = matchesExe;
                }
                if (!matchesExe) return true;

                AppWindowInfo candidate = InspectCandidateWindow(hWnd, pid);
                if (candidate != null)
                {
                    long area = (long)candidate.Bounds.Width * candidate.Bounds.Height;
                    if (area > bestArea)
                    {
                        bestArea = area;
                        best = candidate;
                    }
                }
                return true;
            }, IntPtr.Zero);

            return best;
        }

        public static bool IsWindowStillValidMain(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !NativeMethods.IsWindow(hWnd)) return false;
            uint pid;
            NativeMethods.GetWindowThreadProcessId(hWnd, out pid);
            return InspectCandidateWindow(hWnd, pid) != null;
        }

        public static AppWindowInfo InspectWindow(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !NativeMethods.IsWindow(hWnd)) return null;
            uint pid;
            NativeMethods.GetWindowThreadProcessId(hWnd, out pid);
            return InspectCandidateWindow(hWnd, pid);
        }

        private static AppWindowInfo InspectCandidateWindow(IntPtr hWnd, uint pid)
        {
            if (!NativeMethods.IsWindowVisible(hWnd)) return null;
            if (NativeMethods.IsIconic(hWnd)) return null;

            int cloaked = 0;
            if (NativeMethods.DwmGetWindowAttribute(hWnd, NativeMethods.DWMWA_CLOAKED, out cloaked, sizeof(int)) == 0 && cloaked != 0)
                return null;

            if (NativeMethods.GetWindow(hWnd, NativeMethods.GW_OWNER) != IntPtr.Zero) return null;

            int exStyle = NativeMethods.GetWindowLong(hWnd, NativeMethods.GWL_EXSTYLE);
            if ((exStyle & NativeMethods.WS_EX_TOOLWINDOW) != 0) return null;

            if (NativeMethods.GetWindowTextLength(hWnd) <= 0) return null;

            RECT rect;
            if (NativeMethods.DwmGetWindowAttribute(hWnd, NativeMethods.DWMWA_EXTENDED_FRAME_BOUNDS, out rect, Marshal.SizeOf(typeof(RECT))) != 0)
            {
                if (!NativeMethods.GetWindowRect(hWnd, out rect)) return null;
            }

            int w = rect.Width;
            int h = rect.Height;
            if (w < MinMainWindowWidth || h < MinMainWindowHeight) return null;

            var bounds = new Rectangle(rect.Left, rect.Top, w, h);
            var screen = Screen.FromRectangle(bounds);
            bool matchesFullBounds =
                Math.Abs(bounds.Left - screen.Bounds.Left) <= 4 &&
                Math.Abs(bounds.Top - screen.Bounds.Top) <= 4 &&
                Math.Abs(bounds.Width - screen.Bounds.Width) <= 8 &&
                Math.Abs(bounds.Height - screen.Bounds.Height) <= 8;
            bool isFullScreen = matchesFullBounds;
            bool isMaximized = !isFullScreen && NativeMethods.IsZoomed(hWnd);

            // For full-screen windows, snap cleanly to full physical screen bounds (covering taskbar)
            if (isFullScreen)
            {
                bounds = screen.Bounds;
            }
            // For maximized windows, clamp to monitor working area so extended frame shadow doesn't bleed onto taskbar
            else if (isMaximized)
            {
                bounds = screen.WorkingArea;
            }

            return new AppWindowInfo
            {
                Hwnd = hWnd,
                Bounds = bounds,
                IsMaximized = isMaximized,
                IsFullScreen = isFullScreen,
                MonitorId = screen.DeviceName ?? "",
                ProcessId = pid
            };
        }

        // W1: Reuse readiness-detected HWND, or re-find using exact same strict main-window criteria
        public static void FocusWindow(IntPtr knownHwnd, string targetExePath)
        {
            try
            {
                IntPtr target = IntPtr.Zero;
                uint pid = 0;

                if (knownHwnd != IntPtr.Zero && NativeMethods.IsWindow(knownHwnd))
                {
                    target = knownHwnd;
                    NativeMethods.GetWindowThreadProcessId(target, out pid);
                }
                else
                {
                    var info = FindAntigravityMainWindow(targetExePath);
                    if (info != null)
                    {
                        target = info.Hwnd;
                        pid = info.ProcessId;
                    }
                }

                if (target == IntPtr.Zero) return;

                if (pid != 0)
                {
                    try { NativeMethods.AllowSetForegroundWindow((int)pid); } catch { }
                }
                if (NativeMethods.IsIconic(target))
                {
                    NativeMethods.ShowWindow(target, NativeMethods.SW_RESTORE);
                }
                NativeMethods.SetForegroundWindow(target);
            }
            catch (Exception ex)
            {
                Log.Warn("FocusWindow failed: " + ex.Message);
            }
        }

        public static string TryReadWindowAumid(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero) return "";
            try
            {
                Guid iid = new Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99");
                IPropertyStore store;
                int hr = NativeMethods.SHGetPropertyStoreForWindow(hWnd, ref iid, out store);
                if (hr != 0 || store == null) return "";
                PROPVARIANT pv;
                hr = store.GetValue(ref NativeMethods.PKEY_AppUserModel_ID, out pv);
                if (hr != 0) return "";
                string result = "";
                try
                {
                    if (pv.vt == 31 && pv.ptrVal != IntPtr.Zero)
                    {
                        result = Marshal.PtrToStringUni(pv.ptrVal) ?? "";
                    }
                }
                finally
                {
                    NativeMethods.PropVariantClear(ref pv);
                }
                return result;
            }
            catch
            {
                return "";
            }
        }

        // §3.2 & W5: Resolve initial window placement (physical pixels)
        public static InitialWindowPlacement ResolveInitialPlacement(SplashConfig cfg, StateData state, bool isPreview = false, string targetExePath = "")
        {
            string mode = (cfg != null && cfg.Window != null) ? cfg.Window.Mode : "matchApp";

            // Tier 0: In preview mode, probe live running Antigravity main window first so full-screen/monitor changes take effect immediately
            InitialWindowPlacement predicted = null;
            if (isPreview && !string.IsNullOrEmpty(targetExePath))
            {
                AppWindowInfo live = FindAntigravityMainWindow(targetExePath);
                if (live != null)
                {
                    predicted = new InitialWindowPlacement
                    {
                        Bounds = live.Bounds,
                        IsMaximized = live.IsMaximized,
                        IsFullScreen = live.IsFullScreen,
                        Source = live.IsFullScreen
                            ? "live-preview(fullscreen)"
                            : (live.IsMaximized ? "live-preview(maximized)" : "live-preview")
                    };
                }
            }

            // Try to find Antigravity's predicted bounds first (used both for matchApp and W5 fullscreen target monitor)
            if (predicted == null)
            {
                predicted = TryResolveFromStateCache(state);
            }
            if (predicted == null)
            {
                predicted = TryResolveFromAntigravityFiles();
            }

            if (string.Equals(mode, "fullscreen", StringComparison.OrdinalIgnoreCase))
            {
                Screen targetScreen = null;
                if (predicted != null)
                {
                    targetScreen = Screen.FromRectangle(predicted.Bounds);
                }
                if (targetScreen == null)
                {
                    targetScreen = Screen.FromPoint(Cursor.Position);
                }
                return new InitialWindowPlacement
                {
                    Bounds = targetScreen.Bounds,
                    IsMaximized = false,
                    IsFullScreen = true,
                    Source = predicted != null ? ("fullscreen@" + predicted.Source) : "fullscreen@cursor"
                };
            }

            // matchApp mode
            if (predicted != null) return predicted;

            // Tier 3 fallback: centered on cursor's screen working area * defaultSizeRatio
            Screen cursorScreen = Screen.FromPoint(Cursor.Position);
            Rectangle wa = cursorScreen.WorkingArea;
            double ratio = (cfg != null && cfg.Window != null) ? cfg.Window.DefaultSizeRatio : 0.8;
            ratio = Math.Max(0.3, Math.Min(1.0, ratio));
            int w = Math.Max(MinMainWindowWidth, (int)Math.Round(wa.Width * ratio));
            int h = Math.Max(MinMainWindowHeight, (int)Math.Round(wa.Height * ratio));
            int x = wa.Left + (wa.Width - w) / 2;
            int y = wa.Top + (wa.Height - h) / 2;

            return new InitialWindowPlacement
            {
                Bounds = new Rectangle(x, y, w, h),
                IsMaximized = false,
                IsFullScreen = false,
                Source = "fallback-ratio"
            };
        }

        private static InitialWindowPlacement TryResolveFromStateCache(StateData state)
        {
            if (state == null || state.LastWindowBounds == null || !state.LastWindowBounds.IsValidSize)
                return null;

            var b = state.LastWindowBounds;
            var rawRect = new Rectangle(b.X, b.Y, b.Width, b.Height);
            Screen matched = FindMonitorWithSufficientOverlap(rawRect, b.MonitorId);
            if (matched == null)
            {
                Log.Info("Cached lastWindowBounds failed monitor overlap check; discarding cache.");
                return null;
            }

            if (b.Fullscreen)
            {
                return new InitialWindowPlacement
                {
                    Bounds = matched.Bounds,
                    IsMaximized = false,
                    IsFullScreen = true,
                    Source = "state-cache(fullscreen)"
                };
            }
            if (b.Maximized)
            {
                return new InitialWindowPlacement
                {
                    Bounds = matched.WorkingArea,
                    IsMaximized = true,
                    IsFullScreen = false,
                    Source = "state-cache(maximized)"
                };
            }

            return new InitialWindowPlacement
            {
                Bounds = rawRect,
                IsMaximized = false,
                IsFullScreen = false,
                Source = "state-cache"
            };
        }

        private static InitialWindowPlacement TryResolveFromAntigravityFiles()
        {
            // 2a. Antigravity 2.0 actual format: %APPDATA%\Antigravity\window_state.json
            var fromWindowState = TryReadAntigravityWindowStateJson();
            if (fromWindowState != null) return fromWindowState;

            // 2b. VS Code fallback: %APPDATA%\Antigravity\User\globalStorage\storage.json
            return TryReadVsCodeStorageJson();
        }

        private static InitialWindowPlacement TryReadAntigravityWindowStateJson()
        {
            try
            {
                string path = Path.Combine(Paths.AntigravityUserDataDir, "window_state.json");
                if (!File.Exists(path)) return null;

                string raw = File.ReadAllText(path, Encoding.UTF8);
                var serializer = new JavaScriptSerializer();
                var dict = serializer.Deserialize<Dictionary<string, object>>(raw);
                if (dict == null) return null;

                int lx = ReadInt(dict, "x", 0);
                int ly = ReadInt(dict, "y", 0);
                int lw = ReadInt(dict, "width", 0);
                int lh = ReadInt(dict, "height", 0);
                bool isMax = ReadBool(dict, "isMaximized", false);
                bool isFull = ReadBool(dict, "isFullScreen", false);
                if (lw < 200 || lh < 150) return null;

                return ConvertLogicalBoundsToPlacement(lx, ly, lw, lh, isMax, isFull, "antigravity-window_state.json");
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to read window_state.json: " + ex.Message);
                return null;
            }
        }

        private static InitialWindowPlacement TryReadVsCodeStorageJson()
        {
            try
            {
                string path = Path.Combine(Paths.AntigravityUserDataDir, "User", "globalStorage", "storage.json");
                if (!File.Exists(path)) return null;

                string raw = File.ReadAllText(path, Encoding.UTF8);
                var serializer = new JavaScriptSerializer();
                var root = serializer.Deserialize<Dictionary<string, object>>(raw);
                if (root == null) return null;

                var ws = ReadDict(root, "windowsState");
                if (ws == null) return null;
                var lastWin = ReadDict(ws, "lastActiveWindow");
                if (lastWin == null) return null;
                var ui = ReadDict(lastWin, "uiState");
                if (ui == null) return null;

                int mode = ReadInt(ui, "mode", 1); // 0=Maximized, 1=Normal, 2=Minimized, 3=Fullscreen
                int lx = ReadInt(ui, "x", 0);
                int ly = ReadInt(ui, "y", 0);
                int lw = ReadInt(ui, "width", 0);
                int lh = ReadInt(ui, "height", 0);
                if (lw < 200 || lh < 150) return null;

                bool isMax = (mode == 0);
                bool isFull = (mode == 3);
                return ConvertLogicalBoundsToPlacement(lx, ly, lw, lh, isMax, isFull, "vscode-storage.json");
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to read storage.json: " + ex.Message);
                return null;
            }
        }

        // §9.2: Convert logical coordinates from Electron/VSCode JSON to physical pixels using target monitor's GetDpiForMonitor
        private static InitialWindowPlacement ConvertLogicalBoundsToPlacement(
            int lx, int ly, int lw, int lh, bool isMax, bool isFull, string sourceName)
        {
            // Determine target monitor by checking logical point scaled against each monitor's DPI
            Screen matchedScreen = null;
            double matchedScale = 1.0;

            foreach (var screen in Screen.AllScreens)
            {
                double scale = GetScreenScale(screen);
                Rectangle physRect = new Rectangle(
                    (int)Math.Round(lx * scale),
                    (int)Math.Round(ly * scale),
                    (int)Math.Round(lw * scale),
                    (int)Math.Round(lh * scale));

                if (ComputeOverlapRatio(physRect, screen.Bounds) >= 0.5)
                {
                    matchedScreen = screen;
                    matchedScale = scale;
                    break;
                }
            }

            if (matchedScreen == null)
            {
                // Also try primary screen scale in case virtual desktop origin differs
                double primaryScale = GetScreenScale(Screen.PrimaryScreen);
                Rectangle physRect = new Rectangle(
                    (int)Math.Round(lx * primaryScale),
                    (int)Math.Round(ly * primaryScale),
                    (int)Math.Round(lw * primaryScale),
                    (int)Math.Round(lh * primaryScale));
                matchedScreen = FindMonitorWithSufficientOverlap(physRect, null);
                matchedScale = primaryScale;
            }

            if (matchedScreen == null)
            {
                Log.Info(sourceName + " bounds failed 50% monitor overlap check; skipping.");
                return null;
            }

            if (isFull)
            {
                return new InitialWindowPlacement
                {
                    Bounds = matchedScreen.Bounds,
                    IsMaximized = false,
                    IsFullScreen = true,
                    Source = sourceName + "(fullscreen)"
                };
            }
            if (isMax)
            {
                return new InitialWindowPlacement
                {
                    Bounds = matchedScreen.WorkingArea,
                    IsMaximized = true,
                    IsFullScreen = false,
                    Source = sourceName + "(maximized)"
                };
            }

            Rectangle finalRect = new Rectangle(
                (int)Math.Round(lx * matchedScale),
                (int)Math.Round(ly * matchedScale),
                (int)Math.Round(lw * matchedScale),
                (int)Math.Round(lh * matchedScale));

            return new InitialWindowPlacement
            {
                Bounds = finalRect,
                IsMaximized = false,
                IsFullScreen = false,
                Source = sourceName
            };
        }

        public static double GetScreenScale(Screen screen)
        {
            if (screen == null) return 1.0;
            try
            {
                var pt = new POINT
                {
                    X = screen.Bounds.Left + screen.Bounds.Width / 2,
                    Y = screen.Bounds.Top + screen.Bounds.Height / 2
                };
                IntPtr hMon = NativeMethods.MonitorFromPoint(pt, NativeMethods.MONITOR_DEFAULTTONEAREST);
                uint dpiX, dpiY;
                if (hMon != IntPtr.Zero && NativeMethods.GetDpiForMonitor(hMon, NativeMethods.MDT_EFFECTIVE_DPI, out dpiX, out dpiY) == 0 && dpiX >= 96)
                {
                    return dpiX / 96.0;
                }
            }
            catch { }
            return 1.0;
        }

        // §3.2: Target rect must overlap >= 50% of its area with at least one active monitor
        public static Screen FindMonitorWithSufficientOverlap(Rectangle rect, string preferredMonitorId)
        {
            if (rect.Width <= 0 || rect.Height <= 0) return null;

            Screen best = null;
            double bestRatio = 0.0;

            foreach (var s in Screen.AllScreens)
            {
                double ratio = ComputeOverlapRatio(rect, s.Bounds);
                if (ratio >= 0.5)
                {
                    if (!string.IsNullOrEmpty(preferredMonitorId) &&
                        string.Equals(s.DeviceName, preferredMonitorId, StringComparison.OrdinalIgnoreCase))
                    {
                        return s;
                    }
                    if (ratio > bestRatio)
                    {
                        bestRatio = ratio;
                        best = s;
                    }
                }
            }
            return best;
        }

        private static double ComputeOverlapRatio(Rectangle target, Rectangle monitor)
        {
            long targetArea = (long)target.Width * target.Height;
            if (targetArea <= 0) return 0.0;
            Rectangle inter = Rectangle.Intersect(target, monitor);
            if (inter.IsEmpty || inter.Width <= 0 || inter.Height <= 0) return 0.0;
            long interArea = (long)inter.Width * inter.Height;
            return (double)interArea / (double)targetArea;
        }

        private static Dictionary<string, object> ReadDict(Dictionary<string, object> dict, string key)
        {
            object v;
            return dict.TryGetValue(key, out v) ? (v as Dictionary<string, object>) : null;
        }

        private static int ReadInt(Dictionary<string, object> dict, string key, int def)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            try { return Convert.ToInt32(v, CultureInfo.InvariantCulture); }
            catch { return def; }
        }

        private static bool ReadBool(Dictionary<string, object> dict, string key, bool def)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            if (v is bool) return (bool)v;
            bool b;
            return bool.TryParse(v.ToString(), out b) ? b : def;
        }
    }
}
