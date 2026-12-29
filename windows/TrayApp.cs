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
using Microsoft.Win32;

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
        private readonly SynchronizationContext _ui;

        private Process _engineProc;
        private int _crashRestarts;
        private DateTime _lastOpen = DateTime.MinValue;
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
                // A double-click raises this twice: open one window, not two
                if (e.Button != MouseButtons.Left || (DateTime.Now - _lastOpen).TotalMilliseconds < 800) return;
                _lastOpen = DateTime.Now;
                OpenUI();
            };

            _ui = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();
            // Logging off or shutting down never reaches Quit(), and would leave Codex pointing at a dead proxy
            SystemEvents.SessionEnding += (s, e) => DisconnectCodex();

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
            // config.local.json overrides config.json, as in the engine
            foreach (var name in new[] { "config.local.json", "config.json" })
            {
                try
                {
                    var cfg = File.ReadAllText(Path.Combine(root, name), Encoding.UTF8);
                    var m = Regex.Match(cfg, "\"port\"\\s*:\\s*(\\d+)");
                    if (m.Success) return int.Parse(m.Groups[1].Value);
                }
                catch { }
            }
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

        private bool Post(string path, string json, int timeoutMs)
        {
            try
            {
                var req = (HttpWebRequest)WebRequest.Create(BaseUrl() + path);
                req.Method = "POST";
                req.Proxy = null;
                req.ContentType = "application/json";
                req.Timeout = timeoutMs;
                var bytes = Encoding.UTF8.GetBytes(json);
                req.ContentLength = bytes.Length;
                using (var st = req.GetRequestStream()) st.Write(bytes, 0, bytes.Length);
                using (var resp = (HttpWebResponse)req.GetResponse()) return resp.StatusCode == HttpStatusCode.OK;
            }
            catch { return false; }
        }

        private void DisconnectCodex()
        {
            if (Post("/_mitm/hooks/codex", "{\"enabled\":false}", 2000)) return;
            // The engine is gone, which is exactly when Codex must not keep pointing at it
            try
            {
                var p = StartPython("--unhook-codex");
                if (p != null) p.WaitForExit(4000);
            }
            catch { }
        }

        private bool CheckOnlineSync()
        {
            try
            {
                var req = (HttpWebRequest)WebRequest.Create(BaseUrl() + "/_mitm/status");
                req.Proxy = null;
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

        private Process StartPython(string engineArgs)
        {
            var enginePath = Path.Combine(_rootDir, "engine.py");
            if (!File.Exists(enginePath)) return null;

            string[] pyCandidates = { "pythonw.exe", "python.exe", "py.exe" };
            foreach (var py in pyCandidates)
            {
                try
                {
                    var p = Process.Start(new ProcessStartInfo
                    {
                        FileName = py,
                        Arguments = ("\"" + enginePath + "\" " + engineArgs).Trim(),
                        WorkingDirectory = _rootDir,
                        UseShellExecute = false,
                        CreateNoWindow = true,
                        WindowStyle = ProcessWindowStyle.Hidden
                    });
                    if (p != null) return p;
                }
                catch { }
            }
            return null;
        }

        private void StartEngineProcess()
        {
            _engineProc = StartPython("");
        }

        private void StopEngineProcess()
        {
            bool accepted = Post("/_mitm/shutdown", "{}", 2000);
            var own = _engineProc;
            _engineProc = null;
            try
            {
                if (own != null)
                {
                    if (!own.WaitForExit(accepted ? 3000 : 0)) own.Kill();
                }
                else if (!accepted)
                {
                    KillEngineFromPidFile();
                }
            }
            catch { }
        }

        // The pid file outlives a killed engine and Windows reuses pids, so make sure it is still the engine
        private void KillEngineFromPidFile()
        {
            var pidFile = Path.Combine(_rootDir, "state", "engine.pid");
            int pid;
            if (!File.Exists(pidFile) || !int.TryParse(File.ReadAllText(pidFile).Trim(), out pid)) return;
            using (var p = Process.GetProcessById(pid))
            {
                bool isPython = p.ProcessName.StartsWith("py", StringComparison.OrdinalIgnoreCase);
                double age = Math.Abs((File.GetLastWriteTime(pidFile) - p.StartTime).TotalSeconds);
                if (isPython && age < 30) p.Kill();
            }
        }

        private void RestartEngine()
        {
            ThreadPool.QueueUserWorkItem(_ =>
            {
                StopEngineProcess();
                Thread.Sleep(300);
                StartEngineProcess();
                Thread.Sleep(800);
                RefreshStatusAsync();
            });
        }

        // Codex cannot connect at all while its proxy is down, so bring a crashed engine back.
        // Exit code 0 means it was stopped on purpose.
        private void RestartIfCrashed(bool online)
        {
            if (online) { _crashRestarts = 0; return; }
            var own = _engineProc;
            try
            {
                if (own == null || !own.HasExited || own.ExitCode == 0 || _crashRestarts >= 5) return;
            }
            catch { return; }
            _crashRestarts++;
            _engineProc = null;
            EnsureEngineStarted();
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
                Post(ep, "{}", 2000);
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
                    req.Proxy = null;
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

                _ui.Post(state =>
                {
                    RestartIfCrashed(online);
                    if (_online == online && _isArmed == armed) return;
                    _online = online;
                    _isArmed = armed;
                    UpdateTrayVisual();
                }, null);
            });
        }

        private void Quit()
        {
            _pollTimer.Stop();
            _tray.Visible = false;
            // Safely remove Codex proxy override when tray app exits
            DisconnectCodex();
            if (_engineProc != null) StopEngineProcess();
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
