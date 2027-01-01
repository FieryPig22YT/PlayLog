using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net.Sockets;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace Playlog
{
    static class Program
    {
        [STAThread]
        static void Main(string[] args)
        {
            bool own = false;
            Mutex mutex = null;
            try
            {
                mutex = new Mutex(true, @"Local\PlaylogTray", out own);
            }
            catch (AbandonedMutexException)
            {
                own = true;
            }
            bool background = false;
            bool recovered = false;
            foreach (string arg in args)
            {
                if (arg == "--background" || arg == "--tray") background = true;
                if (arg == "--recover") recovered = true;
            }
            if (!own)
            {
                try
                {
                    EventWaitHandle.OpenExisting(@"Local\PlaylogShow").Set();
                }
                catch { }
                // Stuck host: mutex held but tracker dead after a bad restart/update.
                if (!WaitForPort(1200))
                {
                    KillOtherPlaylogHosts();
                    Thread.Sleep(450);
                    try { if (mutex != null) mutex.Dispose(); } catch { }
                    mutex = null;
                    own = false;
                    try
                    {
                        mutex = new Mutex(true, @"Local\PlaylogTray", out own);
                    }
                    catch (AbandonedMutexException)
                    {
                        own = true;
                    }
                }
                if (!own) return;
            }
            if (!recovered) PlaylogWindow.ClearRecoverMarker();
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new PlaylogWindow(background, recovered, mutex));
        }

        static bool WaitForPort(int timeoutMs)
        {
            int steps = Math.Max(1, timeoutMs / 150);
            for (int i = 0; i < steps; i++)
            {
                if (PortOpen()) return true;
                Thread.Sleep(150);
            }
            return PortOpen();
        }

        static bool PortOpen()
        {
            return PlaylogWindow.PortOpen();
        }

        static void KillOtherPlaylogHosts()
        {
            int self = Process.GetCurrentProcess().Id;
            try
            {
                foreach (Process proc in Process.GetProcessesByName("Playlog"))
                {
                    try
                    {
                        if (proc.Id == self) continue;
                        proc.Kill();
                    }
                    catch { }
                    finally
                    {
                        try { proc.Dispose(); } catch { }
                    }
                }
            }
            catch { }
        }
    }

    sealed class PlaylogWindow : Form
    {
        readonly string root;
        readonly Mutex mutex;
        readonly bool startHidden;
        bool recoveryPending;
        readonly EventWaitHandle showRequest;
        readonly NotifyIcon tray;
        System.Windows.Forms.Timer trayTimer;
        ToolStripMenuItem traySessionItem;
        ToolStripSeparator traySessionSeparator;
        bool trayPolling;
        readonly Label status;
        WebView2 view;
        bool shown;
        bool quitting;
        bool appNavigated;
        bool trackerKickoff;
        bool exitAnimating;
        bool webViewHooked;
        bool appPainted;
        bool appNavigationSucceeded;
        bool trackingAppNavigation;
        ulong appNavigationId;
        bool bootFailsafeArmed;
        bool historyLocked;
        bool restoringApp;
        bool recovering;
        bool restartPromptOpen;
        string lastNavigationUri;
        BackMessageFilter backFilter;
        Process trackerProc;
        int trackerStarts;
        readonly object trackerLock = new object();
        int appNavTries;
        int navWatchGen;
        int bootFailsafeGen;
        int paintPollGen;
        Color chromeBg = Color.FromArgb(6, 10, 24);
        Color chromeText = Color.FromArgb(238, 243, 255);
        Color chromeAccent = Color.FromArgb(92, 225, 255);
        bool chromeDark = true;
        const int DwmwaUseImmersiveDarkMode = 20;
        const int DwmwaUseImmersiveDarkModeLegacy = 19;
        const int DwmwaBorderColor = 34;
        const int DwmwaCaptionColor = 35;
        const int DwmwaTextColor = 36;

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
        const string AppUrl = "http://127.0.0.1:48123/";
        const string ReadyUrl = "http://127.0.0.1:48123/api/ready";
        const int WmXButtonDown = 0x020B;
        const int WmXButtonUp = 0x020C;
        const int WmAppCommand = 0x0319;
        const int XButton1 = 1;
        const int AppCommandBrowserBackward = 1;
        const string HistoryLockScript =
            "(function(){if(window.__playlogStayOnApp)return;window.__playlogStayOnApp=true;" +
            "function stay(){try{history.replaceState({playlog:1},'',location.href);history.pushState({playlog:1},'',location.href);}catch(e){}}" +
            "stay();window.addEventListener('popstate',stay);})();";

        public PlaylogWindow(bool background, bool recovered, Mutex mutex)
        {
            this.mutex = mutex;
            startHidden = background;
            recoveryPending = recovered;
            root = Path.GetDirectoryName(Application.ExecutablePath);
            Text = "Playlog";
            Width = 1280;
            Height = 840;
            MinimumSize = new Size(480, 420);
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = chromeBg;
            string iconPath = Path.Combine(root, "playlog.ico");
            if (File.Exists(iconPath)) Icon = new Icon(iconPath);

            status = new Label();
            status.Dock = DockStyle.Fill;
            status.TextAlign = ContentAlignment.MiddleCenter;
            status.ForeColor = chromeAccent;
            status.BackColor = chromeBg;
            status.Font = new Font("Segoe UI", 16f);
            status.Text = "Starting Playlog…";

            view = CreateWebView();
            Controls.Add(view);
            Controls.Add(status);
            status.BringToFront();

            tray = new NotifyIcon();
            tray.Icon = Icon != null ? Icon : SystemIcons.Application;
            tray.Text = "Playlog";
            tray.Visible = true;
            ContextMenuStrip menu = new ContextMenuStrip();
            ToolStripMenuItem openItem = new ToolStripMenuItem("Open Playlog");
            openItem.Click += delegate { ShowPlaylog(); };
            ToolStripMenuItem restartItem = new ToolStripMenuItem("Restart Playlog");
            restartItem.Click += delegate { RestartClient(); };
            ToolStripMenuItem quitItem = new ToolStripMenuItem("Quit");
            quitItem.Click += delegate { Quit(); };
            traySessionItem = new ToolStripMenuItem();
            traySessionItem.Enabled = false;
            traySessionItem.Visible = false;
            traySessionSeparator = new ToolStripSeparator();
            traySessionSeparator.Visible = false;
            menu.Items.Add(traySessionItem);
            menu.Items.Add(traySessionSeparator);
            menu.Items.Add(openItem);
            menu.Items.Add(restartItem);
            menu.Items.Add(quitItem);
            tray.ContextMenuStrip = menu;
            ApplyTrayTheme(menu);
            tray.DoubleClick += delegate { ShowPlaylog(); };
            trayTimer = new System.Windows.Forms.Timer();
            trayTimer.Interval = 15000;
            trayTimer.Tick += delegate { PollTraySession(); };
            trayTimer.Start();
            menu.Opening += delegate { PollTraySession(); };
            ApplyChromeTheme();

            backFilter = new BackMessageFilter(this);
            Application.AddMessageFilter(backFilter);

            showRequest = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\PlaylogShow");
            Thread waiter = new Thread(WaitForShow);
            waiter.IsBackground = true;
            waiter.Start();
            UpdateStartupLink();
        }

        WebView2 CreateWebView()
        {
            WebView2 next = new WebView2();
            next.Dock = DockStyle.Fill;
            next.DefaultBackgroundColor = chromeBg;
            return next;
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            ApplyChromeTheme();
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            ApplyChromeTheme();
            if (startHidden && !shown) Hide();
            KickoffTracker();
            BeginInvoke(new Action(OpenSplashThenApp));
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (!quitting && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                Hide();
                SyncWebViewMemory();
                return;
            }
            base.OnFormClosing(e);
        }

        protected override void OnVisibleChanged(EventArgs e)
        {
            base.OnVisibleChanged(e);
            SyncWebViewMemory();
        }

        protected override void OnResize(EventArgs e)
        {
            base.OnResize(e);
            SyncWebViewMemory();
        }

        bool WebViewIdle()
        {
            return !Visible || WindowState == FormWindowState.Minimized;
        }

        async void SyncWebViewMemory()
        {
            try
            {
                if (quitting || view == null || view.CoreWebView2 == null || !appPainted) return;
                if (WebViewIdle())
                {
                    try { view.CoreWebView2.MemoryUsageTargetLevel = CoreWebView2MemoryUsageTargetLevel.Low; } catch { }
                    try { await view.CoreWebView2.TrySuspendAsync(); } catch { }
                    ReportUiHidden(true);
                }
                else
                {
                    ReportUiHidden(false);
                    try { view.CoreWebView2.Resume(); } catch { }
                    try { view.CoreWebView2.MemoryUsageTargetLevel = CoreWebView2MemoryUsageTargetLevel.Normal; } catch { }
                    try { view.CoreWebView2.ExecuteScriptAsync("window.refreshPlaylog && window.refreshPlaylog()"); } catch { }
                }
            }
            catch { }
        }

        void ReportUiHidden(bool hidden)
        {
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    System.Net.HttpWebRequest request = (System.Net.HttpWebRequest)System.Net.WebRequest.Create("http://127.0.0.1:48123/api/ui");
                    request.Method = "POST";
                    request.Proxy = null;
                    request.Timeout = 1500;
                    request.ReadWriteTimeout = 1500;
                    request.ContentType = "application/json; charset=utf-8";
                    byte[] body = System.Text.Encoding.UTF8.GetBytes(hidden ? "{\"hidden\":true}" : "{\"hidden\":false}");
                    request.ContentLength = body.Length;
                    using (Stream stream = request.GetRequestStream())
                    {
                        stream.Write(body, 0, body.Length);
                    }
                    using (System.Net.WebResponse response = request.GetResponse()) { }
                }
                catch { }
            });
        }

        void PollTraySession()
        {
            if (trayPolling || quitting || IsDisposed || !IsHandleCreated) return;
            trayPolling = true;
            ThreadPool.QueueUserWorkItem(delegate
            {
                string tooltip = "Playlog";
                string session = "";
                try
                {
                    System.Net.HttpWebRequest request = (System.Net.HttpWebRequest)System.Net.WebRequest.Create("http://127.0.0.1:48123/api/tray");
                    request.Proxy = null;
                    request.Timeout = 3000;
                    request.ReadWriteTimeout = 3000;
                    using (System.Net.WebResponse response = request.GetResponse())
                    using (StreamReader reader = new StreamReader(response.GetResponseStream(), System.Text.Encoding.UTF8))
                    {
                        string json = reader.ReadToEnd();
                        if (Regex.IsMatch(json, "\"playing\"\\s*:\\s*true"))
                        {
                            tooltip = ReadTrayJsonString(json, "tooltip");
                            session = ReadTrayJsonString(json, "menu");
                        }
                    }
                }
                catch { }
                try
                {
                    BeginInvoke(new Action(delegate
                    {
                        trayPolling = false;
                        if (quitting || IsDisposed) return;
                        try
                        {
                            if (String.IsNullOrEmpty(tooltip)) tooltip = "Playlog";
                            if (tooltip.Length > 63)
                            {
                                int length = Char.IsHighSurrogate(tooltip[62]) ? 62 : 63;
                                tooltip = tooltip.Substring(0, length);
                            }
                            if (tray.Text != tooltip) tray.Text = tooltip;
                            bool playing = !String.IsNullOrEmpty(session);
                            traySessionItem.Text = playing ? "Session: " + session.Replace("&", "&&") : "";
                            traySessionItem.Visible = playing;
                            traySessionSeparator.Visible = playing;
                        }
                        catch { }
                    }));
                }
                catch { trayPolling = false; }
            });
        }

        static string ReadTrayJsonString(string json, string key)
        {
            Match match = Regex.Match(json, "\"" + key + "\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"");
            if (!match.Success) return "";
            return Regex.Replace(match.Groups[1].Value, @"\\(u[0-9a-fA-F]{4}|.)", delegate(Match escape)
            {
                string value = escape.Groups[1].Value;
                if (value.Length == 5 && value[0] == 'u')
                    return ((char)Convert.ToInt32(value.Substring(1), 16)).ToString();
                switch (value)
                {
                    case "n":
                    case "r":
                    case "t":
                    case "b":
                    case "f":
                        return " ";
                    default:
                        return value;
                }
            });
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            if (trayTimer != null)
            {
                trayTimer.Stop();
                trayTimer.Dispose();
            }
            tray.Visible = false;
            tray.Dispose();
            try { if (backFilter != null) Application.RemoveMessageFilter(backFilter); } catch { }
            try { mutex.ReleaseMutex(); } catch { }
            base.OnFormClosed(e);
        }

        void WaitForShow()
        {
            while (showRequest.WaitOne())
            {
                try { BeginInvoke(new Action(ShowPlaylog)); } catch { }
            }
        }

        void ShowPlaylog()
        {
            shown = true;
            Show();
            WindowState = FormWindowState.Normal;
            Activate();
            AskForUpdate();
            SyncWebViewMemory();
        }

        void AskForUpdate()
        {
            try
            {
                if (view != null && view.CoreWebView2 != null)
                    view.CoreWebView2.ExecuteScriptAsync("window.checkPlaylogUpdate && window.checkPlaylogUpdate()");
            }
            catch { }
        }

        void KickoffTracker()
        {
            if (trackerKickoff) return;
            trackerKickoff = true;
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    if (!PortOpen()) StartTracker();
                }
                catch { }
            });
        }

        void ForceShowForError()
        {
            try
            {
                shown = true;
                Show();
                WindowState = FormWindowState.Normal;
                Activate();
            }
            catch { }
        }

        void ShowStatus(string message)
        {
            ForceShowForError();
            status.Text = message;
            status.Visible = true;
            status.BringToFront();
        }

        async void OpenSplashThenApp()
        {
            try
            {
                KickoffTracker();
                status.Text = "Starting Playlog…";
                status.Visible = true;
                status.BringToFront();
                await StartWebViewWithFallback();
                HookWebView();
                // Do not NavigateToString a host splash. The shipped 1.4.20 host stayed on that
                // in-memory document when the later http:// navigation was cancelled/retried.
                // Keep the WinForms status until the real UI URL paints; the SPA has its own boot.
                status.Text = "Starting Playlog…";
                status.Visible = true;
                status.BringToFront();
                ArmBootFailsafe();
                ThreadPool.QueueUserWorkItem(delegate { WaitForTrackerThenNavigate(); });
            }
            catch
            {
                RecoverFromFailure();
            }
        }

        void HookWebView()
        {
            if (webViewHooked || view == null || view.CoreWebView2 == null) return;
            webViewHooked = true;
            view.CoreWebView2.Settings.AreDevToolsEnabled = false;
            view.CoreWebView2.Settings.AreDefaultContextMenusEnabled = false;
            try { view.CoreWebView2.Settings.IsSwipeNavigationEnabled = false; } catch { }
            try { view.CoreWebView2.MemoryUsageTargetLevel = CoreWebView2MemoryUsageTargetLevel.Normal; } catch { }
            try { view.CoreWebView2.AddScriptToExecuteOnDocumentCreatedAsync(HistoryLockScript); } catch { }
            // Paint is confirmed from the loopback document, including a successful
            // NavigationCompleted when Source is still catching up.
            view.CoreWebView2.NavigationStarting += OnNavigationStarting;
            view.CoreWebView2.NavigationCompleted += OnNavigationCompleted;
            view.CoreWebView2.SourceChanged += OnSourceChanged;
            view.CoreWebView2.HistoryChanged += OnHistoryChanged;
            view.CoreWebView2.ProcessFailed += OnWebViewProcessFailed;
            view.CoreWebView2.WebMessageReceived += OnWebMessageReceived;
            HookAcceleratorKeys();
            ApplyChromeTheme();
        }

        void OnWebMessageReceived(object sender, CoreWebView2WebMessageReceivedEventArgs e)
        {
            try
            {
                string json = e.WebMessageAsJson ?? "";
                if (json.IndexOf("\"chrome\"", StringComparison.OrdinalIgnoreCase) < 0 &&
                    json.IndexOf("chrome", StringComparison.OrdinalIgnoreCase) < 0) return;
                bool dark = json.IndexOf("\"dark\":true", StringComparison.OrdinalIgnoreCase) >= 0
                    || json.IndexOf("\"dark\": true", StringComparison.OrdinalIgnoreCase) >= 0;
                if (json.IndexOf("\"dark\":false", StringComparison.OrdinalIgnoreCase) >= 0
                    || json.IndexOf("\"dark\": false", StringComparison.OrdinalIgnoreCase) >= 0) dark = false;
                Color bg = ParseChromeColor(json, "bg", chromeBg);
                Color text = ParseChromeColor(json, "text", chromeText);
                chromeDark = dark;
                chromeBg = bg;
                chromeText = text;
                chromeAccent = dark ? Color.FromArgb(92, 225, 255) : text;
                if (InvokeRequired) BeginInvoke(new Action(ApplyChromeTheme));
                else ApplyChromeTheme();
            }
            catch { }
        }

        static Color ParseChromeColor(string json, string key, Color fallback)
        {
            try
            {
                Match match = Regex.Match(json ?? "", "\"" + key + "\"\\s*:\\s*\"(#[0-9A-Fa-f]{6})\"");
                if (!match.Success) return fallback;
                return ColorTranslator.FromHtml(match.Groups[1].Value);
            }
            catch
            {
                return fallback;
            }
        }

        static int ColorRef(Color color)
        {
            return color.R | (color.G << 8) | (color.B << 16);
        }

        void ApplyChromeTheme()
        {
            BackColor = chromeBg;
            if (status != null)
            {
                status.BackColor = chromeBg;
                status.ForeColor = chromeAccent;
            }
            if (view != null)
            {
                try { view.DefaultBackgroundColor = chromeBg; } catch { }
            }
            if (tray != null && tray.ContextMenuStrip != null) ApplyTrayTheme(tray.ContextMenuStrip);
            if (!IsHandleCreated) return;
            int dark = chromeDark ? 1 : 0;
            try
            {
                if (DwmSetWindowAttribute(Handle, DwmwaUseImmersiveDarkMode, ref dark, 4) != 0)
                    DwmSetWindowAttribute(Handle, DwmwaUseImmersiveDarkModeLegacy, ref dark, 4);
            }
            catch { }
            int caption = ColorRef(chromeBg);
            int text = ColorRef(chromeText);
            int border = ColorRef(chromeBg);
            try { DwmSetWindowAttribute(Handle, DwmwaCaptionColor, ref caption, 4); } catch { }
            try { DwmSetWindowAttribute(Handle, DwmwaTextColor, ref text, 4); } catch { }
            try { DwmSetWindowAttribute(Handle, DwmwaBorderColor, ref border, 4); } catch { }
        }

        void ApplyTrayTheme(ContextMenuStrip menu)
        {
            if (menu == null) return;
            menu.BackColor = chromeBg;
            menu.ForeColor = chromeText;
            menu.RenderMode = ToolStripRenderMode.System;
            foreach (ToolStripItem item in menu.Items)
            {
                item.BackColor = chromeBg;
                item.ForeColor = chromeText;
            }
        }

        void HookAcceleratorKeys()
        {
            // This WinForms build keeps the controller private; hook Back keys if the event exists.
            try
            {
                FieldInfo field = view.GetType().GetField("_coreWebView2Controller", BindingFlags.Instance | BindingFlags.NonPublic);
                if (field == null) return;
                object controller = field.GetValue(view);
                if (controller == null) return;
                EventInfo ev = controller.GetType().GetEvent("AcceleratorKeyPressed");
                if (ev == null) return;
                ev.AddEventHandler(controller, new EventHandler<CoreWebView2AcceleratorKeyPressedEventArgs>(OnAcceleratorKeyPressed));
            }
            catch { }
        }

        void OnAcceleratorKeyPressed(object sender, CoreWebView2AcceleratorKeyPressedEventArgs e)
        {
            try
            {
                // Browser Back, and Alt+Left, must not leave the Playlog document.
                if (e.VirtualKey == 0xA6 || (e.VirtualKey == 0x25 && e.KeyEventKind == CoreWebView2KeyEventKind.SystemKeyDown))
                {
                    e.Handled = true;
                }
            }
            catch { }
        }

        void OnNavigationStarting(object sender, CoreWebView2NavigationStartingEventArgs e)
        {
            try
            {
                string uri = e.Uri ?? "";
                lastNavigationUri = uri;
                if (IsAppDocument(uri))
                {
                    // Match the later completion to this navigation. A stale
                    // about:blank completion must not count as the library.
                    appNavigationId = e.NavigationId;
                    trackingAppNavigation = true;
                    return;
                }
                trackingAppNavigation = false;
                appNavigationSucceeded = false;
                if (!appNavigated && !appPainted) return;
                e.Cancel = true;
                BeginInvoke(new Action(RestoreMainScreen));
            }
            catch { }
        }

        void OnHistoryChanged(object sender, object e)
        {
            try
            {
                if (AppDocumentLoaded())
                {
                    if (appPainted) KeepMainScreen();
                    return;
                }
                if (appNavigated || appPainted) BeginInvoke(new Action(RestoreMainScreen));
            }
            catch { }
        }

        void OnSourceChanged(object sender, CoreWebView2SourceChangedEventArgs e)
        {
            try
            {
                if (MaybeFinishAppPaint()) return;
                if (appPainted || appNavigated) RestoreMainScreen();
            }
            catch { }
        }

        void OnNavigationCompleted(object sender, CoreWebView2NavigationCompletedEventArgs e)
        {
            try
            {
                // A successful loopback navigation means the library document is up,
                // even if CoreWebView2.Source is still blank or stale.
                if (trackingAppNavigation && e.NavigationId == appNavigationId)
                    appNavigationSucceeded = e.IsSuccess;
                // Handoff is ready-poll → Navigate(AppUrl). Do not treat cancel/success
                // as the splash→app gate; splash completion can fire after Navigate.
                if (MaybeFinishAppPaint()) return;
                // Keep the status overlay until the loopback UI is the current document.
                status.Text = "Starting Playlog…";
                status.Visible = true;
                status.BringToFront();
            }
            catch { }
        }

        static bool IsAppDocument(string source)
        {
            if (string.IsNullOrEmpty(source)) return false;
            return source.IndexOf("127.0.0.1:48123", StringComparison.OrdinalIgnoreCase) >= 0
                || source.IndexOf("localhost:48123", StringComparison.OrdinalIgnoreCase) >= 0;
        }

        string CurrentDocumentSource()
        {
            try
            {
                if (view != null && view.CoreWebView2 != null)
                {
                    string core = view.CoreWebView2.Source ?? "";
                    if (!string.IsNullOrEmpty(core) && !string.Equals(core, "about:blank", StringComparison.OrdinalIgnoreCase))
                        return core;
                }
            }
            catch { }
            try
            {
                if (view != null && view.Source != null)
                {
                    string control = view.Source.ToString();
                    if (!string.IsNullOrEmpty(control) && !string.Equals(control, "about:blank", StringComparison.OrdinalIgnoreCase))
                        return control;
                }
            }
            catch { }
            return "";
        }

        bool AppDocumentLoaded()
        {
            try
            {
                if (view == null || view.CoreWebView2 == null) return false;
                if (IsAppDocument(CurrentDocumentSource())) return true;
                return appNavigationSucceeded && IsAppDocument(lastNavigationUri);
            }
            catch { return false; }
        }

        bool MaybeFinishAppPaint()
        {
            if (!AppDocumentLoaded()) return false;
            bool firstPaint = !appPainted;
            appNavigated = true;
            appPainted = true;
            recoveryPending = false;
            recovering = false;
            restartPromptOpen = false;
            ClearRecoverMarker();
            status.Visible = false;
            // Drop any boot failsafe that was armed before this document painted.
            if (firstPaint) bootFailsafeGen++;
            KeepMainScreen();
            SyncWebViewMemory();
            return true;
        }

        internal bool ShouldBlockBack()
        {
            return appNavigated || appPainted;
        }

        internal void OnBackButton()
        {
            try
            {
                if (!ShouldBlockBack()) return;
                if (!AppDocumentLoaded()) RestoreMainScreen();
                else KeepMainScreen();
            }
            catch { }
        }

        void KeepMainScreen()
        {
            if (historyLocked) return;
            if (view == null || view.CoreWebView2 == null || !AppDocumentLoaded()) return;
            historyLocked = true;
            try { view.CoreWebView2.ExecuteScriptAsync(HistoryLockScript); } catch { }
            try { view.CoreWebView2.CallDevToolsProtocolMethodAsync("Page.resetNavigationHistory", "{}"); } catch { }
        }

        void RestoreMainScreen()
        {
            if (quitting || restoringApp) return;
            restoringApp = true;
            historyLocked = false;
            try
            {
                if (MaybeFinishAppPaint()) return;
                if (view == null || view.CoreWebView2 == null) return;
                appNavigated = true;
                view.CoreWebView2.Navigate(AppUrl);
                StartPaintPoll();
            }
            catch { }
            finally { restoringApp = false; }
        }

        void OnWebViewProcessFailed(object sender, CoreWebView2ProcessFailedEventArgs e)
        {
            try
            {
                BeginInvoke(new Action(delegate
                {
                    appNavigated = false;
                    appPainted = false;
                    appNavigationSucceeded = false;
                    trackingAppNavigation = false;
                    historyLocked = false;
                    webViewHooked = false;
                    RecoverFromFailure();
                }));
            }
            catch { }
        }

        void RecoverFromFailure()
        {
            if (InvokeRequired)
            {
                try { BeginInvoke(new Action(RecoverFromFailure)); } catch { }
                return;
            }
            if (quitting) return;
            // The library can already be on screen while Source lags or a failsafe
            // timer is still running. That is a successful start, not a recovery.
            if (appPainted)
            {
                status.Visible = false;
                return;
            }
            if (AppDocumentLoaded())
            {
                MaybeFinishAppPaint();
                return;
            }
            if (recovering) return;
            recovering = true;
            bool alreadyRetried = recoveryPending || RecoverMarkerExists();
            if (!alreadyRetried)
            {
                WriteRecoverMarker();
                RelaunchDesktop();
                return;
            }
            AskWhetherToRestart();
        }

        bool FinishIfAppAlreadyShowing()
        {
            if (appPainted)
            {
                recovering = false;
                restartPromptOpen = false;
                status.Visible = false;
                return true;
            }
            if (AppDocumentLoaded()) return MaybeFinishAppPaint();
            return false;
        }

        void AskWhetherToRestart()
        {
            if (FinishIfAppAlreadyShowing()) return;
            if (restartPromptOpen) return;
            restartPromptOpen = true;
            // MessageBox runs a nested loop. Showing it from a WebView2 callback
            // leaves Yes/No unable to receive clicks, so open it after this turn.
            try
            {
                BeginInvoke(new Action(ShowRestartPrompt));
            }
            catch
            {
                restartPromptOpen = false;
                ShowRestartPrompt();
            }
        }

        void ShowRestartPrompt()
        {
            bool hidView = false;
            try
            {
                if (quitting) return;
                if (FinishIfAppAlreadyShowing()) return;
                ForceShowForError();
                ShowStatus("Playlog could not start.");
                // WebView2 owns a child HWND that can sit above the dialog and
                // swallow Yes/No. Hide it while the prompt is open.
                try
                {
                    if (view != null)
                    {
                        view.Enabled = false;
                        if (view.Visible)
                        {
                            view.Visible = false;
                            hidView = true;
                        }
                    }
                }
                catch { }
                DialogResult answer = MessageBox.Show(
                    this,
                    "Playlog could not start. Restart Playlog?",
                    "Playlog",
                    MessageBoxButtons.YesNo,
                    MessageBoxIcon.Question,
                    MessageBoxDefaultButton.Button1);
                if (answer == DialogResult.Yes)
                {
                    WriteRecoverMarker();
                    RelaunchDesktop();
                    return;
                }
                recoveryPending = true;
                recovering = false;
                ClearRecoverMarker();
                if (FinishIfAppAlreadyShowing()) return;
                ShowStatus("Playlog could not start. Restart it from the tray, or quit and open Playlog again.");
            }
            finally
            {
                if (view != null)
                {
                    try { view.Enabled = true; } catch { }
                    if (hidView)
                    {
                        try { view.Visible = true; } catch { }
                    }
                }
                restartPromptOpen = false;
            }
        }

        void RelaunchDesktop()
        {
            if (FinishIfAppAlreadyShowing())
            {
                quitting = false;
                recovering = false;
                return;
            }
            quitting = true;
            recovering = true;
            try { tray.Visible = false; } catch { }
            try { if (mutex != null) mutex.ReleaseMutex(); } catch { }
            try
            {
                ProcessStartInfo info = new ProcessStartInfo();
                info.FileName = Application.ExecutablePath;
                info.Arguments = "--recover";
                info.WorkingDirectory = root;
                info.UseShellExecute = false;
                Process.Start(info);
            }
            catch
            {
                quitting = false;
                recovering = false;
                recoveryPending = true;
                ShowStatus("Playlog could not restart. Quit from the tray, then open Playlog again.");
                return;
            }
            Close();
        }

        static string RecoverMarkerPath()
        {
            string rootDir = Path.GetDirectoryName(Application.ExecutablePath);
            return Path.Combine(rootDir, "data", "recover-attempt");
        }

        internal static void ClearRecoverMarker()
        {
            try
            {
                string path = RecoverMarkerPath();
                if (File.Exists(path)) File.Delete(path);
            }
            catch { }
        }

        static bool RecoverMarkerExists()
        {
            try { return File.Exists(RecoverMarkerPath()); }
            catch { return false; }
        }

        static void WriteRecoverMarker()
        {
            try
            {
                string path = RecoverMarkerPath();
                Directory.CreateDirectory(Path.GetDirectoryName(path));
                File.WriteAllText(path, DateTime.UtcNow.ToString("o"));
            }
            catch { }
        }

        async Task StartWebViewWithFallback()
        {
            string primary = Path.Combine(root, "data", "webview");
            string fallback = Path.Combine(root, "data", "webview-boot");
            Exception last = null;
            string[] profiles = new string[] { primary, fallback };
            for (int i = 0; i < profiles.Length; i++)
            {
                string profile = profiles[i];
                try
                {
                    if (i > 0)
                    {
                        // EnsureCoreWebView2Async can only run once per control — replace it.
                        ReplaceWebViewControl();
                    }
                    ClearWebViewLockFiles(profile);
                    Directory.CreateDirectory(profile);
                    CoreWebView2Environment env = await CoreWebView2Environment.CreateAsync(null, profile);
                    await view.EnsureCoreWebView2Async(env);
                    if (view.CoreWebView2 == null) throw new Exception("WebView2 started without a core.");
                    return;
                }
                catch (Exception ex)
                {
                    last = ex;
                    ClearWebViewLockFiles(profile);
                }
            }
            if (last != null) throw last;
            throw new Exception("WebView2 could not start.");
        }

        void ReplaceWebViewControl()
        {
            webViewHooked = false;
            try
            {
                if (view != null)
                {
                    Controls.Remove(view);
                    view.Dispose();
                }
            }
            catch { }
            view = CreateWebView();
            Controls.Add(view);
            view.SendToBack();
            status.BringToFront();
            status.Visible = true;
            appNavigationSucceeded = false;
            trackingAppNavigation = false;
            lastNavigationUri = "";
        }

        static void ClearWebViewLockFiles(string profile)
        {
            if (string.IsNullOrEmpty(profile) || !Directory.Exists(profile)) return;
            string[] names = new string[] { "lockfile", "SingletonLock", "SingletonCookie", "SingletonSocket" };
            foreach (string name in names)
            {
                try
                {
                    string path = Path.Combine(profile, name);
                    if (File.Exists(path)) File.Delete(path);
                }
                catch { }
                try
                {
                    string nested = Path.Combine(profile, "EBWebView", name);
                    if (File.Exists(nested)) File.Delete(nested);
                }
                catch { }
            }
        }

        void WaitForTrackerPort(int seconds)
        {
            DateTime deadline = DateTime.UtcNow.AddSeconds(seconds);
            while (DateTime.UtcNow < deadline && !PortOpen())
            {
                try
                {
                    if (trackerProc != null && trackerProc.HasExited && !PortOpen() && trackerStarts < 3) StartTracker();
                }
                catch { }
                Thread.Sleep(100);
            }
        }

        void WaitForTrackerThenNavigate()
        {
            try
            {
                if (!PortOpen()) StartTracker();
                WaitForTrackerPort(40);
                if (!PortOpen()) throw new Exception("Playlog could not start its tracker. Quit from the tray, then open Playlog again. See data\\tracker-start.log.");
                // Wait for GET /api/ready, then always Navigate to the app URL.
                // The failsafe still forces Navigate if this probe never answers.
                for (int i = 0; i < 80; i++)
                {
                    if (HttpReady()) break;
                    Thread.Sleep(100);
                }
                BeginInvoke(new Action(NavigateToApp));
            }
            catch
            {
                BeginInvoke(new Action(RecoverFromFailure));
            }
        }

        static bool HttpReady()
        {
            try
            {
                System.Net.HttpWebRequest request = (System.Net.HttpWebRequest)System.Net.WebRequest.Create(ReadyUrl);
                request.Method = "GET";
                request.Timeout = 400;
                request.ReadWriteTimeout = 400;
                request.KeepAlive = false;
                using (System.Net.WebResponse response = request.GetResponse())
                {
                    return true;
                }
            }
            catch { return false; }
        }

        void NavigateToApp()
        {
            try
            {
                if (quitting) return;
                if (MaybeFinishAppPaint()) return;
                if (view == null || view.CoreWebView2 == null)
                {
                    RecoverFromFailure();
                    return;
                }
                appNavigated = true;
                int gen = ++navWatchGen;
                view.CoreWebView2.Navigate(AppUrl);
                StartPaintPoll();
                ThreadPool.QueueUserWorkItem(delegate
                {
                    Thread.Sleep(4000);
                    try { BeginInvoke(new Action(delegate { OnNavWatchdog(gen); })); }
                    catch { }
                });
            }
            catch
            {
                RecoverFromFailure();
            }
        }

        void StartPaintPoll()
        {
            int gen = ++paintPollGen;
            ThreadPool.QueueUserWorkItem(delegate
            {
                for (int i = 0; i < 24; i++)
                {
                    Thread.Sleep(250);
                    try
                    {
                        BeginInvoke(new Action(delegate
                        {
                            if (gen != paintPollGen || quitting) return;
                            MaybeFinishAppPaint();
                        }));
                    }
                    catch { return; }
                }
            });
        }

        void OnNavWatchdog(int gen)
        {
            if (gen != navWatchGen || quitting) return;
            if (appPainted || MaybeFinishAppPaint()) return;
            if (appNavTries < 3)
            {
                appNavTries++;
                NavigateToApp();
                return;
            }
            ForceOpenAppUi();
        }

        void ArmBootFailsafe()
        {
            if (bootFailsafeArmed) return;
            bootFailsafeArmed = true;
            int gen = ++bootFailsafeGen;
            ThreadPool.QueueUserWorkItem(delegate
            {
                Thread.Sleep(8000);
                try { BeginInvoke(new Action(delegate { OnBootFailsafe(gen); })); }
                catch { }
            });
        }

        void OnBootFailsafe(int gen)
        {
            if (gen != bootFailsafeGen || quitting) return;
            if (appPainted || MaybeFinishAppPaint()) return;
            ForceOpenAppUi();
            ThreadPool.QueueUserWorkItem(delegate
            {
                Thread.Sleep(4000);
                try
                {
                    BeginInvoke(new Action(delegate
                    {
                        if (gen != bootFailsafeGen || quitting) return;
                        if (appPainted || MaybeFinishAppPaint()) return;
                        RecoverFromFailure();
                    }));
                }
                catch { }
            });
        }

        void ForceOpenAppUi()
        {
            try
            {
                if (quitting) return;
                if (MaybeFinishAppPaint()) return;
                if (view == null || view.CoreWebView2 == null)
                {
                    RecoverFromFailure();
                    return;
                }
                if (!PortOpen())
                {
                    try { StartTracker(); } catch { }
                }
                appNavigated = true;
                view.CoreWebView2.Navigate(AppUrl);
                StartPaintPoll();
            }
            catch
            {
                RecoverFromFailure();
            }
        }

        internal static bool PortOpen()
        {
            TcpClient client = null;
            try
            {
                client = new TcpClient();
                IAsyncResult ar = client.BeginConnect("127.0.0.1", 48123, null, null);
                if (!ar.AsyncWaitHandle.WaitOne(1000, false))
                {
                    try { client.Close(); } catch { }
                    return false;
                }
                client.EndConnect(ar);
                return client.Connected;
            }
            catch { return false; }
            finally
            {
                if (client != null) try { client.Close(); } catch { }
            }
        }

        void AppendTrackerLog(string line)
        {
            try
            {
                string dir = Path.Combine(root, "data");
                Directory.CreateDirectory(dir);
                File.AppendAllText(Path.Combine(dir, "tracker-start.log"), DateTime.UtcNow.ToString("u") + " " + line + Environment.NewLine);
            }
            catch { }
        }

        void StartTracker()
        {
            lock (trackerLock)
            {
                try
                {
                    if (trackerProc != null && !trackerProc.HasExited) return;
                }
                catch { }

                string powershell = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
                string script = Path.Combine(root, "Start-Playlog.ps1");
                if (!File.Exists(powershell)) throw new Exception("Windows PowerShell is missing, so Playlog cannot start its tracker.");
                if (!File.Exists(script)) throw new Exception("Start-Playlog.ps1 is missing. Reinstall Playlog, then open it again.");

                ProcessStartInfo info = new ProcessStartInfo();
                info.FileName = powershell;
                info.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File \"" + script + "\" -server";
                info.WorkingDirectory = root;
                info.WindowStyle = ProcessWindowStyle.Hidden;
                info.CreateNoWindow = true;
                info.UseShellExecute = false;
                info.RedirectStandardOutput = true;
                info.RedirectStandardError = true;
                trackerProc = Process.Start(info);
                trackerStarts++;
                if (trackerProc == null) throw new Exception("Playlog could not start its tracker. Quit from the tray, then open Playlog again. See data\\tracker-start.log.");
                trackerProc.OutputDataReceived += delegate(object sender, DataReceivedEventArgs e)
                {
                    if (!string.IsNullOrEmpty(e.Data)) AppendTrackerLog(e.Data);
                };
                trackerProc.ErrorDataReceived += delegate(object sender, DataReceivedEventArgs e)
                {
                    if (!string.IsNullOrEmpty(e.Data)) AppendTrackerLog(e.Data);
                };
                trackerProc.BeginOutputReadLine();
                trackerProc.BeginErrorReadLine();
                AppendTrackerLog("Started tracker pid=" + trackerProc.Id);
            }
        }

        void RestartClient()
        {
            try
            {
                System.Net.HttpWebRequest request = (System.Net.HttpWebRequest)System.Net.WebRequest.Create("http://127.0.0.1:48123/api/restart");
                request.Method = "POST";
                request.Timeout = 4000;
                request.GetResponse().Close();
            }
            catch { }
        }

        void Quit()
        {
            if (exitAnimating) return;
            quitting = true;
            exitAnimating = true;
            shown = true;
            try
            {
                Show();
                WindowState = FormWindowState.Normal;
                Activate();
            }
            catch { }
            bool animated = false;
            try
            {
                if (view != null && view.CoreWebView2 != null && appNavigated)
                {
                    view.CoreWebView2.ExecuteScriptAsync("window.playlogBeginExit && window.playlogBeginExit()");
                    animated = true;
                }
            }
            catch { }
            ThreadPool.QueueUserWorkItem(delegate
            {
                Thread.Sleep(animated ? 560 : 80);
                try { BeginInvoke(new Action(FinishQuit)); }
                catch { FinishQuit(); }
            });
        }

        void FinishQuit()
        {
            try
            {
                System.Net.HttpWebRequest request = (System.Net.HttpWebRequest)System.Net.WebRequest.Create("http://127.0.0.1:48123/api/shutdown");
                request.Method = "POST";
                request.Timeout = 4000;
                request.GetResponse().Close();
            }
            catch { }
            try { Opacity = 0; } catch { }
            Close();
        }

        void UpdateStartupLink()
        {
            try
            {
                string library = Path.Combine(root, "data", "library.json");
                bool enabled = true;
                if (File.Exists(library))
                {
                    string json = File.ReadAllText(library);
                    int at = json.IndexOf("\"launchAtLogin\"");
                    if (at >= 0)
                    {
                        int tail = json.IndexOf("true", at);
                        int falseAt = json.IndexOf("false", at);
                        if (falseAt >= 0 && (tail < 0 || falseAt < tail) && falseAt - at < 40) enabled = false;
                    }
                }
                string link = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Startup), "Playlog.lnk");
                if (!enabled)
                {
                    if (File.Exists(link)) File.Delete(link);
                    return;
                }
                Type shellType = Type.GetTypeFromProgID("WScript.Shell");
                object shell = Activator.CreateInstance(shellType);
                object shortcut = shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { link });
                Type shortcutType = shortcut.GetType();
                shortcutType.InvokeMember("TargetPath", BindingFlags.SetProperty, null, shortcut, new object[] { Application.ExecutablePath });
                shortcutType.InvokeMember("Arguments", BindingFlags.SetProperty, null, shortcut, new object[] { "--background" });
                shortcutType.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, shortcut, new object[] { root });
                shortcutType.InvokeMember("WindowStyle", BindingFlags.SetProperty, null, shortcut, new object[] { 7 });
                shortcutType.InvokeMember("Description", BindingFlags.SetProperty, null, shortcut, new object[] { "Playlog" });
                string iconPath = Path.Combine(root, "playlog.ico");
                if (File.Exists(iconPath)) shortcutType.InvokeMember("IconLocation", BindingFlags.SetProperty, null, shortcut, new object[] { iconPath });
                shortcutType.InvokeMember("Save", BindingFlags.InvokeMethod, null, shortcut, null);
            }
            catch { }
        }
    }

    sealed class BackMessageFilter : IMessageFilter
    {
        readonly PlaylogWindow window;

        public BackMessageFilter(PlaylogWindow window)
        {
            this.window = window;
        }

        public bool PreFilterMessage(ref Message m)
        {
            if (window == null || !window.ShouldBlockBack()) return false;
            if (m.Msg == 0x020B || m.Msg == 0x020C)
            {
                int button = (int)((m.WParam.ToInt64() >> 16) & 0xFFFF);
                if (button != 1) return false;
                if (m.Msg == 0x020B)
                {
                    try { window.BeginInvoke(new Action(window.OnBackButton)); } catch { }
                }
                return true;
            }
            if (m.Msg == 0x0319)
            {
                int command = (int)((m.LParam.ToInt64() >> 16) & 0x0FFF);
                if (command != 1) return false;
                try { window.BeginInvoke(new Action(window.OnBackButton)); } catch { }
                return true;
            }
            return false;
        }
    }
}
