using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net.Sockets;
using System.Reflection;
using System.Text;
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
            foreach (string arg in args)
            {
                if (arg == "--background" || arg == "--tray") background = true;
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
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new PlaylogWindow(background, mutex));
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
        readonly EventWaitHandle showRequest;
        readonly NotifyIcon tray;
        readonly Label status;
        WebView2 view;
        bool shown;
        bool quitting;
        bool appNavigated;
        bool trackerKickoff;
        bool exitAnimating;
        bool webViewHooked;
        bool appPainted;
        bool bootFailsafeArmed;
        int appNavTries;
        int navWatchGen;
        int bootFailsafeGen;
        int paintPollGen;
        const string AppUrl = "http://127.0.0.1:48123/";
        const string ReadyUrl = "http://127.0.0.1:48123/api/ready";

        public PlaylogWindow(bool background, Mutex mutex)
        {
            this.mutex = mutex;
            startHidden = background;
            root = Path.GetDirectoryName(Application.ExecutablePath);
            Text = "Playlog";
            Width = 1280;
            Height = 840;
            MinimumSize = new Size(480, 420);
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.FromArgb(6, 10, 24);
            string iconPath = Path.Combine(root, "playlog.ico");
            if (File.Exists(iconPath)) Icon = new Icon(iconPath);

            status = new Label();
            status.Dock = DockStyle.Fill;
            status.TextAlign = ContentAlignment.MiddleCenter;
            status.ForeColor = Color.FromArgb(92, 225, 255);
            status.BackColor = Color.FromArgb(6, 10, 24);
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
            menu.Items.Add(openItem);
            menu.Items.Add(restartItem);
            menu.Items.Add(quitItem);
            tray.ContextMenuStrip = menu;
            tray.DoubleClick += delegate { ShowPlaylog(); };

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
            next.DefaultBackgroundColor = Color.FromArgb(6, 10, 24);
            return next;
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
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
                return;
            }
            base.OnFormClosing(e);
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            tray.Visible = false;
            tray.Dispose();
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
                // In-memory splash (boot-host HTML + embedded mark). Avoid file:// so a missing
                // favicon or locked profile cannot leave a blank WebView after status is hidden.
                view.CoreWebView2.NavigateToString(BuildSplashHtml());
                ArmBootFailsafe();
                ThreadPool.QueueUserWorkItem(delegate { WaitForTrackerThenNavigate(); });
            }
            catch
            {
                FallBackToEdgeOrError();
            }
        }

        void HookWebView()
        {
            if (webViewHooked || view == null || view.CoreWebView2 == null) return;
            webViewHooked = true;
            view.CoreWebView2.Settings.AreDevToolsEnabled = false;
            view.CoreWebView2.Settings.AreDefaultContextMenusEnabled = false;
            // Paint is confirmed from Source / SourceChanged, not NavigationCompleted cancel.
            view.CoreWebView2.NavigationCompleted += OnNavigationCompleted;
            view.CoreWebView2.SourceChanged += OnSourceChanged;
            view.CoreWebView2.ProcessFailed += OnWebViewProcessFailed;
        }

        void OnSourceChanged(object sender, CoreWebView2SourceChangedEventArgs e)
        {
            try { MaybeFinishAppPaint(); } catch { }
        }

        void OnNavigationCompleted(object sender, CoreWebView2NavigationCompletedEventArgs e)
        {
            try
            {
                // Handoff is ready-poll → Navigate(AppUrl). Do not treat cancel/success
                // as the splash→app gate; splash completion can fire after Navigate.
                if (MaybeFinishAppPaint()) return;
                if (!appNavigated && e.IsSuccess)
                {
                    // Splash HTML painted — hide the WinForms overlay so the logo splash shows.
                    status.Visible = false;
                    return;
                }
                if (!appNavigated && !e.IsSuccess)
                {
                    status.Text = "Starting Playlog…";
                    status.Visible = true;
                    status.BringToFront();
                }
            }
            catch { }
        }

        bool AppDocumentLoaded()
        {
            try
            {
                if (view == null || view.CoreWebView2 == null) return false;
                string src = view.CoreWebView2.Source ?? "";
                return src.IndexOf("127.0.0.1:48123", StringComparison.OrdinalIgnoreCase) >= 0
                    || src.IndexOf("localhost:48123", StringComparison.OrdinalIgnoreCase) >= 0;
            }
            catch { return false; }
        }

        bool MaybeFinishAppPaint()
        {
            if (!AppDocumentLoaded()) return false;
            appNavigated = true;
            appPainted = true;
            status.Visible = false;
            return true;
        }

        void OnWebViewProcessFailed(object sender, CoreWebView2ProcessFailedEventArgs e)
        {
            try
            {
                BeginInvoke(new Action(delegate
                {
                    appNavigated = false;
                    webViewHooked = false;
                    FallBackToEdgeOrError();
                }));
            }
            catch { }
        }

        void FallBackToEdgeOrError()
        {
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    if (!PortOpen()) StartTracker();
                    for (int i = 0; i < 150 && !PortOpen(); i++) Thread.Sleep(100);
                }
                catch { }
                BeginInvoke(new Action(delegate
                {
                    if (PortOpen())
                    {
                        OpenEdge();
                        ShowStatus("WebView failed — opened Playlog in its Edge app window.");
                    }
                    else
                    {
                        ShowStatus("Playlog could not start its tracker. Quit from the tray, then open Playlog again.");
                    }
                }));
            });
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

        void WaitForTrackerThenNavigate()
        {
            try
            {
                if (!PortOpen()) StartTracker();
                for (int i = 0; i < 150 && !PortOpen(); i++) Thread.Sleep(100);
                if (!PortOpen()) throw new Exception("Playlog could not start its tracker. Quit from the tray, then open Playlog again.");
                // Wait for GET /api/ready, then always Navigate to the app URL.
                // The failsafe still forces Navigate if this probe never answers.
                for (int i = 0; i < 80; i++)
                {
                    if (HttpReady()) break;
                    Thread.Sleep(100);
                }
                BeginInvoke(new Action(NavigateToApp));
            }
            catch (Exception ex)
            {
                BeginInvoke(new Action(delegate { ShowStatus(ex.Message); }));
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
                    FallBackToEdgeOrError();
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
                FallBackToEdgeOrError();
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
            if (MaybeFinishAppPaint()) return;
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
            if (MaybeFinishAppPaint()) return;
            ForceOpenAppUi();
            ThreadPool.QueueUserWorkItem(delegate
            {
                Thread.Sleep(4000);
                try
                {
                    BeginInvoke(new Action(delegate
                    {
                        if (gen != bootFailsafeGen || quitting) return;
                        if (MaybeFinishAppPaint()) return;
                        FallBackToEdgeOrError();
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
                    FallBackToEdgeOrError();
                    return;
                }
                if (!PortOpen())
                {
                    try { StartTracker(); } catch { }
                }
                appNavigated = true;
                view.CoreWebView2.Navigate(AppUrl);
                StartPaintPoll();
                status.Visible = false;
            }
            catch
            {
                FallBackToEdgeOrError();
            }
        }

        string BuildSplashHtml()
        {
            string mark = SplashMarkDataUri();
            string host = Path.Combine(root, "web", "boot-host.html");
            if (File.Exists(host))
            {
                try
                {
                    string html = File.ReadAllText(host);
                    html = html.Replace("src=\"favicon.svg\"", "src=\"" + mark + "\"");
                    html = html.Replace("src='favicon.svg'", "src='" + mark + "'");
                    html = html.Replace("src=favicon.svg", "src=\"" + mark + "\"");
                    return html;
                }
                catch { }
            }
            return InlineSplashHtml(mark);
        }

        string SplashMarkDataUri()
        {
            try
            {
                string path = Path.Combine(root, "web", "favicon.svg");
                if (File.Exists(path))
                {
                    byte[] bytes = Encoding.UTF8.GetBytes(File.ReadAllText(path));
                    return "data:image/svg+xml;base64," + Convert.ToBase64String(bytes);
                }
            }
            catch { }
            // Lime mark fallback so the splash never opens without a logo.
            const string fallback = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 64 64\"><rect width=\"64\" height=\"64\" rx=\"16\" fill=\"#DFF25A\"/><path d=\"M25 16.5c-.9 0-1.6.7-1.6 1.6v24.2c0 1.4 1.6 2.2 2.7 1.4L45.2 31.2c1-.7 1-2.2 0-2.9L26.1 16.7c-.3-.2-.7-.2-1.1-.2z\" fill=\"#17190F\"/><rect x=\"22\" y=\"49\" width=\"22\" height=\"5\" rx=\"2.5\" fill=\"#17190F\"/></svg>";
            return "data:image/svg+xml;base64," + Convert.ToBase64String(Encoding.UTF8.GetBytes(fallback));
        }

        static string InlineSplashHtml(string markDataUri)
        {
            if (string.IsNullOrEmpty(markDataUri)) markDataUri = "";
            return "<!DOCTYPE html><html><head><meta charset=\"utf-8\" /><style>"
                + "html,body{margin:0;height:100%;background:#060a18;color:#eef3ff;font-family:Segoe UI,sans-serif;overflow:hidden}"
                + ".boot{display:grid;place-items:center;height:100%;background:radial-gradient(520px 320px at 42% 40%,rgba(92,225,255,.22),transparent 62%),#060a18}"
                + ".card{padding:36px 40px 30px;border-radius:28px;background:rgba(21,32,72,.55);border:1px solid rgba(170,210,255,.18);text-align:center;"
                + "box-shadow:0 28px 70px rgba(2,6,24,.55),0 0 60px rgba(92,225,255,.12)}"
                + ".mark{width:88px;height:88px;margin:0 auto 14px;border-radius:26px;overflow:hidden;"
                + "box-shadow:0 0 0 1px rgba(92,225,255,.35),0 0 42px rgba(92,225,255,.28);animation:logo .9s cubic-bezier(.22,1,.36,1) both}"
                + ".mark img{width:100%;height:100%;display:block;border-radius:inherit}"
                + "strong{display:block;font-size:34px;font-weight:700;letter-spacing:-.02em}"
                + "em{display:block;margin-top:8px;color:#a8b8d4;font-style:normal;letter-spacing:.12em;text-transform:uppercase;font-size:12px}"
                + ".dots{display:flex;gap:8px;justify-content:center;margin-top:18px}.dots span{width:7px;height:7px;border-radius:50%;background:#5ce1ff;"
                + "animation:b .9s infinite cubic-bezier(.28,.84,.42,1)}.dots span:nth-child(2){animation-delay:.14s}.dots span:nth-child(3){animation-delay:.28s}"
                + "@keyframes logo{from{opacity:0;transform:scale(.78) translateY(12px) rotate(-6deg)}65%{opacity:1;transform:scale(1.04) translateY(-2px)}to{opacity:1;transform:none}}"
                + "@keyframes b{0%,100%{transform:translateY(0);opacity:.55}35%{transform:translateY(-9px);opacity:1}}"
                + "</style></head><body><div class=\"boot\"><div class=\"card\">"
                + "<div class=\"mark\"><img src=\"" + markDataUri + "\" alt=\"\" /></div>"
                + "<strong>Playlog</strong><em>Local game library</em>"
                + "<div class=\"dots\"><span></span><span></span><span></span></div></div></div></body></html>";
        }

        void OpenEdge()
        {
            string edge = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "Microsoft", "Edge", "Application", "msedge.exe");
            if (!File.Exists(edge)) edge = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Microsoft", "Edge", "Application", "msedge.exe");
            if (!File.Exists(edge)) return;
            string profile = Path.Combine(root, "data", "app-window");
            Directory.CreateDirectory(profile);
            Process.Start(edge, "--app=http://127.0.0.1:48123/ --user-data-dir=\"" + profile + "\" --no-first-run --disable-extensions --disable-sync");
        }

        internal static bool PortOpen()
        {
            TcpClient client = null;
            try
            {
                client = new TcpClient();
                IAsyncResult ar = client.BeginConnect("127.0.0.1", 48123, null, null);
                if (!ar.AsyncWaitHandle.WaitOne(250, false))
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

        void StartTracker()
        {
            ProcessStartInfo info = new ProcessStartInfo();
            info.FileName = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
            info.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File \"" + Path.Combine(root, "Start-Playlog.ps1") + "\" -server";
            info.WorkingDirectory = root;
            info.WindowStyle = ProcessWindowStyle.Hidden;
            info.CreateNoWindow = true;
            info.UseShellExecute = false;
            Process.Start(info);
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
}
