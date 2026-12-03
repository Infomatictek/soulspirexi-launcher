using System.IO;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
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

    [Theory]
    [InlineData("testing-release-approval", "testing")]
    [InlineData("stable-release-approval", "stable")]
    public void ReadsPublisherCanonicalApprovalBytes(string name, string channel)
    {
        var approval = ReadObject($"positive/{name}.json");
        Assert.Equal(File.ReadAllBytes(Fixture($"positive/{name}.canonical.txt")),
            ReleaseApproval.BuildCanonicalSigningPayload(JsonSerializer.SerializeToElement(approval)));

        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        Assert.NotNull(ReleaseApproval.Verify(SignApproval(key, approval), channel, key.ExportSubjectPublicKeyInfoPem()));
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
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        meta.SignatureBase64 = Sign(key, payload);
        var result = LauncherSelfUpdateService.ParseChannelReleaseMetadataJson(JsonSerializer.Serialize(meta),
            new Version(2, 1, 8), channel == "stable" ? UpdateChannel.Stable : UpdateChannel.Testing,
            trustedPublicKeyPem: key.ExportSubjectPublicKeyInfoPem(), requireSignature: true);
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
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var pub = key.ExportSubjectPublicKeyInfoPem();
        var approval = ReadObject($"negative/{name}.json");
        byte[] bytes;
        if (name.EndsWith("mismatch", StringComparison.Ordinal))
            bytes = SignApproval(key, approval);
        else if (name == "approval-missing-signature")
            bytes = JsonSerializer.SerializeToUtf8Bytes(approval);
        else
        {
            var positive = ReadObject("positive/testing-release-approval.json");
            SignApproval(key, positive);
            approval["signatureBase64"] = positive["signatureBase64"]!.GetValue<string>();
            bytes = JsonSerializer.SerializeToUtf8Bytes(approval);
        }

        Assert.Throws<InvalidDataException>(() => ReleaseApproval.Verify(bytes,
            name == "approval-channel-mismatch" ? "stable" : "testing", pub));
    }

    [Fact]
    public void SignedLauncherFixtureCannotChangeItsDownloadOrigin()
    {
        var meta = JsonSerializer.Deserialize<LauncherReleaseMetadata>(
            File.ReadAllBytes(Fixture("negative/launcher-release-untrusted-host.json")))!;
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        meta.SignatureBase64 = Sign(key, LauncherPackageVerifier.BuildCanonicalSigningPayload(meta));
        Assert.Throws<InvalidDataException>(() => LauncherSelfUpdateService.ParseChannelReleaseMetadataJson(
            JsonSerializer.Serialize(meta), new Version(2, 2, 3), UpdateChannel.Testing,
            "2.2.3-testing.48", key.ExportSubjectPublicKeyInfoPem(), requireSignature: true));
    }

    private sealed class FixtureHandler(Func<Uri, HttpResponseMessage> respond) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            Task.FromResult(respond(request.RequestUri!));
    }

    [Theory]
    [InlineData("manifest-tampered-bytes")]
    [InlineData("manifest-incompatible-min-launcher")]
    public async Task RejectsPublisherNegativeManifestCases(string name)
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var manifest = File.ReadAllBytes(Fixture($"negative/{name}.json"));
        var signed = name == "manifest-tampered-bytes"
            ? File.ReadAllBytes(Fixture("positive/testing-manifest.json")) : manifest;
        using var http = new HttpClient(new FixtureHandler(uri => new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = uri.AbsolutePath.EndsWith(".sig", StringComparison.Ordinal)
                ? new StringContent(Sign(key, signed)) : new ByteArrayContent(manifest)
        }));
        var service = new ManifestUpdateService(http, key.ExportSubjectPublicKeyInfoPem());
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
        var bytes = SignApproval(key, ReadObject("positive/testing-release-approval.json"));
        var approval = ReleaseApproval.Verify(bytes, "testing", key.ExportSubjectPublicKeyInfoPem());
        var launcher = JsonSerializer.Deserialize<LauncherReleaseMetadata>(
            File.ReadAllBytes(Fixture("positive/testing-launcher-release.json")))!;
        approval.RequireLauncher(launcher);
        launcher.UpdaterSha256 = new string('0', 64);
        Assert.Throws<InvalidDataException>(() => approval.RequireLauncher(launcher));

        var manifest = JsonSerializer.Deserialize<LauncherManifest>(
            File.ReadAllBytes(Fixture("positive/testing-manifest.json")))!;
        var package = () => new ManifestModernClientPackage
        {
            Tag = "v0.9.9-soulspire-native.35", Version = "0.9.9", CommitSha = new string('2', 10),
            PackageSha256 = new string('d', 64), PackageSize = 99110470,
            PackageUrl = "https://downloads.soulspirexi.com/client/vanacore/v0.9.9-soulspire-native.35/soulspirexi-client-experimental-0.9.9-2222222222-win32.zip"
        };
        manifest.ModernClient = new ManifestModernClient { Baseline = package(), Compat = package(), Native = package() };
        approval.RequireManifest(manifest, "2.2.3-testing.48");
        Assert.Throws<InvalidDataException>(() => approval.RequireManifest(manifest, "2.2.3-testing.47"));
        manifest.ModernClient.Native.PackageSize--;
        Assert.Throws<InvalidDataException>(() => approval.RequireManifest(manifest, "2.2.3-testing.48"));
    }
}
