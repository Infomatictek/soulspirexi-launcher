using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;

namespace SoulspireUpdater;

internal static class Program
{
    private static readonly JsonSerializerOptions JsonOptions = new() { PropertyNameCaseInsensitive = true };

    public static int Main(string[] args)
    {
        string? mode = null;
        string? planPath = null;
        string? installRootArg = null;
        int parentPid = 0;

        for (var i = 0; i < args.Length; i++)
        {
            var arg = args[i];
            if (arg.Equals("--apply", StringComparison.OrdinalIgnoreCase))
            {
                mode = "apply";
            }
            else if (arg.Equals("--rollback", StringComparison.OrdinalIgnoreCase))
            {
                mode = "rollback";
            }
            else if (arg.Equals("--recover", StringComparison.OrdinalIgnoreCase))
            {
                mode = "recover";
            }
            else if (arg.Equals("--plan", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
            {
                planPath = args[++i];
            }
            else if (arg.Equals("--install-root", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
            {
                installRootArg = args[++i];
            }
            else if (arg.Equals("--parent-pid", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
            {
                int.TryParse(args[++i], out parentPid);
            }
        }

        if (string.Equals(mode, "apply", StringComparison.OrdinalIgnoreCase) && !string.IsNullOrWhiteSpace(planPath))
        {
            return RunApply(planPath, parentPid);
        }

        if (string.Equals(mode, "rollback", StringComparison.OrdinalIgnoreCase) && !string.IsNullOrWhiteSpace(installRootArg))
        {
            return RunRollback(installRootArg, parentPid);
        }

        if (mode == "recover" && !string.IsNullOrWhiteSpace(installRootArg))
        {
            var root = Path.GetFullPath(installRootArg);
            var logFile = Path.Combine(root, "logs", "updater.log");
            try
            {
                WaitForProcessExit(parentPid, TimeSpan.FromSeconds(45), message => AppendLog(logFile, message));
                var result = LauncherInstallationService.RecoverFromInterruptedUpdate(root);
                AppendLog(logFile, result.Summary);
                StartLauncher(Path.Combine(root, LauncherInstallationService.CanonicalLauncherExeName), string.Empty);
                return 0;
            }
            catch (Exception ex)
            {
                AppendLog(logFile, $"Recovery failed: {ex.Message}");
                return 1;
            }
        }

        return 2;
    }

    private static int RunApply(string planPath, int cliParentPid)
    {
        LauncherUpdatePlan? plan;
        try
        {
            plan = JsonSerializer.Deserialize<LauncherUpdatePlan>(File.ReadAllText(planPath), JsonOptions);
        }
        catch (Exception ex) when (ex is IOException or JsonException)
        {
            return 3;
        }

        if (plan is null)
            return 3;

        var installRoot = Path.GetFullPath(string.IsNullOrWhiteSpace(plan.InstallRoot)
            ? Path.GetDirectoryName(plan.TargetExePath) ?? string.Empty : plan.InstallRoot);
        void Log(string message) => AppendLog(Path.Combine(installRoot, "logs", "updater.log"), message);
        WaitForProcessExit(cliParentPid > 0 ? cliParentPid : plan.ParentProcessId, TimeSpan.FromSeconds(45), Log);

        var result = LauncherInstallationService.ApplyStagedUpdate(plan, log: Log);
        Log(result.Message);
        if (result.Success || result.RolledBack)
        {
            StartLauncher(result.TargetExePath, result.Success ? plan.RestartArguments : "--update-failed");
        }

        return result.Success ? 0 : 1;
    }

    private static int RunRollback(string installRoot, int parentPid)
    {
        var fullRoot = Path.GetFullPath(installRoot);
        void Log(string message) => AppendLog(Path.Combine(fullRoot, "logs", "updater.log"), message);
        WaitForProcessExit(parentPid, TimeSpan.FromSeconds(45), Log);

        var result = LauncherInstallationService.RollbackToPrevious(fullRoot, log: Log);
        Log(result.Message);
        if (!result.Success)
            return 1;

        StartLauncher(result.TargetExePath, $"--rolled-back --updated-to \"{result.ActiveVersion}\"");
        return 0;
    }

    private static void WaitForProcessExit(int pid, TimeSpan timeout, Action<string> log)
    {
        if (pid <= 0)
        {
            return;
        }

        try
        {
            using var proc = Process.GetProcessById(pid);
            if (!proc.HasExited)
            {
                log($"Waiting for launcher PID {pid} to exit...");
                proc.WaitForExit((int)timeout.TotalMilliseconds);
            }
        }
        catch (ArgumentException)
        {
            // Already exited.
        }
        catch (Exception ex)
        {
            log($"Process wait note: {ex.Message}");
        }

        // Small grace period for Windows file handles / Defender scan release
        Thread.Sleep(350);
    }

    private static void StartLauncher(string exePath, string arguments)
    {
        try
        {
            Process.Start(new ProcessStartInfo
            {
                FileName = exePath,
                Arguments = arguments,
                WorkingDirectory = Path.GetDirectoryName(exePath) ?? string.Empty,
                UseShellExecute = true
            });
        }
        catch
        {
            // Nothing more we can do if shell launch fails.
        }
    }

    private static void AppendLog(string logFile, string message)
    {
        try
        {
            var dir = Path.GetDirectoryName(logFile);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            File.AppendAllText(logFile, $"[{DateTimeOffset.UtcNow:O}] {message}{Environment.NewLine}", Encoding.UTF8);
        }
        catch
        {
            // Never crash updater on log failure.
        }
    }
}
