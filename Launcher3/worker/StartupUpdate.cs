using System.Diagnostics;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;
using static SoulspireLauncher.Services.LauncherInstallationService;

namespace Launcher3;

internal static class StartupUpdate
{
    internal static bool ShouldInstall(LauncherUpdateCheckResult check, UpdateChannel channel,
        string current, LauncherInstallState? state, bool automatic)
    {
        if (!check.UpdateAvailable || check.Channel != channel || check.ReleaseMetadata is not { } meta ||
            meta.Channel != LauncherSelfUpdateService.GetChannelSlug(channel) ||
            LauncherSelfUpdateService.CompareVersionTags(check.LatestTag, current) <= 0)
            return false;
        return !automatic || string.IsNullOrWhiteSpace(state?.RolledBackFrom) ||
            LauncherSelfUpdateService.CompareVersionTags(check.LatestTag, state.RolledBackFrom) > 0;
    }

    sealed class Progress : IProgress<SyncProgress>
    {
        int last = -1;
        public void Report(SyncProgress value)
        {
            int step = (int)value.Percent;
            if (step == last) return;
            last = step;
            Worker.Send(new { progress = value.Message, completed = step, total = 100, received = 0, speed = 0 });
        }
    }

    static bool InUse(int parent)
    {
        foreach (var name in new[] { "VanaCore", "SoulspireLauncher" })
            foreach (var proc in Process.GetProcessesByName(name))
                using (proc)
                    if (proc.Id != parent) return true;
        return false;
    }

    internal static async Task<object> Run(LauncherSelfUpdateService updater, UpdateChannel channel,
        string launcher, int parent, bool automatic)
    {
        string root = Path.GetDirectoryName(launcher)!;
        var current = LauncherSelfUpdateService.GetCurrentInformationalVersion();
        if (automatic && InUse(parent))
            return new { message = "Update deferred while the game or another launcher is open." };
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(Worker.Token);
        timeout.CancelAfter(TimeSpan.FromSeconds(automatic ? 6 : 30));
        var check = await updater.CheckForUpdateAsync(new LauncherManifest(), channel, timeout.Token, hostedOnly: automatic);
        if (check.ReleaseMetadata is null) throw new InvalidDataException("Signed launcher feed unavailable.");
        if (!check.UpdateAvailable) return new { message = automatic ? "" : "No newer signed launcher available." };
        var state = LoadInstallState(root);
        if (!ShouldInstall(check, channel, current, state, automatic))
            return new { message = "Update held after rollback. Use Update launcher in Settings to retry." };

        if (InUse(parent)) throw new IOException("Close the game and other launchers before updating.");
        using var gate = File.Open(Path.Combine(root, ".launcher-update.lock"), FileMode.OpenOrCreate, FileAccess.Write, FileShare.None);
        timeout.CancelAfter(TimeSpan.FromMinutes(5));
        var progress = new Progress();
        var staged = await updater.DownloadAndVerifyUpdateAsync(check, progress, timeout.Token);
        timeout.Token.ThrowIfCancellationRequested();
        if (InUse(parent)) throw new IOException("Close the game and other launchers before restarting.");
        progress.Report(new SyncProgress { Message = "Update verified. Restarting launcher…", Percent = 100 });
        if (!updater.LaunchStandaloneUpdaterAndPrepareRestart(staged, launcher, parentPid: parent))
            throw new IOException("The verified updater could not start.");
        return new { exit = true, message = "Restarting launcher…" };
    }
}
