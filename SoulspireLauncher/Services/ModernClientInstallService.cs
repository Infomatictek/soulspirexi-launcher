using System.IO;
using System.IO.Compression;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using SoulspireLauncher.Models;

namespace SoulspireLauncher.Services;

public sealed class InstalledModernClientState
{
    [JsonPropertyName("profile")]
    public string Profile { get; set; } = string.Empty;

    [JsonPropertyName("version")]
    public string Version { get; set; } = string.Empty;

    [JsonPropertyName("tag")]
    public string Tag { get; set; } = string.Empty;

    [JsonPropertyName("commitSha")]
    public string CommitSha { get; set; } = string.Empty;

    [JsonPropertyName("packageSha256")]
    public string PackageSha256 { get; set; } = string.Empty;

    [JsonPropertyName("installedUtc")]
    public DateTimeOffset InstalledUtc { get; set; } = DateTimeOffset.UtcNow;

    [JsonPropertyName("managedFiles")]
    public Dictionary<string, string> ManagedFiles { get; set; } = new(StringComparer.OrdinalIgnoreCase);
}

public sealed record ModernInstallResult(
    bool Downloaded,
    bool UpToDate,
    string ProfileDirectory,
    string ExecutablePath,
    InstalledModernClientState? State);

/// <summary>
/// Automatically downloads, SHA-256 verifies, installs, snapshots for rollback, and updates
/// isolated Modern (VanaCore) client profiles (ModernClient\baseline\ and ModernClient\compat\)
/// without ever modifying Classic Ashita v4 or retail FFXI installations.
/// </summary>
public sealed class ModernClientInstallService
{
    public static async Task PrepareFlintlockModelsAsync(string profileDir, string? gameDir)
    {
        if (string.IsNullOrWhiteSpace(gameDir) || !File.Exists(Path.Combine(gameDir, "FTABLE.DAT")))
            throw new InvalidOperationException("Select your Final Fantasy XI installation to prepare the Flintlock models.");
        using var tool = typeof(ModernClientInstallService).Assembly.GetManifestResourceStream("SoulspireLauncher.FlintlockModels.exe")
            ?? throw new InvalidOperationException("Update SoulspireLauncher from the signed Testing channel to install the Flintlock models.");
        var temporary = Directory.CreateTempSubdirectory("Soulspire-Flintlock-");
        try
        {
            var exe = Path.Combine(temporary.FullName, "FlintlockModels.exe");
            await using (var output = new FileStream(exe, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                await tool.CopyToAsync(output);
            var start = new System.Diagnostics.ProcessStartInfo(exe)
            {
                UseShellExecute = false, CreateNoWindow = true, RedirectStandardError = true,
            };
            start.ArgumentList.Add("--game");
            start.ArgumentList.Add(gameDir);
            start.ArgumentList.Add("--sync-profile");
            start.ArgumentList.Add(profileDir);
            using var builder = System.Diagnostics.Process.Start(start)
                ?? throw new InvalidOperationException("Could not start the Flintlock model builder.");
            var error = await builder.StandardError.ReadToEndAsync();
            await builder.WaitForExitAsync();
            if (builder.ExitCode != 0)
                throw new InvalidOperationException($"Flintlock model preparation failed. {error.Trim()}");
        }
        finally
        {
            temporary.Delete(recursive: true);
        }
    }

    public const string StateFileName = ".soulspire-modern-state.json";
    public const string PendingTransactionFileName = ".txn-pending.json";

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true
    };

    private readonly HttpClient _http;

    public ModernClientInstallService(HttpClient? httpClient = null)
    {
        _http = httpClient ?? ManifestUpdateService.CreateDefaultHttpClient();
    }

    public static bool RecoverInterruptedTransactionIfNeeded(string profileDir)
    {
        if (string.IsNullOrWhiteSpace(profileDir) || !Directory.Exists(profileDir))
        {
            return false;
        }

        var pendingPath = Path.Combine(profileDir, PendingTransactionFileName);
        var hasStageDirs = Directory.GetDirectories(profileDir, ".stage-*").Length > 0;
        if (!File.Exists(pendingPath) && !hasStageDirs)
        {
            return false;
        }

        var rollbackSnapshot = Path.Combine(profileDir, ModernClientConfigGenerator.RollbackFolderName, ModernClientConfigGenerator.RollbackSnapshotFileName);
        if (File.Exists(pendingPath) && File.Exists(rollbackSnapshot))
        {
            ModernClientConfigGenerator.RestoreRollbackSnapshot(profileDir);
        }
        else
        {
            if (File.Exists(pendingPath))
            {
                File.Delete(pendingPath);
            }
            foreach (var stageDir in Directory.GetDirectories(profileDir, ".stage-*"))
            {
                try { Directory.Delete(stageDir, recursive: true); } catch { /* ignore */ }
            }
        }
        return true;
    }

    public static InstalledModernClientState? LoadState(string profileDir)
    {
        var path = Path.Combine(profileDir, StateFileName);
        if (!File.Exists(path))
        {
            return null;
        }

        try
        {
            return JsonSerializer.Deserialize<InstalledModernClientState>(File.ReadAllText(path, Encoding.UTF8), JsonOptions);
        }
        catch
        {
            return null;
        }
    }

    public static bool IsUpToDate(string profileDir, ManifestModernClientPackage package)
    {
        if (File.Exists(Path.Combine(profileDir, PendingTransactionFileName)))
        {
            return false;
        }

        if (GameLaunchService.ResolveModernClientExecutable(profileDir) is null)
        {
            return false;
        }

        if (!File.Exists(Path.Combine(profileDir, "VanaCore.Core.dll")) &&
            !File.Exists(Path.Combine(profileDir, "SoulspireClient.Core.dll")))
        {
            return false;
        }

        var state = LoadState(profileDir);
        if (state is null || string.IsNullOrWhiteSpace(package.PackageSha256))
        {
            return false;
        }

        var metaMatches = state.PackageSha256.Equals(package.PackageSha256.Trim(), StringComparison.OrdinalIgnoreCase) &&
            state.Tag.Equals(package.Tag, StringComparison.Ordinal) &&
            state.CommitSha.Equals(package.CommitSha, StringComparison.OrdinalIgnoreCase) &&
            state.Profile.Equals(package.Profile, StringComparison.OrdinalIgnoreCase) &&
            state.Version.Equals(package.Version, StringComparison.Ordinal);
        if (!metaMatches)
        {
            return false;
        }

        if (state.ManagedFiles is { Count: > 0 })
        {
            foreach (var (rel, expectedHash) in state.ManagedFiles)
            {
                var norm = ModernClientConfigGenerator.NormalizeRelativePath(rel);
                if (ModernClientConfigGenerator.IsUserOwnedProfileFile(norm))
                {
                    continue;
                }
                var full = Path.Combine(profileDir, norm.Replace('/', Path.DirectorySeparatorChar));
                if (!File.Exists(full))
                {
                    return false;
                }
                if (!string.IsNullOrWhiteSpace(expectedHash) &&
                    !ModernClientConfigGenerator.ComputeFileSha256(full).Equals(expectedHash, StringComparison.OrdinalIgnoreCase))
                {
                    return false;
                }
            }
        }

        return true;
    }

    public async Task<ModernInstallResult> EnsureInstalledAsync(
        string profileDir,
        ManifestModernClientPackage package,
        bool forceReinstall = false,
        IProgress<SyncProgress>? progress = null,
        CancellationToken cancellationToken = default)
    {
        if (string.IsNullOrWhiteSpace(profileDir))
        {
            throw new ArgumentException("Modern client profile directory must be specified.", nameof(profileDir));
        }

        if (string.IsNullOrWhiteSpace(package.PackageUrl))
        {
            throw new InvalidOperationException($"Modern client profile '{package.Profile}' does not declare a download packageUrl in the manifest.");
        }

        var expectedSha = (package.PackageSha256 ?? string.Empty).Trim().ToLowerInvariant();
        if (!LauncherPackageVerifier.IsValidSha256Hex(expectedSha) || package.PackageSize <= 0)
        {
            throw new InvalidOperationException($"Refusing unverified Modern client package '{package.Profile}': missing valid size or SHA-256.");
        }

        if (!LauncherPackageVerifier.IsTrustedDownloadUri(package.PackageUrl, "Infomatictek", "soulspirexi-client"))
            throw new InvalidDataException("Untrusted Modern client package URL.");

        Directory.CreateDirectory(profileDir);
        RecoverInterruptedTransactionIfNeeded(profileDir);

        if (!forceReinstall && IsUpToDate(profileDir, package))
        {
            var existingExe = GameLaunchService.ResolveModernClientExecutable(profileDir)!;
            return new ModernInstallResult(false, true, profileDir, existingExe, LoadState(profileDir));
        }

        progress?.Report(new SyncProgress
        {
            Message = $"Downloading Modern ({package.Profile}) client package ({package.Tag})...",
            Percent = 10
        });

        var tempZip = Path.Combine(profileDir, $".download-{Guid.NewGuid():N}.zip.tmp");
        var stagingDir = Path.Combine(profileDir, $".stage-{Guid.NewGuid():N}");
        try
        {
            using (var response = await LauncherPackageVerifier.GetTrustedDownloadAsync(
                _http, package.PackageUrl, "Infomatictek", "soulspirexi-client", cancellationToken).ConfigureAwait(false))
            {
                response.EnsureSuccessStatusCode();
                var totalBytes = response.Content.Headers.ContentLength ?? package.PackageSize;
                await using var netStream = await response.Content.ReadAsStreamAsync(cancellationToken).ConfigureAwait(false);
                await using var fileStream = new FileStream(tempZip, FileMode.Create, FileAccess.Write, FileShare.None, 81920, useAsync: true);

                var buffer = new byte[81920];
                long downloaded = 0;
                int read;
                while ((read = await netStream.ReadAsync(buffer, cancellationToken).ConfigureAwait(false)) > 0)
                {
                    downloaded += read;
                    if (downloaded > package.PackageSize)
                        throw new InvalidDataException("Modern client package exceeds the signed size.");

                    await fileStream.WriteAsync(buffer.AsMemory(0, read), cancellationToken).ConfigureAwait(false);
                    if (totalBytes > 0)
                    {
                        var pct = 10.0 + Math.Min(60.0, (downloaded / (double)totalBytes) * 60.0);
                        progress?.Report(new SyncProgress
                        {
                            Message = $"Downloading Modern ({package.Profile}): {downloaded / (1024.0 * 1024.0):F1} / {totalBytes / (1024.0 * 1024.0):F1} MB",
                            Percent = pct
                        });
                    }
                }
            }

            progress?.Report(new SyncProgress
            {
                Message = $"Verifying SHA-256 checksums for Modern ({package.Profile}) staged payload...",
                Percent = 75
            });

            var integrity = LauncherPackageVerifier.VerifyFileIntegrity(tempZip, expectedSha, package.PackageSize, minimumSizeBytes: 1);
            if (!integrity.IsValid)
                throw new InvalidDataException(integrity.ErrorMessage);

            // Stage and validate EVERY file in an isolated sibling directory before touching live files.
            ExtractPackageArchiveSafely(tempZip, stagingDir);
            var stagedHashes = VerifyAndHashStagedPayload(stagingDir, package.Profile);

            progress?.Report(new SyncProgress
            {
                Message = $"Installing verified Modern ({package.Profile}) client transactionally...",
                Percent = 85
            });

            ModernClientConfigGenerator.CreateRollbackSnapshot(profileDir, stagedHashes.Keys);
            var pendingPath = Path.Combine(profileDir, PendingTransactionFileName);
            var pendingTxn = new ModernClientConfigGenerator.PendingTransactionMetadata
            {
                Operation = "install",
                CandidateFiles = stagedHashes.Keys.OrderBy(p => p, StringComparer.OrdinalIgnoreCase).ToList(),
                CreatedUtc = DateTimeOffset.UtcNow
            };
            File.WriteAllText(pendingPath, JsonSerializer.Serialize(pendingTxn, JsonOptions), new UTF8Encoding(false));

            var previousState = LoadState(profileDir);
            try
            {
                // Remove any prior baseline managed file omitted from the new payload before activation.
                if (previousState?.ManagedFiles is { Count: > 0 })
                {
                    foreach (var prevRel in previousState.ManagedFiles.Keys)
                    {
                        var normPrev = ModernClientConfigGenerator.NormalizeRelativePath(prevRel);
                        if (ModernClientConfigGenerator.IsUserOwnedProfileFile(normPrev) || stagedHashes.ContainsKey(normPrev))
                        {
                            continue;
                        }
                        var prevPath = Path.Combine(profileDir, normPrev.Replace('/', Path.DirectorySeparatorChar));
                        if (File.Exists(prevPath))
                        {
                            File.Delete(prevPath);
                        }
                    }
                }

                // Activate every staged file and verify post-copy hash matches stagedHashes.
                foreach (var (rel, stagedSha) in stagedHashes)
                {
                    if (ModernClientConfigGenerator.IsUserOwnedProfileFile(rel))
                    {
                        var existingUserFile = Path.Combine(profileDir, rel.Replace('/', Path.DirectorySeparatorChar));
                        if (File.Exists(existingUserFile))
                        {
                            continue;
                        }
                    }

                    var srcFile = Path.Combine(stagingDir, rel.Replace('/', Path.DirectorySeparatorChar));
                    var destFile = Path.Combine(profileDir, rel.Replace('/', Path.DirectorySeparatorChar));
                    Directory.CreateDirectory(Path.GetDirectoryName(destFile)!);
                    File.Copy(srcFile, destFile, overwrite: true);
                    var activatedSha = ModernClientConfigGenerator.ComputeFileSha256(destFile);
                    if (!activatedSha.Equals(stagedSha, StringComparison.OrdinalIgnoreCase))
                    {
                        throw new InvalidDataException($"Post-activation SHA-256 mismatch for {rel}.");
                    }
                }

                var installedExe = GameLaunchService.ResolveModernClientExecutable(profileDir);
                if (string.IsNullOrWhiteSpace(installedExe) ||
                    (!File.Exists(Path.Combine(profileDir, "VanaCore.Core.dll")) &&
                     !File.Exists(Path.Combine(profileDir, "SoulspireClient.Core.dll"))))
                {
                    throw new InvalidOperationException(
                        $"Modern ({package.Profile}) package activated cleanly, but VanaCore.exe or VanaCore.Core.dll was not found. Rolled back.");
                }

                var newState = new InstalledModernClientState
                {
                    Profile = package.Profile,
                    Version = package.Version,
                    Tag = package.Tag,
                    CommitSha = package.CommitSha,
                    PackageSha256 = integrity.ComputedSha256,
                    InstalledUtc = DateTimeOffset.UtcNow,
                    ManagedFiles = new Dictionary<string, string>(stagedHashes, StringComparer.OrdinalIgnoreCase)
                };
                var stateTempPath = Path.Combine(profileDir, StateFileName + ".tmp");
                File.WriteAllText(stateTempPath, JsonSerializer.Serialize(newState, JsonOptions), new UTF8Encoding(false));
                File.Move(stateTempPath, Path.Combine(profileDir, StateFileName), overwrite: true);

                if (File.Exists(pendingPath))
                {
                    File.Delete(pendingPath);
                }

                progress?.Report(new SyncProgress
                {
                    Message = $"Modern ({package.Profile}) {package.Tag} verified and installed.",
                    Percent = 100
                });

                return new ModernInstallResult(true, false, profileDir, installedExe, newState);
            }
            catch
            {
                ModernClientConfigGenerator.RestoreRollbackSnapshot(profileDir);
                throw;
            }
        }
        finally
        {
            if (File.Exists(tempZip))
            {
                try { File.Delete(tempZip); } catch { /* ignore cleanup errors */ }
            }
            if (Directory.Exists(stagingDir))
            {
                try { Directory.Delete(stagingDir, recursive: true); } catch { /* ignore cleanup errors */ }
            }
        }
    }

    public static Dictionary<string, string> VerifyAndHashStagedPayload(string stagingDir, string profile)
    {
        if (GameLaunchService.ResolveModernClientExecutable(stagingDir) is null ||
            (!File.Exists(Path.Combine(stagingDir, "VanaCore.Core.dll")) &&
             !File.Exists(Path.Combine(stagingDir, "SoulspireClient.Core.dll"))))
        {
            throw new InvalidOperationException(
                $"Staged Modern ({profile}) payload missing VanaCore.exe or VanaCore.Core.dll.");
        }

        if (File.Exists(Path.Combine(stagingDir, "dlss", "nvngx_dlssnr.dll")))
        {
            throw new InvalidDataException("Staged payload contains forbidden nvngx_dlssnr.dll.");
        }

        if (Directory.Exists(Path.Combine(stagingDir, "addons", "vanacore", "libs", "gamedata")))
        {
            throw new InvalidDataException("Staged payload contains un-cleared addons/vanacore/libs/gamedata directory.");
        }

        var stagedHashes = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var abs in Directory.GetFiles(stagingDir, "*", SearchOption.AllDirectories))
        {
            var rel = ModernClientConfigGenerator.NormalizeRelativePath(Path.GetRelativePath(stagingDir, abs));
            stagedHashes[rel] = ModernClientConfigGenerator.ComputeFileSha256(abs);
        }

        var sumsPath = Path.Combine(stagingDir, "SHA256SUMS.txt");
        if (File.Exists(sumsPath))
        {
            var verifiedCount = 0;
            foreach (var rawLine in File.ReadAllLines(sumsPath, Encoding.UTF8))
            {
                if (string.IsNullOrWhiteSpace(rawLine))
                {
                    continue;
                }
                if (!ModernClientConfigGenerator.TryParseSha256SumLine(rawLine, out var rel, out var expectedFileSha))
                {
                    throw new InvalidDataException($"Malformed entry in staged SHA256SUMS.txt: {rawLine.Trim()}");
                }
                if (rel.Equals("SHA256SUMS.txt", StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }
                if (!stagedHashes.TryGetValue(rel, out var actualFileSha))
                {
                    throw new InvalidDataException($"Staged payload missing file listed in SHA256SUMS.txt: {rel}");
                }
                if (!actualFileSha.Equals(expectedFileSha, StringComparison.OrdinalIgnoreCase))
                {
                    throw new InvalidDataException(
                        $"Staged payload SHA-256 mismatch for {rel}: expected {expectedFileSha}, got {actualFileSha}");
                }
                verifiedCount++;
            }
            if (verifiedCount == 0)
            {
                throw new InvalidDataException("Staged SHA256SUMS.txt contained zero verifiable file entries.");
            }
        }

        return stagedHashes;
    }

    /// <summary>
    /// Extracts a verified Modern client ZIP archive into profileDir, flattening a single top-level
    /// VanaCore\ wrapper directory if present and refusing any zip-slip path traversal.
    /// </summary>
    public static void ExtractPackageArchiveSafely(string zipPath, string destDir)
    {
        Directory.CreateDirectory(destDir);
        var fullDestRoot = Path.GetFullPath(destDir).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
            + Path.DirectorySeparatorChar;

        using var archive = ZipFile.OpenRead(zipPath);
        var fileEntries = archive.Entries
            .Where(e => !string.IsNullOrEmpty(e.Name))
            .ToList();

        // Detect if all entries live under a single wrapper directory (e.g., "VanaCore/...").
        string? stripPrefix = null;
        if (fileEntries.Count > 0)
        {
            var firstSegments = fileEntries
                .Select(e => e.FullName.Replace('\\', '/').Split('/', StringSplitOptions.RemoveEmptyEntries))
                .ToList();
            if (firstSegments.All(parts => parts.Length >= 2) &&
                firstSegments.Select(parts => parts[0]).Distinct(StringComparer.OrdinalIgnoreCase).Count() == 1)
            {
                stripPrefix = firstSegments[0][0] + "/";
            }
        }

        foreach (var entry in fileEntries)
        {
            var normalized = entry.FullName.Replace('\\', '/').TrimStart('/');
            if (stripPrefix is not null && normalized.StartsWith(stripPrefix, StringComparison.OrdinalIgnoreCase))
            {
                normalized = normalized[stripPrefix.Length..];
            }

            if (string.IsNullOrWhiteSpace(normalized))
            {
                continue;
            }

            var targetPath = Path.GetFullPath(Path.Combine(destDir, normalized.Replace('/', Path.DirectorySeparatorChar)));
            if (!targetPath.StartsWith(fullDestRoot, StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException($"Refusing unsafe archive entry outside ModernClient folder: {entry.FullName}");
            }

            // Never overwrite user/account vanacore.*.ini during client binary upgrades.
            var fileName = Path.GetFileName(targetPath);
            if (fileName.StartsWith("vanacore.", StringComparison.OrdinalIgnoreCase) &&
                fileName.EndsWith(".ini", StringComparison.OrdinalIgnoreCase) &&
                !fileName.Equals("vanacore.example.ini", StringComparison.OrdinalIgnoreCase) &&
                !fileName.Equals("vanacore.soulspire-minimal.ini", StringComparison.OrdinalIgnoreCase) &&
                File.Exists(targetPath))
            {
                continue;
            }

            Directory.CreateDirectory(Path.GetDirectoryName(targetPath)!);
            entry.ExtractToFile(targetPath, overwrite: true);
        }
    }

    /// <summary>
    /// Copies verified SoulspireXI native plugin, data configs, Ashita addons, and Pivot DAT overlays
    /// from the read-only Classic Ashita installation into ModernClient\compat\ without modifying Ashita\.
    /// </summary>
    public static int SyncCompatibilityOverlayFromAshita(string ashitaDir, string compatDir)
    {
        if (string.IsNullOrWhiteSpace(ashitaDir) || !Directory.Exists(ashitaDir))
        {
            return 0;
        }

        var copied = 0;

        // 1. Copy dual-host soulspire_native.dll into plugins\ashita\ (where VanaCore's Ashita plugin loader searches)
        //    and sync authoritative plugins\data\* into BOTH plugins\ashita\data\ (for soulspire_native.dll) and plugins\data\.
        var srcNative = Path.Combine(ashitaDir, "plugins", "soulspire_native.dll");
        if (File.Exists(srcNative))
        {
            var destAshitaPlugins = Path.Combine(compatDir, "plugins", "ashita");
            Directory.CreateDirectory(destAshitaPlugins);
            File.Copy(srcNative, Path.Combine(destAshitaPlugins, "soulspire_native.dll"), overwrite: true);
            copied++;

            // Clean up any stale root plugins\soulspire_native.dll from earlier Testing builds so only plugins\ashita\ is present.
            var staleRootNative = Path.Combine(compatDir, "plugins", "soulspire_native.dll");
            if (File.Exists(staleRootNative))
            {
                try { File.Delete(staleRootNative); } catch { /* ignore */ }
            }
        }

        var srcPluginData = Path.Combine(ashitaDir, "plugins", "data");
        if (Directory.Exists(srcPluginData))
        {
            copied += CopyDirectoryContents(srcPluginData, Path.Combine(compatDir, "plugins", "ashita", "data"));
            copied += CopyDirectoryContents(srcPluginData, Path.Combine(compatDir, "plugins", "data"));
        }

        // 2. Copy SoulspireXI Ashita addons (preserving any user settings inside compat\addons\...\settings\).
        //    Includes soulspire_talents (sibling Lua modules/assets required by soulspire_core's Soulforge/Weapon Mastery
        //    and Soul Talents tabs without loading soulspire_talents as a separate standalone addon), soulspire_soulhud
        //    (live floating Soul Crystal Gauge HUD), and kazenoeye (target debuff/status tracker).
        foreach (var addonName in new[]
                 {
                     "soulspire_core",
                     "soulspire_talents",
                     "soulspire_soulhud",
                     "kazenoeye",
                     "crystalsocket",
                     "soulspire_flintlock",
                     "soulspire_gear",
                     "soulspire_soul_actions"
                 })
        {
            var srcAddon = Path.Combine(ashitaDir, "addons", addonName);
            if (Directory.Exists(srcAddon))
            {
                copied += CopyDirectoryContents(srcAddon, Path.Combine(compatDir, "addons", "ashita", addonName), preserveExistingSettings: true);
            }
        }

        // 2b. Copy unified VanaCore-native Soulspire Core addon (Phase C, DEC-028) into compat\addons\vanacore\soulspire_core\
        //     and seed its self-contained data/ directory with authoritative Soul Actions TSVs & 66-Soul identities.
        var srcVanaCoreAddon = Path.Combine(ashitaDir, "addons", "vanacore", "soulspire_core");
        if (Directory.Exists(srcVanaCoreAddon))
        {
            var destVanaCoreAddon = Path.Combine(compatDir, "addons", "vanacore", "soulspire_core");
            copied += CopyDirectoryContents(srcVanaCoreAddon, destVanaCoreAddon, preserveExistingSettings: true);

            var destDataDir = Path.Combine(destVanaCoreAddon, "data");
            Directory.CreateDirectory(destDataDir);
            var srcActionsData = Path.Combine(ashitaDir, "addons", "soulspire_soul_actions", "data");
            if (Directory.Exists(srcActionsData))
            {
                copied += CopyDirectoryContents(srcActionsData, destDataDir);
            }
            var srcIdentities = Path.Combine(ashitaDir, "plugins", "data", "soul-identities.json");
            if (File.Exists(srcIdentities))
            {
                File.Copy(srcIdentities, Path.Combine(destDataDir, "soul-identities.json"), overwrite: true);
                copied++;
            }
        }

        // 3. Copy SoulspireXI Pivot DAT overlays into compat\pivot\
        foreach (var overlay in new[] { AshitaConfigGenerator.OverlayFolderName, AshitaConfigGenerator.FlintlockOverlayFolderName })
        {
            var srcOverlay = Path.Combine(ashitaDir, "polplugins", "DATs", overlay);
            if (Directory.Exists(srcOverlay))
            {
                copied += CopyDirectoryContents(srcOverlay, Path.Combine(compatDir, "pivot", overlay));
            }
        }

        // 4. Safely remove retired addons (e.g., overlords_boost) without touching user settings or optional addons.
        RemoveRetiredModernAddons(compatDir);

        return copied;
    }

    /// <summary>
    /// Prepares the isolated ModernClient\native\ profile for the pure VanaCore-native Soulspire Core.
    /// Copies ONLY the single unified VanaCore addon (addons\vanacore\soulspire_core\), authoritative
    /// registry/action data, visual artwork assets, and Pivot DAT overlays — NEVER copies soulspire_native.dll
    /// or any Ashita compatibility addons.
    /// </summary>
    public static int SyncNativeOverlayFromAshita(string ashitaDir, string nativeDir)
    {
        if (string.IsNullOrWhiteSpace(ashitaDir) || !Directory.Exists(ashitaDir))
        {
            return 0;
        }

        var copied = 0;

        // 1. Authoritative JSON data only (zero soulspire_native.dll)
        var srcPluginData = Path.Combine(ashitaDir, "plugins", "data");
        if (Directory.Exists(srcPluginData))
        {
            copied += CopyDirectoryContents(srcPluginData, Path.Combine(nativeDir, "data"));
        }

        // 2. Single unified VanaCore-native addon + self-contained data & visual artwork
        var srcVanaCoreAddon = Path.Combine(ashitaDir, "addons", "vanacore", "soulspire_core");
        if (Directory.Exists(srcVanaCoreAddon))
        {
            var destVanaCoreAddon = Path.Combine(nativeDir, "addons", "vanacore", "soulspire_core");
            copied += CopyDirectoryContents(srcVanaCoreAddon, destVanaCoreAddon, preserveExistingSettings: true);

            var destDataDir = Path.Combine(destVanaCoreAddon, "data");
            Directory.CreateDirectory(destDataDir);
            var srcActionsData = Path.Combine(ashitaDir, "addons", "soulspire_soul_actions", "data");
            if (Directory.Exists(srcActionsData))
            {
                copied += CopyDirectoryContents(srcActionsData, destDataDir);
            }
            var srcIdentities = Path.Combine(ashitaDir, "plugins", "data", "soul-identities.json");
            if (File.Exists(srcIdentities))
            {
                File.Copy(srcIdentities, Path.Combine(destDataDir, "soul-identities.json"), overwrite: true);
                copied++;
            }

            // Bundle polished Soulforge, CrystalSocket, and Soul HUD artwork PNGs directly under soulspire_core\assets\
            var destAssets = Path.Combine(destVanaCoreAddon, "assets");
            foreach (var (srcRel, destSub) in new[]
                     {
                         (Path.Combine("addons", "soulspire_talents", "assets"), "soulspire_talents"),
                         (Path.Combine("addons", "crystalsocket", "assets"), "crystalsocket"),
                         (Path.Combine("addons", "soulspire_soulhud", "assets", "status_icons"), "status_icons"),
                     })
            {
                var srcArt = Path.Combine(ashitaDir, srcRel);
                if (Directory.Exists(srcArt))
                {
                    copied += CopyDirectoryContents(srcArt, Path.Combine(destAssets, destSub));
                }
            }
        }

        // 3. Pivot DAT overlays (mandatory base soulspirexi + protected COR flintlock-akimbo-compact)
        foreach (var overlay in new[] { AshitaConfigGenerator.OverlayFolderName, AshitaConfigGenerator.FlintlockOverlayFolderName })
        {
            var srcOverlay = Path.Combine(ashitaDir, "polplugins", "DATs", overlay);
            if (Directory.Exists(srcOverlay))
            {
                copied += CopyDirectoryContents(srcOverlay, Path.Combine(nativeDir, "pivot", overlay));
            }
        }

        // 4. Safely remove retired addons (e.g., overlords_boost / boost) from upgraded VanaCore profiles.
        RemoveRetiredModernAddons(nativeDir);

        return copied;
    }

    /// <summary>
    /// Removes only positively identified, retired project-managed addon folders
    /// (ManifestUpdateService.RetiredAddonFolders — zero wildcards) from a VanaCore profile
    /// without touching unmanaged player addons or settings directories.
    /// </summary>
    public static int RemoveRetiredModernAddons(string profileDir)
    {
        if (string.IsNullOrWhiteSpace(profileDir) || !Directory.Exists(profileDir))
        {
            return 0;
        }

        var removed = 0;
        foreach (var flavour in new[] { "vanacore", "ashita" })
        {
            var flavourDir = Path.Combine(profileDir, "addons", flavour);
            if (!Directory.Exists(flavourDir))
            {
                continue;
            }

            foreach (var name in ManifestUpdateService.RetiredAddonFolders)
            {
                var target = Path.Combine(flavourDir, name);
                if (!Directory.Exists(target))
                {
                    continue;
                }

                try
                {
                    Directory.Delete(target, recursive: true);
                    removed++;
                }
                catch (IOException)
                {
                }
                catch (UnauthorizedAccessException)
                {
                }
            }
        }

        return removed;
    }

    private static int CopyDirectoryContents(string sourceDir, string targetDir, bool preserveExistingSettings = false)
    {
        var count = 0;
        Directory.CreateDirectory(targetDir);
        foreach (var srcFile in Directory.GetFiles(sourceDir, "*", SearchOption.AllDirectories))
        {
            var rel = Path.GetRelativePath(sourceDir, srcFile);
            var normRel = rel.Replace('\\', '/').ToLowerInvariant();
            var destFile = Path.Combine(targetDir, rel);
            if (preserveExistingSettings &&
                (normRel.Contains("/settings/") || normRel.StartsWith("settings/", StringComparison.Ordinal)) &&
                File.Exists(destFile))
            {
                continue;
            }

            Directory.CreateDirectory(Path.GetDirectoryName(destFile)!);
            File.Copy(srcFile, destFile, overwrite: true);
            count++;
        }
        return count;
    }

    private static string ComputeSha256(string path)
    {
        using var stream = File.OpenRead(path);
        return Convert.ToHexString(SHA256.HashData(stream)).ToLowerInvariant();
    }
}
