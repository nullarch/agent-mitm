using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

namespace AgentMITM
{
    internal sealed class TrayContext : ApplicationContext
    {
        private readonly NotifyIcon _tray;
        private readonly ContextMenuStrip _menu;
        private readonly ToolStripMenuItem _armItem;
        private readonly ToolStripMenuItem _statusItem;
        private readonly System.Windows.Forms.Timer _pollTimer;
        private readonly string _rootDir;
        private readonly int _port;

        private Process _engineProc;
        private bool _isArmed;
        private bool _online;
        private Icon _currentIcon;

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern bool DestroyIcon(IntPtr handle);

        public TrayContext()
        {
            _rootDir = ResolveProjectRoot();
            _port = ReadPort(_rootDir);

            _menu = new ContextMenuStrip();
            _statusItem = new ToolStripMenuItem("Agent MITM — Connecting...") { Enabled = false };
            _menu.Items.Add(_statusItem);
            _menu.Items.Add(new ToolStripSeparator());

            var openItem = new ToolStripMenuItem("Open Window (Rule & Live Log)", null, (s, e) => OpenUI());
            openItem.Font = new Font(openItem.Font, FontStyle.Bold);
            _menu.Items.Add(openItem);

            _armItem = new ToolStripMenuItem("Arm (Turn On MITM)", null, (s, e) => ToggleArm());
            _menu.Items.Add(_armItem);

            _menu.Items.Add(new ToolStripSeparator());
            _menu.Items.Add(new ToolStripMenuItem("Restart Engine", null, (s, e) => RestartEngine()));
            _menu.Items.Add(new ToolStripMenuItem("Quit", null, (s, e) => Quit()));

            _tray = new NotifyIcon
            {
                ContextMenuStrip = _menu,
                Visible = true,
                Text = "Agent MITM"
            };
            _tray.MouseUp += (s, e) =>
            {
                if (e.Button == MouseButtons.Left) OpenUI();
            };
            _tray.DoubleClick += (s, e) => OpenUI();

            UpdateTrayVisual();
            EnsureEngineStarted();

            _pollTimer = new System.Windows.Forms.Timer { Interval = 2500 };
            _pollTimer.Tick += (s, e) => RefreshStatusAsync();
            _pollTimer.Start();
            RefreshStatusAsync();
        }

        private static string ResolveProjectRoot()
        {
            var dir = AppDomain.CurrentDomain.BaseDirectory;
            for (int i = 0; i < 4 && !string.IsNullOrEmpty(dir); i++)
            {
                if (File.Exists(Path.Combine(dir, "engine.py"))) return dir;
                dir = Path.GetDirectoryName(dir.TrimEnd(Path.DirectorySeparatorChar));
            }
            return Environment.CurrentDirectory;
        }

        private static int ReadPort(string root)
        {
            try
            {
                var cfg = File.ReadAllText(Path.Combine(root, "config.json"), Encoding.UTF8);
                var m = Regex.Match(cfg, "\"port\"\\s*:\\s*(\\d+)");
                if (m.Success) return int.Parse(m.Groups[1].Value);
            }
            catch { }
            return 8766;
        }

        private Icon CreateDotIcon(Color dotColor)
        {
            using (var bmp = new Bitmap(32, 32))
            using (var g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);
                using (var bg = new SolidBrush(Color.FromArgb(24, 28, 36)))
                using (var border = new Pen(Color.FromArgb(70, 80, 98), 2f))
                {
                    g.FillEllipse(bg, 2, 2, 28, 28);
                    g.DrawEllipse(border, 2, 2, 28, 28);
                }
                using (var dot = new SolidBrush(dotColor))
                {
                    g.FillEllipse(dot, 9, 9, 14, 14);
                }
                IntPtr hIcon = bmp.GetHicon();
                try
                {
                    return (Icon)Icon.FromHandle(hIcon).Clone();
                }
                finally
                {
                    DestroyIcon(hIcon);
                }
            }
        }

        private void UpdateTrayVisual()
        {
            Color c = !_online ? Color.Orange : (_isArmed ? Color.FromArgb(34, 197, 94) : Color.Gray);
            var old = _currentIcon;
            _currentIcon = CreateDotIcon(c);
            _tray.Icon = _currentIcon;
            if (old != null) old.Dispose();

            string state = !_online ? "Connecting" : (_isArmed ? "ON (ARMED)" : "OFF (DISARMED)");
            _tray.Text = "Agent MITM — " + state;
            _statusItem.Text = "Status: " + state + " (127.0.0.1:" + _port + ")";
            _armItem.Text = _isArmed ? "Disarm (Turn Off MITM)" : "Arm (Turn On MITM)";
        }

        private string BaseUrl() { return "http://127.0.0.1:" + _port; }

        private bool CheckOnlineSync()
        {
            try
            {
                var req = (HttpWebRequest)WebRequest.Create(BaseUrl() + "/_mitm/status");
                req.Timeout = 1000;
                using (var resp = (HttpWebResponse)req.GetResponse())
                {
                    return resp.StatusCode == HttpStatusCode.OK;
                }
            }
            catch { return false; }
        }

        private void EnsureEngineStarted()
        {
            ThreadPool.QueueUserWorkItem(_ =>
            {
                if (CheckOnlineSync()) return;
                StartEngineProcess();
            });
        }

        private void StartEngineProcess()
        {
            var enginePath = Path.Combine(_rootDir, "engine.py");
            if (!File.Exists(enginePath)) return;

            string[] pyCandidates = { "pythonw.exe", "python.exe", "py.exe" };
            foreach (var py in pyCandidates)
            {
                try
                {
                    var psi = new ProcessStartInfo
                    {
                        FileName = py,
                        Arguments = "\"" + enginePath + "\"",
                        WorkingDirectory = _rootDir,
                        UseShellExecute = false,
                        CreateNoWindow = true,
                        WindowStyle = ProcessWindowStyle.Hidden
                    };
                    _engineProc = Process.Start(psi);
                    if (_engineProc != null) break;
                }
                catch { }
            }
        }

        private string RestartMarkerPath()
        {
            return Path.Combine(_rootDir, "state", "restarting");
        }

        private void StopEngineProcessAndPid()
        {
            try
            {
                if (_engineProc != null && !_engineProc.HasExited)
                {
                    _engineProc.Kill();
                    _engineProc = null;
                }
                var pidFile = Path.Combine(_rootDir, "state", "engine.pid");
                if (File.Exists(pidFile))
                {
                    int pid;
                    if (int.TryParse(File.ReadAllText(pidFile).Trim(), out pid))
                    {
                        try
                        {
                            var proc = Process.GetProcessById(pid);
                            if (proc.ProcessName.ToLowerInvariant().Contains("python"))
                            {
                                proc.Kill();
                            }
                        }
                        catch { }
                    }
                    try { File.Delete(pidFile); } catch { }
                }
            }
            catch { }
        }

        private void DisconnectAllHooksFallback()
        {
            string[] pyCandidates = { "pythonw.exe", "python.exe", "py.exe" };
            foreach (var py in pyCandidates)
            {
                try
                {
                    var psi = new ProcessStartInfo
                    {
                        FileName = py,
                        Arguments = "-c \"import sys; sys.path.insert(0, sys.argv[1]); import engine; engine.disconnect_all_hooks(broadcast=False)\" \"" + _rootDir + "\"",
                        WorkingDirectory = _rootDir,
                        UseShellExecute = false,
                        CreateNoWindow = true,
                        WindowStyle = ProcessWindowStyle.Hidden
                    };
                    using (var proc = Process.Start(psi))
                    {
                        if (proc != null)
                        {
                            proc.WaitForExit(3000);
                            return;
                        }
                    }
                }
                catch { }
            }
        }

        private void RestartEngine()
        {
            ThreadPool.QueueUserWorkItem(_ =>
            {
                var marker = RestartMarkerPath();
                try
                {
                    Directory.CreateDirectory(Path.Combine(_rootDir, "state"));
                    File.WriteAllText(marker, "");
                    StopEngineProcessAndPid();
                }
                catch { }
                Thread.Sleep(300);
                StartEngineProcess();
                Thread.Sleep(800);
                try { if (File.Exists(marker)) File.Delete(marker); } catch { }
                RefreshStatusAsync();
            });
        }

        private void OpenUI()
        {
            string uiUrl = BaseUrl() + "/_mitm/ui";
            string[] appBrowsers = {
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), @"Microsoft\Edge\Application\msedge.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"Microsoft\Edge\Application\msedge.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"Google\Chrome\Application\chrome.exe"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), @"Google\Chrome\Application\chrome.exe")
            };
            foreach (var exe in appBrowsers)
            {
                if (File.Exists(exe))
                {
                    try
                    {
                        Process.Start(new ProcessStartInfo
                        {
                            FileName = exe,
                            Arguments = "--app=\"" + uiUrl + "\" --window-size=800,700",
                            UseShellExecute = false
                        });
                        return;
                    }
                    catch { }
                }
            }
            // Fallback to default browser
            try
            {
                Process.Start(new ProcessStartInfo { FileName = uiUrl, UseShellExecute = true });
            }
            catch { }
        }

        private void ToggleArm()
        {
            string ep = _isArmed ? "/_mitm/disarm" : "/_mitm/arm";
            ThreadPool.QueueUserWorkItem(_ =>
            {
                try
                {
                    var req = (HttpWebRequest)WebRequest.Create(BaseUrl() + ep);
                    req.Method = "POST";
                    req.ContentLength = 0;
                    req.Timeout = 2000;
                    using (req.GetResponse()) { }
                }
                catch { }
                RefreshStatusAsync();
            });
        }

        private void RefreshStatusAsync()
        {
            ThreadPool.QueueUserWorkItem(_ =>
            {
                bool online = false;
                bool armed = false;
                try
                {
                    var req = (HttpWebRequest)WebRequest.Create(BaseUrl() + "/_mitm/status");
                    req.Timeout = 1500;
                    using (var resp = (HttpWebResponse)req.GetResponse())
                    using (var sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                    {
                        var body = sr.ReadToEnd();
                        online = resp.StatusCode == HttpStatusCode.OK;
                        armed = Regex.IsMatch(body, "\"armed\"\\s*:\\s*true");
                    }
                }
                catch { }

                try
                {
                    if (_menu.IsHandleCreated)
                    {
                        _menu.BeginInvoke((Action)(() =>
                        {
                            if (_online != online || _isArmed != armed)
                            {
                                _online = online;
                                _isArmed = armed;
                                UpdateTrayVisual();
                            }
                        }));
                    }
                    else
                    {
                        _online = online;
                        _isArmed = armed;
                    }
                }
                catch { }
            });
        }

        private void Quit()
        {
            _pollTimer.Stop();
            _tray.Visible = false;
            try
            {
                var marker = RestartMarkerPath();
                if (File.Exists(marker)) File.Delete(marker);
            }
            catch { }
            // Safely disconnect ALL global hooks (claude, codex, agy) when tray app exits
            bool disconnectedViaHttp = false;
            try
            {
                var req = (HttpWebRequest)WebRequest.Create(BaseUrl() + "/_mitm/hooks/disconnect_all");
                req.Method = "POST";
                req.ContentType = "application/json";
                var bytes = Encoding.UTF8.GetBytes("{}");
                req.ContentLength = bytes.Length;
                req.Timeout = 1500;
                using (var st = req.GetRequestStream()) st.Write(bytes, 0, bytes.Length);
                using (var resp = (HttpWebResponse)req.GetResponse())
                {
                    disconnectedViaHttp = (resp.StatusCode == HttpStatusCode.OK);
                }
            }
            catch { }
            StopEngineProcessAndPid();
            if (!disconnectedViaHttp)
            {
                DisconnectAllHooksFallback();
            }
            ExitThread();
        }
    }

    internal static class Program
    {
        [STAThread]
        private static void Main()
        {
            bool createdNew;
            using (var mutex = new Mutex(true, "AgentMITM_Tray_SingleInstance", out createdNew))
            {
                if (!createdNew) return;
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new TrayContext());
            }
        }
    }
}
