using SoulspireLauncher.Models;
using SoulspireLauncher.Services;
using static SoulspireLauncher.Services.LauncherInstallationService;

namespace Launcher3;

internal static class LauncherSetup
{
    internal static async Task<string> Install(LauncherSelfUpdateService service, string root,
        IProgress<SyncProgress>? progress, CancellationToken token)
    {
        var latest = await service.CheckForUpdateAsync(new LauncherManifest(), UpdateChannel.Testing,
            token, hostedOnly: true);
        var release = latest.ReleaseMetadata ?? throw new InvalidDataException("No signed launcher available.");
        var launcher = Path.Combine(root, CanonicalLauncherExeName);
        var updater = Path.Combine(root, CanonicalUpdaterExeName);
        Directory.CreateDirectory(root);
        using var gate = File.Open(Path.Combine(root, ".launcher-update.lock"), FileMode.OpenOrCreate,
            FileAccess.Write, FileShare.None);
        if (HasPendingReleasePair(root)) RecoverFromInterruptedUpdate(root);
        var state = LoadInstallState(root);
        if (state != null && (state.Channel != "testing" ||
            LauncherSelfUpdateService.CompareVersionTags(state.CurrentVersion, latest.LatestTag) > 0))
            throw new InvalidDataException("Setup cannot switch channels or downgrade an existing launcher.");

        bool Matches(string path, string? hash) => File.Exists(path) &&
            LauncherPackageVerifier.ComputeSha256Hex(path).Equals(hash, StringComparison.OrdinalIgnoreCase);
        bool Ready() => Matches(launcher, release.ExecutableSha256) && Matches(updater, release.UpdaterSha256);
        if (Ready()) return launcher;
        if (state == null && (File.Exists(launcher) || File.Exists(updater)))
            throw new IOException($"An unmanaged launcher already exists in {root}. Move it before retrying.");

        var staged = await service.DownloadAndVerifyUpdateAsync(latest, progress, token, stagingRootOverride: root);
        try
        {
            token.ThrowIfCancellationRequested();
            var result = ApplyStagedUpdate(new LauncherUpdatePlan
            {
                InstallRoot = root, TargetExePath = launcher, CurrentVersion = state?.CurrentVersion ?? "",
                TargetVersion = release.Version, Channel = "testing",
                StagedExePath = staged.StagedExePath, ExpectedExeSha256 = staged.VerifiedExeSha256,
                StagedUpdaterPath = staged.StagedUpdaterPath, ExpectedUpdaterSha256 = staged.VerifiedUpdaterSha256
            });
            if (!result.Success) throw new IOException(result.Message);
            if (!Ready()) throw new InvalidDataException("The installed launcher files failed verification.");
            return launcher;
        }
        finally
        {
            try { Directory.Delete(staged.StagingDirectory, true); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
        }
    }
}
