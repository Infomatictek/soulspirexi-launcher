using System.IO;
using System.Security.Cryptography;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;
using Xunit;

namespace SoulspireLauncher.Tests;

public class VanaStoreTests
{
    [Fact]
    public void StoreRequiresTestingAndMatchingPolicy()
    {
        var path = Path.Combine(AppContext.BaseDirectory, "../../../../channels/testing/payload/addons/vanacore/vanastore/soulspire.lua");
        var policy = new ManifestFileEntry { Category = "addon", TargetPath = "vanacore/vanastore/soulspire.lua",
            Sha256 = Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(path))).ToLowerInvariant() };
        var m = new LauncherManifest();
        m.Files.Add(policy);
        var settings = new LauncherSettings { UpdateChannel = UpdateChannel.Stable };
        Assert.Single(ManifestUpdateService.EnumerateActiveFiles(m,settings));
        settings.UpdateChannel = UpdateChannel.Testing;
        var pins = ManifestUpdateService.EnumerateActiveFiles(m,settings).Skip(1).ToList();
        Assert.Equal(18,pins.Count);
        Assert.All(pins, p => {
            Assert.StartsWith("https://raw.githubusercontent.com/CatsAndBoats/cexi-addons/7df93c65f4a009997af356cc4f775927de2a355d/addons/vanacore/vanastore/",p.DownloadUrl);
            Assert.DoesNotContain("updater.lua",p.TargetPath);
            Assert.Equal(64,p.Sha256.Length);
        });
        policy.Sha256 = new string('0',64);
        Assert.Single(ManifestUpdateService.EnumerateActiveFiles(m,settings));
    }
}
