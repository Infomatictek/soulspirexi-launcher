using System.IO;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;
using Xunit;

namespace SoulspireLauncher.Tests;

public sealed class ReleaseApprovalTests
{
    private static string Fixture(string path) =>
        Path.Combine(AppContext.BaseDirectory, "Fixtures", "SignedReleaseContractV1", path);

    private static string Sign(ECDsa key, byte[] payload) => Convert.ToBase64String(
        key.SignData(payload, HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence));

    private static byte[] SignApproval(ECDsa key, JsonObject approval)
    {
        approval["signatureBase64"] = Sign(key,
            ReleaseApproval.BuildCanonicalSigningPayload(JsonSerializer.SerializeToElement(approval)));
        return JsonSerializer.SerializeToUtf8Bytes(approval);
    }

    private static JsonObject ReadObject(string path) => JsonNode.Parse(File.ReadAllBytes(Fixture(path)))!.AsObject();
    private static string PublisherTestKey => File.ReadAllText(Fixture("test-public.pem"));

    [Theory]
    [InlineData("testing-release-approval", "testing")]
    [InlineData("stable-release-approval", "stable")]
    public void ReadsPublisherCanonicalApprovalBytes(string name, string channel)
    {
        var approval = ReadObject($"positive/{name}.json");
        Assert.Equal(File.ReadAllBytes(Fixture($"positive/{name}.canonical.txt")),
            ReleaseApproval.BuildCanonicalSigningPayload(JsonSerializer.SerializeToElement(approval)));

        Assert.NotNull(ReleaseApproval.Verify(File.ReadAllBytes(Fixture($"positive/{name}.json")), channel, PublisherTestKey));
    }

    [Theory]
    [InlineData("testing-launcher-release", "testing", "https://downloads.soulspirexi.com/")]
    [InlineData("bridge-testing-launcher-release", "testing", "https://github.com/")]
    [InlineData("bridge-stable-launcher-release", "stable", "https://github.com/")]
    public void PreservesPublisherLegacyLauncherCanonicalBytes(string name, string channel, string prefix)
    {
        var meta = JsonSerializer.Deserialize<LauncherReleaseMetadata>(File.ReadAllBytes(Fixture($"positive/{name}.json")))!;
        var payload = LauncherPackageVerifier.BuildCanonicalSigningPayload(meta);
        Assert.Equal(File.ReadAllBytes(Fixture($"positive/{name}.canonical.txt")), payload);
        Assert.StartsWith(prefix, meta.DownloadUrl);
        var result = LauncherSelfUpdateService.ParseChannelReleaseMetadataJson(JsonSerializer.Serialize(meta),
            new Version(2, 1, 8), channel == "stable" ? UpdateChannel.Stable : UpdateChannel.Testing,
            trustedPublicKeyPem: PublisherTestKey, requireSignature: true);
        Assert.True(result.UpdateAvailable);
    }

    [Theory]
    [InlineData("approval-tampered-vanacore-sha")]
    [InlineData("approval-tampered-launcher-size")]
    [InlineData("approval-missing-signature")]
    [InlineData("approval-channel-mismatch")]
    [InlineData("approval-tag-version-mismatch")]
    public void RejectsPublisherNegativeApprovalCases(string name)
    {
        var bytes = File.ReadAllBytes(Fixture($"negative/{name}.json"));
        Assert.Throws<InvalidDataException>(() => ReleaseApproval.Verify(bytes,
            name == "approval-channel-mismatch" ? "stable" : "testing", PublisherTestKey));
    }

    [Fact]
    public void SignedLauncherFixtureCannotChangeItsDownloadOrigin()
    {
        var meta = JsonSerializer.Deserialize<LauncherReleaseMetadata>(
            File.ReadAllBytes(Fixture("negative/launcher-release-untrusted-host.json")))!;
        Assert.Throws<InvalidDataException>(() => LauncherSelfUpdateService.ParseChannelReleaseMetadataJson(
            JsonSerializer.Serialize(meta), new Version(2, 2, 3), UpdateChannel.Testing,
            "2.2.3-testing.48", PublisherTestKey, requireSignature: true));
    }

    private sealed class FixtureHandler(Func<Uri, HttpResponseMessage> respond) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            Task.FromResult(respond(request.RequestUri!));
    }

    [Fact]
    public void VerifiesPublisherPositiveManifestSignature()
    {
        using var key = ECDsa.Create();
        key.ImportFromPem(PublisherTestKey);
        var manifest = File.ReadAllBytes(Fixture("positive/testing-manifest.json"));
        var signature = Convert.FromBase64String(File.ReadAllText(Fixture("positive/testing-manifest.json.sig")));
        Assert.True(key.VerifyData(manifest, signature, HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence));
    }

    [Theory]
    [InlineData("manifest-tampered-bytes")]
    [InlineData("manifest-incompatible-min-launcher")]
    public async Task RejectsPublisherNegativeManifestCases(string name)
    {
        var manifest = File.ReadAllBytes(Fixture($"negative/{name}.json"));
        var signature = File.ReadAllText(Fixture($"negative/{name}.json.sig"));
        using var http = new HttpClient(new FixtureHandler(uri => new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = uri.AbsolutePath.EndsWith(".sig", StringComparison.Ordinal)
                ? new StringContent(signature) : new ByteArrayContent(manifest)
        }));
        var service = new ManifestUpdateService(http, PublisherTestKey);
        var request = () => service.FetchManifestDetailedAsync(new LauncherManifest(), null, UpdateChannel.Testing);
        if (name == "manifest-tampered-bytes")
            await Assert.ThrowsAsync<InvalidDataException>(request);
        else
        {
            var result = await request();
            Assert.Null(result.Manifest);
            Assert.Contains("compatible launcher", result.ErrorMessage);
        }
    }

    [Fact]
    public void BindsApprovedLauncherAndAllNativeProfiles()
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var document = ReadObject("positive/testing-release-approval.json");
        var manifest = JsonSerializer.Deserialize<LauncherManifest>(
            File.ReadAllBytes(Fixture("positive/testing-manifest.json")))!;
        manifest.ModernClient = new ManifestModernClient
        {
            Baseline = NativeFixture(), Compat = NativeFixture(), Native = NativeFixture()
        };
        var digest = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(manifest)));
        document["compatibility"]!["launcherManifestSha256"] = digest;
        var bytes = SignApproval(key, document);
        var approval = ReleaseApproval.Verify(bytes, "testing", key.ExportSubjectPublicKeyInfoPem());
        var launcher = JsonSerializer.Deserialize<LauncherReleaseMetadata>(
            File.ReadAllBytes(Fixture("positive/testing-launcher-release.json")))!;
        approval.RequireLauncher(launcher);
        launcher.UpdaterSha256 = new string('0', 64);
        Assert.Throws<InvalidDataException>(() => approval.RequireLauncher(launcher));

        approval.RequireManifest(manifest, digest, "2.2.3-testing.48");
        Assert.Throws<InvalidDataException>(() => approval.RequireManifest(manifest, digest, "2.2.3-testing.47"));
        manifest.ModernClient.Native.PackageSize--;
        Assert.Throws<InvalidDataException>(() => approval.RequireManifest(manifest, digest, "2.2.3-testing.48"));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task BindsRawPublishedManifestBeforeUsingItWithGitHubUnavailable(bool changedBytes)
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var document = ReadObject("positive/testing-release-approval.json");
        var manifest = JsonSerializer.Deserialize<LauncherManifest>(
            File.ReadAllBytes(Fixture("positive/testing-manifest.json")))!;
        manifest.ModernClient = new ManifestModernClient
        {
            Baseline = NativeFixture(), Compat = NativeFixture(), Native = NativeFixture()
        };
        var approvedBytes = JsonSerializer.SerializeToUtf8Bytes(manifest);
        document["compatibility"]!["launcherManifestSha256"] = Convert.ToHexString(SHA256.HashData(approvedBytes));
        var approval = SignApproval(key, document);
        // Both responses have valid detached signatures. Whitespace alone changes the approved digest.
        byte[] servedBytes = changedBytes ? [.. approvedBytes, (byte)'\n'] : approvedBytes;
        using var http = new HttpClient(new FixtureHandler(uri =>
        {
            Assert.Equal("downloads.soulspirexi.com", uri.Host);
            HttpContent content = uri.AbsolutePath switch
            {
                "/channels/testing/manifest.json" => new ByteArrayContent(servedBytes),
                "/channels/testing/manifest.json.sig" => new StringContent(Sign(key, servedBytes)),
                "/channels/testing/release-approval.json" => new ByteArrayContent(approval),
                _ => throw new InvalidOperationException($"Unexpected request for {uri}")
            };
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = content };
        }));
        var service = new ManifestUpdateService(http, key.ExportSubjectPublicKeyInfoPem());
        var request = () => service.FetchManifestDetailedAsync(new LauncherManifest(), null, UpdateChannel.Testing);
        if (changedBytes)
        {
            var error = await Assert.ThrowsAsync<InvalidDataException>(request);
            Assert.Contains("signed approval SHA-256", error.Message);
        }
        else
        {
            var result = await request();
            Assert.True(result.FromRemote);
            Assert.Equal(manifest.Repo.RawBaseUrl, result.Manifest?.ResolvedRawBaseUrl);
        }
    }

    private static ManifestModernClientPackage NativeFixture() =>
        new()
        {
            Tag = "v0.9.9-soulspire-native.35", Version = "0.9.9", CommitSha = new string('2', 10),
            PackageSha256 = new string('d', 64), PackageSize = 99110470,
            PackageUrl = "https://downloads.soulspirexi.com/client/vanacore/v0.9.9-soulspire-native.35/soulspirexi-client-experimental-0.9.9-2222222222-win32.zip"
        };
}
