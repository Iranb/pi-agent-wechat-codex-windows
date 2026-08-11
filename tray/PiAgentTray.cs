using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Pipes;
using System.Security.AccessControl;
using System.Security.Principal;
using System.ServiceProcess;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

internal sealed class PiTrayContext : ApplicationContext
{
    private const string ServiceNameValue = "PiAgentWeChat";
    private const string RootDir = @"F:\PiAgent";
    private const string WorkDir = @"F:\PiAgent\workspace";
    private const string PipeName = "PiAgentCodexBroker";
    private const string CodexExe = @"C:\Users\Administrator\.codex\packages\standalone\releases\0.147.0-x86_64-pc-windows-msvc\bin\codex.exe";
    private readonly NotifyIcon icon;
    private readonly ToolStripMenuItem statusItem;
    private readonly System.Windows.Forms.Timer refreshTimer;
    private Icon currentIcon;
    private bool lastRunning;
    private bool initialized;
    private readonly Thread brokerThread;

    public PiTrayContext()
    {
        statusItem = new ToolStripMenuItem("Checking Pi Agent...") { Enabled = false };
        var menu = new ContextMenuStrip();
        menu.Items.Add(statusItem);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Start", null, delegate { ControlService("Start-Service -Name 'PiAgentWeChat'"); });
        menu.Items.Add("Stop", null, delegate { ControlService("Stop-Service -Name 'PiAgentWeChat' -Force"); });
        menu.Items.Add("Restart", null, delegate { ControlService("Restart-Service -Name 'PiAgentWeChat' -Force"); });
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Test Pi -> Codex", null, delegate { ControlService("& sc.exe control PiAgentWeChat 201 | Out-Null"); });
        menu.Items.Add("Open workspace", null, delegate { OpenFolder(Path.Combine(RootDir, "workspace")); });
        menu.Items.Add("Open logs", null, delegate { OpenFolder(Path.Combine(RootDir, "logs")); });
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Exit tray", null, delegate { ExitThread(); });

        icon = new NotifyIcon
        {
            ContextMenuStrip = menu,
            Text = "Pi Agent",
            Visible = true
        };
        icon.DoubleClick += delegate { OpenFolder(Path.Combine(RootDir, "workspace")); };

        refreshTimer = new System.Windows.Forms.Timer { Interval = 3000 };
        refreshTimer.Tick += delegate { RefreshStatus(); };
        refreshTimer.Start();
        RefreshStatus();

        brokerThread = new Thread(RunCodexBroker) { IsBackground = true, Name = "Pi Codex broker" };
        brokerThread.Start();
    }

    private void RefreshStatus()
    {
        bool running = false;
        try
        {
            using (var service = new ServiceController(ServiceNameValue))
            {
                running = service.Status == ServiceControllerStatus.Running;
            }
        }
        catch { }

        bool wechat = running && IsWechatConnected();
        string state = running ? (wechat ? "Running - WeChat connected" : "Running - WeChat starting") : "Stopped";
        statusItem.Text = "Pi Agent: " + state;
        icon.Text = ("Pi Agent - " + state).Substring(0, Math.Min(63, ("Pi Agent - " + state).Length));

        if (!initialized || running != lastRunning)
        {
            if (currentIcon != null) currentIcon.Dispose();
            currentIcon = CreateStatusIcon(running ? Color.FromArgb(34, 197, 94) : Color.FromArgb(239, 68, 68));
            icon.Icon = currentIcon;
            lastRunning = running;
            initialized = true;
        }
    }

    private static bool IsWechatConnected()
    {
        try
        {
            string state = File.ReadAllText(Path.Combine(RootDir, @"logs\service-state.json"));
            string lockJson = File.ReadAllText(Path.Combine(RootDir, @"data\wechat-assistant\session.lock"));
            int servicePid = ReadPid(state);
            int lockPid = ReadPid(lockJson);
            return servicePid > 0 && servicePid == lockPid;
        }
        catch { return false; }
    }

    private static int ReadPid(string json)
    {
        Match match = Regex.Match(json, "\\\"pid\\\"\\s*:\\s*(\\d+)");
        int value;
        return match.Success && Int32.TryParse(match.Groups[1].Value, out value) ? value : -1;
    }

    private static void RunCodexBroker()
    {
        while (true)
        {
            try
            {
                var security = new PipeSecurity();
                security.SetAccessRuleProtection(true, false);
                security.AddAccessRule(new PipeAccessRule(WindowsIdentity.GetCurrent().User, PipeAccessRights.FullControl, AccessControlType.Allow));
                security.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null), PipeAccessRights.FullControl, AccessControlType.Allow));
                security.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null), PipeAccessRights.FullControl, AccessControlType.Allow));

                using (var pipe = new NamedPipeServerStream(PipeName, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.None, 65536, 65536, security))
                {
                    pipe.WaitForConnection();
                    HandleCodexRequest(pipe);
                }
            }
            catch (Exception ex)
            {
                LogBroker("broker error: " + ex);
                Thread.Sleep(1000);
            }
        }
    }

    private static void HandleCodexRequest(Stream stream)
    {
        using (var reader = new StreamReader(stream, new UTF8Encoding(false), false, 65536, true))
        using (var writer = new StreamWriter(stream, new UTF8Encoding(false), 65536, true) { AutoFlush = true })
        {
            string request = reader.ReadLine();
            if (String.IsNullOrEmpty(request)) return;
            string[] fields = request.Split('\t');
            if (fields.Length != 4) { WriteBrokerResponse(writer, 2, "", "invalid broker request"); return; }

            string mode = fields[0];
            int timeoutSeconds;
            string cwd;
            string task;
            try
            {
                timeoutSeconds = Math.Max(30, Math.Min(Int32.Parse(fields[1]), 1800));
                cwd = Encoding.UTF8.GetString(Convert.FromBase64String(fields[2]));
                task = Encoding.UTF8.GetString(Convert.FromBase64String(fields[3]));
            }
            catch (Exception ex) { WriteBrokerResponse(writer, 2, "", "invalid broker payload: " + ex.Message); return; }

            if (mode != "read-only" && mode != "workspace-write") { WriteBrokerResponse(writer, 2, "", "invalid sandbox mode"); return; }
            if (!String.Equals(Path.GetFullPath(cwd).TrimEnd('\\'), WorkDir.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))
            {
                WriteBrokerResponse(writer, 2, "", "working directory is outside the Pi workspace");
                return;
            }
            if (!File.Exists(CodexExe)) { WriteBrokerResponse(writer, 2, "", "codex.exe was not found"); return; }

            string stdoutText = "";
            string stderrText = "";
            var start = new ProcessStartInfo
            {
                FileName = CodexExe,
                Arguments = "--config " + QuoteArgument("windows.sandbox=\"unelevated\"") + " --ask-for-approval never --sandbox " + mode + " --cd " + QuoteArgument(WorkDir) + " exec --json --color never --ephemeral --ignore-user-config -",
                WorkingDirectory = WorkDir,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = new UTF8Encoding(false),
                StandardErrorEncoding = new UTF8Encoding(false)
            };
            start.EnvironmentVariables["CODEX_HOME"] = @"F:\PiAgent\service\codex-home";
            start.EnvironmentVariables["PATH"] = @"C:\Program Files\nodejs;C:\Windows\System32;C:\Windows;C:\Windows\System32\WindowsPowerShell\v1.0";
            start.EnvironmentVariables["HTTP_PROXY"] = "http://127.0.0.1:18082";
            start.EnvironmentVariables["HTTPS_PROXY"] = "http://127.0.0.1:18082";
            start.EnvironmentVariables["ALL_PROXY"] = "socks5://127.0.0.1:18080";
            start.EnvironmentVariables["NO_PROXY"] = "localhost,127.0.0.1,::1";

            try
            {
                using (var process = new Process { StartInfo = start })
                using (var stdoutBytes = new MemoryStream())
                using (var stderrBytes = new MemoryStream())
                {
                    Exception stdoutReadError = null;
                    Exception stderrReadError = null;
                    process.Start();

                    var stdoutThread = new Thread(delegate()
                    {
                        try { process.StandardOutput.BaseStream.CopyTo(stdoutBytes); }
                        catch (Exception ex) { stdoutReadError = ex; }
                    }) { IsBackground = true, Name = "Codex stdout UTF-8 reader" };
                    var stderrThread = new Thread(delegate()
                    {
                        try { process.StandardError.BaseStream.CopyTo(stderrBytes); }
                        catch (Exception ex) { stderrReadError = ex; }
                    }) { IsBackground = true, Name = "Codex stderr UTF-8 reader" };
                    stdoutThread.Start();
                    stderrThread.Start();

                    byte[] taskBytes = Encoding.UTF8.GetBytes(task);
                    process.StandardInput.BaseStream.Write(taskBytes, 0, taskBytes.Length);
                    process.StandardInput.BaseStream.Flush();
                    process.StandardInput.BaseStream.Close();

                    bool timedOut = !process.WaitForExit(timeoutSeconds * 1000);
                    if (timedOut)
                    {
                        try { process.Kill(); } catch { }
                        try { process.WaitForExit(5000); } catch { }
                    }

                    stdoutThread.Join(5000);
                    stderrThread.Join(5000);
                    stdoutText = Encoding.UTF8.GetString(stdoutBytes.ToArray());
                    stderrText = Encoding.UTF8.GetString(stderrBytes.ToArray());
                    if (stdoutReadError != null) stderrText += "\nCodex stdout read error: " + stdoutReadError.Message;
                    if (stderrReadError != null) stderrText += "\nCodex stderr read error: " + stderrReadError.Message;

                    if (timedOut)
                    {
                        WriteBrokerResponse(writer, 124, stdoutText, stderrText + "\nCodex timed out.");
                        return;
                    }
                    WriteBrokerResponse(writer, process.ExitCode, stdoutText, stderrText);
                }
            }
            catch (Exception ex) { WriteBrokerResponse(writer, 1, stdoutText, stderrText + ex); }
        }
    }

    private static void WriteBrokerResponse(StreamWriter writer, int exitCode, string stdout, string stderr)
    {
        writer.Write(exitCode.ToString() + "\t" + Convert.ToBase64String(Encoding.UTF8.GetBytes(stdout ?? "")) + "\t" + Convert.ToBase64String(Encoding.UTF8.GetBytes(stderr ?? "")) + "\n");
    }

    private static string QuoteArgument(string value) { return "\"" + value.Replace("\"", "\\\"") + "\""; }

    private static void LogBroker(string message)
    {
        try { File.AppendAllText(Path.Combine(RootDir, @"logs\codex-broker.log"), DateTimeOffset.Now.ToString("O") + " " + message + Environment.NewLine, new UTF8Encoding(false)); }
        catch { }
    }

    private void ControlService(string command)
    {
        try
        {
            var start = new ProcessStartInfo
            {
                FileName = @"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe",
                Arguments = "-NoLogo -NoProfile -WindowStyle Hidden -Command \"" + command.Replace("\"", "\\\"") + "\"",
                UseShellExecute = true,
                Verb = "runas",
                WindowStyle = ProcessWindowStyle.Hidden
            };
            Process.Start(start);
            icon.ShowBalloonTip(2500, "Pi Agent", "Command submitted.", ToolTipIcon.Info);
        }
        catch (Exception ex)
        {
            icon.ShowBalloonTip(4000, "Pi Agent", ex.Message, ToolTipIcon.Error);
        }
    }

    private static void OpenFolder(string path)
    {
        Directory.CreateDirectory(path);
        Process.Start(new ProcessStartInfo { FileName = "explorer.exe", Arguments = "\"" + path + "\"", UseShellExecute = true });
    }

    private static Icon CreateStatusIcon(Color color)
    {
        using (var bitmap = new Bitmap(32, 32))
        using (Graphics graphics = Graphics.FromImage(bitmap))
        using (var brush = new SolidBrush(color))
        using (var textBrush = new SolidBrush(Color.White))
        using (var font = new Font("Segoe UI", 16, FontStyle.Bold, GraphicsUnit.Pixel))
        {
            graphics.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            graphics.Clear(Color.Transparent);
            graphics.FillEllipse(brush, 1, 1, 30, 30);
            var format = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
            graphics.DrawString("P", font, textBrush, new RectangleF(0, 0, 32, 31), format);
            IntPtr handle = bitmap.GetHicon();
            return (Icon)Icon.FromHandle(handle).Clone();
        }
    }

    protected override void ExitThreadCore()
    {
        refreshTimer.Stop();
        icon.Visible = false;
        icon.Dispose();
        if (currentIcon != null) currentIcon.Dispose();
        base.ExitThreadCore();
    }
}

internal static class Program
{
    [STAThread]
    public static void Main()
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new PiTrayContext());
    }
}
