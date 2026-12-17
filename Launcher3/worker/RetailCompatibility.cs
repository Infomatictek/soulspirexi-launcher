using System.Reflection.PortableExecutable;
using System.Text.Json;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;

namespace Launcher3;

// Entries are covered by ReleaseApproval.RequireManifest's byte-exact signature binding.
// Never trust the local install state, a retail timestamp or a version response as authorization.
internal sealed record RetailCompatibility(int Schema, string Region, string Version, string Adapter,
    string PackageSha256, string RegistryHash, string IdentityHash, string Sha256, long Size,
    uint Timestamp, uint ImageSize, RetailPins Pins, Dictionary<string,string> Resources)
{
    internal const string Hold = "Awaiting compatibility update";
    internal const string UpdateRequired = "Update FFXI through FFXI setup before playing.";
    internal static RetailCompatibility Select(LauncherManifest manifest, string region, string? version, bool forPlay = false)
    {
        var entries = manifest.RetailCompatibility;
        if (entries is not { ValueKind: JsonValueKind.Array })
            throw new IOException(Hold);
        var rows = entries.Value.Deserialize<RetailCompatibility[]>(new JsonSerializerOptions(JsonSerializerDefaults.Web))!;
        // A region has one approved gameplay target. Backups are recovery inputs only.
        var matches = rows.Where(row => row?.Region == region).ToArray();
        if (matches.Length != 1) throw new IOException(Hold);
        var p = matches[0];
        if (!RetailVersions.Valid(p.Version ?? "", false) || p.Schema != 1 || string.IsNullOrWhiteSpace(p.Adapter) ||
            !LauncherPackageVerifier.IsValidSha256Hex(p.PackageSha256) ||
            !p.PackageSha256.Equals(manifest.ModernClient?.Native?.PackageSha256, StringComparison.OrdinalIgnoreCase) ||
            string.IsNullOrEmpty(p.RegistryHash) || p.RegistryHash != manifest.Registry?.Hash ||
            string.IsNullOrEmpty(p.IdentityHash) || p.IdentityHash != p.RegistryHash ||
            p.Pins?.Files == null || !LauncherPackageVerifier.IsValidSha256Hex(p.Pins.Hash) ||
            !LauncherPackageVerifier.IsValidSha256Hex(p.Sha256) || p.Pins.Files.GetValueOrDefault("FFXiMain.dll") != p.Sha256 ||
            p.Resources == null || !new[]{"FTABLE.DAT","VTABLE.DAT","ROM/118/111.DAT"}.All(p.Resources.ContainsKey))
            throw new IOException(Hold);
        if (p.Version != version)
            throw new IOException(forPlay && version != null && RetailPatcher.Newer(p.Version!,version,false)
                ? UpdateRequired : Hold);
        return p;
    }

    internal void Verify(string root)
    {
        if (RetailVersions.Installed(Region,root,false) != Version) throw new IOException(Hold);
        string PathOf(string name)
        {
            RetailCatalog.Validate(name);
            return NativeSync.Safe(root, name);
        }
        var path = PathOf("FFXiMain.dll");
        if (new FileInfo(path).Length != Size || RetailTransaction.Hash(path) != Sha256 ||
            RetailTransaction.Hash(PathOf("patch.cfg")) != Pins.Hash)
            throw new IOException("Verifying game files failed. Repair the installation in PlayOnline.");
        using var stream = File.OpenRead(path);
        using var pe = new PEReader(stream);
        if (pe.PEHeaders.CoffHeader.Machine != Machine.I386 ||
            unchecked((uint)pe.PEHeaders.CoffHeader.TimeDateStamp) != Timestamp ||
            pe.PEHeaders.PEHeader?.SizeOfImage != ImageSize)
            throw new IOException(Hold);
        foreach (var (name, digest) in Pins.Files)
        {
            var file = PathOf(name);
            if (!File.Exists(file) || RetailTransaction.Hash(file) != digest)
                throw new IOException("Repair the installation in PlayOnline.");
        }
        foreach (var (name, digest) in Resources)
            if (RetailTransaction.Hash(PathOf(name)) != digest)
                throw new IOException("Repair the installation in PlayOnline.");
    }

    internal void VerifyIdentity(string profile)
    {
        var path = NativeSync.Safe(profile,"addons/vanacore/soulspire_core/data/soul-identities.json");
        using var doc = JsonDocument.Parse(File.ReadAllBytes(path));
        var root = doc.RootElement;
        if (root.GetProperty("registryHash").GetString() != IdentityHash ||
            root.GetProperty("souls").GetArrayLength() != 66)
            throw new IOException("Repairing installation failed. Run Sync / Repair.");
    }
}
