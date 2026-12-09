using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using SoulspireLauncher.Models;

namespace SoulspireLauncher.Services;

/// <summary>
/// Generates isolated Modern (VanaCore / Soulspire Client) configuration and boot scripts under
/// ModernClient\baseline\ and ModernClient\compat\ without ever mutating Ashita\ or retail FFXI Game\
/// files, and without ever persisting plaintext passwords to disk.
/// </summary>
public sealed class ModernClientConfigGenerator
{
    public const string DefaultIniFileName = "vanacore.ini";
    public const string BootScriptRelativePath = @"scripts\boot.txt";
    public const string RollbackFolderName = ".rollback";
    public const string RollbackFilesFolderName = "files";
    public const string RollbackSnapshotFileName = "snapshot.json";
    public const string RollbackBaselineStateFileName = "baseline-state.json";

    public sealed class RollbackSnapshotMetadata
    {
        [JsonPropertyName("baselineState")]
        public InstalledModernClientState? BaselineState { get; set; }

        [JsonPropertyName("baselineFiles")]
        public Dictionary<string, string> BaselineFiles { get; set; } = new(StringComparer.OrdinalIgnoreCase);

        [JsonPropertyName("candidateFiles")]
        public List<string> CandidateFiles { get; set; } = new();

        [JsonPropertyName("createdUtc")]
        public DateTimeOffset CreatedUtc { get; set; } = DateTimeOffset.UtcNow;
    }

    public sealed class PendingTransactionMetadata
    {
        [JsonPropertyName("operation")]
        public string Operation { get; set; } = "upgrade";

        [JsonPropertyName("candidateFiles")]
        public List<string> CandidateFiles { get; set; } = new();

        [JsonPropertyName("createdUtc")]
        public DateTimeOffset CreatedUtc { get; set; } = DateTimeOffset.UtcNow;
    }

    private static readonly JsonSerializerOptions RollbackJsonOptions = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true
    };

    public static string NormalizeRelativePath(string relPath) =>
        relPath.Replace('\\', '/').Trim().TrimStart('/');

    public static bool IsUserOwnedProfileFile(string normalizedRelPath)
    {
        var norm = NormalizeRelativePath(normalizedRelPath);
        if (string.IsNullOrWhiteSpace(norm))
        {
            return true;
        }

        var lower = norm.ToLowerInvariant();
        if (lower.StartsWith(".rollback/", StringComparison.Ordinal) ||
            lower.StartsWith(".stage-", StringComparison.Ordinal) ||
            lower.Equals(RollbackFolderName, StringComparison.Ordinal) ||
            lower.Equals(ModernClientInstallService.StateFileName, StringComparison.Ordinal) ||
            lower.Equals(ModernClientInstallService.PendingTransactionFileName, StringComparison.Ordinal) ||
            lower.StartsWith("login/", StringComparison.Ordinal) ||
            lower.StartsWith("logs/", StringComparison.Ordinal) ||
            lower.StartsWith("screenshots/", StringComparison.Ordinal))
        {
            return true;
        }

        if (!lower.Contains('/', StringComparison.Ordinal) &&
            (lower.Equals("vanacore.ini", StringComparison.Ordinal) ||
             (lower.StartsWith("vanacore.", StringComparison.Ordinal) &&
              lower.EndsWith(".ini", StringComparison.Ordinal) &&
              !lower.Equals("vanacore.example.ini", StringComparison.Ordinal) &&
              !lower.Equals("vanacore.soulspire-minimal.ini", StringComparison.Ordinal))))
        {
            return true;
        }

        return false;
    }

    private static bool IsLauncherSyncedOverlayPath(string normalizedRelPath)
    {
        var lower = NormalizeRelativePath(normalizedRelPath).ToLowerInvariant();
        return lower.StartsWith("pivot/", StringComparison.Ordinal) ||
               lower.StartsWith("data/", StringComparison.Ordinal) ||
               lower.StartsWith("plugins/ashita/", StringComparison.Ordinal) ||
               lower.StartsWith("addons/ashita/", StringComparison.Ordinal) ||
               lower.StartsWith("addons/vanacore/soulspire_core/", StringComparison.Ordinal);
    }

    public static string ComputeFileSha256(string path)
    {
        using var stream = File.OpenRead(path);
        return Convert.ToHexString(SHA256.HashData(stream)).ToLowerInvariant();
    }

    public static bool IsModernEngine(ClientEngineMode mode) =>
        mode is ClientEngineMode.ModernBaseline or ClientEngineMode.ModernCompat or ClientEngineMode.ModernNative;

    public static string GetProfileFolderName(ClientEngineMode mode) => mode switch
    {
        ClientEngineMode.ModernNative => "native",
        ClientEngineMode.ModernCompat => "compat",
        _ => "baseline"
    };

    public static string ResolveProfileDirectory(string modernClientRoot, ClientEngineMode mode)
    {
        var root = string.IsNullOrWhiteSpace(modernClientRoot)
            ? Path.Combine(AppContext.BaseDirectory, "ModernClient")
            : modernClientRoot.Trim();
        return Path.Combine(root, GetProfileFolderName(mode));
    }

    public static ClientEngineMode ResolveEffectiveEngine(LauncherSettings settings, LauncherManifest? manifest)
    {
        if (!IsModernEngine(settings.ClientEngine))
        {
            return ClientEngineMode.Classic;
        }

        var normalizedChannel = ManifestUpdateService.NormalizeUserFacingChannel(settings.UpdateChannel);
        var pkg = manifest?.ModernClient?.ResolvePackage(settings.ClientEngine);

        if (normalizedChannel == UpdateChannel.Stable)
        {
            return pkg?.ClientVerified == true
                ? settings.ClientEngine
                : ClientEngineMode.Classic;
        }

        // Testing channel: enforce explicit experimental eligibility policy when manifest declares modernClient.
        if (manifest?.ModernClient is not null)
        {
            return pkg is not null && (pkg.ClientVerified || pkg.ExperimentalEligible)
                ? settings.ClientEngine
                : ClientEngineMode.Classic;
        }

        return settings.ClientEngine;
    }

    public static ClientEngineMode ResolveEngineForLaunch(LauncherSettings settings, LauncherManifest manifest)
    {
        var engine = ResolveEffectiveEngine(settings, manifest);
        if (settings.ClientEngine == ClientEngineMode.ModernNative &&
            ManifestUpdateService.NormalizeUserFacingChannel(settings.UpdateChannel) == UpdateChannel.Testing)
        {
            var package = manifest.ModernClient?.Native;
            if (engine != ClientEngineMode.ModernNative || package is null ||
                !string.Equals(package.Profile, "native", StringComparison.OrdinalIgnoreCase) ||
                string.IsNullOrWhiteSpace(package.PackageUrl))
            {
                throw new InvalidOperationException(
                    "The Testing manifest does not provide an eligible Modern Native client package. Check / Sync Updates or explicitly select another client profile.");
            }
        }
        return engine;
    }

    public static string GetAccountIniFileName(string? username)
    {
        if (string.IsNullOrWhiteSpace(username))
        {
            return DefaultIniFileName;
        }

        var normalized = username.Trim().ToLowerInvariant();
        var hash = SHA256.HashData(Encoding.UTF8.GetBytes(normalized));
        var prefix = Convert.ToHexString(hash)[..12].ToLowerInvariant();
        return $"vanacore.{prefix}.ini";
    }

    public bool LastGamepadImportSucceeded { get; private set; }
    public string LastGamepadImportDiagnostic { get; private set; } = string.Empty;

    public static string BuildIniContent(
        LauncherSettings settings,
        ClientEngineMode mode,
        string serverHost,
        string? polFolder,
        string? ffxiFolder,
        FfxiGamepadConfig? gamepadConfig = null) =>
        BuildIniContent(settings, mode, serverHost, polFolder, ffxiFolder, gamepadConfig, null);

    private static string BuildIniContent(
        LauncherSettings settings,
        ClientEngineMode mode,
        string serverHost,
        string? polFolder,
        string? ffxiFolder,
        FfxiGamepadConfig? gamepadConfig,
        string? existingIni)
    {
        var isBaseline = mode == ClientEngineMode.ModernBaseline;
        var isNative = mode == ClientEngineMode.ModernNative;
        var sb = new StringBuilder();
        var profileLabel = mode switch
        {
            ClientEngineMode.ModernBaseline => "Modern — VanaCore Baseline",
            ClientEngineMode.ModernNative => "Modern — Soulspire Native (Zero Ashita Compat)",
            _ => "Modern — Soulspire Compatibility"
        };
        sb.AppendLine($"; Auto-generated by SoulspireXI Launcher for {profileLabel}.");
        sb.AppendLine("; SECURITY: Passwords are NEVER written to this file (passed via --password-stdin or hidden prompt).");
        sb.AppendLine();

        sb.AppendLine("[server]");
        sb.AppendLine($"server={serverHost.Trim()}");
        sb.AppendLine();

        sb.AppendLine("[client]");
        if (!string.IsNullOrWhiteSpace(polFolder))
        {
            sb.AppendLine($"pol={polFolder.Trim()}");
        }
        if (!string.IsNullOrWhiteSpace(ffxiFolder))
        {
            sb.AppendLine($"ffxi={ffxiFolder.Trim()}");
        }
        sb.AppendLine("attached=0");
        sb.AppendLine($"autoclose={(settings.AutoCloseOnLaunch ? 1 : 0)}");
        // Keep singlemenu=0 so menuwind Button ID 16 stays owned by Soulspire Native (BLK-013).
        sb.AppendLine("singlemenu=0");
        if (isBaseline)
        {
            // Baseline profile disables experimental menu/UI hooks for clean first-login verification.
            sb.AppendLine("configmenu=0");
            sb.AppendLine("gamesettings.extended=0");
            sb.AppendLine("partyfinder.findmember=0");
            sb.AppendLine("macrooptions.equipfirst=0");
            sb.AppendLine("blink.disable=0");
        }
        else
        {
            sb.AppendLine("packets.keepactions=1");
        }
        sb.AppendLine();

        sb.AppendLine("[logging]");
        sb.AppendLine("enabled=1");
        sb.AppendLine();

        sb.AppendLine("[addons]");
        sb.AppendLine($"ashita.enabled={(isNative ? 0 : 1)}");
        sb.AppendLine("ashita.interface=4.30");
        sb.AppendLine("ashita.libs=4.30");
        sb.AppendLine("delay.login=1");
        sb.AppendLine();

        sb.AppendLine("[pivot]");
        // Mandatory SoulspireXI DAT overlays (base soulspirexi + protected COR Flintlock dual pistols)
        // are always enabled in non-baseline VanaCore profiles (CLIENT-ADDON-001).
        var enablePivot = !isBaseline;
        sb.AppendLine($"enabled={(enablePivot ? 1 : 0)}");
        sb.AppendLine("rootfolder=pivot");
        if (enablePivot)
        {
            sb.AppendLine();
            sb.AppendLine("[pivot.order]");
            sb.AppendLine("0=soulspirexi");
            sb.AppendLine($"1={AshitaConfigGenerator.FlintlockOverlayFolderName}");
        }
        sb.AppendLine();

        sb.AppendLine("[graphics]");
        sb.AppendLine($"renderer={(settings.ModernClientUseD3D11Fallback ? "d3d11" : "d3d12")}");
        AppendGraphicsSettings(sb, existingIni);

        var ffxiWindowMode = settings.WindowMode switch
        {
            WindowModeOption.Windowed => "windowed",
            WindowModeOption.Fullscreen => "fullscreen",
            _ => "borderless fullscreen"
        };
        sb.AppendLine("[ffxi]");
        sb.AppendLine($"mode={ffxiWindowMode}");
        sb.AppendLine($"resolution.game={Math.Max(640, settings.WindowWidth)}x{Math.Max(480, settings.WindowHeight)}");
        sb.AppendLine($"resolution.ui={Math.Max(640, settings.MenuWidth)}x{Math.Max(480, settings.MenuHeight)}");
        sb.AppendLine($"hardwaremouse={(settings.HardwareMouse ? 1 : 0)}");

        var effectivePadMode = NormalizeGamepadValue(gamepadConfig?.PadMode) ?? NormalizeGamepadValue(settings.PadMode);
        var effectivePadSin = NormalizeGamepadValue(gamepadConfig?.PadSin) ?? NormalizeGamepadValue(settings.PadSin);
        var effectivePadExSin = NormalizeGamepadValue(gamepadConfig?.PadExSin) ?? NormalizeGamepadValue(settings.PadExSin);
        var effectivePadGuid = NormalizeGamepadValue(gamepadConfig?.PadGuid) ?? NormalizeGamepadValue(settings.PadGuid);
        var padSource = !string.IsNullOrWhiteSpace(gamepadConfig?.Source)
            ? gamepadConfig!.Source
            : (effectivePadMode is not null || effectivePadSin is not null || effectivePadExSin is not null || effectivePadGuid is not null
                ? "LauncherSettings"
                : "Not found — VanaCore defaults");

        sb.AppendLine($"; gamepad.source={padSource}");
        if (effectivePadMode is not null)
        {
            sb.AppendLine($"gamepad.mode={effectivePadMode}");
        }
        if (effectivePadSin is not null)
        {
            sb.AppendLine($"gamepad.buttons={effectivePadSin}");
        }
        if (effectivePadExSin is not null)
        {
            sb.AppendLine($"gamepad.buttons_ex={effectivePadExSin}");
        }
        if (effectivePadGuid is not null)
        {
            sb.AppendLine($"gamepad.guid={effectivePadGuid}");
        }
        sb.AppendLine();

        if (settings.GamepadDisableEnumeration)
        {
            sb.AppendLine("[input]");
            sb.AppendLine("gamepad.disableenumeration=1");
            sb.AppendLine();
        }

        sb.AppendLine("[discord]");
        sb.AppendLine("enabled=0");
        sb.AppendLine();
        sb.AppendLine("[mcp]");
        sb.AppendLine("available=0");
        sb.AppendLine("enabled=0");
        sb.AppendLine();
        sb.AppendLine("[developer]");
        sb.AppendLine("enabled=0");
        sb.AppendLine();
        sb.AppendLine("[soulspire]");
        sb.AppendLine($"enabled={(isBaseline ? 0 : 1)}");

        return sb.ToString();
    }

    private static void AppendGraphicsSettings(StringBuilder sb, string? existingIni)
    {
        if (existingIni is null)
        {
            // Match VanaCore's bundled Low preset in addons/vanacore/vana/vana.lua.
            sb.AppendLine("drawdistance=1");
            sb.AppendLine("drawdistance.mobs=1");
            sb.AppendLine("glow.quality=0");
            sb.AppendLine();
            sb.AppendLine("[graphics.effects]");
            sb.AppendLine("sun.enabled=0");
            sb.AppendLine("sun_detail=1024");
            sb.AppendLine("sun_distance=60");
            sb.AppendLine("ao.enabled=0");
            sb.AppendLine("ao_quality=0");
            sb.AppendLine("fog.enabled=0");
            sb.AppendLine("bloom.enabled=0");
            sb.AppendLine("rays.enabled=0");
            sb.AppendLine("elight.enabled=0");
            sb.AppendLine("filter=0");
            sb.AppendLine("aniso=2");
            sb.AppendLine();
            return;
        }

        // VanaCore represents many preset defaults by removing keys. Preserve those absences.
        var sections = SettingsImportService.ParseIni(existingIni);
        if (sections.TryGetValue("graphics", out var graphics))
        {
            graphics.Remove("renderer");
            foreach (var (key, value) in graphics)
            {
                sb.AppendLine($"{key}={value}");
            }
        }
        sb.AppendLine();

        if (sections.TryGetValue("graphics.effects", out var effects) && effects.Count > 0)
        {
            sb.AppendLine("[graphics.effects]");
            foreach (var (key, value) in effects)
            {
                sb.AppendLine($"{key}={value}");
            }
            sb.AppendLine();
        }
    }

    public static string BuildBootScriptContent(LauncherSettings settings, ClientEngineMode mode)
    {
        var sb = new StringBuilder();
        sb.AppendLine("# Auto-generated by SoulspireXI Launcher for Modern Client (VanaCore).");
        if (mode == ClientEngineMode.ModernBaseline)
        {
            sb.AppendLine("# Modern — VanaCore Baseline: all custom Soulspire native hooks, addons & menu mods disabled.");
            return sb.ToString();
        }

        if (mode == ClientEngineMode.ModernNative)
        {
            sb.AppendLine("# Modern — Soulspire Native: pure VanaCore-native Soulspire engine ([soulspire] enabled=1, [addons] ashita.enabled=0).");
            sb.AppendLine("# Loads EXACTLY ONE unified VanaCore-native Soulspire Core addon with zero Ashita compatibility fallback (DEC-028).");
            sb.AppendLine("/wait 1");
            sb.AppendLine("/addon load soulspire_core vanacore");
            return sb.ToString();
        }

        sb.AppendLine("# Modern — Soulspire Compatibility: VanaCore-native Soulspire engine ([soulspire] enabled=1) & full polished UI boot script.");
        sb.AppendLine("# Legacy external soulspire_native.dll is intentionally omitted so VanaCore's coordinated src/core/soulspire/ owns hooks + native Commands menu (DEC-028).");
        sb.AppendLine("/wait 1");
        if (settings.AutoLoadCrystalSocketAddon)
        {
            sb.AppendLine("/addon load crystalsocket ashita");
        }
        if (settings.AutoLoadKazenoeyeAddon)
        {
            sb.AppendLine("/addon load kazenoeye ashita");
        }
        if (settings.AutoLoadSoulHudAddon)
        {
            sb.AppendLine("/addon load soulspire_soulhud ashita");
        }
        if (settings.AutoLoadSoulHudAddon || settings.AutoLoadTalentsAddon)
        {
            sb.AppendLine("/addon load soulspire_core ashita");
        }
        if (settings.AutoLoadFlintlockAddon)
        {
            sb.AppendLine("/addon load soulspire_flintlock ashita");
        }
        if (settings.AutoLoadGearAddon)
        {
            sb.AppendLine("/addon load soulspire_gear ashita");
        }
        sb.AppendLine("/addon load soulspire_soul_actions ashita");
        return sb.ToString();
    }

    private static string? NormalizeGamepadValue(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw))
        {
            return null;
        }

        var trimmed = raw.Trim();
        return trimmed == "-1" ? null : trimmed;
    }

    public string WriteAllConfigs(
        string modernProfileDir,
        LauncherSettings settings,
        ClientEngineMode mode,
        string serverHost,
        string? polFolder,
        string? ffxiFolder,
        FfxiGamepadConfig? explicitGamepadConfig = null)
    {
        Directory.CreateDirectory(modernProfileDir);
        Directory.CreateDirectory(Path.Combine(modernProfileDir, "scripts"));
        Directory.CreateDirectory(Path.Combine(modernProfileDir, "pivot"));
        Directory.CreateDirectory(Path.Combine(modernProfileDir, "logs"));

        var iniFileName = GetAccountIniFileName(settings.Username);
        var iniPath = Path.Combine(modernProfileDir, iniFileName);
        var bootPath = Path.Combine(modernProfileDir, BootScriptRelativePath);

        var existingIni = File.Exists(iniPath) ? File.ReadAllText(iniPath, Encoding.UTF8) : null;
        // Keep the account's bindings when available, then fall back to the FFXI controller import.
        var resolvedGamepad = explicitGamepadConfig ?? SettingsImportService.ParseVanaCoreIniGamepadConfig(existingIni);

        if (resolvedGamepad is null)
        {
            var importer = new SettingsImportService();
            resolvedGamepad = importer.ReadBestExistingGamepadConfig(settings);
        }

        LastGamepadImportSucceeded = resolvedGamepad.HasAny;
        LastGamepadImportDiagnostic = resolvedGamepad.HasAny
            ? $"FFXI controller config inherited ({resolvedGamepad.Source}): mode={(resolvedGamepad.PadMode is not null ? "set" : "unset")}, buttons={(resolvedGamepad.PadSin is not null ? "set" : "unset")}, guid={(resolvedGamepad.PadGuid is not null ? "set" : "unset")}."
            : $"FFXI controller config not found ({resolvedGamepad.Source}); VanaCore will use default gamepad settings until configured.";

        File.WriteAllText(iniPath, BuildIniContent(settings, mode, serverHost, polFolder, ffxiFolder, resolvedGamepad, existingIni), new UTF8Encoding(false));
        File.WriteAllText(bootPath, BuildBootScriptContent(settings, mode), new UTF8Encoding(false));
        return iniFileName;
    }

    /// <summary>
    /// Snapshots ALL baseline managed files in modernProfileDir (plus any overlapping files targeted
    /// by incomingManagedRelativePaths) into .rollback/files/ with SHA-256 verification metadata,
    /// while preserving user-owned configs and login records untouched.
    /// </summary>
    public static int CreateRollbackSnapshot(string modernProfileDir) =>
        CreateRollbackSnapshot(modernProfileDir, null);

    public static int CreateRollbackSnapshot(string modernProfileDir, IEnumerable<string>? incomingManagedRelativePaths)
    {
        if (string.IsNullOrWhiteSpace(modernProfileDir) || !Directory.Exists(modernProfileDir))
        {
            return 0;
        }

        var rollbackDir = Path.Combine(modernProfileDir, RollbackFolderName);
        var rollbackFilesDir = Path.Combine(rollbackDir, RollbackFilesFolderName);
        if (Directory.Exists(rollbackDir))
        {
            Directory.Delete(rollbackDir, recursive: true);
        }
        Directory.CreateDirectory(rollbackDir);
        Directory.CreateDirectory(rollbackFilesDir);

        var candidateSet = new HashSet<string>(
            (incomingManagedRelativePaths ?? Enumerable.Empty<string>())
                .Select(NormalizeRelativePath)
                .Where(p => !string.IsNullOrEmpty(p) && !IsUserOwnedProfileFile(p)),
            StringComparer.OrdinalIgnoreCase);

        var baselineState = ModernClientInstallService.LoadState(modernProfileDir);
        var statePath = Path.Combine(modernProfileDir, ModernClientInstallService.StateFileName);
        if (File.Exists(statePath))
        {
            File.Copy(statePath, Path.Combine(rollbackDir, RollbackBaselineStateFileName), overwrite: true);
        }

        var baselinePaths = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
        if (baselineState?.ManagedFiles is { Count: > 0 })
        {
            foreach (var rel in baselineState.ManagedFiles.Keys)
            {
                var norm = NormalizeRelativePath(rel);
                if (!IsUserOwnedProfileFile(norm) && File.Exists(Path.Combine(modernProfileDir, norm.Replace('/', Path.DirectorySeparatorChar))))
                {
                    baselinePaths.Add(norm);
                }
            }
        }
        else
        {
            var sumsPath = Path.Combine(modernProfileDir, "SHA256SUMS.txt");
            if (File.Exists(sumsPath))
            {
                foreach (var rawLine in File.ReadAllLines(sumsPath, Encoding.UTF8))
                {
                    if (TryParseSha256SumLine(rawLine, out var sumRel, out _) &&
                        !IsUserOwnedProfileFile(sumRel) &&
                        File.Exists(Path.Combine(modernProfileDir, sumRel.Replace('/', Path.DirectorySeparatorChar))))
                    {
                        baselinePaths.Add(sumRel);
                    }
                }
                baselinePaths.Add("SHA256SUMS.txt");
            }
            else
            {
                foreach (var abs in Directory.GetFiles(modernProfileDir, "*", SearchOption.AllDirectories))
                {
                    var norm = NormalizeRelativePath(Path.GetRelativePath(modernProfileDir, abs));
                    if (IsUserOwnedProfileFile(norm) || IsLauncherSyncedOverlayPath(norm))
                    {
                        continue;
                    }
                    baselinePaths.Add(norm);
                }
            }
        }

        foreach (var cand in candidateSet)
        {
            var existing = Path.Combine(modernProfileDir, cand.Replace('/', Path.DirectorySeparatorChar));
            if (!IsUserOwnedProfileFile(cand) && File.Exists(existing))
            {
                baselinePaths.Add(cand);
            }
        }

        var snapshot = new RollbackSnapshotMetadata
        {
            BaselineState = baselineState,
            CandidateFiles = candidateSet.OrderBy(p => p, StringComparer.OrdinalIgnoreCase).ToList(),
            CreatedUtc = DateTimeOffset.UtcNow
        };

        var copied = 0;
        foreach (var rel in baselinePaths)
        {
            var src = Path.Combine(modernProfileDir, rel.Replace('/', Path.DirectorySeparatorChar));
            if (!File.Exists(src))
            {
                continue;
            }

            var dest = Path.Combine(rollbackFilesDir, rel.Replace('/', Path.DirectorySeparatorChar));
            Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
            File.Copy(src, dest, overwrite: true);
            snapshot.BaselineFiles[rel] = ComputeFileSha256(dest);
            copied++;
        }

        File.WriteAllText(
            Path.Combine(rollbackDir, RollbackSnapshotFileName),
            JsonSerializer.Serialize(snapshot, RollbackJsonOptions),
            new UTF8Encoding(false));

        return copied;
    }

    public static bool TryParseSha256SumLine(string line, out string relativePath, out string sha256)
    {
        relativePath = string.Empty;
        sha256 = string.Empty;
        if (string.IsNullOrWhiteSpace(line))
        {
            return false;
        }

        var trimmed = line.Trim();
        var sep = trimmed.IndexOfAny(new[] { ' ', '\t' });
        if (sep != 64)
        {
            return false;
        }

        var hex = trimmed[..64].ToLowerInvariant();
        if (!hex.All(Uri.IsHexDigit))
        {
            return false;
        }

        var rest = trimmed[64..].TrimStart(' ', '\t', '*');
        if (string.IsNullOrWhiteSpace(rest))
        {
            return false;
        }

        var norm = NormalizeRelativePath(rest);
        if (norm.StartsWith("../", StringComparison.Ordinal) || norm.Contains("/../", StringComparison.Ordinal))
        {
            return false;
        }

        relativePath = norm;
        sha256 = hex;
        return true;
    }

    public static int RestoreRollbackSnapshot(string modernProfileDir)
    {
        if (string.IsNullOrWhiteSpace(modernProfileDir) || !Directory.Exists(modernProfileDir))
        {
            return 0;
        }

        var rollbackDir = Path.Combine(modernProfileDir, RollbackFolderName);
        if (!Directory.Exists(rollbackDir))
        {
            return 0;
        }

        var snapshotPath = Path.Combine(rollbackDir, RollbackSnapshotFileName);
        if (!File.Exists(snapshotPath))
        {
            // Legacy flat-file rollback compatibility
            var legacyRestored = 0;
            foreach (var file in Directory.GetFiles(rollbackDir))
            {
                var name = Path.GetFileName(file);
                if (name.Equals(RollbackBaselineStateFileName, StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }
                File.Copy(file, Path.Combine(modernProfileDir, name), overwrite: true);
                legacyRestored++;
            }
            return legacyRestored;
        }

        var snapshot = JsonSerializer.Deserialize<RollbackSnapshotMetadata>(
            File.ReadAllText(snapshotPath, Encoding.UTF8), RollbackJsonOptions)
            ?? throw new InvalidDataException("Rollback snapshot metadata is corrupt.");

        var pendingPath = Path.Combine(modernProfileDir, ModernClientInstallService.PendingTransactionFileName);
        PendingTransactionMetadata? pending = null;
        if (File.Exists(pendingPath))
        {
            try
            {
                pending = JsonSerializer.Deserialize<PendingTransactionMetadata>(
                    File.ReadAllText(pendingPath, Encoding.UTF8), RollbackJsonOptions);
            }
            catch
            {
                pending = null;
            }
        }

        var currentState = ModernClientInstallService.LoadState(modernProfileDir);
        var toRemove = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var p in snapshot.CandidateFiles)
        {
            toRemove.Add(NormalizeRelativePath(p));
        }
        if (pending?.CandidateFiles is not null)
        {
            foreach (var p in pending.CandidateFiles)
            {
                toRemove.Add(NormalizeRelativePath(p));
            }
        }
        if (currentState?.ManagedFiles is not null)
        {
            foreach (var p in currentState.ManagedFiles.Keys)
            {
                toRemove.Add(NormalizeRelativePath(p));
            }
        }

        var rollbackFilesDir = Path.Combine(rollbackDir, RollbackFilesFolderName);
        var fullProfileRoot = Path.GetFullPath(modernProfileDir).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
            + Path.DirectorySeparatorChar;

        foreach (var rel in toRemove)
        {
            if (IsUserOwnedProfileFile(rel) || snapshot.BaselineFiles.ContainsKey(rel))
            {
                continue;
            }

            var target = Path.GetFullPath(Path.Combine(modernProfileDir, rel.Replace('/', Path.DirectorySeparatorChar)));
            if (!target.StartsWith(fullProfileRoot, StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }

            if (File.Exists(target))
            {
                File.Delete(target);
                PruneEmptyParentDirectories(Path.GetDirectoryName(target), modernProfileDir);
            }
        }

        var restored = 0;
        foreach (var (rel, expectedSha) in snapshot.BaselineFiles)
        {
            var norm = NormalizeRelativePath(rel);
            var backupPath = Path.Combine(rollbackFilesDir, norm.Replace('/', Path.DirectorySeparatorChar));
            if (!File.Exists(backupPath))
            {
                throw new InvalidDataException($"Rollback snapshot missing backup file: {norm}");
            }

            var destPath = Path.GetFullPath(Path.Combine(modernProfileDir, norm.Replace('/', Path.DirectorySeparatorChar)));
            if (!destPath.StartsWith(fullProfileRoot, StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidDataException($"Unsafe rollback destination path: {norm}");
            }

            Directory.CreateDirectory(Path.GetDirectoryName(destPath)!);
            File.Copy(backupPath, destPath, overwrite: true);
            var actualSha = ComputeFileSha256(destPath);
            if (!string.IsNullOrEmpty(expectedSha) && !actualSha.Equals(expectedSha, StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidDataException($"Rollback verification failed for {norm}: SHA-256 mismatch.");
            }
            restored++;
        }

        var liveStatePath = Path.Combine(modernProfileDir, ModernClientInstallService.StateFileName);
        var backupStatePath = Path.Combine(rollbackDir, RollbackBaselineStateFileName);
        if (File.Exists(backupStatePath))
        {
            File.Copy(backupStatePath, liveStatePath, overwrite: true);
        }
        else if (snapshot.BaselineState is null && File.Exists(liveStatePath))
        {
            File.Delete(liveStatePath);
        }

        if (File.Exists(pendingPath))
        {
            File.Delete(pendingPath);
        }
        foreach (var stageDir in Directory.GetDirectories(modernProfileDir, ".stage-*"))
        {
            try { Directory.Delete(stageDir, recursive: true); } catch { /* ignore */ }
        }

        return restored;
    }

    private static void PruneEmptyParentDirectories(string? dirPath, string stopRootDir)
    {
        var stopFull = Path.GetFullPath(stopRootDir).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        var cur = dirPath;
        while (!string.IsNullOrWhiteSpace(cur))
        {
            var curFull = Path.GetFullPath(cur).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            if (curFull.Equals(stopFull, StringComparison.OrdinalIgnoreCase) ||
                !curFull.StartsWith(stopFull + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
            {
                break;
            }
            if (!Directory.Exists(curFull) || Directory.EnumerateFileSystemEntries(curFull).Any())
            {
                break;
            }
            Directory.Delete(curFull, recursive: false);
            cur = Path.GetDirectoryName(curFull);
        }
    }
}
