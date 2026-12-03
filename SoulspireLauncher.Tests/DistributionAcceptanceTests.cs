using System.IO;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;
using Xunit;

namespace SoulspireLauncher.Tests;

public sealed class DistributionAcceptanceTests
{
    private sealed class Handler(Func<Uri, HttpResponseMessage> respond) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            Task.FromResult(respond(request.RequestUri!));
    }

    private static HttpResponseMessage Text(string text) =>
        new(HttpStatusCode.OK) { Content = new StringContent(text, Encoding.UTF8) };

    private static string Sign(ECDsa key, byte[] bytes) => Convert.ToBase64String(
        key.SignData(bytes, HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence));

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task DiscoversSignedSelfHostedReleaseOrGitHubBridge(bool selfHostedUnavailable)
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var metadata = new LauncherReleaseMetadata
        {
            Channel = "testing", Tag = "v2.2.4-testing.1", Version = "2.2.4-testing.1",
            MinUpgradeFromVersion = "2.0.0",
            PackageType = "zip",
            DownloadUrl = selfHostedUnavailable
                ? "https://github.com/Infomatictek/soulspirexi-launcher/releases/download/v2.2.4-testing.1/SoulspireLauncher-win-x64.zip"
                : "https://downloads.soulspirexi.com/launcher/testing/v2.2.4-testing.1/SoulspireLauncher-win-x64.zip",
            Size = 1024,
            Sha256 = new string('a', 64),
            ExecutableSha256 = new string('b', 64),
            UpdaterSha256 = new string('c', 64)
        };
        metadata.SignatureBase64 = Sign(key, LauncherPackageVerifier.BuildCanonicalSigningPayload(metadata));
        var json = JsonSerializer.Serialize(metadata);
        var requests = new List<Uri>();
        using var http = new HttpClient(new Handler(uri =>
        {
            requests.Add(uri);
            if (uri.Host == "downloads.soulspirexi.com")
            {
                if (uri.AbsolutePath.EndsWith("/release-approval.json", StringComparison.Ordinal))
                    return new HttpResponseMessage(HttpStatusCode.NotFound);
                return selfHostedUnavailable ? new HttpResponseMessage(HttpStatusCode.ServiceUnavailable) : Text(json);
            }
            if (!selfHostedUnavailable)
                throw new HttpRequestException("GitHub is offline");
            Assert.Equal("raw.githubusercontent.com", uri.Host);
            return Text(json);
        }));
        var service = new LauncherSelfUpdateService(http, key.ExportSubjectPublicKeyInfoPem());
        var result = await service.CheckForUpdateAsync(new LauncherManifest(), UpdateChannel.Testing);
        Assert.True(result.UpdateAvailable);
        Assert.Equal(metadata.DownloadUrl, result.DownloadUrl);
        Assert.Equal("https://downloads.soulspirexi.com/launcher/testing/latest.json", requests[0].AbsoluteUri);
        Assert.Equal(2, requests.Count);

        if (selfHostedUnavailable)
        {
            var older = LauncherSelfUpdateService.ParseChannelReleaseMetadataJson(json, new Version(2, 2, 3),
                UpdateChannel.Testing, "2.2.3-testing.47", key.ExportSubjectPublicKeyInfoPem(), requireSignature: true);
            Assert.True(older.UpdateAvailable);
            Assert.Equal("github.com", new Uri(older.DownloadUrl).Host);
            Assert.Throws<InvalidDataException>(() => LauncherSelfUpdateService.ParseChannelReleaseMetadataJson(
                json, new Version(1, 9, 0), UpdateChannel.Testing, trustedPublicKeyPem: key.ExportSubjectPublicKeyInfoPem(),
                requireSignature: true));
        }
    }

    [Theory]
    [InlineData("valid")]
    [InlineData("missing")]
    [InlineData("tampered")]
    [InlineData("redirect")]
    [InlineData("incompatible")]
    public async Task ManagedManifestAuthenticatesRawBytesWithoutGitHub(string mode)
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var manifest = """
            {"schemaVersion":1,"channel":"testing","manifestVersion":"2.2.4-testing.1",
            "files":[{"category":"plugin","sourcePath":"x","targetPath":"x","size":1,
            "sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]}
            """;
        if (mode == "incompatible")
            manifest = manifest.Replace("\"schemaVersion\":1", "\"schemaVersion\":1,\"minLauncherVersion\":\"99.0.0\"");
        var signature = Sign(key, Encoding.UTF8.GetBytes(manifest));
        using var http = new HttpClient(new Handler(uri =>
        {
            Assert.Equal("downloads.soulspirexi.com", uri.Host);
            if (uri.AbsolutePath.EndsWith(".sig"))
                return mode == "missing" ? new HttpResponseMessage(HttpStatusCode.NotFound) : Text(signature);
            if (mode == "redirect")
            {
                var redirect = new HttpResponseMessage(HttpStatusCode.Redirect);
                redirect.Headers.Location = new Uri("https://untrusted.example/channels/testing/manifest.json");
                return redirect;
            }
            return Text(mode == "tampered" ? manifest + "\n" : manifest);
        }));
        var service = new ManifestUpdateService(http, key.ExportSubjectPublicKeyInfoPem());
        var fetch = () => service.FetchManifestDetailedAsync(new LauncherManifest(), null, UpdateChannel.Testing);
        if (mode == "valid")
            Assert.True((await fetch()).FromRemote);
        else if (mode == "incompatible")
        {
            var result = await fetch();
            Assert.Null(result.Manifest);
            Assert.False(result.UsedBundledFallback);
            Assert.Contains("compatible launcher", result.ErrorMessage);
        }
        else
            await Assert.ThrowsAsync<InvalidDataException>(fetch);
    }

    [Fact]
    public async Task NativeInstallerRejectsUntrustedHostBeforeRequestingBytes()
    {
        using var http = new HttpClient(new Handler(_ => throw new InvalidOperationException("Unexpected request")));
        var package = new ManifestModernClientPackage
        {
            PackageUrl = "https://downloads.soulspirexi.com.untrusted.example/client/pkg.zip",
            PackageSha256 = new string('a', 64),
            PackageSize = 100
        };
        await Assert.ThrowsAsync<InvalidDataException>(() =>
            new ModernClientInstallService(http).EnsureInstalledAsync("unused", package));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task NativeInstallerRejectsRedirectOrOversizedBodyWithoutModifyingProfile(bool redirect)
    {
        var fixture = Directory.CreateTempSubdirectory("Soulspire-Native-Transport-");
        try
        {
            var profileConfig = Path.Combine(fixture.FullName, "player.ini");
            File.WriteAllText(profileConfig, "existing-profile");
            var requests = new List<Uri>();
            using var http = new HttpClient(new Handler(uri =>
            {
                requests.Add(uri);
                if (!redirect)
                    return new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(new byte[65]) };

                var response = new HttpResponseMessage(HttpStatusCode.TemporaryRedirect);
                response.Headers.Location = new Uri("https://untrusted.example/client/payload.zip");
                return response;
            }));
            var package = new ManifestModernClientPackage
            {
                Profile = "native",
                PackageUrl = "https://downloads.soulspirexi.com/client/native/payload.zip",
                PackageSha256 = new string('a', 64),
                PackageSize = 64
            };

            var error = await Assert.ThrowsAsync<InvalidDataException>(() =>
                new ModernClientInstallService(http).EnsureInstalledAsync(fixture.FullName, package));
            Assert.Contains(redirect ? "Untrusted download redirect" : "exceeds the signed size", error.Message);
            Assert.Equal(package.PackageUrl, Assert.Single(requests).AbsoluteUri);
            Assert.Equal("existing-profile", File.ReadAllText(profileConfig));
            Assert.Equal(profileConfig, Assert.Single(Directory.GetFiles(fixture.FullName)));
        }
        finally
        {
            fixture.Delete(recursive: true);
        }
    }

    [Fact]
    public void BridgeAcceptsOnlyThePairCopiedByTheLegacyUpdater()
    {
        var fixture = Directory.CreateTempSubdirectory("Soulspire-Legacy-Bridge-");
        try
        {
            var root = fixture.FullName;
            var release = Directory.CreateDirectory(Path.Combine(root, "releases", "2.2.4-testing.1")).FullName;
            var launcher = Path.Combine(root, "SoulspireLauncher.exe");
            var updater = Path.Combine(root, "SoulspireUpdater.exe");
            File.WriteAllText(launcher, "bridge-launcher");
            File.WriteAllText(updater, "previous-updater");
            File.Copy(launcher, Path.Combine(release, Path.GetFileName(launcher)));
            File.WriteAllText(Path.Combine(release, Path.GetFileName(updater)), "bridge-updater");
            LauncherInstallationService.SaveInstallState(root, new LauncherInstallState
            {
                CurrentVersion = "v2.2.4-testing.1",
                CurrentReleaseDir = release,
                ActiveExecutableSha256 = LauncherPackageVerifier.ComputeSha256Hex(launcher),
                PendingVerification = true
            });

            Assert.Throws<InvalidDataException>(() => LauncherInstallationService.RecoverFromInterruptedUpdate(root));
            Assert.True(LauncherInstallationService.LoadInstallState(root)!.PendingVerification);

            File.Copy(Path.Combine(release, Path.GetFileName(updater)), updater, overwrite: true);
            Assert.True(LauncherInstallationService.RecoverFromInterruptedUpdate(root).ClearedPendingVerification);
            var installed = LauncherInstallationService.LoadInstallState(root)!;
            Assert.Equal(2, installed.SchemaVersion);
            Assert.Equal(LauncherPackageVerifier.ComputeSha256Hex(updater), installed.ActiveUpdaterSha256);
        }
        finally
        {
            fixture.Delete(recursive: true);
        }
    }

    [Fact]
    public void InterruptedPairUpgradeAndRollbackRestoreBothBinariesAndKeepProfile()
    {
        var fixture = Directory.CreateTempSubdirectory("Soulspire-Pair-Test-");
        try
        {
            var root = Directory.CreateDirectory(Path.Combine(fixture.FullName, "install")).FullName;
            var launcher = Path.Combine(root, "SoulspireLauncher.exe");
            var updater = Path.Combine(root, "SoulspireUpdater.exe");
            var settings = Path.Combine(root, "settings.json");
            var profile = Path.Combine(Directory.CreateDirectory(Path.Combine(root, "profile")).FullName, "player.ini");
            File.WriteAllText(settings, "original-settings");
            File.WriteAllText(profile, "original-profile");

            static string WriteBinary(string path, byte marker)
            {
                var bytes = new byte[512];
                bytes[0] = (byte)'M';
                bytes[1] = (byte)'Z';
                bytes[2] = marker;
                File.WriteAllBytes(path, bytes);
                return LauncherPackageVerifier.ComputeSha256Hex(path);
            }

            var oldLauncher = WriteBinary(launcher, 1);
            var oldUpdater = WriteBinary(updater, 2);
            var newLauncherPath = Path.Combine(fixture.FullName, "new-launcher.exe");
            var newUpdaterPath = Path.Combine(fixture.FullName, "new-updater.exe");
            var newLauncher = WriteBinary(newLauncherPath, 3);
            var newUpdater = WriteBinary(newUpdaterPath, 4);
            var plan = new LauncherUpdatePlan
            {
                InstallRoot = root, TargetExePath = launcher, StagedExePath = newLauncherPath,
                StagedUpdaterPath = newUpdaterPath, ExpectedExeSha256 = newLauncher,
                ExpectedUpdaterSha256 = newUpdater, CurrentVersion = "2.2.3-testing.48",
                TargetVersion = "2.2.4-testing.1", Channel = "testing"
            };

            using (new FileStream(updater, FileMode.Open, FileAccess.Read, FileShare.Read))
            {
                var interrupted = LauncherInstallationService.ApplyStagedUpdate(plan,
                    maxLockRetries: 1, retryDelayMs: 0, minimumExeBytes: 64);
                Assert.False(interrupted.Success);
                Assert.True(LauncherInstallationService.HasPendingReleasePair(root));
                Assert.Equal(newLauncher, LauncherPackageVerifier.ComputeSha256Hex(launcher));
                Assert.Equal(oldUpdater, LauncherPackageVerifier.ComputeSha256Hex(updater));
                Assert.False(LauncherInstallationService.CanRollback(root, out _));
            }

            Assert.True(LauncherInstallationService.RecoverFromInterruptedUpdate(root).RecoveredCorruptOrMissingExe);
            Assert.Equal(newUpdater, LauncherPackageVerifier.ComputeSha256Hex(updater));
            Assert.True(LauncherInstallationService.CanRollback(root, out var active));
            Assert.Equal(newLauncher, active!.ActiveExecutableSha256);
            Assert.Equal(newUpdater, active.ActiveUpdaterSha256);

            using (new FileStream(launcher, FileMode.Open, FileAccess.Read, FileShare.Read))
            {
                Assert.False(LauncherInstallationService.RollbackToPrevious(root, 1, 0).Success);
                Assert.True(LauncherInstallationService.HasPendingReleasePair(root));
                Assert.Equal(oldUpdater, LauncherPackageVerifier.ComputeSha256Hex(updater));
                Assert.Equal(newLauncher, LauncherPackageVerifier.ComputeSha256Hex(launcher));
            }

            Assert.True(LauncherInstallationService.RecoverFromInterruptedUpdate(root).RecoveredCorruptOrMissingExe);
            Assert.Equal(oldLauncher, LauncherPackageVerifier.ComputeSha256Hex(launcher));
            Assert.Equal(oldUpdater, LauncherPackageVerifier.ComputeSha256Hex(updater));
            Assert.Equal("original-settings", File.ReadAllText(settings));
            Assert.Equal("original-profile", File.ReadAllText(profile));
        }
        finally
        {
            fixture.Delete(recursive: true);
        }
    }
}
