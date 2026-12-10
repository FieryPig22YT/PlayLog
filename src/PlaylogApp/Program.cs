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
            BackColor = Color.FromArgb(16, 18, 14);
            string iconPath = Path.Combine(root, "playlog.ico");
            if (File.Exists(iconPath)) Icon = new Icon(iconPath);

            view = new WebView2();
            view.Dock = DockStyle.Fill;
            view.DefaultBackgroundColor = Color.FromArgb(16, 18, 14);
            status = new Label();
            status.Dock = DockStyle.Fill;
            status.TextAlign = ContentAlignment.MiddleCenter;
            status.ForeColor = Color.FromArgb(223, 242, 90);
            status.BackColor = Color.FromArgb(16, 18, 14);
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
            ThreadPool.QueueUserWorkItem(delegate { Boot(); });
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

        void Boot()
        {
            try
            {
                if (!PortOpen()) StartTracker();
                for (int i = 0; i < 80 && !PortOpen(); i++) Thread.Sleep(250);
                if (!PortOpen()) throw new Exception("Playlog could not start.");
                BeginInvoke(new Action(OpenPage));
            }
            catch (Exception ex)
            {
                BeginInvoke(new Action(delegate { status.Text = ex.Message; }));
            }
        }

        async void OpenPage()
        {
            try
            {
                string profile = Path.Combine(root, "data", "webview");
                Directory.CreateDirectory(profile);
                CoreWebView2Environment env = await CoreWebView2Environment.CreateAsync(null, profile);
                await view.EnsureCoreWebView2Async(env);
                view.CoreWebView2.Settings.AreDevToolsEnabled = false;
                view.CoreWebView2.Settings.AreDefaultContextMenusEnabled = false;
                view.CoreWebView2.NavigationCompleted += delegate { status.Visible = false; };
                view.CoreWebView2.Navigate("http://127.0.0.1:48123/");
            }
            catch
            {
                OpenEdge();
                status.Text = "Opened Playlog in its app window.";
            }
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
            quitting = true;
            try
            {
                System.Net.HttpWebRequest request = (System.Net.HttpWebRequest)System.Net.WebRequest.Create("http://127.0.0.1:48123/api/shutdown");
                request.Method = "POST";
                request.Timeout = 4000;
                request.GetResponse().Close();
            }
            catch { }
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
