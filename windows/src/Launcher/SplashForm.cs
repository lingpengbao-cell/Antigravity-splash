using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace AntigravitySplashLauncher
{
    internal sealed class SplashRunResult
    {
        public string ExitReason = "completed";
        public int AppReadyMs = -1;
        public int DurationMs = 0;
        public double AvgFrameMs = 0;
        public double MaxFrameMs = 0;
        public string AnimationId = "gemini-hello";
        public bool Fallback = false;
        public string FallbackReason = "";
        public bool ShouldIncrementPlayCount = false;
        public AppWindowInfo DetectedAppWindow = null;
        public string DetectedAppAumid = "";
    }

    internal sealed class SplashForm : Form
    {
        private readonly string _configJson;
        private readonly string _inlineFallbackHtml;
        private readonly SplashConfig _config;
        private readonly string _targetExePath;
        private readonly bool _previewMode;
        private readonly bool _devMode;
        private readonly bool _forceInlineFallback;
        private readonly int? _simulateReadyMs;
        private readonly Stopwatch _runClock;
        private readonly JavaScriptSerializer _json = new JavaScriptSerializer();

        private readonly System.Windows.Forms.Timer _watchdogTimer;
        private readonly System.Windows.Forms.Timer _maxWaitTimer;
        private readonly System.Windows.Forms.Timer _readinessTimer;
        private readonly System.Windows.Forms.Timer _fadeTimer;
        private readonly System.Windows.Forms.Timer _alignTimer;
        private readonly System.Windows.Forms.Timer _watchdogGraceTimer;
        private readonly System.Windows.Forms.Timer _simulateReadyTimer;

        private readonly Queue<string> _outgoingQueue = new Queue<string>();

        private ICoreWebView2Controller _controller;
        private ICoreWebView2 _webview;
        private EventRegistrationToken _msgToken;
        private EnvHandler _envHandler;
        private ControllerHandler _ctrlHandler;
        private MessageHandler _msgHandler;

        private bool _closing;
        private bool _jsReady;
        private bool _clickThroughEnabled;
        private bool _appReadySent;
        private bool _forceExitSent;
        private bool _fadeStarted;
        private bool _alignInProgress;
        private bool _isMaximized;
        private bool _isFullScreen;

        // Readiness settle state
        private IntPtr _candidateHwnd = IntPtr.Zero;
        private long _candidateFirstSeenMs = -1;
        private AppWindowInfo _readyWindowInfo;

        // Native fade state
        private long _fadeStartMs;
        private int _fadeDurationMs;
        private string _fadeEasing = "easeOutCubic";
        private double _fadeStartOpacity = 1.0;

        // Alignment animation state
        private Rectangle _alignStartBounds;
        private Rectangle _alignTargetBounds;
        private long _alignStartMs;
        private int _alignDurationMs = 180;
        private AppWindowInfo _pendingReadyInfo;

        public SplashRunResult RunResult { get; private set; }

        public SplashForm(
            string configJson,
            string inlineFallbackHtml,
            SplashConfig config,
            InitialWindowPlacement placement,
            string targetExePath,
            bool previewMode,
            bool devMode,
            bool forceInlineFallback,
            int? simulateReadyMs,
            Stopwatch runClock)
        {
            _configJson = configJson;
            _inlineFallbackHtml = inlineFallbackHtml;
            _config = config;
            _targetExePath = targetExePath;
            _previewMode = previewMode;
            _devMode = devMode;
            _forceInlineFallback = forceInlineFallback;
            _simulateReadyMs = simulateReadyMs;
            _runClock = runClock ?? Stopwatch.StartNew();
            RunResult = new SplashRunResult();

            _isMaximized = placement.IsMaximized;
            _isFullScreen = placement.IsFullScreen;

            if (_devMode)
            {
                Text = "Antigravity Splash Dev Harness (v" + Paths.AppVersion + ")";
                FormBorderStyle = FormBorderStyle.Sizable;
                StartPosition = FormStartPosition.CenterScreen;
                Size = new Size(1280, 820);
                MinimumSize = new Size(640, 480);
                BackColor = Color.FromArgb(18, 18, 22);
                TopMost = false;
                ShowInTaskbar = true;
                Opacity = 1.0;
            }
            else
            {
                FormBorderStyle = FormBorderStyle.None;
                StartPosition = FormStartPosition.Manual;
                Bounds = placement.Bounds;
                BackColor = Color.Black;
                TopMost = true;
                ShowInTaskbar = false;
                KeyPreview = true;
                Opacity = 1.0;
            }

            Log.Info(string.Format(
                "SplashForm bounds=({0},{1},{2}x{3}) max={4} full={5} source={6}",
                Bounds.Left, Bounds.Top, Bounds.Width, Bounds.Height, _isMaximized, _isFullScreen, placement.Source));

            // Native 60Hz fade timer
            _fadeTimer = new System.Windows.Forms.Timer();
            _fadeTimer.Interval = 16;
            _fadeTimer.Tick += OnFadeTick;

            // Alignment ease-out timer (<= 200ms)
            _alignTimer = new System.Windows.Forms.Timer();
            _alignTimer.Interval = 16;
            _alignTimer.Tick += OnAlignTick;

            // Watchdog grace timer (500ms after sending skip before forced native 200ms fade)
            _watchdogGraceTimer = new System.Windows.Forms.Timer();
            _watchdogGraceTimer.Interval = 500;
            _watchdogGraceTimer.Tick += OnWatchdogGraceTick;

            // Watchdog timer (§4.3: default 15000ms from launcher start)
            double effRate = Math.Max(0.1, _config.Playback.PlaybackRate);
            int watchdogRemaining = Math.Max(2000, (int)(_config.Readiness.WatchdogMs / Math.Min(1.0, effRate)) - (int)_runClock.ElapsedMilliseconds);
            _watchdogTimer = new System.Windows.Forms.Timer();
            _watchdogTimer.Interval = Math.Max(1000, watchdogRemaining);
            _watchdogTimer.Tick += OnWatchdogTick;

            // MaxWaitForApp timer (§4.3: default 8000ms from launcher start)
            _maxWaitTimer = new System.Windows.Forms.Timer();
            int maxWaitRemaining = Math.Max(200, _config.Readiness.MaxWaitForAppMs - (int)_runClock.ElapsedMilliseconds);
            _maxWaitTimer.Interval = maxWaitRemaining;
            _maxWaitTimer.Tick += OnMaxWaitTick;

            // Readiness polling timer (§4.1: every 100ms)
            _readinessTimer = new System.Windows.Forms.Timer();
            _readinessTimer.Interval = 100;
            _readinessTimer.Tick += OnReadinessPollTick;

            // Preview simulated readiness timer
            _simulateReadyTimer = new System.Windows.Forms.Timer();
            _simulateReadyTimer.Tick += OnSimulateReadyTick;
        }

        protected override CreateParams CreateParams
        {
            get
            {
                var cp = base.CreateParams;
                if (!_devMode)
                {
                    cp.ExStyle |= NativeMethods.WS_EX_TOOLWINDOW | NativeMethods.WS_EX_LAYERED;
                }
                return cp;
            }
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            if (!_devMode) ApplyCornerPreference();
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            if (_devMode)
            {
                InitializeWebView2();
                return;
            }
            if (_isFullScreen)
            {
                NativeMethods.SetWindowPos(
                    Handle,
                    NativeMethods.HWND_TOPMOST,
                    Bounds.Left,
                    Bounds.Top,
                    Bounds.Width,
                    Bounds.Height,
                    NativeMethods.SWP_SHOWWINDOW);
            }
            _watchdogTimer.Start();

            if (_previewMode)
            {
                if (_simulateReadyMs.HasValue && _simulateReadyMs.Value > 0)
                {
                    _simulateReadyTimer.Interval = _simulateReadyMs.Value;
                    _simulateReadyTimer.Start();
                    Log.Info("Preview mode: scheduled simulated app-ready in " + _simulateReadyMs.Value + "ms");
                }
                else
                {
                    // Preview without --simulate-ready-ms is immediately ready
                    MarkAppReady(null);
                }
            }
            else if (_config.Readiness.WaitForApp)
            {
                _readinessTimer.Start();
                _maxWaitTimer.Start();
                Log.Info("Started Antigravity window readiness polling (every 100ms, settle=" +
                         _config.Readiness.ReadySettleMs + "ms, maxWait=" + _config.Readiness.MaxWaitForAppMs + "ms)");
            }
            else
            {
                // waitForApp=false: still poll in background to capture bounds/HWND for focus & caching,
                // while immediately signaling app-ready to JS
                _readinessTimer.Start();
                MarkAppReady(null);
            }

            InitializeWebView2();
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            if (e.KeyCode == Keys.Escape || e.KeyCode == Keys.Space)
            {
                e.Handled = true;
                HandleUserSkip();
                return;
            }
            base.OnKeyDown(e);
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            HandleUserSkip();
        }

        protected override void OnResize(EventArgs e)
        {
            base.OnResize(e);
            UpdateWebViewBounds();
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            _closing = true;
            StopAllTimers();
            RunResult.DurationMs = (int)_runClock.ElapsedMilliseconds;
            try
            {
                if (_controller != null)
                {
                    _controller.Close();
                    _controller = null;
                }
            }
            catch { }
            base.OnFormClosing(e);
        }

        private void StopAllTimers()
        {
            try { _watchdogTimer.Stop(); } catch { }
            try { _maxWaitTimer.Stop(); } catch { }
            try { _readinessTimer.Stop(); } catch { }
            try { _fadeTimer.Stop(); } catch { }
            try { _alignTimer.Stop(); } catch { }
            try { _watchdogGraceTimer.Stop(); } catch { }
            try { _simulateReadyTimer.Stop(); } catch { }
        }

        // §3.3: Windows 11 rounded corners when cornerRadius == "auto" (or > 0) and not maximized/fullscreen
        private void ApplyCornerPreference()
        {
            if (!IsHandleCreated) return;
            try
            {
                string cr = (_config.Window.CornerRadius ?? "auto").Trim();
                bool wantRound = !_isMaximized && !_isFullScreen && !string.Equals(cr, "0", StringComparison.OrdinalIgnoreCase);
                // Windows 11 is build >= 22000; on Win10 DwmSetWindowAttribute(33) safely returns E_INVALIDARG
                int pref = wantRound ? NativeMethods.DWMWCP_ROUND : NativeMethods.DWMWCP_DONOTROUND;
                NativeMethods.DwmSetWindowAttribute(Handle, NativeMethods.DWMWA_WINDOW_CORNER_PREFERENCE, ref pref, sizeof(int));
            }
            catch { }
        }

        // W2: Pre-ready click/Esc/Space triggers immediate smooth native fade; post-ready sends JSON skip
        private void HandleUserSkip()
        {
            if (_closing || _fadeStarted) return;
            Log.Info("User requested skip (jsReady=" + _jsReady + ")");
            RunResult.ExitReason = "skipped";
            RunResult.ShouldIncrementPlayCount = true;

            if (!_jsReady)
            {
                EnableClickThrough();
                if (!_previewMode) FocusDetectedOrSearchedApp();
                StartNativeFade(_config.RuntimeTimings.SkipFadeMs, "easeOutCubic");
                return;
            }

            SendToJs(new Dictionary<string, object> { { "type", "skip" } });
        }

        private void OnSimulateReadyTick(object sender, EventArgs e)
        {
            _simulateReadyTimer.Stop();
            if (_closing) return;
            Log.Info("Simulated app-ready fired at " + _runClock.ElapsedMilliseconds + "ms");
            MarkAppReady(null);
        }

        private void OnReadinessPollTick(object sender, EventArgs e)
        {
            if (_closing) { _readinessTimer.Stop(); return; }

            var found = AppWindowLocator.FindAntigravityMainWindow(_targetExePath);
            long nowMs = _runClock.ElapsedMilliseconds;

            if (found == null)
            {
                _candidateHwnd = IntPtr.Zero;
                _candidateFirstSeenMs = -1;
                return;
            }

            if (_candidateHwnd != found.Hwnd)
            {
                _candidateHwnd = found.Hwnd;
                _candidateFirstSeenMs = nowMs;
                Log.Info(string.Format(
                    "Candidate Antigravity window seen at {0}ms: HWND=0x{1:X} bounds=({2},{3},{4}x{5}) max={6} full={7}",
                    nowMs, found.Hwnd.ToInt64(), found.Bounds.Left, found.Bounds.Top, found.Bounds.Width, found.Bounds.Height,
                    found.IsMaximized, found.IsFullScreen));
                return;
            }

            if (nowMs - _candidateFirstSeenMs >= _config.Readiness.ReadySettleMs)
            {
                // Re-inspect after settle period to confirm window still exists and grab latest bounds
                var settled = AppWindowLocator.InspectWindow(_candidateHwnd);
                if (settled == null)
                {
                    _candidateHwnd = IntPtr.Zero;
                    _candidateFirstSeenMs = -1;
                    return;
                }

                _readinessTimer.Stop();
                _maxWaitTimer.Stop();
                _readyWindowInfo = settled;
                RunResult.DetectedAppWindow = settled;
                RunResult.AppReadyMs = (int)nowMs;
                RunResult.DetectedAppAumid = AppWindowLocator.TryReadWindowAumid(settled.Hwnd);

                Log.Info(string.Format(
                    "Antigravity main window ready (settled) at {0}ms: HWND=0x{1:X} bounds=({2},{3},{4}x{5}) max={6} full={7} aumid='{8}'",
                    nowMs, settled.Hwnd.ToInt64(), settled.Bounds.Left, settled.Bounds.Top, settled.Bounds.Width, settled.Bounds.Height,
                    settled.IsMaximized, settled.IsFullScreen, RunResult.DetectedAppAumid));

                if (!_appReadySent)
                {
                    BeginAlignOrSendAppReady(settled);
                }
            }
        }

        // §3.4: Align splash window to actual Antigravity window if any edge differs > 8px in matchApp mode
        private void BeginAlignOrSendAppReady(AppWindowInfo info)
        {
            if (_closing || _appReadySent) return;

            bool isMatchApp = string.Equals(_config.Window.Mode, "matchApp", StringComparison.OrdinalIgnoreCase);
            if (isMatchApp && _config.Window.AlignCorrection && info != null)
            {
                Rectangle cur = Bounds;
                Rectangle target = info.Bounds;
                int maxDiff = Math.Max(
                    Math.Max(Math.Abs(cur.Left - target.Left), Math.Abs(cur.Top - target.Top)),
                    Math.Max(Math.Abs(cur.Right - target.Right), Math.Abs(cur.Bottom - target.Bottom)));

                if (maxDiff > 8)
                {
                    Log.Info(string.Format("Align correction triggered (maxDiff={0}px): ({1},{2},{3}x{4}) -> ({5},{6},{7}x{8})",
                        maxDiff, cur.Left, cur.Top, cur.Width, cur.Height, target.Left, target.Top, target.Width, target.Height));
                    _isMaximized = info.IsMaximized;
                    _isFullScreen = info.IsFullScreen;
                    ApplyCornerPreference();

                    _alignStartBounds = cur;
                    _alignTargetBounds = target;
                    _alignStartMs = _runClock.ElapsedMilliseconds;
                    _alignDurationMs = 180;
                    _pendingReadyInfo = info;
                    _alignInProgress = true;
                    _alignTimer.Start();
                    return;
                }
            }

            MarkAppReady(info);
        }

        private void OnAlignTick(object sender, EventArgs e)
        {
            if (_closing || !_alignInProgress)
            {
                _alignTimer.Stop();
                return;
            }

            try
            {
                long elapsed = _runClock.ElapsedMilliseconds - _alignStartMs;
                double p = Math.Max(0.0, Math.Min(1.0, (double)elapsed / Math.Max(1, _alignDurationMs)));
                double ease = 1.0 - Math.Pow(1.0 - p, 3.0);

                int x = (int)Math.Round(_alignStartBounds.Left + (_alignTargetBounds.Left - _alignStartBounds.Left) * ease);
                int y = (int)Math.Round(_alignStartBounds.Top + (_alignTargetBounds.Top - _alignStartBounds.Top) * ease);
                int w = (int)Math.Round(_alignStartBounds.Width + (_alignTargetBounds.Width - _alignStartBounds.Width) * ease);
                int h = (int)Math.Round(_alignStartBounds.Height + (_alignTargetBounds.Height - _alignStartBounds.Height) * ease);

                Bounds = new Rectangle(x, y, Math.Max(100, w), Math.Max(100, h));
                UpdateWebViewBounds();

                if (p >= 1.0)
                {
                    _alignTimer.Stop();
                    _alignInProgress = false;
                    Bounds = _alignTargetBounds;
                    UpdateWebViewBounds();
                    var info = _pendingReadyInfo;
                    _pendingReadyInfo = null;
                    MarkAppReady(info);
                }
            }
            catch (Exception ex)
            {
                Log.Warn("Align animation failed (jumping to target): " + ex.Message);
                _alignTimer.Stop();
                _alignInProgress = false;
                try { Bounds = _alignTargetBounds; UpdateWebViewBounds(); } catch { }
                var info = _pendingReadyInfo;
                _pendingReadyInfo = null;
                MarkAppReady(info);
            }
        }

        private void MarkAppReady(AppWindowInfo info)
        {
            if (_appReadySent || _closing) return;
            _appReadySent = true;
            if (RunResult.AppReadyMs < 0)
            {
                RunResult.AppReadyMs = (int)_runClock.ElapsedMilliseconds;
            }

            var payload = new Dictionary<string, object> { { "type", "app-ready" } };
            if (info != null)
            {
                payload["rect"] = new Dictionary<string, object>
                {
                    { "x", info.Bounds.Left },
                    { "y", info.Bounds.Top },
                    { "width", info.Bounds.Width },
                    { "height", info.Bounds.Height },
                    { "maximized", info.IsMaximized },
                    { "fullscreen", info.IsFullScreen }
                };
            }
            SendToJs(payload);
        }

        private void OnMaxWaitTick(object sender, EventArgs e)
        {
            _maxWaitTimer.Stop();
            if (_closing || _appReadySent || _forceExitSent) return;
            _forceExitSent = true;
            RunResult.ExitReason = "app-timeout";
            Log.Warn("App readiness timeout reached (reason=app-timeout at " + _runClock.ElapsedMilliseconds + "ms); sending force-exit.");
            SendToJs(new Dictionary<string, object>
            {
                { "type", "force-exit" },
                { "reason", "app-timeout" }
            });
        }

        // §4.3 & W4: Watchdog sends skip first; if no fade within 500ms, native 200ms fade then close
        private void OnWatchdogTick(object sender, EventArgs e)
        {
            _watchdogTimer.Stop();
            if (_closing || _fadeStarted) return;
            Log.Warn("Watchdog timeout reached at " + _runClock.ElapsedMilliseconds + "ms; requesting graceful skip.");
            RunResult.ExitReason = "watchdog";

            if (_jsReady)
            {
                SendToJs(new Dictionary<string, object> { { "type", "skip" } });
                _watchdogGraceTimer.Start();
            }
            else
            {
                EnableClickThrough();
                if (!_previewMode) FocusDetectedOrSearchedApp();
                StartNativeFade(200, "easeOutCubic");
            }
        }

        private void OnWatchdogGraceTick(object sender, EventArgs e)
        {
            _watchdogGraceTimer.Stop();
            if (_closing || _fadeStarted) return;
            Log.Warn("Watchdog grace elapsed without JS fade; executing native 200ms fade.");
            EnableClickThrough();
            if (!_previewMode) FocusDetectedOrSearchedApp();
            StartNativeFade(200, "easeOutCubic");
        }

        private void StartNativeFade(int durationMs, string easing)
        {
            if (_closing || _fadeStarted) return;
            _fadeStarted = true;
            _watchdogGraceTimer.Stop();
            _fadeDurationMs = Math.Max(0, durationMs);
            _fadeEasing = string.Equals(easing, "linear", StringComparison.OrdinalIgnoreCase) ? "linear" : "easeOutCubic";
            _fadeStartOpacity = Opacity;
            _fadeStartMs = _runClock.ElapsedMilliseconds;

            Log.Info(string.Format("Native fade started: durationMs={0} easing={1}", _fadeDurationMs, _fadeEasing));

            if (_fadeDurationMs <= 0)
            {
                try { Opacity = 0.0; } catch { }
                FinishAndClose();
                return;
            }
            _fadeTimer.Start();
        }

        private void OnFadeTick(object sender, EventArgs e)
        {
            if (_closing) { _fadeTimer.Stop(); return; }
            long elapsed = _runClock.ElapsedMilliseconds - _fadeStartMs;
            double p = Math.Max(0.0, Math.Min(1.0, (double)elapsed / Math.Max(1, _fadeDurationMs)));
            double eased = (_fadeEasing == "linear") ? p : (1.0 - Math.Pow(1.0 - p, 3.0));
            double nextOpacity = Math.Max(0.0, Math.Min(1.0, _fadeStartOpacity * (1.0 - eased)));

            try { Opacity = nextOpacity; } catch { }

            if (p >= 1.0)
            {
                _fadeTimer.Stop();
                FinishAndClose();
            }
        }

        private void FinishAndClose()
        {
            if (_closing) return;
            if (!_previewMode) FocusDetectedOrSearchedApp();
            CloseSafely();
        }

        private void FocusDetectedOrSearchedApp()
        {
            IntPtr hwnd = _readyWindowInfo != null ? _readyWindowInfo.Hwnd : _candidateHwnd;
            AppWindowLocator.FocusWindow(hwnd, _targetExePath);
        }

        // §4.4: Queue outgoing JSON messages until JS sends ready
        private void SendToJs(Dictionary<string, object> messageObj)
        {
            try
            {
                string json = _json.Serialize(messageObj);
                if (!_jsReady || _webview == null)
                {
                    _outgoingQueue.Enqueue(json);
                    return;
                }
                _webview.PostWebMessageAsJson(json);
            }
            catch (Exception ex)
            {
                Log.Warn("SendToJs failed: " + ex.Message);
            }
        }

        private void FlushOutgoingQueue()
        {
            if (_webview == null || !_jsReady) return;
            while (_outgoingQueue.Count > 0)
            {
                string json = _outgoingQueue.Dequeue();
                try { _webview.PostWebMessageAsJson(json); }
                catch (Exception ex) { Log.Warn("FlushOutgoingQueue PostWebMessageAsJson failed: " + ex.Message); }
            }
        }

        private void InitializeWebView2()
        {
            try
            {
                string dllPath = NativeMethods.FindEmbeddedBrowserWebViewDll();
                Log.Info("WebView2 DLL: " + (dllPath ?? "<null>"));
                if (string.IsNullOrEmpty(dllPath))
                {
                    Log.Error("WebView2 runtime not found; closing splash without blocking Antigravity.");
                    CloseSafely();
                    return;
                }

                IntPtr hMod = NativeMethods.LoadLibraryEx(dllPath, IntPtr.Zero, NativeMethods.LOAD_WITH_ALTERED_SEARCH_PATH);
                if (hMod == IntPtr.Zero)
                {
                    Log.Error("LoadLibraryEx failed: " + Marshal.GetLastWin32Error());
                    CloseSafely();
                    return;
                }

                IntPtr pProc = NativeMethods.GetProcAddress(hMod, "CreateWebViewEnvironmentWithOptionsInternal");
                if (pProc == IntPtr.Zero)
                {
                    Log.Error("GetProcAddress(CreateWebViewEnvironmentWithOptionsInternal) failed.");
                    CloseSafely();
                    return;
                }

                var createEnv = (NativeMethods.CreateWebViewEnvironmentWithOptionsInternalDelegate)
                    Marshal.GetDelegateForFunctionPointer(
                        pProc,
                        typeof(NativeMethods.CreateWebViewEnvironmentWithOptionsInternalDelegate));

                Directory.CreateDirectory(Paths.WebView2DataDir);

                _envHandler = new EnvHandler(this);
                int hr = createEnv(true, 0, Paths.WebView2DataDir, null, _envHandler);
                Log.Info("CreateWebViewEnvironment hr=0x" + hr.ToString("X8"));
                if (hr < 0)
                {
                    CloseSafely();
                }
            }
            catch (Exception ex)
            {
                Log.Error("InitializeWebView2 exception: " + ex.Message);
                CloseSafely();
            }
        }

        private void OnEnvironmentCreated(int errorCode, ICoreWebView2Environment env)
        {
            Log.Info("OnEnvironmentCreated hr=0x" + errorCode.ToString("X8"));
            if (_closing || errorCode < 0 || env == null)
            {
                CloseSafely();
                return;
            }

            try
            {
                _ctrlHandler = new ControllerHandler(this);
                env.CreateCoreWebView2Controller(Handle, _ctrlHandler);
            }
            catch (Exception ex)
            {
                Log.Error("CreateCoreWebView2Controller exception: " + ex.Message);
                CloseSafely();
            }
        }

        private void OnControllerCreated(int errorCode, ICoreWebView2Controller controller)
        {
            Log.Info("OnControllerCreated hr=0x" + errorCode.ToString("X8"));
            if (_closing || errorCode < 0 || controller == null)
            {
                CloseSafely();
                return;
            }

            try
            {
                _controller = controller;

                var ctrl2 = controller as ICoreWebView2Controller2;
                if (ctrl2 != null)
                {
                    ctrl2.put_DefaultBackgroundColor(new COREWEBVIEW2_COLOR { A = 255, R = 0, G = 0, B = 0 });
                }

                UpdateWebViewBounds();
                controller.put_IsVisible(true);

                controller.get_CoreWebView2(out _webview);
                if (_webview == null)
                {
                    Log.Error("get_CoreWebView2 returned null");
                    CloseSafely();
                    return;
                }

                _msgHandler = new MessageHandler(this);
                _webview.add_WebMessageReceived(_msgHandler, out _msgToken);

                var wv3 = _forceInlineFallback ? null : (_webview as ICoreWebView2_3);
                if (wv3 != null && Directory.Exists(Paths.AssetsDir))
                {
                    Directory.CreateDirectory(Paths.UserAnimationsDir);
                    wv3.SetVirtualHostNameToFolderMapping(
                        "assets.agsplash.example",
                        Paths.AssetsDir,
                        COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND.ALLOW);
                    wv3.SetVirtualHostNameToFolderMapping(
                        "user.agsplash.example",
                        Paths.UserAnimationsDir,
                        COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND.ALLOW);

                    string injectScript = "window.__AG_SPLASH_CONFIG__ = " + _configJson + ";";
                    _webview.AddScriptToExecuteOnDocumentCreated(injectScript, IntPtr.Zero);

                    string entryUrl = _devMode
                        ? "https://assets.agsplash.example/runtime/dev.html"
                        : "https://assets.agsplash.example/runtime/host.html";
                    _webview.Navigate(entryUrl);
                    controller.MoveFocus(0);
                    Log.Info("loader=virtual-host navigated to " + entryUrl);
                }
                else
                {
                    Log.Info("loader=inline-fallback (ICoreWebView2_3 unavailable or forced)");
                    _webview.NavigateToString(_inlineFallbackHtml ?? "<!doctype html><html><body style='background:#000'></body></html>");
                    controller.MoveFocus(0);
                }
            }
            catch (Exception ex)
            {
                Log.Error("OnControllerCreated exception: " + ex.Message);
                CloseSafely();
            }
        }

        private void OnWebMessageJson(string jsonText)
        {
            if (_closing || string.IsNullOrWhiteSpace(jsonText)) return;

            try
            {
                object parsed = _json.DeserializeObject(jsonText);

                // v2 JSON object protocol
                var dict = parsed as Dictionary<string, object>;
                if (dict != null)
                {
                    HandleV2Message(dict);
                }
            }
            catch (Exception ex)
            {
                Log.Warn("OnWebMessageJson parse error: " + ex.Message + " raw=" + jsonText);
            }
        }

        private void HandleV2Message(Dictionary<string, object> msg)
        {
            object typeObj;
            if (!msg.TryGetValue("type", out typeObj) || typeObj == null) return;
            string type = typeObj.ToString();

            switch (type)
            {
                case "ready":
                {
                    string ver = ReadStr(msg, "version", "");
                    Log.Info("JS ready (version=" + ver + ")");
                    _jsReady = true;
                    FlushOutgoingQueue();
                    break;
                }
                case "phase":
                {
                    string name = ReadStr(msg, "name", "");
                    string t = ReadStr(msg, "t", "");
                    Log.Info("JS phase: " + name + " t=" + t);
                    break;
                }
                case "waiting":
                {
                    Log.Info("JS entered waiting state at " + _runClock.ElapsedMilliseconds + "ms");
                    break;
                }
                case "exit-start":
                {
                    Log.Info("JS exit-start at " + _runClock.ElapsedMilliseconds + "ms");
                    EnableClickThrough();
                    if (!_previewMode) FocusDetectedOrSearchedApp();
                    break;
                }
                case "fade":
                {
                    int durationMs = ReadInt(msg, "durationMs", 280);
                    string easing = ReadStr(msg, "easing", "easeOutCubic");
                    EnableClickThrough();
                    if (!_previewMode) FocusDetectedOrSearchedApp();
                    StartNativeFade(durationMs, easing);
                    break;
                }
                case "animation":
                {
                    string animId = ReadStr(msg, "id", "gemini-hello");
                    bool fb = false;
                    object fbObj;
                    if (msg.TryGetValue("fallback", out fbObj) && fbObj is bool) fb = (bool)fbObj;
                    string fbReason = ReadStr(msg, "fallbackReason", "");
                    RunResult.AnimationId = animId;
                    RunResult.Fallback = fb;
                    RunResult.FallbackReason = fbReason;
                    Log.Info(string.Format("JS animation started: id={0} fallback={1} reason={2}", animId, fb, fbReason));
                    break;
                }
                case "error":
                {
                    string stage = ReadStr(msg, "stage", "");
                    string animId = ReadStr(msg, "animationId", "");
                    string errMsg = ReadStr(msg, "message", "");
                    Log.Error(string.Format("JS animation error [{0}] ({1}): {2}", stage, animId, errMsg));
                    break;
                }
                case "log":
                {
                    string lvl = ReadStr(msg, "level", "info");
                    string animId = ReadStr(msg, "animationId", "");
                    string m = ReadStr(msg, "message", "");
                    string full = "[" + animId + "] " + m;
                    if (lvl == "error") Log.Error(full);
                    else if (lvl == "warn") Log.Warn(full);
                    else Log.Info(full);
                    break;
                }
                case "lint-result":
                {
                    string animId = ReadStr(msg, "animationId", "");
                    object resObj;
                    if (!string.IsNullOrEmpty(animId) && msg.TryGetValue("result", out resObj) && resObj is Dictionary<string, object>)
                    {
                        AnimationCatalog.SaveLintResult(animId, (Dictionary<string, object>)resObj);
                        Log.Info("Saved lint result for animation: " + animId);
                    }
                    break;
                }
                case "done":
                {
                    string reason = ReadStr(msg, "reason", "completed");
                    string avgFrame = ReadStr(msg, "avgFrameMs", "");
                    string maxFrame = ReadStr(msg, "maxFrameMs", "");
                    string fps = ReadStr(msg, "fps", "");
                    double avgVal, maxVal;
                    if (double.TryParse(avgFrame, NumberStyles.Float, CultureInfo.InvariantCulture, out avgVal)) RunResult.AvgFrameMs = avgVal;
                    if (double.TryParse(maxFrame, NumberStyles.Float, CultureInfo.InvariantCulture, out maxVal)) RunResult.MaxFrameMs = maxVal;
                    Log.Info(string.Format("JS done (reason={0}, fps={1}, avgFrameMs={2}, maxFrameMs={3})", reason, fps, avgFrame, maxFrame));
                    if (RunResult.ExitReason == "completed" || string.IsNullOrEmpty(RunResult.ExitReason))
                    {
                        RunResult.ExitReason = reason;
                    }
                    if (reason == "completed" || reason == "skipped" || reason == "app-timeout")
                    {
                        RunResult.ShouldIncrementPlayCount = true;
                    }
                    if (!_fadeStarted)
                    {
                        FinishAndClose();
                    }
                    break;
                }
            }
        }

        private void EnableClickThrough()
        {
            if (_clickThroughEnabled || !IsHandleCreated) return;
            _clickThroughEnabled = true;
            try
            {
                int ex = NativeMethods.GetWindowLong(Handle, NativeMethods.GWL_EXSTYLE);
                NativeMethods.SetWindowLong(Handle, NativeMethods.GWL_EXSTYLE, ex | NativeMethods.WS_EX_TRANSPARENT);
            }
            catch { }
        }

        private void UpdateWebViewBounds()
        {
            if (_controller == null) return;
            try
            {
                _controller.put_Bounds(new RECT
                {
                    Left = 0,
                    Top = 0,
                    Right = ClientSize.Width,
                    Bottom = ClientSize.Height
                });
            }
            catch { }
        }

        private void CloseSafely()
        {
            if (_closing) return;
            _closing = true;
            if (InvokeRequired)
            {
                try { BeginInvoke(new Action(Close)); } catch { }
            }
            else
            {
                try { Close(); } catch { }
            }
        }

        private static string ReadStr(Dictionary<string, object> dict, string key, string def)
        {
            object v;
            return (dict.TryGetValue(key, out v) && v != null) ? v.ToString() : def;
        }

        private static int ReadInt(Dictionary<string, object> dict, string key, int def)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            try { return Convert.ToInt32(v, CultureInfo.InvariantCulture); }
            catch { return def; }
        }

        private sealed class EnvHandler : ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler
        {
            private readonly SplashForm _owner;
            public EnvHandler(SplashForm owner) { _owner = owner; }
            public void Invoke(int errorCode, ICoreWebView2Environment createdEnvironment)
            {
                _owner.OnEnvironmentCreated(errorCode, createdEnvironment);
            }
        }

        private sealed class ControllerHandler : ICoreWebView2CreateCoreWebView2ControllerCompletedHandler
        {
            private readonly SplashForm _owner;
            public ControllerHandler(SplashForm owner) { _owner = owner; }
            public void Invoke(int errorCode, ICoreWebView2Controller createdController)
            {
                _owner.OnControllerCreated(errorCode, createdController);
            }
        }

        private sealed class MessageHandler : ICoreWebView2WebMessageReceivedEventHandler
        {
            private readonly SplashForm _owner;
            public MessageHandler(SplashForm owner) { _owner = owner; }
            public void Invoke(ICoreWebView2 sender, ICoreWebView2WebMessageReceivedEventArgs args)
            {
                try
                {
                    string json;
                    args.get_WebMessageAsJson(out json);
                    if (!string.IsNullOrEmpty(json))
                    {
                        _owner.OnWebMessageJson(json);
                    }
                }
                catch { }
            }
        }
    }
}
