using System;
using System.Diagnostics;
using System.IO;
using System.ServiceProcess;
using System.Text;
using System.Threading;

internal sealed class PiAgentWindowsService : ServiceBase
{
    private const string ServiceNameValue = "PiAgentWeChat";
    private const string WorkDir = @"F:\PiAgent\workspace";
    private const string AgentDir = @"F:\PiAgent\data";
    private const string NodeExe = @"C:\Program Files\nodejs\node.exe";
    private const string PiCli = @"C:\Users\Administrator\AppData\Roaming\npm\node_modules\@earendil-works\pi-coding-agent\dist\cli.js";
    private const string LogsDir = @"F:\PiAgent\logs";
    private const string StateFile = @"F:\PiAgent\logs\service-state.json";
    private const string CodexHome = @"F:\PiAgent\service\codex-home";
    private const string CodexTestStateFile = @"F:\PiAgent\logs\codex-selftest-state.json";
    private const string PiCodexTestStateFile = @"F:\PiAgent\logs\pi-codex-selftest-state.json";

    private readonly object gate = new object();
    private Process child;
    private Timer restartTimer;
    private bool stopping;
    private bool piCodexTestRunning;
    private bool piCodexToolObserved;
    private bool piCodexMarkerObserved;

    public PiAgentWindowsService()
    {
        ServiceName = ServiceNameValue;
        CanStop = true;
        CanShutdown = true;
        AutoLog = true;
    }

    protected override void OnStart(string[] args)
    {
        Directory.CreateDirectory(LogsDir);
        stopping = false;
        LogHost("service starting");
        StartChild();
    }

    protected override void OnStop()
    {
        StopChild("service stop");
    }

    protected override void OnShutdown()
    {
        StopChild("system shutdown");
        base.OnShutdown();
    }

    protected override void OnCustomCommand(int command)
    {
        if (command == 200)
        {
            ThreadPool.QueueUserWorkItem(delegate(object state) { RunCodexSelfTest(); });
            return;
        }
        if (command == 201)
        {
            RunPiCodexSelfTest();
            return;
        }
        base.OnCustomCommand(command);
    }

    private void StartChild()
    {
        lock (gate)
        {
            if (stopping || (child != null && !child.HasExited)) return;

            RotateIfLarge(Path.Combine(LogsDir, "pi.stdout.log"));
            RotateIfLarge(Path.Combine(LogsDir, "pi.stderr.log"));

            var start = new ProcessStartInfo
            {
                FileName = NodeExe,
                Arguments = Quote(PiCli) + " --mode rpc --provider local-codex --model gpt-5.6-luna --thinking max --tools read,grep,find,ls,codex_delegate --approve --session-id pi-wechat-service",
                WorkingDirectory = WorkDir,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = new UTF8Encoding(false),
                StandardErrorEncoding = new UTF8Encoding(false)
            };

            start.EnvironmentVariables["PI_CODING_AGENT_DIR"] = AgentDir;
            start.EnvironmentVariables["HTTP_PROXY"] = "http://127.0.0.1:18082";
            start.EnvironmentVariables["HTTPS_PROXY"] = "http://127.0.0.1:18082";
            start.EnvironmentVariables["ALL_PROXY"] = "socks5://127.0.0.1:18080";
            start.EnvironmentVariables["NO_PROXY"] = "localhost,127.0.0.1,::1";
            string codexExe = FindCodexExe();
            if (codexExe != null) start.EnvironmentVariables["PI_CODEX_BIN"] = codexExe;
            start.EnvironmentVariables["PI_CODEX_BROKER_PIPE"] = @"\\.\pipe\PiAgentCodexBroker";
            start.EnvironmentVariables["CODEX_HOME"] = CodexHome;
            start.EnvironmentVariables["PI_WECHAT_DEBUG"] = "1";
            start.EnvironmentVariables["PI_WECHAT_DEBUG_FILE"] = Path.Combine(LogsDir, "wechat-debug.log");
            start.EnvironmentVariables["PATH"] = @"C:\Program Files\nodejs;C:\Windows\System32;C:\Windows;C:\Windows\System32\WindowsPowerShell\v1.0";

            child = new Process { StartInfo = start, EnableRaisingEvents = true };
            child.OutputDataReceived += delegate(object sender, DataReceivedEventArgs e) { if (e.Data != null) HandlePiStdout(e.Data); };
            child.ErrorDataReceived += delegate(object sender, DataReceivedEventArgs e) { if (e.Data != null) AppendLine("pi.stderr.log", e.Data); };
            child.Exited += ChildExited;

            try
            {
                child.Start();
                child.BeginOutputReadLine();
                child.BeginErrorReadLine();
                LogHost("Pi started, pid=" + child.Id);
                WriteState("running", child.Id, null);
            }
            catch (Exception ex)
            {
                LogHost("Pi failed to start: " + ex);
                WriteState("start_failed", null, ex.Message);
                ScheduleRestart();
            }
        }
    }

    private void ChildExited(object sender, EventArgs e)
    {
        int code = -1;
        int pid = -1;
        try { code = child.ExitCode; pid = child.Id; } catch { }
        LogHost("Pi exited, pid=" + pid + ", code=" + code);
        WriteState(stopping ? "stopped" : "restarting", null, "exit code " + code);
        if (!stopping) ScheduleRestart();
    }

    private void ScheduleRestart()
    {
        if (stopping) return;
        if (restartTimer != null) restartTimer.Dispose();
        restartTimer = new Timer(delegate(object state) { StartChild(); }, null, 5000, Timeout.Infinite);
    }

    private void StopChild(string reason)
    {
        Process processToStop = null;
        lock (gate)
        {
            stopping = true;
            if (restartTimer != null) { restartTimer.Dispose(); restartTimer = null; }
            processToStop = child;
        }

        LogHost(reason);
        if (processToStop != null)
        {
            try
            {
                if (!processToStop.HasExited)
                {
                    try { processToStop.StandardInput.Close(); } catch { }
                    if (!processToStop.WaitForExit(10000))
                    {
                        var killer = Process.Start(new ProcessStartInfo
                        {
                            FileName = @"C:\Windows\System32\taskkill.exe",
                            Arguments = "/PID " + processToStop.Id + " /T /F",
                            UseShellExecute = false,
                            CreateNoWindow = true
                        });
                        if (killer != null) killer.WaitForExit(5000);
                    }
                }
            }
            catch (Exception ex) { LogHost("stop error: " + ex.Message); }
        }
        WriteState("stopped", null, null);
    }

    private static string Quote(string value) { return "\"" + value.Replace("\"", "\\\"") + "\""; }

    private static string FindCodexExe()
    {
        try
        {
            string root = @"C:\Program Files\WindowsApps";
            string[] dirs = Directory.GetDirectories(root, "OpenAI.Codex_*_x64__2p2nqsd0c76g0");
            Array.Sort(dirs, StringComparer.OrdinalIgnoreCase);
            Array.Reverse(dirs);
            foreach (string dir in dirs)
            {
                string candidate = Path.Combine(dir, @"app\resources\codex.exe");
                if (File.Exists(candidate)) return candidate;
            }
        }
        catch (Exception ex) { LogHost("Codex discovery failed: " + ex.Message); }
        return null;
    }

    private static void RunCodexSelfTest()
    {
        string codexExe = FindCodexExe();
        if (codexExe == null)
        {
            WriteCodexTestState("failed", null, "codex.exe was not found");
            return;
        }

        WriteCodexTestState("running", null, null);
        var start = new ProcessStartInfo
        {
            FileName = codexExe,
            Arguments = "--config " + Quote("windows.sandbox=\"unelevated\"") + " --ask-for-approval never --sandbox workspace-write --cd " + Quote(WorkDir) + " exec --json --color never --ephemeral --ignore-user-config " + Quote("Create codex-service-write-test.txt containing exactly CODEX_WRITE_OK. Do not modify any other file. Verify the file content."),
            WorkingDirectory = WorkDir,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = new UTF8Encoding(false),
            StandardErrorEncoding = new UTF8Encoding(false)
        };
        start.EnvironmentVariables["CODEX_HOME"] = CodexHome;
        start.EnvironmentVariables["HTTP_PROXY"] = "http://127.0.0.1:18082";
        start.EnvironmentVariables["HTTPS_PROXY"] = "http://127.0.0.1:18082";
        start.EnvironmentVariables["ALL_PROXY"] = "socks5://127.0.0.1:18080";
        start.EnvironmentVariables["NO_PROXY"] = "localhost,127.0.0.1,::1";

        try
        {
            using (var test = Process.Start(start))
            {
                string stdout = test.StandardOutput.ReadToEnd();
                string stderr = test.StandardError.ReadToEnd();
                if (!test.WaitForExit(120000))
                {
                    test.Kill();
                    WriteCodexTestState("failed", null, "timed out after 120 seconds");
                    return;
                }
                File.WriteAllText(Path.Combine(LogsDir, "codex-selftest.jsonl"), stdout, new UTF8Encoding(false));
                File.WriteAllText(Path.Combine(LogsDir, "codex-selftest.stderr.log"), stderr, new UTF8Encoding(false));
                string writeTestFile = Path.Combine(WorkDir, "codex-service-write-test.txt");
                bool passed = test.ExitCode == 0 && File.Exists(writeTestFile) && File.ReadAllText(writeTestFile).Trim() == "CODEX_WRITE_OK";
                WriteCodexTestState(passed ? "passed" : "failed", test.ExitCode, passed ? null : Clip(stderr, 2000));
            }
        }
        catch (Exception ex)
        {
            WriteCodexTestState("failed", null, ex.Message);
        }
    }

    private static string Clip(string value, int max)
    {
        if (value == null || value.Length <= max) return value;
        return value.Substring(value.Length - max);
    }

    private static void WriteCodexTestState(string state, int? exitCode, string error)
    {
        try
        {
            string safeError = error == null ? "null" : "\"" + error.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", " ").Replace("\n", " ") + "\"";
            string json = "{\"state\":\"" + state + "\",\"exitCode\":" + (exitCode.HasValue ? exitCode.Value.ToString() : "null") + ",\"updatedAt\":\"" + DateTime.Now.ToString("o") + "\",\"error\":" + safeError + "}";
            File.WriteAllText(CodexTestStateFile, json, new UTF8Encoding(false));
        }
        catch { }
    }

    private void RunPiCodexSelfTest()
    {
        lock (gate)
        {
            if (child == null || child.HasExited)
            {
                WritePiCodexTestState("failed", "Pi child process is not running");
                return;
            }
            try
            {
                piCodexTestRunning = true;
                piCodexToolObserved = false;
                piCodexMarkerObserved = false;
                File.WriteAllText(Path.Combine(LogsDir, "pi-codex-selftest.jsonl"), "", new UTF8Encoding(false));
                WritePiCodexTestState("running", null);
                string request = "{\"id\":\"pi-codex-selftest\",\"type\":\"prompt\",\"message\":\"Service UTF-8 integration test. You MUST call the codex_delegate tool exactly once with mode workspace-write. The task passed to Codex MUST be written in Chinese and must instruct it exactly as follows: \\u5728\\u5f53\\u524d\\u5de5\\u4f5c\\u533a\\u521b\\u5efa pi-codex-utf8-test.txt\\uff0c\\u6587\\u4ef6\\u5185\\u5bb9\\u5fc5\\u987b\\u6070\\u597d\\u4e3a \\u4e2d\\u6587\\u7f16\\u7801\\u6b63\\u5e38\\uff0c\\u9a8c\\u8bc1\\u6587\\u4ef6\\u5185\\u5bb9\\uff0c\\u4e0d\\u8981\\u4fee\\u6539\\u5176\\u4ed6\\u6587\\u4ef6\\u3002 After the tool succeeds, reply with exactly PI_CODEX_UTF8_OK.\"}";
                child.StandardInput.WriteLine(request);
                child.StandardInput.Flush();
            }
            catch (Exception ex)
            {
                piCodexTestRunning = false;
                WritePiCodexTestState("failed", ex.Message);
            }
        }
    }

    private void HandlePiStdout(string line)
    {
        AppendLine("pi.stdout.log", line);
        lock (gate)
        {
            if (!piCodexTestRunning) return;
            try { File.AppendAllText(Path.Combine(LogsDir, "pi-codex-selftest.jsonl"), line + Environment.NewLine, new UTF8Encoding(false)); } catch { }
            if (line.IndexOf("codex_delegate", StringComparison.Ordinal) >= 0 &&
                (line.IndexOf("tool_execution_start", StringComparison.Ordinal) >= 0 || line.IndexOf("tool_execution_end", StringComparison.Ordinal) >= 0))
                piCodexToolObserved = true;
            if (line.IndexOf("PI_CODEX_UTF8_OK", StringComparison.Ordinal) >= 0)
                piCodexMarkerObserved = true;
            if (line.IndexOf("\"type\":\"agent_settled\"", StringComparison.Ordinal) >= 0)
            {
                string writeTestFile = Path.Combine(WorkDir, "pi-codex-utf8-test.txt");
                bool passed = piCodexToolObserved && piCodexMarkerObserved && File.Exists(writeTestFile) && File.ReadAllText(writeTestFile).Trim() == "\u4e2d\u6587\u7f16\u7801\u6b63\u5e38";
                piCodexTestRunning = false;
                WritePiCodexTestState(passed ? "passed" : "failed", passed ? null : "Codex delegation tool or success marker was not observed");
            }
        }
    }

    private static void WritePiCodexTestState(string state, string error)
    {
        try
        {
            string safeError = error == null ? "null" : "\"" + error.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", " ").Replace("\n", " ") + "\"";
            string json = "{\"state\":\"" + state + "\",\"updatedAt\":\"" + DateTime.Now.ToString("o") + "\",\"error\":" + safeError + "}";
            File.WriteAllText(PiCodexTestStateFile, json, new UTF8Encoding(false));
        }
        catch { }
    }

    private static void RotateIfLarge(string path)
    {
        try
        {
            if (File.Exists(path) && new FileInfo(path).Length > 5 * 1024 * 1024)
            {
                string previous = path + ".1";
                if (File.Exists(previous)) File.Delete(previous);
                File.Move(path, previous);
            }
        }
        catch { }
    }

    private static void AppendLine(string name, string line)
    {
        try { File.AppendAllText(Path.Combine(LogsDir, name), DateTime.Now.ToString("o") + " " + line + Environment.NewLine, new UTF8Encoding(false)); }
        catch { }
    }

    private static void LogHost(string message) { AppendLine("service.log", message); }

    private static void WriteState(string state, int? pid, string error)
    {
        try
        {
            string safeError = error == null ? "null" : "\"" + error.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", " ").Replace("\n", " ") + "\"";
            string json = "{\"state\":\"" + state + "\",\"pid\":" + (pid.HasValue ? pid.Value.ToString() : "null") + ",\"updatedAt\":\"" + DateTime.Now.ToString("o") + "\",\"error\":" + safeError + "}";
            File.WriteAllText(StateFile, json, new UTF8Encoding(false));
        }
        catch { }
    }

    public static void Main()
    {
        ServiceBase.Run(new PiAgentWindowsService());
    }
}
