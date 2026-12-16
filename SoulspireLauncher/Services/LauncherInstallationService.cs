using System.IO;
using System.Text;
using System.Text.Json;
using SoulspireLauncher.Models;

namespace SoulspireLauncher.Services;

public sealed record LauncherInstallResult(
    bool Success,
    string InstallRoot,
    string InstalledExePath,
    string? InstalledUpdaterPath,
    bool DesktopShortcutCreated,
    bool StartMenuShortcutCreated,
    string Message);

public sealed record LauncherApplyResult(
    bool Success,
    bool RolledBack,
    string TargetExePath,
    string ActiveVersion,
    string? PreviousVersion,
    string Message);

public sealed record InterruptedUpdateRecoveryResult(
    bool RecoveredCorruptOrMissingExe,
    int CleanedTempFilesCount,
    bool ClearedPendingVerification,
    string Summary);

/// <summary>
/// Manages per-user zero-admin installation (%LOCALAPPDATA%\SoulspireXI\Launcher),
/// versioned releases/, atomic update replacement, verified rollback, old-release pruning,
/// and recovery from interrupted updates.
/// </summary>
public static partial class LauncherInstallationService
{
    public const string InstallStateFileName = "install-state.json";
    public const string ReleasesFolderName = "releases";
    public const string RollbackFolderName = "rollback";
    public const string LogsFolderName = "logs";
    public const string RollbackBackupFileName = "SoulspireLauncher.prev.exe";
    public const string CanonicalLauncherExeName = "SoulspireLauncher.exe";
    public const string LegacyLauncherExeName = "OverlordsLauncher.exe";
    public const string CanonicalUpdaterExeName = "SoulspireUpdater.exe";
    public const int DefaultRetainedReleases = 2;

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true
    };

    public static string ResolveCanonicalTargetExePath(string currentExePath)
    {
        if (string.IsNullOrWhiteSpace(currentExePath))
        {
            return currentExePath;
        }

        var fileName = Path.GetFileName(currentExePath);
        if (string.Equals(fileName, LegacyLauncherExeName, StringComparison.OrdinalIgnoreCase))
        {
            var dir = Path.GetDirectoryName(currentExePath) ?? string.Empty;
            return Path.Combine(dir, CanonicalLauncherExeName);
        }

        return currentExePath;
    }

    public static string GetDefaultPerUserInstallRoot()
    {
        var localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        return Path.Combine(localAppData, "SoulspireXI", "Launcher");
    }

    public static bool IsRunningFromPerUserInstall(string? currentExePath, string? perUserRootOverride = null)
    {
        if (string.IsNullOrWhiteSpace(currentExePath))
        {
            return false;
        }

        var root = Path.GetFullPath(perUserRootOverride ?? GetDefaultPerUserInstallRoot())
            .TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        var exeDir = Path.GetFullPath(Path.GetDirectoryName(currentExePath) ?? string.Empty)
            .TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);

        return string.Equals(exeDir, root, StringComparison.OrdinalIgnoreCase);
    }

    public static string GetInstallStatePath(string installRoot) =>
        Path.Combine(installRoot, InstallStateFileName);

    public static string GetRollbackBackupPath(string installRoot) =>
        Path.Combine(installRoot, RollbackFolderName, RollbackBackupFileName);

    public static string SanitizeVersionFolderName(string version)
    {
        var raw = string.IsNullOrWhiteSpace(version) ? "unknown" : version.Trim().TrimStart('v', 'V');
        var sb = new StringBuilder(raw.Length);
        foreach (var ch in raw)
        {
            sb.Append(char.IsLetterOrDigit(ch) || ch is '.' or '-' or '_' ? ch : '_');
        }

        var result = sb.ToString().Trim('.', '_');
        return string.IsNullOrWhiteSpace(result) ? "unknown" : result;
    }

    public static LauncherInstallState? LoadInstallState(string installRoot)
    {
        var path = GetInstallStatePath(installRoot);
        if (!File.Exists(path))
        {
            return null;
        }

        try
        {
            var json = File.ReadAllText(path, Encoding.UTF8);
            return JsonSerializer.Deserialize<LauncherInstallState>(json, JsonOptions);
        }
        catch
        {
            return null;
        }
    }

    public static void SaveInstallState(string installRoot, LauncherInstallState state)
    {
        Directory.CreateDirectory(installRoot);
        var path = GetInstallStatePath(installRoot);
        var tmpPath = path + $".{Environment.ProcessId}.tmp";
        var json = JsonSerializer.Serialize(state, JsonOptions);
        File.WriteAllText(tmpPath, json, Encoding.UTF8);
        File.Move(tmpPath, path, overwrite: true);
    }

    private const string PendingPairFileName = "pending-release-pair.json";
    private const string UpdaterBackupFileName = "SoulspireUpdater.prev.exe";

    private sealed record PendingPair(
        string LauncherSource, string? UpdaterSource, LauncherInstallState State, bool IsRollback,
        string? RecoveryUpdaterSource = null, string? RecoveryUpdaterSha256 = null);

    private static bool Matches(string path, string? sha256) =>
        LauncherPackageVerifier.IsValidSha256Hex(sha256) && File.Exists(path) &&
        LauncherPackageVerifier.ComputeSha256Hex(path).Equals(sha256, StringComparison.OrdinalIgnoreCase);

    private static bool IsActivePairValid(string root, LauncherInstallState state)
    {
        var updater = Path.Combine(root, CanonicalUpdaterExeName);
        return Matches(Path.Combine(root, CanonicalLauncherExeName), state.ActiveExecutableSha256) &&
            (state.ActiveUpdaterSha256 is null ? !File.Exists(updater) : Matches(updater, state.ActiveUpdaterSha256));
    }

    internal static bool CanRestartInstalledPair(string root)
    {
        try
        {
            using var installLock = LockInstallation(root);
            return !HasPendingReleasePair(root) && LoadInstallState(root) is { } state &&
                IsActivePairValid(root, state);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }

    private static string GetUpdaterBackupPath(string root) =>
        Path.Combine(root, RollbackFolderName, UpdaterBackupFileName);

    private static bool HasVerifiedBackup(string root, LauncherInstallState state) =>
        string.Equals(state.PreviousBackupPath, GetRollbackBackupPath(root), StringComparison.OrdinalIgnoreCase) &&
        Matches(GetRollbackBackupPath(root), state.PreviousBackupSha256) &&
        (state.PreviousWasLauncherOnly
            ? state.PreviousUpdaterSha256 is null
            : Matches(GetUpdaterBackupPath(root), state.PreviousUpdaterSha256));

    public static bool CanRollback(string installRoot, out LauncherInstallState? state)
    {
        var root = Path.GetFullPath(installRoot);
        state = LoadInstallState(root);
        return state is not null && !HasPendingReleasePair(root) && HasVerifiedBackup(root, state);
    }

    public static bool HasPendingReleasePair(string root) =>
        File.Exists(Path.Combine(root, PendingPairFileName));

    public static string? GetVerifiedRecoveryUpdater(string root)
    {
        var pair = ReadPendingPair(root);
        var path = pair.IsRollback ? pair.RecoveryUpdaterSource : pair.UpdaterSource;
        var sha = pair.IsRollback ? pair.RecoveryUpdaterSha256 : pair.State.ActiveUpdaterSha256;
        return path is not null && Matches(path, sha) ? path : null;
    }

    private static FileStream LockInstallation(string root)
    {
        Directory.CreateDirectory(root);
        return new FileStream(Path.Combine(root, ".release-pair.lock"), FileMode.OpenOrCreate,
            FileAccess.ReadWrite, FileShare.None);
    }

    private static void SavePendingPair(string root, PendingPair pair)
    {
        var path = Path.Combine(root, PendingPairFileName);
        var temporary = path + ".tmp";
        using (var stream = new FileStream(temporary, FileMode.Create, FileAccess.Write, FileShare.None))
        {
            JsonSerializer.Serialize(stream, pair, JsonOptions);
            stream.Flush(flushToDisk: true);
        }

        File.Move(temporary, path, overwrite: true);
    }

    private static PendingPair ReadPendingPair(string root) =>
        JsonSerializer.Deserialize<PendingPair>(File.ReadAllText(Path.Combine(root, PendingPairFileName)), JsonOptions)
        ?? throw new InvalidDataException("The pending launcher release pair could not be read.");

    private static void ValidatePairSources(PendingPair pair)
    {
        if (!Matches(pair.LauncherSource, pair.State.ActiveExecutableSha256) ||
            (pair.UpdaterSource is null
                ? pair.State.ActiveUpdaterSha256 is not null
                : !Matches(pair.UpdaterSource, pair.State.ActiveUpdaterSha256)))
        {
            throw new InvalidDataException("The saved launcher and updater release pair failed verification.");
        }
    }

    private static void CompletePendingPair(string root, PendingPair pair, int retries, int delay, Action<string>? log)
    {
        ValidatePairSources(pair);
        var launcher = Path.Combine(root, CanonicalLauncherExeName);
        var updater = Path.Combine(root, CanonicalUpdaterExeName);

        void InstallFile(string? source, string target, string? expectedSha)
        {
            if (source is null)
            {
                File.Delete(target);
                return;
            }

            if (Matches(target, expectedSha))
                return;

            var pending = target + ".new";
            File.Copy(source, pending, overwrite: true);
            if (!Matches(pending, expectedSha))
                throw new IOException($"Staged copy of {Path.GetFileName(target)} failed verification.");

            ReplaceFileWithRetry(pending, target, backupPath: null, retries, delay, log);
        }

        // Rollback activates an older launcher last, since that launcher may predate this journal.
        if (pair.IsRollback)
            InstallFile(pair.UpdaterSource, updater, pair.State.ActiveUpdaterSha256);
        InstallFile(pair.LauncherSource, launcher, pair.State.ActiveExecutableSha256);
        if (!pair.IsRollback)
            InstallFile(pair.UpdaterSource, updater, pair.State.ActiveUpdaterSha256);

        if (!IsActivePairValid(root, pair.State))
            throw new IOException("The active launcher and updater failed release pair verification.");

        SaveInstallState(root, pair.State);
        File.Delete(Path.Combine(root, PendingPairFileName));
    }

    public static LauncherApplyResult ApplyStagedUpdate(
        LauncherUpdatePlan plan,
        int maxLockRetries = 20,
        int retryDelayMs = 250,
        bool requirePeHeader = true,
        long minimumExeBytes = LauncherPackageVerifier.DefaultMinimumValidExeBytes,
        int retainedReleases = DefaultRetainedReleases,
        Action<string>? log = null)
    {
        ArgumentNullException.ThrowIfNull(plan);
        var root = Path.GetFullPath(string.IsNullOrWhiteSpace(plan.InstallRoot)
            ? Path.GetDirectoryName(plan.TargetExePath) ?? string.Empty : plan.InstallRoot);
        var launcher = Path.Combine(root, CanonicalLauncherExeName);
        var updater = Path.Combine(root, CanonicalUpdaterExeName);

        try
        {
            using var installLock = LockInstallation(root);
            if (HasPendingReleasePair(root))
                CompletePendingPair(root, ReadPendingPair(root), maxLockRetries, retryDelayMs, log);

            if (!string.Equals(Path.GetFullPath(ResolveCanonicalTargetExePath(plan.TargetExePath)), launcher, StringComparison.OrdinalIgnoreCase) ||
                !LauncherPackageVerifier.IsValidSha256Hex(plan.ExpectedExeSha256))
                throw new InvalidDataException("Invalid launcher target or expected SHA-256.");

            var launcherCheck = LauncherPackageVerifier.VerifyFileIntegrity(
                plan.StagedExePath, plan.ExpectedExeSha256, 0, minimumExeBytes, requirePeHeader);
            if (!launcherCheck.IsValid)
                throw new InvalidDataException(launcherCheck.ErrorMessage);

            var hasUpdater = !string.IsNullOrWhiteSpace(plan.StagedUpdaterPath);
            if (hasUpdater || File.Exists(updater) || plan.ExpectedUpdaterSha256 is not null)
            {
                if (!hasUpdater || !LauncherPackageVerifier.IsValidSha256Hex(plan.ExpectedUpdaterSha256))
                    throw new InvalidDataException("A verified updater is required with this launcher update.");

                var updaterCheck = LauncherPackageVerifier.VerifyFileIntegrity(
                    plan.StagedUpdaterPath!, plan.ExpectedUpdaterSha256, 0, 64, requirePeHeader);
                if (!updaterCheck.IsValid)
                    throw new InvalidDataException(updaterCheck.ErrorMessage);
            }

            var existingState = LoadInstallState(root);
            if (existingState?.ActiveUpdaterSha256 is not null && !IsActivePairValid(root, existingState))
                throw new InvalidDataException("The installed launcher and updater do not match the recorded release pair.");
            if (existingState is not null && !string.IsNullOrWhiteSpace(existingState.ActiveExecutableSha256) &&
                !Matches(launcher, existingState.ActiveExecutableSha256))
                throw new InvalidDataException("The installed launcher does not match the recorded release.");

            var releaseDir = Path.Combine(root, ReleasesFolderName, SanitizeVersionFolderName(plan.TargetVersion));
            Directory.CreateDirectory(releaseDir);
            var releaseLauncher = Path.Combine(releaseDir, CanonicalLauncherExeName);
            var releaseUpdater = hasUpdater ? Path.Combine(releaseDir, CanonicalUpdaterExeName) : null;
            File.Copy(plan.StagedExePath, releaseLauncher, overwrite: true);
            if (releaseUpdater is not null)
                File.Copy(plan.StagedUpdaterPath!, releaseUpdater, overwrite: true);

            var state = new LauncherInstallState
            {
                SchemaVersion = 2,
                InstallMode = existingState?.InstallMode ?? (IsRunningFromPerUserInstall(launcher) ? "per-user" : "portable"),
                InstallRoot = root,
                Channel = plan.Channel,
                CurrentVersion = plan.TargetVersion,
                CurrentReleaseDir = releaseDir,
                ActiveExecutableSha256 = launcherCheck.ComputedSha256,
                ActiveUpdaterSha256 = plan.ExpectedUpdaterSha256,
                PendingVerification = true,
                PendingTargetVersion = plan.TargetVersion,
                LastUpdateStatus = "installed-pending-restart",
                UpdatedAtUtc = DateTimeOffset.UtcNow.ToString("O")
            };

            var pair = new PendingPair(releaseLauncher, releaseUpdater, state, IsRollback: false);
            ValidatePairSources(pair);
            if (File.Exists(launcher))
            {
                Directory.CreateDirectory(Path.Combine(root, RollbackFolderName));
                state.PreviousVersion = existingState?.CurrentVersion ?? plan.CurrentVersion;
                state.PreviousBackupPath = GetRollbackBackupPath(root);
                state.PreviousBackupSha256 = BackupFileWithRetry(
                    launcher, state.PreviousBackupPath, maxLockRetries, retryDelayMs, log);
                state.PreviousWasLauncherOnly = !File.Exists(updater);
                if (!state.PreviousWasLauncherOnly)
                    state.PreviousUpdaterSha256 = BackupFileWithRetry(
                        updater, GetUpdaterBackupPath(root), maxLockRetries, retryDelayMs, log);
            }

            SavePendingPair(root, pair);
            CompletePendingPair(root, pair, maxLockRetries, retryDelayMs, log);
            PruneOldReleases(root, Math.Max(1, retainedReleases), releaseDir, log);
            return new LauncherApplyResult(true, false, launcher, state.CurrentVersion, state.PreviousVersion,
                $"Installed SoulspireXI Launcher {state.CurrentVersion}.");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException or InvalidDataException)
        {
            if (!HasPendingReleasePair(root))
                RecordFailureState(root, plan, ex.Message);
            return new LauncherApplyResult(false, false, launcher, plan.CurrentVersion, null, ex.Message);
        }
    }

    public static LauncherApplyResult RollbackToPrevious(
        string installRoot, int maxLockRetries = 20, int retryDelayMs = 250, Action<string>? log = null)
    {
        return RollbackCore(installRoot, maxLockRetries, retryDelayMs, log, null);
    }

    internal static LauncherApplyResult RollbackFailedStartup(string root, LauncherUpdatePlan plan, Action<string> log)
        => RollbackCore(root, 20, 250, log, plan);

    private static LauncherApplyResult RollbackCore(string installRoot, int maxLockRetries,
        int retryDelayMs, Action<string>? log, LauncherUpdatePlan? failedStartup)
    {
        var root = Path.GetFullPath(installRoot);
        var launcher = Path.Combine(root, CanonicalLauncherExeName);
        LauncherInstallState? state = null;
        try
        {
            using var installLock = LockInstallation(root);
            if (failedStartup is not null)
            {
                // A delayed exit from one launch must never undo another transaction.
                state = LoadInstallState(root);
                if (HasPendingReleasePair(root) || state is not { PendingVerification: true } ||
                    state.CurrentVersion != failedStartup.TargetVersion ||
                    !string.Equals(state.ActiveExecutableSha256, failedStartup.ExpectedExeSha256, StringComparison.OrdinalIgnoreCase) ||
                    !string.Equals(state.ActiveUpdaterSha256, failedStartup.ExpectedUpdaterSha256, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Installation changed or startup was already verified. Automatic rollback skipped.");
            }
            else
            {
                if (HasPendingReleasePair(root))
                    CompletePendingPair(root, ReadPendingPair(root), maxLockRetries, retryDelayMs, log);
                state = LoadInstallState(root);
            }
            if (state is null || !HasVerifiedBackup(root, state))
                throw new InvalidDataException("No verified previous launcher and updater pair is available.");

            var pair = PrepareRollback(root, state);
            SavePendingPair(root, pair);
            CompletePendingPair(root, pair, maxLockRetries, retryDelayMs, log);
            return new LauncherApplyResult(true, true, launcher, state.CurrentVersion, state.PreviousVersion,
                $"Rolled back SoulspireXI Launcher to {state.CurrentVersion}.");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException or InvalidDataException)
        {
            return new LauncherApplyResult(false, false, launcher, state?.CurrentVersion ?? string.Empty,
                state?.PreviousVersion, $"Rollback failed: {ex.Message}");
        }
    }

    private static PendingPair PrepareRollback(string root, LauncherInstallState state)
    {
        var recoveryUpdater = state.ActiveUpdaterSha256 is null || string.IsNullOrWhiteSpace(state.CurrentReleaseDir)
            ? null : Path.Combine(state.CurrentReleaseDir, CanonicalUpdaterExeName);
        var recoverySha = state.ActiveUpdaterSha256;
        state.RolledBackFrom = state.CurrentVersion;
        state.CurrentVersion = state.PreviousVersion ?? "previous";
        state.CurrentReleaseDir = Path.Combine(root, RollbackFolderName);
        state.ActiveExecutableSha256 = state.PreviousBackupSha256!;
        state.ActiveUpdaterSha256 = state.PreviousUpdaterSha256;
        state.PendingVerification = false;
        state.PendingTargetVersion = null;
        state.LastUpdateStatus = "rolled-back";
        state.LastUpdateError = null;
        state.UpdatedAtUtc = DateTimeOffset.UtcNow.ToString("O");
        return new PendingPair(GetRollbackBackupPath(root),
            state.PreviousWasLauncherOnly ? null : GetUpdaterBackupPath(root), state, IsRollback: true,
            RecoveryUpdaterSource: recoveryUpdater, RecoveryUpdaterSha256: recoverySha);
    }

    public static InterruptedUpdateRecoveryResult RecoverFromInterruptedUpdate(string installRoot)
    {
        var root = Path.GetFullPath(installRoot);
        using var installLock = LockInstallation(root);
        var cleaned = 0;
        // A pending journal owns the staging paths until it has finished.
        var recovered = HasPendingReleasePair(root);
        if (recovered)
            CompletePendingPair(root, ReadPendingPair(root), 10, 200, null);
        else
            cleaned = CleanInterruptedFiles(root);

        var state = LoadInstallState(root);
        if (state is { SchemaVersion: 1, ActiveUpdaterSha256: null } &&
            LegacyInstalledPairMatches(root, state, out var legacyUpdaterSha))
        {
            // The bridge may have been applied by the previous updater, which stored the
            // two verified files in releases/<version> but persisted only the launcher hash.
            RestoreTesting48UpdaterBackup(root, state);
            state.SchemaVersion = 2;
            state.ActiveUpdaterSha256 = legacyUpdaterSha;
            SaveInstallState(root, state);
        }

        if (state is not null && LauncherPackageVerifier.IsValidSha256Hex(state.ActiveExecutableSha256) &&
            !IsActivePairValid(root, state))
        {
            if (!HasVerifiedBackup(root, state))
                throw new InvalidDataException("The active launcher and updater do not match and no verified rollback pair is available.");

            var pair = PrepareRollback(root, state);
            SavePendingPair(root, pair);
            CompletePendingPair(root, pair, 10, 200, null);
            recovered = true;
        }

        if (recovered)
            cleaned += CleanInterruptedFiles(root);

        var clearedPending = state?.PendingVerification == true;
        if (clearedPending)
        {
            state!.PendingVerification = false;
            state.PendingTargetVersion = null;
            state.LastUpdateStatus = "verified";
            state.UpdatedAtUtc = DateTimeOffset.UtcNow.ToString("O");
            SaveInstallState(root, state);
        }

        return new InterruptedUpdateRecoveryResult(recovered, cleaned, clearedPending,
            recovered ? "Recovered the verified launcher release pair." : "Launcher release pair verified.");
    }

    private static int CleanInterruptedFiles(string root)
    {
        var cleaned = 0;
        foreach (var pattern in new[] { "*.new", "*.swap-bak", "*.restore", "*.rollback-new", "*.part", ".update-write-test-*.tmp" })
        {
            foreach (var file in Directory.GetFiles(root, pattern))
                if (SafeDeleteFile(file))
                    cleaned++;
        }

        return cleaned;
    }

    // The shipped .48 updater saves only the outgoing launcher. The bridge carries
    // the published updater so even a portable installation can roll back offline.
    private static void RestoreTesting48UpdaterBackup(string root, LauncherInstallState state)
    {
        const string launcherDigest = "1423397a529bada8b387855fef0645b39966228abcded66c4d06ccc0130c6e48";
        const string updaterDigest = "36061e248a7f540686830857d51ac1feed814c8db7bc3a4dc51a868cca1f29e1";
        // The shipped .48 self-updater persists LatestTag, including its leading v.
        if (!(string.Equals(state.CurrentVersion, "v2.2.3-testing.49", StringComparison.OrdinalIgnoreCase) ||
              string.Equals(state.CurrentVersion, "2.2.3-testing.49", StringComparison.OrdinalIgnoreCase)) ||
            !string.Equals(state.PreviousBackupSha256, launcherDigest, StringComparison.OrdinalIgnoreCase) ||
            !Matches(GetRollbackBackupPath(root), launcherDigest))
            return;

        using var source = typeof(LauncherInstallationService).Assembly
            .GetManifestResourceStream("SoulspireLauncher.Testing48Updater");
        if (source is null)
            throw new InvalidDataException("The Testing bridge is missing its verified .48 rollback updater.");
        var destination = GetUpdaterBackupPath(root);
        var temporary = destination + ".tmp";
        try
        {
            using (var output = File.Create(temporary))
                source.CopyTo(output);
            if (!Matches(temporary, updaterDigest))
                throw new InvalidDataException("Invalid Testing .48 rollback updater.");
            File.Move(temporary, destination, overwrite: true);
            state.PreviousUpdaterSha256 = updaterDigest;
            state.PreviousWasLauncherOnly = false;
        }
        finally
        {
            SafeDeleteFile(temporary);
        }
    }

    private static bool LegacyInstalledPairMatches(string root, LauncherInstallState state, out string? updaterSha)
    {
        updaterSha = null;
        var release = Path.Combine(root, ReleasesFolderName, SanitizeVersionFolderName(state.CurrentVersion));
        var releasedUpdater = Path.Combine(release, CanonicalUpdaterExeName);
        if (!string.Equals(state.CurrentReleaseDir, release, StringComparison.OrdinalIgnoreCase) ||
            !Matches(Path.Combine(release, CanonicalLauncherExeName), state.ActiveExecutableSha256) ||
            !Matches(Path.Combine(root, CanonicalLauncherExeName), state.ActiveExecutableSha256) ||
            !File.Exists(releasedUpdater))
            return false;

        updaterSha = LauncherPackageVerifier.ComputeSha256Hex(releasedUpdater);
        return Matches(Path.Combine(root, CanonicalUpdaterExeName), updaterSha);
    }

    public static int PruneOldReleases(
        string installRoot,
        int keepLatestCount = DefaultRetainedReleases,
        string? protectReleaseDir = null,
        Action<string>? log = null)
    {
        var releasesRoot = Path.Combine(installRoot, ReleasesFolderName);
        if (!Directory.Exists(releasesRoot))
        {
            return 0;
        }

        var normalizedProtected = string.IsNullOrWhiteSpace(protectReleaseDir)
            ? null
            : Path.GetFullPath(protectReleaseDir).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);

        var dirs = new DirectoryInfo(releasesRoot)
            .GetDirectories()
            .OrderByDescending(d => d.LastWriteTimeUtc)
            .ToList();

        var removed = 0;
        var kept = 0;
        foreach (var dir in dirs)
        {
            var fullPath = dir.FullName.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            if (normalizedProtected is not null &&
                string.Equals(fullPath, normalizedProtected, StringComparison.OrdinalIgnoreCase))
            {
                kept++;
                continue;
            }

            if (kept < keepLatestCount)
            {
                kept++;
                continue;
            }

            try
            {
                dir.Delete(recursive: true);
                removed++;
                log?.Invoke($"Pruned old launcher release directory: {dir.Name}");
            }
            catch
            {
                // Ignore locked/old directories and retry on next update.
            }
        }

        return removed;
    }

    internal static string BackupFileWithRetry(
        string sourceFile,
        string rollbackBackupPath,
        int maxRetries,
        int retryDelayMs,
        Action<string>? log = null)
    {
        Exception? lastException = null;
        var attempts = Math.Max(1, maxRetries);
        var tmpBackup = rollbackBackupPath + ".tmp";

        for (var attempt = 1; attempt <= attempts; attempt++)
        {
            try
            {
                var sha = LauncherPackageVerifier.ComputeSha256Hex(sourceFile);
                File.Copy(sourceFile, tmpBackup, overwrite: true);
                var backupVerify = LauncherPackageVerifier.VerifyFileIntegrity(
                    tmpBackup,
                    sha,
                    expectedSize: 0,
                    minimumSizeBytes: 1,
                    requirePeHeader: false);
                if (!backupVerify.IsValid)
                {
                    throw new IOException($"Failed to verify rollback backup: {backupVerify.ErrorMessage}");
                }

                File.Move(tmpBackup, rollbackBackupPath, overwrite: true);
                return sha;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                SafeDeleteFile(tmpBackup);
                lastException = ex;
                log?.Invoke($"File lock / antivirus retry {attempt}/{attempts} backing up {Path.GetFileName(sourceFile)}: {ex.Message}");
                if (attempt < attempts)
                {
                    Thread.Sleep(Math.Max(10, retryDelayMs));
                }
            }
        }

        throw new IOException(
            $"Could not back up {sourceFile} after {attempts} attempts (file may be locked by another process or antivirus scan): {lastException?.Message}",
            lastException);
    }

    internal static void ReplaceFileWithRetry(
        string sourceNewFile,
        string destinationFile,
        string? backupPath,
        int maxRetries,
        int retryDelayMs,
        Action<string>? log = null)
    {
        Exception? lastException = null;
        var attempts = Math.Max(1, maxRetries);

        for (var attempt = 1; attempt <= attempts; attempt++)
        {
            try
            {
                if (File.Exists(destinationFile))
                {
                    if (!string.IsNullOrWhiteSpace(backupPath))
                    {
                        SafeDeleteFile(backupPath);
                        File.Replace(sourceNewFile, destinationFile, backupPath, ignoreMetadataErrors: true);
                    }
                    else
                    {
                        File.Move(sourceNewFile, destinationFile, overwrite: true);
                    }
                }
                else
                {
                    File.Move(sourceNewFile, destinationFile, overwrite: true);
                }

                return;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                lastException = ex;
                log?.Invoke($"File lock / antivirus retry {attempt}/{attempts} for {Path.GetFileName(destinationFile)}: {ex.Message}");
                if (attempt < attempts)
                {
                    Thread.Sleep(Math.Max(10, retryDelayMs));
                }
            }
        }

        throw new IOException(
            $"Could not replace {destinationFile} after {attempts} attempts (file may be locked by another process or antivirus scan): {lastException?.Message}",
            lastException);
    }

    private static void RecordFailureState(string installRoot, LauncherUpdatePlan plan, string errorMessage)
    {
        try
        {
            var state = LoadInstallState(installRoot) ?? new LauncherInstallState
            {
                InstallRoot = installRoot,
                CurrentVersion = plan.CurrentVersion,
                Channel = plan.Channel
            };
            state.PendingVerification = false;
            state.PendingTargetVersion = null;
            state.LastUpdateStatus = "failed";
            state.LastUpdateError = errorMessage;
            state.UpdatedAtUtc = DateTimeOffset.UtcNow.ToString("O");
            SaveInstallState(installRoot, state);
        }
        catch
        {
            // Never mask the primary error during state recording.
        }
    }

    private static bool SafeDeleteFile(string path)
    {
        try
        {
            if (File.Exists(path))
            {
                File.Delete(path);
                return true;
            }
        }
        catch
        {
            // Ignore cleanup failure.
        }

        return false;
    }
}
