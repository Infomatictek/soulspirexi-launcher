using System.IO;
using SoulspireLauncher.Models;

namespace SoulspireLauncher.Services;

public static partial class LauncherInstallationService
{
    /// <summary>
    /// One-time per-user installation into %LOCALAPPDATA%\SoulspireXI\Launcher (no admin required).
    /// Preserves all existing player settings and any existing Ashita installation.
    /// </summary>
    public static LauncherInstallResult InstallPerUser(
        string sourceLauncherExePath,
        string? sourceUpdaterExePath,
        string currentVersion,
        UpdateChannel channel,
        SettingsService settingsService,
        LauncherSettings settings,
        string? plainPassword,
        ShortcutMigrationService shortcutService,
        bool createDesktopShortcut = true,
        bool createStartMenuShortcut = true,
        string? installRootOverride = null)
    {
        if (string.IsNullOrWhiteSpace(sourceLauncherExePath) || !File.Exists(sourceLauncherExePath))
        {
            return new LauncherInstallResult(
                false,
                installRootOverride ?? GetDefaultPerUserInstallRoot(),
                string.Empty,
                null,
                false,
                false,
                "Source SoulspireLauncher.exe could not be found.");
        }

        var installRoot = Path.GetFullPath(installRootOverride ?? GetDefaultPerUserInstallRoot());
        var releaseFolder = Path.Combine(installRoot, ReleasesFolderName, SanitizeVersionFolderName(currentVersion));
        var rollbackDir = Path.Combine(installRoot, RollbackFolderName);
        var logsDir = Path.Combine(installRoot, LogsFolderName);

        Directory.CreateDirectory(installRoot);
        Directory.CreateDirectory(releaseFolder);
        Directory.CreateDirectory(rollbackDir);
        Directory.CreateDirectory(logsDir);

        var sourceSha = LauncherPackageVerifier.ComputeSha256Hex(sourceLauncherExePath);
        var releaseExePath = Path.Combine(releaseFolder, LauncherSelfUpdateService.CanonicalLauncherExeName);
        var activeExePath = Path.Combine(installRoot, LauncherSelfUpdateService.CanonicalLauncherExeName);

        if (!SettingsService.PathsEqual(sourceLauncherExePath, releaseExePath))
        {
            File.Copy(sourceLauncherExePath, releaseExePath, overwrite: true);
        }

        if (!SettingsService.PathsEqual(sourceLauncherExePath, activeExePath))
        {
            var stagingCopy = activeExePath + ".new";
            File.Copy(releaseExePath, stagingCopy, overwrite: true);
            ReplaceFileWithRetry(stagingCopy, activeExePath, backupPath: null, maxRetries: 10, retryDelayMs: 200);
        }

        string? installedUpdaterPath = null;
        if (!string.IsNullOrWhiteSpace(sourceUpdaterExePath) && File.Exists(sourceUpdaterExePath))
        {
            var releaseUpdater = Path.Combine(releaseFolder, CanonicalUpdaterExeName);
            var activeUpdater = Path.Combine(installRoot, CanonicalUpdaterExeName);
            if (!SettingsService.PathsEqual(sourceUpdaterExePath, releaseUpdater))
            {
                File.Copy(sourceUpdaterExePath, releaseUpdater, overwrite: true);
            }
            if (!SettingsService.PathsEqual(sourceUpdaterExePath, activeUpdater))
            {
                var stagingUpdater = activeUpdater + ".new";
                File.Copy(releaseUpdater, stagingUpdater, overwrite: true);
                ReplaceFileWithRetry(stagingUpdater, activeUpdater, backupPath: null, maxRetries: 10, retryDelayMs: 200);
            }
            installedUpdaterPath = activeUpdater;
        }

        // Preserve any pre-existing Ashita installation located next to the old portable launcher
        // so moving to %LOCALAPPDATA%\SoulspireXI\Launcher never forces re-downloading Ashita/DATs.
        var oldLauncherDir = Path.GetDirectoryName(sourceLauncherExePath);
        if (!string.IsNullOrWhiteSpace(oldLauncherDir) &&
            !SettingsService.PathsEqual(oldLauncherDir, installRoot) &&
            !settings.UseCustomAshitaPath)
        {
            var existingPortableAshita = Path.Combine(oldLauncherDir, "Ashita");
            if (File.Exists(Path.Combine(existingPortableAshita, "Ashita-cli.exe")))
            {
                settings.AshitaPath = existingPortableAshita;
                settings.UseCustomAshitaPath = true;
                settingsService.Save(settings, plainPassword);
            }
        }

        var existingState = LoadInstallState(installRoot);
        var newState = new LauncherInstallState
        {
            SchemaVersion = 2,
            InstallMode = "per-user",
            InstallRoot = installRoot,
            Channel = LauncherSelfUpdateService.GetChannelSlug(channel),
            CurrentVersion = currentVersion,
            CurrentReleaseDir = releaseFolder,
            ActiveExecutableSha256 = sourceSha,
            ActiveUpdaterSha256 = installedUpdaterPath is null ? null : LauncherPackageVerifier.ComputeSha256Hex(installedUpdaterPath),
            PreviousVersion = existingState?.PreviousVersion,
            PreviousBackupPath = existingState?.PreviousBackupPath,
            PreviousBackupSha256 = existingState?.PreviousBackupSha256,
            PreviousUpdaterSha256 = existingState?.PreviousUpdaterSha256,
            PreviousWasLauncherOnly = existingState?.PreviousWasLauncherOnly ?? false,
            PendingVerification = false,
            LastUpdateStatus = "installed",
            UpdatedAtUtc = DateTimeOffset.UtcNow.ToString("O")
        };
        SaveInstallState(installRoot, newState);

        var desktopOk = createDesktopShortcut && shortcutService.CreateDesktopShortcut(activeExePath);
        var startMenuOk = createStartMenuShortcut && shortcutService.CreateStartMenuShortcut(activeExePath);

        return new LauncherInstallResult(
            true,
            installRoot,
            activeExePath,
            installedUpdaterPath,
            desktopOk,
            startMenuOk,
            $"Installed SoulspireXI Launcher {currentVersion} to {installRoot} (per-user, no admin required).");
    }
}
