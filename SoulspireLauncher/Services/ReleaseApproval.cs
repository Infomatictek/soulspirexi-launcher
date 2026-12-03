using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using SoulspireLauncher.Models;

namespace SoulspireLauncher.Services;

/// <summary>Verifies the signed publisher approval separately from legacy launcher metadata.</summary>
public sealed class ReleaseApproval
{
    private const string Contract = "soulspire-release-approval-v1";
    private const string Downloads = "https://downloads.soulspirexi.com";
    private readonly JsonElement _approval;

    private ReleaseApproval(JsonElement approval) => _approval = approval.Clone();

    private JsonElement Launcher => _approval.GetProperty("launcher");
    private JsonElement Client => _approval.GetProperty("vanacore");
    private JsonElement Compatibility => _approval.GetProperty("compatibility");

    public static byte[] BuildCanonicalSigningPayload(JsonElement root)
    {
        var launcher = root.GetProperty("launcher");
        var client = root.GetProperty("vanacore");
        var compatibility = root.GetProperty("compatibility");
        var rollback = root.GetProperty("rollback");
        var lines = new List<string>
        {
            $"schemaVersion={root.GetProperty("schemaVersion").GetInt32().ToString(CultureInfo.InvariantCulture)}",
            $"contract={Field(root, "contract")}",
            $"channel={Field(root, "channel").ToLowerInvariant()}",
            $"generationId={Field(root, "generationId")}",
            $"approvedAtUtc={Field(root, "approvedAtUtc")}",
            $"approvedBy={Field(root, "approvedBy")}"
        };
        Add("launcher", launcher, "tag", "version", "sourceCommit", "assetName", "packageSha256", "packageSize",
            "executableName", "executableSha256", "updaterName", "updaterSha256", "minUpgradeFromVersion");
        Add("vanacore", client, "required", "tag", "version", "sourceCommit", "assetName", "packageSha256",
            "packageSize", "symbolsAssetName", "symbolsSha256");
        Add("compatibility", compatibility, "manifestVersion", "launcherManifestSha256", "modernClientProfiles",
            "minLauncherVersion", "maxLauncherVersion", "minServerProtocol", "registryHash");
        Add("rollback", rollback, "previousLauncherTag", "previousVanaCoreTag");
        return Encoding.UTF8.GetBytes(string.Join('\n', lines));

        void Add(string prefix, JsonElement parent, params string[] fields)
        {
            foreach (var name in fields)
            {
                var value = name switch
                {
                    "packageSize" => parent.GetProperty(name).GetInt64().ToString(CultureInfo.InvariantCulture),
                    "required" => parent.GetProperty(name).GetBoolean() ? "true" : "false",
                    "modernClientProfiles" => string.Join(',', Profiles(parent)),
                    "sourceCommit" or "packageSha256" or "executableSha256" or "updaterSha256" or
                        "symbolsSha256" or "launcherManifestSha256" or "registryHash" =>
                        Field(parent, name).ToLowerInvariant(),
                    _ => Field(parent, name)
                };
                lines.Add($"{prefix}.{name}={value}");
            }
        }
    }

    public static ReleaseApproval Verify(byte[] bytes, string channel, string? publicKeyPem)
    {
        try
        {
            using var document = JsonDocument.Parse(bytes);
            var root = document.RootElement;
            RejectDuplicateProperties(root);
            if (root.GetProperty("schemaVersion").GetInt32() != 1 || Field(root, "contract") != Contract ||
                Field(root, "signatureAlgorithm") != LauncherPackageVerifier.SupportedSignatureAlgorithm ||
                Field(root, "signatureKeyId") != LauncherPackageVerifier.TrustedSigningKeyId ||
                channel is not ("stable" or "testing") || Field(root, "channel") != channel)
                throw new InvalidDataException("Release approval schema, signature type, or channel is incompatible.");

            LauncherPackageVerifier.VerifyDetachedSignature(
                BuildCanonicalSigningPayload(root), Field(root, "signatureBase64"), publicKeyPem);
            var result = new ReleaseApproval(root);
            result.Validate();
            return result;
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException or KeyNotFoundException or FormatException)
        {
            throw new InvalidDataException("Malformed release approval.", ex);
        }
    }

    public void RequireLauncher(LauncherReleaseMetadata metadata)
    {
        if (metadata.Channel != Field(_approval, "channel") || metadata.Tag != Field(Launcher, "tag") ||
            metadata.Version != Field(Launcher, "version") || metadata.AssetName != Field(Launcher, "assetName") ||
            metadata.ExecutableName != Field(Launcher, "executableName") ||
            metadata.UpdaterName != Field(Launcher, "updaterName") ||
            metadata.MinUpgradeFromVersion != Field(Launcher, "minUpgradeFromVersion") ||
            metadata.Size != Launcher.GetProperty("packageSize").GetInt64() ||
            !EqualHash(metadata.Sha256, Launcher, "packageSha256") ||
            !EqualHash(metadata.ExecutableSha256, Launcher, "executableSha256") ||
            !EqualHash(metadata.UpdaterSha256, Launcher, "updaterSha256"))
            throw new InvalidDataException("Launcher release does not match its signed approval.");
    }

    public void RequireManifest(LauncherManifest manifest, string publishedSha256, string currentLauncherVersion)
    {
        if (!EqualHash(publishedSha256, Compatibility, "launcherManifestSha256"))
            throw new InvalidDataException("Published manifest bytes do not match the signed approval SHA-256.");

        if (manifest.Channel != Field(_approval, "channel") ||
            manifest.ManifestVersion != Field(Compatibility, "manifestVersion") ||
            !EqualHash(manifest.Registry?.Hash, Compatibility, "registryHash") ||
            manifest.Repo.RawBaseUrl.TrimEnd('/') != $"{Downloads}/payloads/channel-{manifest.Channel}-{manifest.ManifestVersion}")
            throw new InvalidDataException("Managed manifest does not match the approved channel or immutable payload directory.");

        var minimum = Field(Compatibility, "minLauncherVersion");
        var maximum = Field(Compatibility, "maxLauncherVersion");
        if ((minimum.Length > 0 && LauncherSelfUpdateService.CompareVersionTags(currentLauncherVersion, minimum) < 0) ||
            (maximum.Length > 0 && LauncherSelfUpdateService.CompareVersionTags(currentLauncherVersion, maximum) > 0))
            throw new InvalidDataException("Release approval requires a compatible launcher version.");

        var profiles = Profiles(Compatibility).ToHashSet(StringComparer.Ordinal);
        foreach (var (name, package) in new[]
                 {
                     ("baseline", manifest.ModernClient?.Baseline),
                     ("compat", manifest.ModernClient?.Compat),
                     ("native", manifest.ModernClient?.Native)
                 })
        {
            if (!profiles.Contains(name) && package is null)
                continue;

            var tag = Field(Client, "tag");
            var commit = Field(Client, "sourceCommit");
            if (!profiles.Contains(name) || package is null || package.Tag != tag ||
                package.Version != Field(Client, "version") || package.CommitSha.Length < 7 ||
                !commit.StartsWith(package.CommitSha, StringComparison.OrdinalIgnoreCase) ||
                !EqualHash(package.PackageSha256, Client, "packageSha256") ||
                package.PackageSize != Client.GetProperty("packageSize").GetInt64() ||
                package.PackageUrl != $"{Downloads}/client/vanacore/{tag}/{Field(Client, "assetName")}")
                throw new InvalidDataException($"VanaCore profile {name} does not match the signed release approval.");
        }
    }

    internal static async Task<ReleaseApproval?> FetchAsync(HttpClient client, string channel, string? key,
        CancellationToken cancellationToken)
    {
        var url = $"{Downloads}/channels/{channel}/release-approval.json";
        using var response = await LauncherPackageVerifier.GetTrustedDownloadAsync(
            client, url, "Infomatictek", "soulspirexi-launcher", cancellationToken).ConfigureAwait(false);
        if (response.StatusCode == HttpStatusCode.NotFound)
            return null; // Legacy distribution generation predates approvals.
        if (!response.IsSuccessStatusCode)
            throw new InvalidDataException("Could not retrieve the self-hosted release approval.");

        var bytes = await response.Content.ReadAsByteArrayAsync(cancellationToken).ConfigureAwait(false);
        return Verify(bytes, channel, key);
    }

    private void Validate()
    {
        var tag = Field(Launcher, "tag");
        var version = Field(Launcher, "version");
        var profiles = Profiles(Compatibility);
        var required = Client.GetProperty("required").GetBoolean();
        if (tag != $"v{version}" || !LauncherSelfUpdateService.TryParseVersionTag(version, out _, out var prerelease) ||
            (Field(_approval, "channel") == "stable") != (prerelease.Length == 0) ||
            !IsCommit(Field(Launcher, "sourceCommit")) || Launcher.GetProperty("packageSize").GetInt64() <= 0 ||
            !LauncherPackageVerifier.IsValidSha256Hex(Field(Launcher, "packageSha256")) ||
            !LauncherPackageVerifier.IsValidSha256Hex(Field(Launcher, "executableSha256")) ||
            !LauncherPackageVerifier.IsValidSha256Hex(Field(Launcher, "updaterSha256")) ||
            LauncherInstallationService.CanonicalLauncherExeName != Field(Launcher, "executableName") ||
            LauncherInstallationService.CanonicalUpdaterExeName != Field(Launcher, "updaterName") ||
            Field(Launcher, "assetName") != "SoulspireLauncher-win-x64.zip" ||
            !LauncherPackageVerifier.IsValidSha256Hex(Field(Compatibility, "launcherManifestSha256")) ||
            profiles.Distinct(StringComparer.Ordinal).Count() != profiles.Length ||
            profiles.Any(name => name is not ("baseline" or "compat" or "native")) ||
            required != (profiles.Length > 0))
            throw new InvalidDataException("Invalid release approval package or profile metadata.");

        if (required && (!IsCommit(Field(Client, "sourceCommit")) || Client.GetProperty("packageSize").GetInt64() <= 0 ||
                         !LauncherPackageVerifier.IsValidSha256Hex(Field(Client, "packageSha256")) ||
                         !IsSafeAsset(Field(Client, "assetName")) || !IsSafeAsset(Field(Client, "tag"))))
            throw new InvalidDataException("Invalid approved VanaCore package metadata.");

        foreach (var bound in new[] { Field(Compatibility, "minLauncherVersion"), Field(Compatibility, "maxLauncherVersion") })
            if (bound.Length > 0 && !LauncherSelfUpdateService.TryParseVersionTag(bound, out _))
                throw new InvalidDataException("Invalid release approval launcher version bound.");
    }

    private static bool IsCommit(string value) => value.Length is >= 7 and <= 40 && value.All(Uri.IsHexDigit);
    private static bool IsSafeAsset(string value) => value.Length > 0 && !value.Contains("..") &&
        value.All(ch => char.IsAsciiLetterOrDigit(ch) || ch is '_' or '-' or '.');
    private static bool EqualHash(string? value, JsonElement owner, string field) =>
        string.Equals(value ?? "", Field(owner, field), StringComparison.OrdinalIgnoreCase);

    private static string[] Profiles(JsonElement compatibility) =>
        compatibility.GetProperty("modernClientProfiles").EnumerateArray()
            .Select(item => Normalize(item.GetString()).ToLowerInvariant()).ToArray();

    private static string Field(JsonElement obj, string name) =>
        obj.TryGetProperty(name, out var value) ? Normalize(value.GetString()) : string.Empty;

    private static string Normalize(string? value)
    {
        var normalized = (value ?? "").Trim();
        if (normalized.Contains('\n') || normalized.Contains('\r'))
            throw new InvalidDataException("Release approval fields must be single lines.");
        return normalized;
    }

    private static void RejectDuplicateProperties(JsonElement value)
    {
        if (value.ValueKind == JsonValueKind.Object)
        {
            var names = new HashSet<string>(StringComparer.Ordinal);
            foreach (var property in value.EnumerateObject())
            {
                if (!names.Add(property.Name))
                    throw new InvalidDataException("Release approval contains a duplicate property.");
                RejectDuplicateProperties(property.Value);
            }
        }
    }
}
