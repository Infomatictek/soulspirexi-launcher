using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using SoulspireLauncher.Models;

namespace SoulspireLauncher.Services;

// Carver's VanaStore 0.4.3. Upstream files go directly to the client, never our mirror.
internal static class VanaStoreBundle
{
    const string Root = "https://raw.githubusercontent.com/CatsAndBoats/cexi-addons/7df93c65f4a009997af356cc4f775927de2a355d/addons/vanacore/vanastore/";
    const string Folder = "vanacore/vanastore/";
    const string Policy = "25d67a85c8cf93d5fa40a232cd1bde101471e71792939baffeba05cfc5de4975";
    static readonly (string Name, long Size, string Hash)[] Pins =
    {
        ("catalog.lua", 38100, "9b2a6688693ef5c427593e8614849e93b22d95385a2455c59254e87b744fb178"),
        ("downloads.lua", 14510, "da2d963fb14d90ef255ad1149c541745b314d60f2d5d46120e1ee28ee556c3de"),
        ("fonts/Inter-Bold.ttf", 420428, "288316099b1e0a47a4716d159098005eef7c0066921f34e3200393dbdb01947f"),
        ("fonts/Inter-Regular.ttf", 411640, "40d692fce188e4471e2b3cba937be967878f631ad3ebbbdcd587687c7ebe0c82"),
        ("fonts/Inter-SemiBold.ttf", 419744, "78a843fade9d4612a5567302fb595b56976eb5fcebf4fea5a5912d638bafcde3"),
        ("fonts/JetBrainsMono-Medium.ttf", 270316, "d16e6dc99672734698d629705f617c79f6eb6040f5113efe3a145204dc988109"),
        ("fonts/JetBrainsMono-Regular.ttf", 270224, "e6fd0d7e91550b3ed2b735d4312474362c4716edc4fc0577a0f61ed782d5aed1"),
        ("fonts/LICENSE-Inter.txt", 4380, "262481e844521b326f5ecd053e59b98c8b2da78c8ee1bdbb6e8174305e54935a"),
        ("fonts/LICENSE-JetBrainsMono.txt", 4399, "a76abf002c49097d146e86740a3105a5d00450b1592e820a1109a8c5680cd697"),
        ("fonts/LICENSE-PressStart2P.txt", 4413, "705960c3281a5765ecc0b59bd4ed7ca59eed165748076bc2fc3e8fdbfeb944b0"),
        ("fonts/PressStart2P-Regular.ttf", 118204, "034c77f1f05ec89421e4a63f0e3a4ca1ecf852cc6d2bf611f126f275728e017d"),
        ("install.lua", 21325, "9b9ab4b13a1b289e7b8f22e7af21641cfd3c451dfba584ae6cc10fc2dd6e0e5a"),
        ("look.lua", 28699, "720fbdb75db08a5e183176b03691966421c098617290995974746cb7bde1a1cd"),
        ("pad.lua", 26796, "f7d36a49eea6868f8a22493f3de27a712f719d459b5aad743ab7f2ef604035ae"),
        ("sha256.lua", 4236, "e07f344818125c0e6ad73927ad922881631017c320a5f10e90ed1e69aa563dd0"),
        ("ui.lua", 43687, "ab706f769be13f86ffea0937118a2ebaefbf80548088e5c05b7c61734eee8ad3"),
        ("vanastore.lua", 30073, "860d47fe51409402f85175a5d70dd71387c68e6e421871ff2ccbb249ddcd0b23"),
        ("views.lua", 68165, "74f034c26ba1b3fde838232c386385f4055e2e6dde76fac8a496e158e1ddc323"),
    };

    public static bool IsPolicy(ManifestFileEntry entry) =>
        entry.Category == "addon" && entry.TargetPath == Folder + "soulspire.lua" && entry.Sha256 == Policy;

    public static bool IsPinnedUrl(string url) => Pins.Any(p => url.Split('?')[0] == Root + p.Name);

    public static IEnumerable<ManifestFileEntry> Files() => Pins.Select(p => new ManifestFileEntry
    {
        Category = "addon", TargetPath = Folder + p.Name, SourcePath = "addons/" + Folder + p.Name,
        Size = p.Size, Sha256 = p.Hash, DownloadUrl = Root + p.Name
    });

    // Apply only to the exact byte sequences above. Keep upstream modules and fonts intact elsewhere.
    static byte[] Integrate(string file, byte[] bytes)
    {
        if (file is not ("install.lua" or "catalog.lua" or "views.lua" or "vanastore.lua")) return bytes;
        var lines = Encoding.UTF8.GetString(bytes).Split('\n');
        void Before(int n, string guard) => lines[n-1] = guard + "\n" + lines[n-1];
        void Replace(int first, int last, string value)
        {
            Array.Fill(lines, "", first-1, last-first+1);
            lines[first-1] = value;
        }
        switch (file)
        {
            case "catalog.lua":
                Before(128, "if framework ~= 'vanacore' or plain then return false end");
                Before(220, "if framework ~= 'vanacore' or not SX.allowed(name) or not SX.allowed(slug) then return nil end");
                Before(449, "D.BUNDLED = {}"); // launcher-managed default addons have no switches
                break;
            case "views.lua":
                Replace(425,425,"for _, f in ipairs({{'vanacore','VanaCore'}}) do");
                break;
            case "install.lua":
                Replace(72,78,"return false"); // no adoption
                Before(105,"if not SX.allowed(name) then return end");
                Before(143,"if not SX.native(a) then return end");
                Before(158,"if not SX.allowed(b.name) then return end");
                Before(238,"if not SX.native(a) or job.adopt then return refuse(job,'Protected addon') end");
                Before(309,"if info.plugin or not SX.allowed(name) then tidy(path) return refuse(job,'Unsupported package') end");
                Before(375,"if not SX.native(a) or (opts and opts.adopt) then return end");
                break;
            case "vanastore.lua":
                Replace(532,532,"    '/store update: managed by the SoulspireXI launcher',");
                Replace(577,594,"    say('Use Check / Sync Updates in the SoulspireXI launcher.')");
                Replace(607,607,"    D.set_origin('')");
                Replace(617,618,"    C.DL.set_origin('')");
                Replace(622,622,"");
                break;
        }
        return Encoding.UTF8.GetBytes("local SX = require('soulspire')\n" + string.Join('\n', lines));
    }

    public static int Sync(string source, string native)
    {
        var input = Path.Combine(source, "addons", Folder);
        var target = Path.Combine(native, "addons", "vanacore", "vanastore");
        var backup = Path.Combine(native, "backups", "addons", "vanastore-" + Guid.NewGuid().ToString("N"));
        var policy = Path.Combine(input, "soulspire.lua");
        if (!File.Exists(policy))
        {
            if (File.Exists(Path.Combine(target, ".soulspire-store")))
            {
                Directory.CreateDirectory(Path.GetDirectoryName(backup)!);
                Directory.Move(target, backup);
            }
            return 0;
        }
        var files = new Dictionary<string, byte[]>();
        foreach (var item in Files().Append(new ManifestFileEntry {TargetPath=Folder+"soulspire.lua", Sha256=Policy}))
        {
            var name = item.TargetPath[Folder.Length..];
            var raw = File.ReadAllBytes(Path.Combine(input,name));
            if (!Convert.ToHexString(SHA256.HashData(raw)).Equals(item.Sha256,StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("VanaStore integrity check failed for " + name);
            files[name] = Integrate(name, raw);
        }
        files[".soulspire-store"] = Encoding.ASCII.GetBytes(Policy);
        if (files.All(p => File.Exists(Path.Combine(target,p.Key)) &&
            File.ReadAllBytes(Path.Combine(target,p.Key)).SequenceEqual(p.Value))) return 0;
        var temp = Path.Combine(native, ".store-" + Guid.NewGuid().ToString("N"));
        try
        {
            foreach (var (name, bytes) in files)
            {
                var path = Path.Combine(temp,name);
                Directory.CreateDirectory(Path.GetDirectoryName(path)!);
                File.WriteAllBytes(path,bytes);
            }
            if (Directory.Exists(target))
            {
                Directory.CreateDirectory(Path.GetDirectoryName(backup)!);
                Directory.Move(target,backup);
            }
            Directory.CreateDirectory(Path.GetDirectoryName(target)!);
            try { Directory.Move(temp,target); }
            catch
            {
                if (Directory.Exists(backup)) Directory.Move(backup,target);
                throw;
            }
            return files.Count;
        }
        finally { if (Directory.Exists(temp)) Directory.Delete(temp,true); }
    }

    // Only retire auto-load of the two original test packages once Core
    // contains the effect. Leave the files, local edits and other addons alone.
    static bool IsBundledPreview(string addons, string name)
    {
        if (!name.Equals("TorrentPreview", StringComparison.OrdinalIgnoreCase) ||
            !File.Exists(Path.Combine(addons, "soulspire_core", "core", "arcane_torrent.lua")))
            return false;

        try
        {
            using var stream = File.OpenRead(Path.Combine(addons, name, "TorrentPreview.lua"));
            if (stream.Length > 65536) return false;
            var hash = Convert.ToHexString(SHA256.HashData(stream));
            return hash is "26E413B8D9503C32F110AF9D2AE87104797E8B58FFD7A8F10E1EE0D1278D61DF"
                        or "C26C0467C741FBDDA38E91E62DA23BD7609A81B3A62E0255FF3B3001B9369243";
        }
        catch (IOException) { return false; }
        catch (UnauthorizedAccessException) { return false; }
    }

    public static string RetainedLoads(string native, IEnumerable<string> lines)
    {
        var addons = Path.Combine(native,"addons","vanacore");
        var hasStore = File.Exists(Path.Combine(addons,"vanastore",".soulspire-store"));
        var keep = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var line in lines)
        {
            var match = Regex.Match(line, @"^/addon load ([A-Za-z0-9_-][A-Za-z0-9_.-]{0,63}) vanacore$", RegexOptions.IgnoreCase);
            var name = match.Groups[1].Value;
            if (!match.Success) continue;
            if (NativeUtilities.IsInstalled(addons, name))
            {
                keep.Add("/addon load " + name + " vanacore" + Environment.NewLine);
                continue;
            }
            if (!hasStore || name.StartsWith("soulspire",StringComparison.OrdinalIgnoreCase) ||
                name.Contains("..") || name.EndsWith('.') || !File.Exists(Path.Combine(addons,name,".vcaddon.json"))) continue;
            if (IsBundledPreview(addons, name)) continue;
            keep.Add("/addon load " + name + " vanacore" + Environment.NewLine);
        }
        return string.Concat(keep);
    }
}

