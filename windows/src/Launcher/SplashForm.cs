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
        public int WebviewReadyMs = -1;
        public int FirstFrameMs = -1;
        public int ClickThroughMs = -1;
        public string FailedPackageReason = "";
        public string Mode = "";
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
        private readonly System.Windows.Forms.Timer _firstFrameTimer;
        private readonly System.Windows.Forms.Timer _simulateReadyTimer;

        private readonly Queue<string> _outgoingQueue = new Queue<string>();

        private ICoreWebView2Controller _controller;
        private ICoreWebView2 _webview;
        private const string UserAssetFilter = "https://user.agsplash.example/*";
        private EventRegistrationToken _msgToken, _navToken, _failedToken, _keyToken, _resourceToken, _navStartingToken;
        private bool _resourcesRegistered;
        private ICoreWebView2Environment _environment;
        private bool _messagesRegistered, _navigationRegistered, _navigationStartingRegistered, _processRegistered, _keysRegistered;
        private CallbackHandler _callbacks;
        private string _entrySource, _installedScript;
        private string _currentPackageId;
        private readonly string _selectedPackageId, _fallbackPackageId;
        private bool _firstFrameSeen, _fallbackRequested, _buttonOnly;
        private EnvHandler _envHandler;
        private ControllerHandler _ctrlHandler;
        private MessageHandler _msgHandler;

        private bool _closing;
        private bool _jsReady;
        private bool _clickThroughEnabled;
        private bool _appReadySent;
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
            Stopwatch runClock,
            string selectedPackageId,
            string fallbackPackageId)
        {
            _selectedPackageId = selectedPackageId;
            _fallbackPackageId = fallbackPackageId;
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

            _firstFrameTimer = new System.Windows.Forms.Timer();
            _firstFrameTimer.Tick += OnFirstFrameTimeout;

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
            StartFirstFrameTimer(_config.Readiness.FirstFrameTimeoutMs);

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
                SendToJs(new Dictionary<string, object> { { "type", "app-ready" } });
            }

            InitializeWebView2();
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            if (!_devMode && (e.KeyCode == Keys.Escape || (e.KeyCode == Keys.Space && !_buttonOnly)))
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
            if (!_buttonOnly) HandleUserSkip();
        }

        protected override void OnResize(EventArgs e)
        {
            base.OnResize(e);
            UpdateWebViewBounds();
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            _closing = true;
            _outgoingQueue.Clear();
            if (!_devMode) EnableClickThrough();
            RunResult.DurationMs = (int)_runClock.ElapsedMilliseconds;
            foreach (var timer in new[] { _watchdogTimer, _maxWaitTimer, _readinessTimer, _fadeTimer,
                                         _alignTimer, _firstFrameTimer, _simulateReadyTimer })
                timer.Dispose();
            if (_webview != null)
            {
                if (_messagesRegistered) TryCleanup(() => _webview.remove_WebMessageReceived(_msgToken));
                if (_navigationStartingRegistered) TryCleanup(() => _webview.remove_NavigationStarting(_navStartingToken));
                if (_navigationRegistered) TryCleanup(() => _webview.remove_NavigationCompleted(_navToken));
                if (_processRegistered) TryCleanup(() => _webview.remove_ProcessFailed(_failedToken));
                if (_resourcesRegistered)
                {
                    TryCleanup(() => _webview.remove_WebResourceRequested(_resourceToken));
                    TryCleanup(() => _webview.RemoveWebResourceRequestedFilter(UserAssetFilter, 0));
                }
                if (_installedScript != null) TryCleanup(() => _webview.RemoveScriptToExecuteOnDocumentCreated(_installedScript));
            }
            if (_controller != null)
            {
                if (_keysRegistered) TryCleanup(() => _controller.remove_AcceleratorKeyPressed(_keyToken));
                TryCleanup(() => _controller.Close());
            }
            ReleaseCom(_webview);
            ReleaseCom(_controller);
            ReleaseCom(_environment);
            _webview = null;
            _controller = null;
            _environment = null;
            base.OnFormClosing(e);
        }

        private static void TryCleanup(Action action)
        {
            try { action(); }
            catch (Exception ex) { Log.Warn("WebView cleanup: " + ex.Message); }
        }

        private static void ReleaseCom(object value)
        {
            if (value != null && Marshal.IsComObject(value)) TryCleanup(() => Marshal.ReleaseComObject(value));
        }

        protected override void WndProc(ref Message message)
        {
            const int parentNotify = 0x0210;
            const int leftButtonDown = 0x0201;
            const int rightButtonDown = 0x0204;
            int childEvent = unchecked((int)message.WParam.ToInt64()) & 0xffff;
            if (message.Msg == parentNotify && !_buttonOnly && !_devMode &&
                (childEvent == leftButtonDown || childEvent == rightButtonDown)) HandleUserSkip();
            base.WndProc(ref message);
            const int displayChange = 0x007e;
            if (message.Msg == displayChange && !_devMode && !_closing && !_fadeStarted)
            {
                var screen = Screen.FromRectangle(Bounds);
                if (_isFullScreen) Bounds = screen.Bounds;
                else if (!Array.Exists(Screen.AllScreens, monitor => monitor.WorkingArea.IntersectsWith(Bounds)))
                {
                    var area = screen.WorkingArea;
                    Bounds = new Rectangle(area.Left, area.Top, Math.Min(Width, area.Width), Math.Min(Height, area.Height));
                }
            }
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

        private void HandleUserSkip()
        {
            if (_devMode || _closing || _fadeStarted) return;
            EndNative("skipped", _config.RuntimeTimings.SkipFadeMs);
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
            if (_closing || _fadeStarted) { _readinessTimer.Stop(); return; }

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
            if (_closing || _fadeStarted || !_alignInProgress)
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
            if (!_appReadySent) EndNative("app-timeout", 200);
        }

        private void OnWatchdogTick(object sender, EventArgs e)
        {
            _watchdogTimer.Stop();
            EndNative("watchdog", 200);
        }

        private void StartFirstFrameTimer(int interval)
        {
            _firstFrameTimer.Stop();
            _firstFrameTimer.Interval = interval;
            _firstFrameTimer.Start();
        }

        private void OnFirstFrameTimeout(object sender, EventArgs e)
        {
            _firstFrameTimer.Stop();
            if (_closing || _fadeStarted || _firstFrameSeen) return;
            if (_currentPackageId == _selectedPackageId && string.IsNullOrEmpty(RunResult.FailedPackageReason))
                RunResult.FailedPackageReason = "first-frame-timeout";
            int remaining = _config.Readiness.WatchdogMs - (int)_runClock.ElapsedMilliseconds;
            if (_jsReady && _currentPackageId != null && _currentPackageId != _fallbackPackageId &&
                !_fallbackRequested && remaining >= 700)
            {
                _fallbackRequested = true;
                SendToJs(new Dictionary<string, object> { { "type", "first-frame-fallback" } });
                StartFirstFrameTimer(Math.Min(_config.Readiness.FirstFrameTimeoutMs, remaining - 200));
                return;
            }
            EndNative(_jsReady ? "first-frame-timeout" : "load-timeout", 200);
        }

        private void EndNative(string reason, int durationMs)
        {
            if (_closing || _fadeStarted) return;
            RunResult.ExitReason = reason;
            RunResult.ShouldIncrementPlayCount = reason == "skipped" || reason == "app-timeout";
            if (_jsReady) SendToJs(new Dictionary<string, object> { { "type", "native-exit" } });
            StartNativeFade(durationMs, "easeOutCubic");
        }

        private void StartNativeFade(int durationMs, string easing)
        {
            if (_closing || _fadeStarted) return;
            _fadeStarted = true;
            _firstFrameTimer.Stop();
            EnableClickThrough();
            _fadeDurationMs = Math.Max(20, Math.Min(1000, durationMs));
            _fadeEasing = string.Equals(easing, "linear", StringComparison.OrdinalIgnoreCase) ? "linear" : "easeOutCubic";
            _fadeStartOpacity = Opacity;
            _fadeStartMs = _runClock.ElapsedMilliseconds;

            Log.Info(string.Format("Native fade started: durationMs={0} easing={1}", _fadeDurationMs, _fadeEasing));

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
            Hide();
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
                string dllPath = Path.Combine(Paths.RuntimeDir, "WebView2Loader.dll");
                IntPtr module = NativeMethods.LoadLibraryEx(dllPath, IntPtr.Zero, NativeMethods.LoadDllSearchFlags);
                if (module == IntPtr.Zero) throw new IOException("Could not load WebView2Loader.dll: " + Marshal.GetLastWin32Error());
                IntPtr entry = NativeMethods.GetProcAddress(module, "CreateCoreWebView2EnvironmentWithOptions");
                if (entry == IntPtr.Zero) throw new IOException("WebView2 loader export is missing.");
                var createEnv = (NativeMethods.CreateCoreWebView2EnvironmentWithOptions)Marshal.GetDelegateForFunctionPointer(
                    entry, typeof(NativeMethods.CreateCoreWebView2EnvironmentWithOptions));

                Directory.CreateDirectory(Paths.WebView2DataDir);

                _envHandler = new EnvHandler(this);
                int hr = createEnv(null, Paths.WebView2DataDir, null, _envHandler);
                Log.Info("CreateWebViewEnvironment hr=0x" + hr.ToString("X8"));
                if (hr < 0)
                {
                    EndNative("nav-failed", 200);
                }
            }
            catch (Exception ex)
            {
                Log.Error("InitializeWebView2 exception: " + ex.Message);
                EndNative("nav-failed", 200);
            }
        }

        private void OnEnvironmentCreated(int errorCode, ICoreWebView2Environment env)
        {
            Log.Info("OnEnvironmentCreated hr=0x" + errorCode.ToString("X8"));
            if (_closing || _fadeStarted) { ReleaseCom(env); return; }
            if (errorCode < 0 || env == null)
            {
                EndNative("nav-failed", 200);
                return;
            }

            try
            {
                _environment = env;
                _ctrlHandler = new ControllerHandler(this);
                env.CreateCoreWebView2Controller(Handle, _ctrlHandler);
            }
            catch (Exception ex)
            {
                Log.Error("CreateCoreWebView2Controller exception: " + ex.Message);
                EndNative("nav-failed", 200);
            }
        }

        private void OnControllerCreated(int errorCode, ICoreWebView2Controller controller)
        {
            Log.Info("OnControllerCreated hr=0x" + errorCode.ToString("X8"));
            if (_closing || _fadeStarted)
            {
                if (controller != null) TryCleanup(() => controller.Close());
                ReleaseCom(controller);
                return;
            }
            if (errorCode < 0 || controller == null)
            {
                EndNative("nav-failed", 200);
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
                    EndNative("nav-failed", 200);
                    return;
                }

                _msgHandler = new MessageHandler(this);
                _webview.add_WebMessageReceived(_msgHandler, out _msgToken);
                _messagesRegistered = true;
                _callbacks = new CallbackHandler(this);
                _webview.add_NavigationStarting(_callbacks, out _navStartingToken);
                _navigationStartingRegistered = true;
                _webview.add_NavigationCompleted(_callbacks, out _navToken);
                _navigationRegistered = true;
                _webview.add_ProcessFailed(_callbacks, out _failedToken);
                _processRegistered = true;
                controller.add_AcceleratorKeyPressed(_callbacks, out _keyToken);
                _keysRegistered = true;

                var wv3 = _forceInlineFallback ? null : (_webview as ICoreWebView2_3);
                if (wv3 != null && Directory.Exists(Paths.AssetsDir))
                {
                    Directory.CreateDirectory(Paths.UserAnimationsDir);
                    wv3.SetVirtualHostNameToFolderMapping(
                        "assets.agsplash.example",
                        Paths.AssetsDir,
                        COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND.ALLOW);
                    _webview.add_WebResourceRequested(_callbacks, out _resourceToken);
                    _resourcesRegistered = true;
                    _webview.AddWebResourceRequestedFilter(UserAssetFilter, 0);

                    _entrySource = _devMode
                        ? "https://assets.agsplash.example/runtime/dev.html"
                        : "https://assets.agsplash.example/runtime/host.html";
                    string injectScript = "window.__AG_SPLASH_CONFIG__ = " + _configJson + ";";
                    _webview.AddScriptToExecuteOnDocumentCreated(injectScript, _callbacks);
                }
                else
                {
                    Log.Info("loader=inline-fallback (ICoreWebView2_3 unavailable or forced)");
                    _entrySource = "about:blank";
                    _webview.NavigateToString(_inlineFallbackHtml ?? "<!doctype html><html><body style='background:#000'></body></html>");
                    controller.MoveFocus(0);
                }
            }
            catch (Exception ex)
            {
                Log.Error("OnControllerCreated exception: " + ex.Message);
                EndNative("nav-failed", 200);
            }
        }

        private void OnWebMessageJson(string jsonText)
        {
            if (_closing || string.IsNullOrWhiteSpace(jsonText) || System.Text.Encoding.UTF8.GetByteCount(jsonText) > 16384) return;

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
                Log.Warn("OnWebMessageJson parse error: " + ex.Message);
            }
        }

        private void HandleV2Message(Dictionary<string, object> msg)
        {
            object typeObj;
            if (!msg.TryGetValue("type", out typeObj) || typeObj == null) return;
            string type = typeObj as string;
            if (type == null || (_fadeStarted && type != "done")) return;

            switch (type)
            {
                case "ready":
                {
                    string ver = ReadStr(msg, "version", "");
                    Log.Info("JS ready (version=" + ver + ")");
                    if (_jsReady) break;
                    _jsReady = true;
                    RunResult.WebviewReadyMs = (int)_runClock.ElapsedMilliseconds;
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
                    break;
                }
                case "fade":
                {
                    int durationMs = ReadInt(msg, "durationMs", 280);
                    string easing = ReadStr(msg, "easing", "easeOutCubic");
                    EnableClickThrough();
                    string reason = ReadExitReason(msg);
                    if (reason == null) break;
                    RunResult.ExitReason = reason;
                    RunResult.ShouldIncrementPlayCount = reason == "completed" || reason == "skipped" || reason == "app-timeout";
                    StartNativeFade(durationMs, easing);
                    break;
                }
                case "skip":
                    HandleUserSkip();
                    break;
                case "animation-loading":
                {
                    var id = ReadStr(msg, "id", "");
                    if (id != _selectedPackageId && id != _fallbackPackageId && _entrySource != "about:blank") break;
                    _currentPackageId = id;
                    _buttonOnly = false;
                    _firstFrameSeen = false;
                    object isFallback;
                    if (msg.TryGetValue("fallback", out isFallback) && isFallback is bool && (bool)isFallback)
                    {
                        if (!_fallbackRequested && !_devMode) StartFirstFrameTimer(_config.Readiness.FirstFrameTimeoutMs);
                        _fallbackRequested = true;
                    }
                    break;
                }
                case "first-frame":
                {
                    string id = ReadStr(msg, "animationId", "");
                    string mode = ReadStr(msg, "mode", "");
                    object rawRender;
                    double renderMs;
                    if (_firstFrameSeen || id != _currentPackageId ||
                        (mode != "full" && mode != "compact" && mode != "minimal") ||
                        !msg.TryGetValue("renderMs", out rawRender) ||
                        !SchemaValidator.TryGetNumber(rawRender, out renderMs) || renderMs < 0) break;
                    _firstFrameSeen = true;
                    RunResult.Mode = mode;
                    if (RunResult.FirstFrameMs < 0) RunResult.FirstFrameMs = (int)_runClock.ElapsedMilliseconds;
                    _firstFrameTimer.Stop();
                    Log.Info("First frame: " + id + ", mode=" + mode + ", elapsed=" + _runClock.ElapsedMilliseconds + "ms");
                    _buttonOnly = ReadStr(msg, "skipBehavior", "") == "buttonOnly";
                    break;
                }
                case "animation":
                {
                    string animId = ReadStr(msg, "id", "gemini-hello");
                    bool fb = false;
                    object fbObj;
                    if (msg.TryGetValue("fallback", out fbObj) && fbObj is bool) fb = (bool)fbObj;
                    string fbReason = ReadStr(msg, "fallbackReason", "");
                    if (animId != _currentPackageId) break;
                    RunResult.AnimationId = animId;
                    if (fb) { RunResult.Fallback = true; RunResult.FallbackReason = fbReason; }
                    else if (_entrySource == "about:blank" && animId != _selectedPackageId)
                    { RunResult.Fallback = true; RunResult.FallbackReason = "inline-runtime"; }
                    Log.Info(string.Format("JS animation started: id={0} fallback={1} reason={2}", animId, fb, fbReason));
                    break;
                }
                case "error":
                {
                    string stage = ReadStr(msg, "stage", "");
                    string animId = ReadStr(msg, "animationId", "");
                    string errMsg = ReadStr(msg, "message", "");
                    if (animId != _currentPackageId || Array.IndexOf(new[] { "load", "preload", "mount", "render", "exit", "first-frame" }, stage) < 0) break;
                    if (errMsg.Length > 256) errMsg = errMsg.Substring(0, 256);
                    if (animId == _selectedPackageId) RunResult.FailedPackageReason = stage + ": " + errMsg;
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
                    if (!_devMode) break;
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
                    string reason = ReadExitReason(msg);
                    if (reason == null) break;
                    string avgFrame = ReadStr(msg, "avgFrameMs", "");
                    string maxFrame = ReadStr(msg, "maxFrameMs", "");
                    string fps = ReadStr(msg, "fps", "");
                    double avgVal, maxVal;
                    if (double.TryParse(avgFrame, NumberStyles.Float, CultureInfo.InvariantCulture, out avgVal) &&
                        avgVal >= 0 && !double.IsInfinity(avgVal)) RunResult.AvgFrameMs = avgVal;
                    if (double.TryParse(maxFrame, NumberStyles.Float, CultureInfo.InvariantCulture, out maxVal) &&
                        maxVal >= 0 && !double.IsInfinity(maxVal)) RunResult.MaxFrameMs = maxVal;
                    Log.Info(string.Format("JS done (reason={0}, fps={1}, avgFrameMs={2}, maxFrameMs={3})", reason, fps, avgFrame, maxFrame));
                    if (!_fadeStarted)
                    {
                        RunResult.ExitReason = reason;
                        RunResult.ShouldIncrementPlayCount = reason == "completed" || reason == "skipped" || reason == "app-timeout";
                        StartNativeFade(200, "easeOutCubic");
                    }
                    break;
                }
            }
        }

        private static byte[] ReadUserAsset(string url, string method, out int status, out string mime)
        {
            const int byteLimit = 10 * 1024 * 1024;
            status = 403;
            mime = "application/octet-stream";
            Uri uri;
            if (method != "GET" || !Uri.TryCreate(url, UriKind.Absolute, out uri) ||
                uri.Scheme != "https" || uri.Host != "user.agsplash.example" || !uri.IsDefaultPort) return null;
            try
            {
                string relative = Uri.UnescapeDataString(uri.AbsolutePath).TrimStart('/');
                int slash = relative.IndexOf('/');
                if (slash < 1 || relative.Contains("\\") || relative.Contains(":") ||
                    Array.IndexOf(relative.Split('/'), "..") >= 0) return null;
                string root = Path.GetFullPath(Paths.UserAnimationsDir);
                if ((File.GetAttributes(root) & FileAttributes.ReparsePoint) != 0) return null;
                string package = Path.Combine(root, relative.Substring(0, slash));
                string target;
                if (!AnimationCatalog.TryResolveSafeRelative(package, relative.Substring(slash + 1), out target)) return null;
                using (var file = new FileStream(target, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete))
                {
                    var actual = new System.Text.StringBuilder(1024);
                    uint written = NativeMethods.GetFinalPathNameByHandle(file.SafeFileHandle, actual, (uint)actual.Capacity, 0);
                    string expected = @"\\?\" + package.TrimEnd('\\') + "\\";
                    if (written == 0 || written >= actual.Capacity ||
                        !actual.ToString().StartsWith(expected, StringComparison.OrdinalIgnoreCase)) return null;
                    if (file.Length > byteLimit) { status = 413; return null; }
                    var data = new byte[(int)file.Length];
                    int offset = 0;
                    while (offset < data.Length)
                    {
                        int read = file.Read(data, offset, data.Length - offset);
                        if (read == 0) { status = 404; return null; }
                        offset += read;
                    }
                    status = 200;
                    switch (Path.GetExtension(target).ToLowerInvariant())
                    {
                        case ".js": case ".mjs": mime = "application/javascript; charset=utf-8"; break;
                        case ".json": mime = "application/json; charset=utf-8"; break;
                        case ".css": mime = "text/css; charset=utf-8"; break;
                        case ".svg": mime = "image/svg+xml"; break;
                        case ".png": mime = "image/png"; break;
                        case ".gif": mime = "image/gif"; break;
                        case ".webp": mime = "image/webp"; break;
                        case ".jpg": case ".jpeg": mime = "image/jpeg"; break;
                        case ".woff": mime = "font/woff"; break;
                        case ".woff2": mime = "font/woff2"; break;
                    }
                    return data;
                }
            }
            catch (IOException) { status = 404; return null; }
            catch (UnauthorizedAccessException) { return null; }
            catch (ArgumentException) { return null; }
        }

        private static string ReadExitReason(Dictionary<string, object> msg)
        {
            string reason = ReadStr(msg, "reason", "completed");
            return Array.IndexOf(new[] { "completed", "skipped", "app-timeout", "load-timeout", "first-frame-timeout", "render-crash" }, reason) >= 0
                ? reason : null;
        }

        private void EnableClickThrough()
        {
            if (_clickThroughEnabled || !IsHandleCreated) return;
            _clickThroughEnabled = true;
            RunResult.ClickThroughMs = (int)_runClock.ElapsedMilliseconds;
            try
            {
                int ex = NativeMethods.GetWindowLong(Handle, NativeMethods.GWL_EXSTYLE);
                NativeMethods.SetWindowLong(Handle, NativeMethods.GWL_EXSTYLE, ex | NativeMethods.WS_EX_TRANSPARENT);
            }
            catch { }
            if (!_previewMode && !_devMode) FocusDetectedOrSearchedApp();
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

        private sealed class CallbackHandler : ICoreWebView2NavigationCompletedEventHandler, ICoreWebView2NavigationStartingEventHandler,
            ICoreWebView2ProcessFailedEventHandler, ICoreWebView2ScriptInstalledHandler,
            ICoreWebView2AcceleratorKeyPressedEventHandler, ICoreWebView2WebResourceRequestedEventHandler
        {
            private readonly SplashForm _owner;
            public CallbackHandler(SplashForm owner) { _owner = owner; }

            public void Invoke(ICoreWebView2 sender, ICoreWebView2NavigationStartingEventArgs args)
            {
                string uri;
                args.get_Uri(out uri);
                bool inline = _owner._entrySource == "about:blank" &&
                    (uri == "about:blank" || (uri != null && uri.StartsWith("data:text/html", StringComparison.Ordinal)));
                if (!inline && !string.Equals(uri, _owner._entrySource, StringComparison.Ordinal)) args.put_Cancel(true);
            }

            public void Invoke(ICoreWebView2 sender, ICoreWebView2NavigationCompletedEventArgs args)
            {
                bool success;
                args.get_IsSuccess(out success);
                if (!success)
                {
                    int status;
                    args.get_WebErrorStatus(out status);
                    if (status != 14) _owner.EndNative("nav-failed", 200); // OPERATION_CANCELED
                }
            }

            public void Invoke(ICoreWebView2 sender, ICoreWebView2ProcessFailedEventArgs args)
            {
                int kind;
                args.get_ProcessFailedKind(out kind);
                // Browser, main renderer, or unresponsive renderer.
                if (kind <= 2) _owner.EndNative("render-crash", 200);
            }

            public void Invoke(int errorCode, string scriptId)
            {
                if (_owner._closing || _owner._fadeStarted) return;
                if (errorCode < 0) { _owner.EndNative("nav-failed", 200); return; }
                _owner._installedScript = scriptId;
                _owner._webview.Navigate(_owner._entrySource);
                _owner._controller.MoveFocus(0);
            }

            public void Invoke(ICoreWebView2 sender, ICoreWebView2WebResourceRequestedEventArgs args)
            {
                if (_owner._closing || _owner._fadeStarted) return;
                ICoreWebView2WebResourceRequest request = null;
                ICoreWebView2WebResourceResponse response = null;
                IntPtr stream = IntPtr.Zero;
                try
                {
                    args.get_Request(out request);
                    string url, method, mime;
                    request.get_Uri(out url);
                    request.get_Method(out method);
                    int status;
                    byte[] data = ReadUserAsset(url, method, out status, out mime);
                    if (data != null && data.Length > 0)
                    {
                        stream = NativeMethods.SHCreateMemStream(data, (uint)data.Length);
                        if (stream == IntPtr.Zero) status = 500;
                    }
                    string reason = status == 200 ? "OK" : status == 403 ? "Forbidden" :
                        status == 404 ? "Not Found" : status == 413 ? "Content Too Large" : "Internal Server Error";
                    string headers = "Content-Type: " + mime +
                        "\r\nAccess-Control-Allow-Origin: https://assets.agsplash.example\r\nCache-Control: no-store";
                    _owner._environment.CreateWebResourceResponse(stream, status, reason, headers, out response);
                    args.put_Response(response);
                }
                catch (Exception ex) { Log.Warn("Unable to serve animation resource: " + ex.Message); }
                finally
                {
                    if (stream != IntPtr.Zero) Marshal.Release(stream);
                    ReleaseCom(response);
                    ReleaseCom(request);
                }
            }

            public void Invoke(ICoreWebView2Controller sender, ICoreWebView2AcceleratorKeyPressedEventArgs args)
            {
                if (_owner._devMode || _owner._closing || _owner._fadeStarted) return;
                uint key;
                int kind;
                args.get_VirtualKey(out key);
                args.get_KeyEventKind(out kind);
                if (kind != 0 || (key != 27 && (key != 32 || _owner._buttonOnly))) return;
                args.put_Handled(true);
                _owner.BeginInvoke(new Action(_owner.HandleUserSkip));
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
                    string source;
                    args.get_Source(out source);
                    if (!string.Equals(source, _owner._entrySource, StringComparison.Ordinal)) return;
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
