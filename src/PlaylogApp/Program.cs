using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net.Sockets;
using System.Reflection;
using System.Threading;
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
                return;
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new PlaylogWindow(background, mutex));
        }
    }

    sealed class PlaylogWindow : Form
    {
        readonly string root;
        readonly Mutex mutex;
        readonly bool startHidden;
        readonly EventWaitHandle showRequest;
        readonly NotifyIcon tray;
        readonly WebView2 view;
        readonly Label status;
        bool shown;
        bool quitting;
        bool appNavigated;
        bool trackerKickoff;
        bool exitAnimating;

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

            view = new WebView2();
            view.Dock = DockStyle.Fill;
            view.DefaultBackgroundColor = Color.FromArgb(6, 10, 24);
            status = new Label();
            status.Dock = DockStyle.Fill;
            status.TextAlign = ContentAlignment.MiddleCenter;
            status.ForeColor = Color.FromArgb(92, 225, 255);
            status.BackColor = Color.FromArgb(6, 10, 24);
            status.Font = new Font("Segoe UI", 16f);
            status.Text = "Starting Playlog…";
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

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            if (startHidden && !shown) Hide();
            // Kick the tracker immediately so PowerShell init overlaps WebView2 setup.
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

        async void OpenSplashThenApp()
        {
            try
            {
                KickoffTracker();
                string profile = Path.Combine(root, "data", "webview");
                Directory.CreateDirectory(profile);
                CoreWebView2Environment env = await CoreWebView2Environment.CreateAsync(null, profile);
                await view.EnsureCoreWebView2Async(env);
                view.CoreWebView2.Settings.AreDevToolsEnabled = false;
                view.CoreWebView2.Settings.AreDefaultContextMenusEnabled = false;
                view.CoreWebView2.NavigationCompleted += delegate
                {
                    status.Visible = false;
                };

                // Designed Flow splash before the local server is up — never leave a plain Label as the first paint.
                string splash = Path.Combine(root, "web", "boot-host.html");
                if (File.Exists(splash))
                    view.CoreWebView2.Navigate(new Uri(splash).AbsoluteUri);
                else
                    view.CoreWebView2.NavigateToString(InlineSplashHtml());
                status.Visible = false;

                ThreadPool.QueueUserWorkItem(delegate { WaitForTrackerThenNavigate(); });
            }
            catch
            {
                ThreadPool.QueueUserWorkItem(delegate
                {
                    try
                    {
                        if (!PortOpen()) StartTracker();
                        for (int i = 0; i < 120 && !PortOpen(); i++) Thread.Sleep(100);
                    }
                    catch { }
                    BeginInvoke(new Action(delegate
                    {
                        OpenEdge();
                        status.Text = "Opened Playlog in its app window.";
                    }));
                });
            }
        }

        void WaitForTrackerThenNavigate()
        {
            try
            {
                if (!PortOpen()) StartTracker();
                for (int i = 0; i < 120 && !PortOpen(); i++) Thread.Sleep(100);
                if (!PortOpen()) throw new Exception("Playlog could not start.");
                BeginInvoke(new Action(NavigateToApp));
            }
            catch (Exception ex)
            {
                BeginInvoke(new Action(delegate
                {
                    status.Visible = true;
                    status.BringToFront();
                    status.Text = ex.Message;
                }));
            }
        }

        void NavigateToApp()
        {
            if (appNavigated) return;
            appNavigated = true;
            try
            {
                if (view != null && view.CoreWebView2 != null)
                    view.CoreWebView2.Navigate("http://127.0.0.1:48123/");
            }
            catch
            {
                OpenEdge();
                status.Visible = true;
                status.Text = "Opened Playlog in its app window.";
            }
        }

        static string InlineSplashHtml()
        {
            return "<!DOCTYPE html><html><head><meta charset=\"utf-8\" /><style>"
                + "html,body{margin:0;height:100%;background:#060a18;color:#eef3ff;font-family:Segoe UI,sans-serif}"
                + ".boot{display:grid;place-items:center;height:100%;background:radial-gradient(520px 320px at 42% 40%,rgba(92,225,255,.22),transparent 62%),#060a18}"
                + ".card{padding:36px 40px;border-radius:28px;background:rgba(21,32,72,.55);border:1px solid rgba(170,210,255,.18);text-align:center}"
                + "strong{display:block;font-size:34px}em{display:block;margin-top:8px;color:#a8b8d4;font-style:normal;letter-spacing:.12em;text-transform:uppercase;font-size:12px}"
                + ".dots{display:flex;gap:8px;justify-content:center;margin-top:18px}.dots span{width:7px;height:7px;border-radius:50%;background:#5ce1ff;"
                + "animation:b .9s infinite cubic-bezier(.28,.84,.42,1)}.dots span:nth-child(2){animation-delay:.14s}.dots span:nth-child(3){animation-delay:.28s}"
                + "@keyframes b{0%,100%{transform:translateY(0);opacity:.55}35%{transform:translateY(-9px);opacity:1}}"
                + "</style></head><body><div class=\"boot\"><div class=\"card\"><strong>Playlog</strong><em>Local game library</em>"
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

        static bool PortOpen()
        {
            TcpClient client = null;
            try
            {
                client = new TcpClient();
                client.Connect("127.0.0.1", 48123);
                return true;
            }
            catch { return false; }
            finally { if (client != null) client.Close(); }
        }

        void StartTracker()
        {
            ProcessStartInfo info = new ProcessStartInfo();
            info.FileName = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
            // Default server path now quick-loads then warms up after first snapshot.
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
