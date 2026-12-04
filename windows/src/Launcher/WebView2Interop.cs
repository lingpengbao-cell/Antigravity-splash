using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32;

namespace AntigravitySplashLauncher
{
    #region WebView2 Native COM Declarations (Zero External DLL Dependencies)

    [StructLayout(LayoutKind.Sequential)]
    internal struct RECT
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;

        public int Width { get { return Right - Left; } }
        public int Height { get { return Bottom - Top; } }
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct POINT
    {
        public int X;
        public int Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct COREWEBVIEW2_COLOR
    {
        public byte A;
        public byte R;
        public byte G;
        public byte B;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct EventRegistrationToken
    {
        public long Value;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct PROPERTYKEY
    {
        public Guid fmtid;
        public uint pid;
    }

    [StructLayout(LayoutKind.Explicit, Size = 24)]
    internal struct PROPVARIANT
    {
        [FieldOffset(0)] public ushort vt;
        [FieldOffset(8)] public IntPtr ptrVal;
    }

    [ComImport]
    [Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IPropertyStore
    {
        [PreserveSig] int GetCount(out uint cProps);
        [PreserveSig] int GetAt(uint iProp, out PROPERTYKEY pkey);
        [PreserveSig] int GetValue(ref PROPERTYKEY key, out PROPVARIANT pv);
        [PreserveSig] int SetValue(ref PROPERTYKEY key, ref PROPVARIANT pv);
        [PreserveSig] int Commit();
    }

    [ComImport]
    [Guid("4e8a3389-c9d8-4bd2-b6b5-124fee6cc14d")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler
    {
        void Invoke([MarshalAs(UnmanagedType.Error)] int errorCode, ICoreWebView2Environment createdEnvironment);
    }

    [ComImport]
    [Guid("b96d755e-0319-4e92-a296-23436f46a1fc")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface ICoreWebView2Environment
    {
        void CreateCoreWebView2Controller(
            IntPtr parentWindow,
            ICoreWebView2CreateCoreWebView2ControllerCompletedHandler handler);
    }

    [ComImport]
    [Guid("6c4819f3-c9b7-4260-8127-c9f5bde7f68c")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface ICoreWebView2CreateCoreWebView2ControllerCompletedHandler
    {
        void Invoke([MarshalAs(UnmanagedType.Error)] int errorCode, ICoreWebView2Controller createdController);
    }

    [ComImport]
    [Guid("4d00c0d1-9434-4eb6-8078-8697a560334f")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface ICoreWebView2Controller
    {
        void get_IsVisible([MarshalAs(UnmanagedType.Bool)] out bool isVisible);
        void put_IsVisible([MarshalAs(UnmanagedType.Bool)] bool isVisible);
        void get_Bounds(out RECT bounds);
        void put_Bounds(RECT bounds);
        void get_ZoomFactor(out double zoomFactor);
        void put_ZoomFactor(double zoomFactor);
        void add_ZoomFactorChanged(IntPtr eventHandler, out EventRegistrationToken token);
        void remove_ZoomFactorChanged(EventRegistrationToken token);
        void SetBoundsAndZoomFactor(RECT bounds, double zoomFactor);
        void MoveFocus(int reason);
        void add_MoveFocusRequested(IntPtr eventHandler, out EventRegistrationToken token);
        void remove_MoveFocusRequested(EventRegistrationToken token);
        void add_GotFocus(IntPtr eventHandler, out EventRegistrationToken token);
        void remove_GotFocus(EventRegistrationToken token);
        void add_LostFocus(IntPtr eventHandler, out EventRegistrationToken token);
        void remove_LostFocus(EventRegistrationToken token);
        void add_AcceleratorKeyPressed(IntPtr eventHandler, out EventRegistrationToken token);
        void remove_AcceleratorKeyPressed(EventRegistrationToken token);
        void get_ParentWindow(out IntPtr parentWindow);
        void put_ParentWindow(IntPtr parentWindow);
        void NotifyParentWindowPositionChanged();
        void Close();
        void get_CoreWebView2(out ICoreWebView2 coreWebView2);
    }

    [ComImport]
    [Guid("c979903e-d4ca-4228-92eb-47ee3fa96eab")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface ICoreWebView2Controller2
    {
        void get_IsVisible([MarshalAs(UnmanagedType.Bool)] out bool isVisible);
        void put_IsVisible([MarshalAs(UnmanagedType.Bool)] bool isVisible);
        void get_Bounds(out RECT bounds);
        void put_Bounds(RECT bounds);
        void get_ZoomFactor(out double zoomFactor);
        void put_ZoomFactor(double zoomFactor);
        void add_ZoomFactorChanged(IntPtr eventHandler, out EventRegistrationToken token);
        void remove_ZoomFactorChanged(EventRegistrationToken token);
        void SetBoundsAndZoomFactor(RECT bounds, double zoomFactor);
        void MoveFocus(int reason);
        void add_MoveFocusRequested(IntPtr eventHandler, out EventRegistrationToken token);
        void remove_MoveFocusRequested(EventRegistrationToken token);
        void add_GotFocus(IntPtr eventHandler, out EventRegistrationToken token);
        void remove_GotFocus(EventRegistrationToken token);
        void add_LostFocus(IntPtr eventHandler, out EventRegistrationToken token);
        void remove_LostFocus(EventRegistrationToken token);
        void add_AcceleratorKeyPressed(IntPtr eventHandler, out EventRegistrationToken token);
        void remove_AcceleratorKeyPressed(EventRegistrationToken token);
        void get_ParentWindow(out IntPtr parentWindow);
        void put_ParentWindow(IntPtr parentWindow);
        void NotifyParentWindowPositionChanged();
        void Close();
        void get_CoreWebView2(out ICoreWebView2 coreWebView2);

        void get_DefaultBackgroundColor(out COREWEBVIEW2_COLOR backgroundColor);
        void put_DefaultBackgroundColor(COREWEBVIEW2_COLOR backgroundColor);
    }

    internal enum COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND
    {
        DENY = 0,
        ALLOW = 1,
        DENY_CORS = 2
    }

    [ComImport]
    [Guid("76eceacb-0462-4d94-ac83-423a6793775e")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface ICoreWebView2
    {
        void get_Settings(out IntPtr settings);
        void get_Source([MarshalAs(UnmanagedType.LPWStr)] out string uri);
        void Navigate([MarshalAs(UnmanagedType.LPWStr)] string uri);
        void NavigateToString([MarshalAs(UnmanagedType.LPWStr)] string htmlContent);
        void add_NavigationStarting(IntPtr h, out EventRegistrationToken t);
        void remove_NavigationStarting(EventRegistrationToken t);
        void add_ContentLoading(IntPtr h, out EventRegistrationToken t);
        void remove_ContentLoading(EventRegistrationToken t);
        void add_SourceChanged(IntPtr h, out EventRegistrationToken t);
        void remove_SourceChanged(EventRegistrationToken t);
        void add_HistoryChanged(IntPtr h, out EventRegistrationToken t);
        void remove_HistoryChanged(EventRegistrationToken t);
        void add_NavigationCompleted(IntPtr h, out EventRegistrationToken t);
        void remove_NavigationCompleted(EventRegistrationToken t);
        void add_FrameNavigationStarting(IntPtr h, out EventRegistrationToken t);
        void remove_FrameNavigationStarting(EventRegistrationToken t);
        void add_FrameNavigationCompleted(IntPtr h, out EventRegistrationToken t);
        void remove_FrameNavigationCompleted(EventRegistrationToken t);
        void add_ScriptDialogOpening(IntPtr h, out EventRegistrationToken t);
        void remove_ScriptDialogOpening(EventRegistrationToken t);
        void add_PermissionRequested(IntPtr h, out EventRegistrationToken t);
        void remove_PermissionRequested(EventRegistrationToken t);
        void add_ProcessFailed(IntPtr h, out EventRegistrationToken t);
        void remove_ProcessFailed(EventRegistrationToken t);
        void AddScriptToExecuteOnDocumentCreated([MarshalAs(UnmanagedType.LPWStr)] string javaScript, IntPtr handler);
        void RemoveScriptToExecuteOnDocumentCreated([MarshalAs(UnmanagedType.LPWStr)] string id);
        void ExecuteScript([MarshalAs(UnmanagedType.LPWStr)] string javaScript, IntPtr handler);
        void CapturePreview(int imageFormat, IntPtr imageStream, IntPtr handler);
        void Reload();
        void PostWebMessageAsJson([MarshalAs(UnmanagedType.LPWStr)] string json);
        void PostWebMessageAsString([MarshalAs(UnmanagedType.LPWStr)] string msg);
        void add_WebMessageReceived(ICoreWebView2WebMessageReceivedEventHandler handler, out EventRegistrationToken token);
        void remove_WebMessageReceived(EventRegistrationToken token);
        void CallDevToolsProtocolMethod([MarshalAs(UnmanagedType.LPWStr)] string m, [MarshalAs(UnmanagedType.LPWStr)] string p, IntPtr h);
        void get_BrowserProcessId(out uint value);
        void get_CanGoBack([MarshalAs(UnmanagedType.Bool)] out bool v);
        void get_CanGoForward([MarshalAs(UnmanagedType.Bool)] out bool v);
        void GoBack();
        void GoForward();
        void GetDevToolsProtocolEventReceiver([MarshalAs(UnmanagedType.LPWStr)] string e, out IntPtr r);
        void Stop();
        void add_NewWindowRequested(IntPtr h, out EventRegistrationToken t);
        void remove_NewWindowRequested(EventRegistrationToken t);
        void add_DocumentTitleChanged(IntPtr h, out EventRegistrationToken t);
        void remove_DocumentTitleChanged(EventRegistrationToken t);
        void get_DocumentTitle([MarshalAs(UnmanagedType.LPWStr)] out string title);
        void AddHostObjectToScript([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr obj);
        void RemoveHostObjectFromScript([MarshalAs(UnmanagedType.LPWStr)] string name);
        void OpenDevToolsWindow();
        void add_ContainsFullScreenElementChanged(IntPtr h, out EventRegistrationToken t);
        void remove_ContainsFullScreenElementChanged(EventRegistrationToken t);
        void get_ContainsFullScreenElement([MarshalAs(UnmanagedType.Bool)] out bool v);
        void add_WebResourceRequested(IntPtr h, out EventRegistrationToken t);
        void remove_WebResourceRequested(EventRegistrationToken t);
        void AddWebResourceRequestedFilter([MarshalAs(UnmanagedType.LPWStr)] string uri, int ctx);
        void RemoveWebResourceRequestedFilter([MarshalAs(UnmanagedType.LPWStr)] string uri, int ctx);
        void add_WindowCloseRequested(IntPtr h, out EventRegistrationToken t);
        void remove_WindowCloseRequested(EventRegistrationToken t);
    }

    [ComImport]
    [Guid("A0D6DF20-3B92-416D-AA0C-437A9C727857")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface ICoreWebView2_3
    {
        // ICoreWebView2 (58)
        void get_Settings(out IntPtr settings);
        void get_Source([MarshalAs(UnmanagedType.LPWStr)] out string uri);
        void Navigate([MarshalAs(UnmanagedType.LPWStr)] string uri);
        void NavigateToString([MarshalAs(UnmanagedType.LPWStr)] string htmlContent);
        void add_NavigationStarting(IntPtr h, out EventRegistrationToken t);
        void remove_NavigationStarting(EventRegistrationToken t);
        void add_ContentLoading(IntPtr h, out EventRegistrationToken t);
        void remove_ContentLoading(EventRegistrationToken t);
        void add_SourceChanged(IntPtr h, out EventRegistrationToken t);
        void remove_SourceChanged(EventRegistrationToken t);
        void add_HistoryChanged(IntPtr h, out EventRegistrationToken t);
        void remove_HistoryChanged(EventRegistrationToken t);
        void add_NavigationCompleted(IntPtr h, out EventRegistrationToken t);
        void remove_NavigationCompleted(EventRegistrationToken t);
        void add_FrameNavigationStarting(IntPtr h, out EventRegistrationToken t);
        void remove_FrameNavigationStarting(EventRegistrationToken t);
        void add_FrameNavigationCompleted(IntPtr h, out EventRegistrationToken t);
        void remove_FrameNavigationCompleted(EventRegistrationToken t);
        void add_ScriptDialogOpening(IntPtr h, out EventRegistrationToken t);
        void remove_ScriptDialogOpening(EventRegistrationToken t);
        void add_PermissionRequested(IntPtr h, out EventRegistrationToken t);
        void remove_PermissionRequested(EventRegistrationToken t);
        void add_ProcessFailed(IntPtr h, out EventRegistrationToken t);
        void remove_ProcessFailed(EventRegistrationToken t);
        void AddScriptToExecuteOnDocumentCreated([MarshalAs(UnmanagedType.LPWStr)] string javaScript, IntPtr handler);
        void RemoveScriptToExecuteOnDocumentCreated([MarshalAs(UnmanagedType.LPWStr)] string id);
        void ExecuteScript([MarshalAs(UnmanagedType.LPWStr)] string javaScript, IntPtr handler);
        void CapturePreview(int imageFormat, IntPtr imageStream, IntPtr handler);
        void Reload();
        void PostWebMessageAsJson([MarshalAs(UnmanagedType.LPWStr)] string json);
        void PostWebMessageAsString([MarshalAs(UnmanagedType.LPWStr)] string msg);
        void add_WebMessageReceived(ICoreWebView2WebMessageReceivedEventHandler handler, out EventRegistrationToken token);
        void remove_WebMessageReceived(EventRegistrationToken token);
        void CallDevToolsProtocolMethod([MarshalAs(UnmanagedType.LPWStr)] string m, [MarshalAs(UnmanagedType.LPWStr)] string p, IntPtr h);
        void get_BrowserProcessId(out uint value);
        void get_CanGoBack([MarshalAs(UnmanagedType.Bool)] out bool v);
        void get_CanGoForward([MarshalAs(UnmanagedType.Bool)] out bool v);
        void GoBack();
        void GoForward();
        void GetDevToolsProtocolEventReceiver([MarshalAs(UnmanagedType.LPWStr)] string e, out IntPtr r);
        void Stop();
        void add_NewWindowRequested(IntPtr h, out EventRegistrationToken t);
        void remove_NewWindowRequested(EventRegistrationToken t);
        void add_DocumentTitleChanged(IntPtr h, out EventRegistrationToken t);
        void remove_DocumentTitleChanged(EventRegistrationToken t);
        void get_DocumentTitle([MarshalAs(UnmanagedType.LPWStr)] out string title);
        void AddHostObjectToScript([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr obj);
        void RemoveHostObjectFromScript([MarshalAs(UnmanagedType.LPWStr)] string name);
        void OpenDevToolsWindow();
        void add_ContainsFullScreenElementChanged(IntPtr h, out EventRegistrationToken t);
        void remove_ContainsFullScreenElementChanged(EventRegistrationToken t);
        void get_ContainsFullScreenElement([MarshalAs(UnmanagedType.Bool)] out bool v);
        void add_WebResourceRequested(IntPtr h, out EventRegistrationToken t);
        void remove_WebResourceRequested(EventRegistrationToken t);
        void AddWebResourceRequestedFilter([MarshalAs(UnmanagedType.LPWStr)] string uri, int ctx);
        void RemoveWebResourceRequestedFilter([MarshalAs(UnmanagedType.LPWStr)] string uri, int ctx);
        void add_WindowCloseRequested(IntPtr h, out EventRegistrationToken t);
        void remove_WindowCloseRequested(EventRegistrationToken t);
        // ICoreWebView2_2 (7)
        void add_WebResourceResponseReceived(IntPtr h, out EventRegistrationToken t);
        void remove_WebResourceResponseReceived(EventRegistrationToken t);
        void NavigateWithWebResourceRequest(IntPtr request);
        void add_DOMContentLoaded(IntPtr h, out EventRegistrationToken t);
        void remove_DOMContentLoaded(EventRegistrationToken t);
        void get_CookieManager(out IntPtr cm);
        void get_Environment(out IntPtr env);
        // ICoreWebView2_3 (5)
        void TrySuspend(IntPtr handler);
        void Resume();
        void get_IsSuspended([MarshalAs(UnmanagedType.Bool)] out bool isSuspended);
        void SetVirtualHostNameToFolderMapping(
            [MarshalAs(UnmanagedType.LPWStr)] string hostName,
            [MarshalAs(UnmanagedType.LPWStr)] string folderPath,
            COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND accessKind);
        void ClearVirtualHostNameToFolderMapping([MarshalAs(UnmanagedType.LPWStr)] string hostName);
    }

    [ComImport]
    [Guid("57213f19-00e6-49fa-8e07-898ea01ecbd2")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface ICoreWebView2WebMessageReceivedEventHandler
    {
        void Invoke(ICoreWebView2 sender, ICoreWebView2WebMessageReceivedEventArgs args);
    }

    [ComImport]
    [Guid("0f99a40c-e962-4207-9e92-e3d542eff849")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface ICoreWebView2WebMessageReceivedEventArgs
    {
        void get_Source([MarshalAs(UnmanagedType.LPWStr)] out string source);
        void get_WebMessageAsJson([MarshalAs(UnmanagedType.LPWStr)] out string webMessageAsJson);
        [PreserveSig]
        int TryGetWebMessageAsString([MarshalAs(UnmanagedType.LPWStr)] out string webMessageAsString);
    }

    #endregion

    internal static class NativeMethods
    {
        public static readonly IntPtr DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = new IntPtr(-4);
        public const uint LOAD_WITH_ALTERED_SEARCH_PATH = 0x00000008;
        public const int GWL_EXSTYLE = -20;
        public const int WS_EX_TRANSPARENT = 0x00000020;
        public const int WS_EX_LAYERED = 0x00080000;
        public const int WS_EX_TOOLWINDOW = 0x00000080;
        public const int SW_RESTORE = 9;
        public const uint GW_OWNER = 4;
        public const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;
        public const int DWMWA_EXTENDED_FRAME_BOUNDS = 9;
        public const int DWMWA_CLOAKED = 14;
        public const int DWMWA_WINDOW_CORNER_PREFERENCE = 33;
        public const int DWMWCP_DONOTROUND = 1;
        public const int DWMWCP_ROUND = 2;
        public static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
        public const uint SWP_SHOWWINDOW = 0x0040;
        public const uint SPI_GETCLIENTAREAANIMATION = 0x1042;
        public const uint MONITOR_DEFAULTTONEAREST = 2;
        public const int MDT_EFFECTIVE_DPI = 0;

        public static PROPERTYKEY PKEY_AppUserModel_ID = new PROPERTYKEY
        {
            fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"),
            pid = 5
        };

        [UnmanagedFunctionPointer(CallingConvention.StdCall, CharSet = CharSet.Unicode)]
        public delegate int CreateWebViewEnvironmentWithOptionsInternalDelegate(
            [MarshalAs(UnmanagedType.Bool)] bool checkRunningInstance,
            int runtimeType,
            [MarshalAs(UnmanagedType.LPWStr)] string userDataFolder,
            [MarshalAs(UnmanagedType.IUnknown)] object environmentOptions,
            ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler handler);

        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll")]
        public static extern bool SetProcessDpiAwarenessContext(IntPtr dpiFlag);

        [DllImport("user32.dll")]
        public static extern bool SetProcessDPIAware();

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern IntPtr LoadLibraryEx(string lpFileName, IntPtr hFile, uint dwFlags);

        [DllImport("kernel32.dll", CharSet = CharSet.Ansi, SetLastError = true)]
        public static extern IntPtr GetProcAddress(IntPtr hModule, string procName);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, uint dwProcessId);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern bool QueryFullProcessImageName(IntPtr hProcess, int dwFlags, StringBuilder lpExeName, ref int lpdwSize);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool CloseHandle(IntPtr hObject);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern int GetWindowLong(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);

        [DllImport("user32.dll")]
        public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll")]
        public static extern bool IsWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool IsZoomed(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetWindowTextLength(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool AllowSetForegroundWindow(int dwProcessId);

        [DllImport("user32.dll")]
        public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, out bool pvParam, uint fWinIni);

        [DllImport("user32.dll")]
        public static extern IntPtr MonitorFromPoint(POINT pt, uint dwFlags);

        [DllImport("user32.dll")]
        public static extern IntPtr MonitorFromRect(ref RECT lprc, uint dwFlags);

        [DllImport("shcore.dll")]
        public static extern int GetDpiForMonitor(IntPtr hmonitor, int dpiType, out uint dpiX, out uint dpiY);

        [DllImport("dwmapi.dll")]
        public static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out int pvAttribute, int cbAttribute);

        [DllImport("dwmapi.dll")]
        public static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out RECT pvAttribute, int cbAttribute);

        [DllImport("dwmapi.dll")]
        public static extern int DwmSetWindowAttribute(IntPtr hwnd, int dwAttribute, ref int pvAttribute, int cbAttribute);

        [DllImport("shell32.dll")]
        public static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid riid, out IPropertyStore ppv);

        [DllImport("ole32.dll")]
        public static extern int PropVariantClear(ref PROPVARIANT pvar);

        public static string FindEmbeddedBrowserWebViewDll()
        {
            string archDir = Environment.Is64BitProcess ? "x64" : "x86";
            var roots = new[]
            {
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "Microsoft", "EdgeWebView", "Application"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Microsoft", "EdgeWebView", "Application"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "Microsoft", "Edge", "Application"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Microsoft", "Edge", "Application")
            };

            string[] regPaths =
            {
                @"SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}",
                @"SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}"
            };

            foreach (var hive in new[] { Registry.LocalMachine, Registry.CurrentUser })
            {
                foreach (var regPath in regPaths)
                {
                    try
                    {
                        using (var key = hive.OpenSubKey(regPath))
                        {
                            string pv = key != null ? key.GetValue("pv") as string : null;
                            if (!string.IsNullOrEmpty(pv))
                            {
                                foreach (var root in roots)
                                {
                                    string candidate = Path.Combine(root, pv, "EBWebView", archDir, "EmbeddedBrowserWebView.dll");
                                    if (File.Exists(candidate)) return candidate;
                                }
                            }
                        }
                    }
                    catch { }
                }
            }

            foreach (var root in roots)
            {
                if (!Directory.Exists(root)) continue;
                try
                {
                    var dirs = new List<string>(Directory.GetDirectories(root));
                    dirs.Sort(StringComparer.OrdinalIgnoreCase);
                    dirs.Reverse();
                    foreach (var dir in dirs)
                    {
                        string candidate = Path.Combine(dir, "EBWebView", archDir, "EmbeddedBrowserWebView.dll");
                        if (File.Exists(candidate)) return candidate;
                    }
                }
                catch { }
            }

            return null;
        }
    }
}
