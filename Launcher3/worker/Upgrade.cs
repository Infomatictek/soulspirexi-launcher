using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32;
using SoulspireLauncher.Models;
using static SoulspireLauncher.Services.LauncherInstallationService;

namespace Launcher3;

internal static class Upgrade
{
    const string Client = @"SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}";

    internal static bool HasWebView2()
    {
        foreach (var hive in new[] { RegistryHive.LocalMachine, RegistryHive.CurrentUser })
        {
            try
            {
                using var key = RegistryKey.OpenBaseKey(hive, RegistryView.Registry32);
                using var runtime = key.OpenSubKey(Client);
                if (runtime?.GetValue("pv") is not string pv ||
                    !Version.TryParse(pv, out var version) || version <= new Version(0, 0, 0, 0))
                    continue;
                var folder = hive == RegistryHive.LocalMachine
                    ? Environment.SpecialFolder.ProgramFilesX86 : Environment.SpecialFolder.LocalApplicationData;
                var location = runtime.GetValue("location") as string;
                const string browser = "msedgewebview2.exe";
                if (!string.IsNullOrWhiteSpace(location) &&
                    (File.Exists(Path.Combine(location, pv, browser)) || File.Exists(Path.Combine(location, browser))))
                    return true;
                var standard = Path.Combine(Environment.GetFolderPath(folder), @"Microsoft\EdgeWebView\Application");
                if (File.Exists(Path.Combine(standard, pv, browser))) return true;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.Security.SecurityException)
            {
                // A restricted machine key does not exclude a per-user runtime.
            }
        }
        return false;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int MessageBox(IntPtr owner, string message, string caption, uint type);

    internal static bool Confirm(string message) =>
        MessageBox(IntPtr.Zero, message, "SoulspireXI Launcher", 0x24) == 6;

    internal static void Warn(string message) => MessageBox(IntPtr.Zero, message, "SoulspireXI Launcher", 0x30);

    internal static int Apply(LauncherUpdatePlan plan, string root, Action<string> log) =>
        Run(plan, root, log, WebViewSetup.Ensure, Start, Warn);

    static bool Start(string path, string args, bool watch)
    {
        using var child = Process.Start(new ProcessStartInfo(path, args)
        {
            WorkingDirectory = Path.GetDirectoryName(path)!,
            UseShellExecute = false
        });
        // A normal close is not a crash. Never terminate a slow launch.
        return child != null && (!watch || !child.WaitForExit(30000) || child.ExitCode == 0);
    }

    internal static int Run(LauncherUpdatePlan plan, string root, Action<string> log,
        Func<bool> ready, Func<string, string, bool, bool> start, Action<string> alert)
    {
        bool TryStart(string path, string args, bool watch)
        {
            try { return start(path, args, watch); }
            catch (Exception ex) when (ex is Win32Exception or IOException or UnauthorizedAccessException or InvalidOperationException)
            {
                log($"Launcher start failed: {ex.Message}");
                return false;
            }
        }

        int Stop(string reason)
        {
            log(reason);
            var restarted = CanRestartInstalledPair(root) &&
                TryStart(Path.Combine(root, CanonicalLauncherExeName), "--update-failed", false);
            var message = restarted ? "The previous launcher was restarted." :
                "The launcher could not restart safely. See logs\\updater.log in the launcher folder.";
            log(message);
            alert($"{reason}\n\n{message}");
            return 1;
        }

        if (!ready())
            return Stop("Install or repair Microsoft Edge WebView2 Runtime, then retry. The update was skipped.");

        var result = ApplyStagedUpdate(plan, log: log);
        log(result.Message);
        if (!result.Success) return Stop("The launcher update could not finish.");
        if (TryStart(result.TargetExePath, plan.RestartArguments, true)) return 0;

        log("New launcher failed during startup. Checking the verified rollback pair.");
        var restored = RollbackFailedStartup(root, plan, log);
        log(restored.Message);
        if (restored.Success)
            return Stop("Launcher 3 could not open. The previous version was restored. Check Microsoft Edge WebView2 Runtime.");
        alert("Launcher 3 could not open and automatic rollback was unavailable. See logs\\updater.log.");
        return 1;
    }
}
