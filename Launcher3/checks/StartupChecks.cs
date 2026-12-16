using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using Launcher3;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;
using static SoulspireLauncher.Services.LauncherPackageVerifier;

internal static class StartupChecks
{
    sealed class Feed : HttpMessageHandler
    {
        internal string? Latest, Approval;
        internal int Requests;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Requests++;
            string? body = request.RequestUri?.AbsoluteUri switch
            {
                "https://downloads.soulspirexi.com/launcher/testing/latest.json" => Latest,
                "https://downloads.soulspirexi.com/channels/testing/release-approval.json" => Approval,
                _ => throw new Exception("Unexpected automatic update fallback")
            };
            return Task.FromResult(body == null ? new HttpResponseMessage(HttpStatusCode.NotFound) :
                new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(body) });
        }
    }

    public static async Task Run()
    {
        static void Check(bool value) { if (!value) throw new Exception("Startup update check failed."); }
        var feed = new Feed();
        using var client = new HttpClient(feed);
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var service = new LauncherSelfUpdateService(client, key.ExportSubjectPublicKeyInfoPem());
        Task<LauncherUpdateCheckResult> Discover() =>
            service.CheckForUpdateAsync(new LauncherManifest(), UpdateChannel.Testing, hostedOnly: true);
        try { await Discover(); throw new Exception("Missing feed accepted"); } catch (HttpRequestException) { }
        Check(feed.Requests == 1);
        var hash = new string('a', 64);
        const string version = "3.0.0-testing.9999";
        var meta = new LauncherReleaseMetadata
        {
            Channel = "testing", Version = version, Tag = "v" + version,
            AssetName = "SoulspireLauncher-win-x64.zip", Size = 10000, Sha256 = hash, PackageType = "zip",
            DownloadUrl = $"https://downloads.soulspirexi.com/launcher/testing/v{version}/SoulspireLauncher-win-x64.zip",
            ExecutableName = "SoulspireLauncher.exe", UpdaterName = "SoulspireUpdater.exe",
            ExecutableSha256 = hash, UpdaterSha256 = hash, MinUpgradeFromVersion = "2.1.0",
            SignatureAlgorithm = SupportedSignatureAlgorithm, SignatureKeyId = TrustedSigningKeyId
        };
        string Sign(byte[] bytes) => Convert.ToBase64String(key.SignData(bytes, HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence));
        meta.SignatureBase64 = Sign(BuildCanonicalSigningPayload(meta));
        feed.Latest = JsonSerializer.Serialize(meta);
        try { await Discover(); throw new Exception("Missing approval accepted"); } catch (InvalidDataException) { }
        var record = new
        {
            schemaVersion = 1, contract = "soulspire-release-approval-v1", channel = "testing",
            generationId = "fixture", approvedAtUtc = "2026-12-16T00:00:00Z", approvedBy = "test",
            launcher = new { tag = meta.Tag, version, sourceCommit = "abcdef0", assetName = meta.AssetName,
                packageSha256 = hash, packageSize = meta.Size, executableName = meta.ExecutableName,
                executableSha256 = hash, updaterName = meta.UpdaterName, updaterSha256 = hash, minUpgradeFromVersion = "2.1.0" },
            vanacore = new { required = false, tag = "", version = "", sourceCommit = "", assetName = "", packageSha256 = "",
                packageSize = 0, symbolsAssetName = "", symbolsSha256 = "" },
            compatibility = new { manifestVersion = "test", launcherManifestSha256 = hash, modernClientProfiles = Array.Empty<string>(),
                minLauncherVersion = "", maxLauncherVersion = "", minServerProtocol = "", registryHash = "" },
            rollback = new { previousLauncherTag = "", previousVanaCoreTag = "" },
            signatureAlgorithm = SupportedSignatureAlgorithm, signatureKeyId = TrustedSigningKeyId
        };
        var doc = JsonSerializer.SerializeToNode(record)!;
        doc["signatureBase64"] = Sign(ReleaseApproval.BuildCanonicalSigningPayload(JsonSerializer.SerializeToElement(record)));
        feed.Approval = doc.ToJsonString();
        var found = await Discover();
        var state = new LauncherInstallState();
        bool Install(string current, bool auto = true, UpdateChannel channel = UpdateChannel.Testing) =>
            StartupUpdate.ShouldInstall(found, channel, current, state, auto);
        Check(Install("3.0.0-testing.2") && !Install(version) && !Install("3.0.1") &&
              !Install("3.0.0-testing.2", true, UpdateChannel.Stable));
        state.RolledBackFrom = version;
        Check(!Install("3.0.0-testing.2") && Install("3.0.0-testing.2", false));
        state.RolledBackFrom = "v3.0.0-testing.9";
        Check(Install("3.0.0-testing.2"));
        feed.Approval = feed.Approval.Replace("abcdef0", "abcdef1");
        try { await Discover(); throw new Exception("Modified approval accepted"); } catch (InvalidDataException) { }
        Console.WriteLine("Signed startup discovery, approval, no fallback, channel, rollback and retry checks passed.");
    }
}
