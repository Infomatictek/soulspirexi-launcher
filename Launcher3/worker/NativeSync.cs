using System.Diagnostics;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text.Json;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;
using static Launcher3.Worker;

namespace Launcher3;

internal sealed class NativeSync(string profile, LauncherSettings settings, HttpClient http)
{
    const string Core = "addons/vanacore/soulspire_core/";
    const string Store = "addons/vanacore/vanastore/";
    readonly string cache = Path.Combine(profile, ".launcher3");
    readonly Stopwatch clock = Stopwatch.StartNew();
    long received, last;
    int completed, total;

    static Stream Resource(string name)
    {
        var asm = typeof(NativeSync).Assembly;
        return asm.GetManifestResourceStream(asm.GetManifestResourceNames().Single(n => n.EndsWith(name)))!;
    }

    internal static string Safe(string root, string rel)
    {
        var parts = rel.Replace('\\', '/').Split('/');
        if (!Path.IsPathFullyQualified(root) || root.StartsWith(@"\\") ||
            parts.Any(p => p is "" or "." or ".." || p.EndsWith('.') || p.EndsWith(' ') ||
            p.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0))
            throw new InvalidDataException("Unsafe payload path.");
        var path = Path.GetFullPath(Path.Combine(root, rel));
        for (string? p = path; p != null; p = Path.GetDirectoryName(p))
        {
            try
            {
                if ((File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0)
                    throw new InvalidDataException("Refusing linked destination: " + p);
            }
            catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
        }
        return path;
    }

    static string Hash(string file) => LauncherPackageVerifier.ComputeSha256Hex(file);
    static bool Match(string file, string hash) => File.Exists(file) && Hash(file).Equals(hash, StringComparison.OrdinalIgnoreCase);
    void Report(string message, bool force = false)
    {
        var ms = clock.ElapsedMilliseconds;
        if (!force && ms - last < 130) return;
        last = ms;
        Send(new { progress = message, completed, total, received, speed = received * 1000 / Math.Max(ms, 1) });
    }

    async Task<string> Fetch(string url, string sha, long size)
    {
        if (!LauncherPackageVerifier.IsValidSha256Hex(sha) || size < 0) throw new InvalidDataException("Missing payload hash.");
        var file = Safe(cache, "downloads/" + sha.ToLowerInvariant());
        if (Match(file, sha)) return file;
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        for (int attempt = 0; ; attempt++)
        {
            Checkpoint();
            try
            {
                using var response = await http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, Token);
                response.EnsureSuccessStatusCode();
                await using var stream = await response.Content.ReadAsStreamAsync(Token);
                var block = new byte[65536];
                using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                var temp = file + "." + Guid.NewGuid().ToString("N");
                try
                {
                    await using (var output = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 65536, true))
                    {
                        long count = 0;
                        while (true)
                        {
                            Checkpoint();
                            var n = await stream.ReadAsync(block, Token).AsTask().WaitAsync(TimeSpan.FromSeconds(45), Token);
                            if (n == 0) break;
                            if ((count += n) > size) throw new InvalidDataException("Oversized payload.");
                            hash.AppendData(block, 0, n);
                            await output.WriteAsync(block.AsMemory(0, n), Token);
                            received += n;
                            Report($"Downloading {Path.GetFileName(url)} · {count / 1e6:F1} / {size / 1e6:F1} MB");
                        }
                        if (count != size || !Convert.ToHexString(hash.GetHashAndReset()).Equals(sha, StringComparison.OrdinalIgnoreCase))
                            throw new InvalidDataException("SHA-256 or size mismatch: " + Path.GetFileName(url));
                    }
                    File.Move(temp, file, true);
                    return file;
                }
                finally { File.Delete(temp); }
            }
            catch (Exception ex) when (attempt < 2 && ex is IOException or HttpRequestException or TimeoutException)
            { await Task.Delay(500 * (attempt + 1), Token); }
        }
    }

    static IEnumerable<string> Destinations(ManifestFileEntry e)
    {
        var p = e.TargetPath;
        if (ManifestUpdateService.IsProtectedPlayerConfigPath(e.Category, p)) yield break;
        switch (e.Category)
        {
            case "dat": yield return "pivot/soulspirexi/" + p; break;
            case "dat-optional" when e.OverlayFolder == "flintlock-akimbo-compact":
                yield return "pivot/" + e.OverlayFolder + "/" + p; break;
            case "plugin" when p.StartsWith("data/") && p.EndsWith(".json"):
                yield return p;
                if (p == "data/soul-identities.json") yield return Core + p;
                break;
            case "addon":
                if (p is "vanacore/soulspire_core/data/soul-identities.json" or
                    "vanacore/soulspire_core/data/soul-weapon-config.json")
                    yield return p["vanacore/soulspire_core/".Length..];
                if (p.StartsWith("vanacore/soulspire_core/") || p.StartsWith("vanacore/vanastore/") ||
                    NativeUtilities.Paths.Contains(p, StringComparer.Ordinal))
                    yield return "addons/" + p;
                foreach (var (from, to) in new[]{
                    ("soulspire_soul_actions/data/","data/"),
                    ("soulspire_talents/assets/","assets/soulspire_talents/"),
                    ("crystalsocket/assets/","assets/crystalsocket/"),
                    ("soulspire_soulhud/assets/status_icons/","assets/status_icons/")})
                    if (p.StartsWith(from)) yield return Core + to + p[from.Length..];
                break;
        }
    }

    internal static Dictionary<string, ManifestFileEntry> ResolveFiles(IEnumerable<ManifestFileEntry> entries)
    {
        // Legacy data is a fallback only, regardless of manifest order.
        var files = new Dictionary<string, ManifestFileEntry>(StringComparer.OrdinalIgnoreCase);
        foreach (var entry in entries)
        {
            bool native = entry.Category == "addon" && entry.TargetPath.StartsWith("vanacore/soulspire_core/", StringComparison.Ordinal);
            foreach (var dest in Destinations(entry))
            {
                if (native) files[dest] = entry;
                else files.TryAdd(dest, entry);
            }
        }
        return files;
    }

    public string ExecutableHash { get; private set; } = "";
    record Inventory(string Package, Dictionary<string, string> Files);
    Dictionary<string,string> runtimeFiles = new();
    readonly Dictionary<string, string> changes = new(StringComparer.OrdinalIgnoreCase);
    internal async Task<int> Runtime(ManifestModernClientPackage pkg, bool verify)
    {
        using var resource = Resource("runtime.json");
        var inventory = JsonSerializer.Deserialize<Inventory>(resource, new JsonSerializerOptions(JsonSerializerDefaults.Web))!;
        if (!pkg.PackageSha256.Equals(inventory.Package, StringComparison.OrdinalIgnoreCase))
        {
            // New package inventories come only from a verified archive.
            var archiveFile = Safe(cache, "downloads/" + pkg.PackageSha256.ToLowerInvariant());
            if (verify)
            {
                if (!Match(archiveFile, pkg.PackageSha256))
                    throw new IOException("Runtime inventory unavailable. Run Sync / Repair before verifying this update.");
            }
            else
            {
                archiveFile = await Fetch(pkg.PackageUrl, pkg.PackageSha256, pkg.PackageSize);
            }
            using var verified = ZipFile.OpenRead(archiveFile);
            var files = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            long expanded = 0;
            foreach (var entry in verified.Entries)
            {
                if (entry.Name == "") continue;
                if (!entry.FullName.StartsWith("VanaCore/") || (expanded += entry.Length) > 2_000_000_000)
                    throw new InvalidDataException("Unexpected VanaCore package structure.");
                var rel = entry.FullName["VanaCore/".Length..];
                if (rel.Contains('\\')) throw new InvalidDataException("Noncanonical package path.");
                Safe(profile, rel);
                if (!(rel.StartsWith("addons/vanacore/vana/") || rel.StartsWith("addons/vanacore/libs/") ||
                    rel.StartsWith("fonts/") || rel.StartsWith("licenses/") || rel.StartsWith("dlss/") ||
                    (!rel.Contains('/') && Path.GetExtension(rel).ToLowerInvariant() is ".exe" or ".dll" or ".txt" or ".md"))) continue;
                using var input = entry.Open();
                files.Add(rel, Convert.ToHexString(SHA256.HashData(input)));
            }
            if (!files.ContainsKey("VanaCore.exe") || !files.ContainsKey("VanaCore.Core.dll") || !files.ContainsKey("LuaCore.dll"))
                throw new InvalidDataException("Incomplete VanaCore runtime.");
            inventory = new(pkg.PackageSha256, files);
        }
        runtimeFiles = inventory.Files;
        ExecutableHash = inventory.Files["VanaCore.exe"];
        var missing = inventory.Files.Where(p => !Match(Safe(profile, p.Key), p.Value)).ToArray();
        if (verify || missing.Length == 0) return missing.Length;
        var zip = await Fetch(pkg.PackageUrl, pkg.PackageSha256, pkg.PackageSize);
        using var archive = ZipFile.OpenRead(zip);
        foreach (var (name, sha) in missing)
        {
            var file = Safe(cache, "runtime/" + name);
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            var entry = archive.GetEntry("VanaCore/" + name) ?? throw new InvalidDataException("Incomplete VanaCore archive.");
            entry.ExtractToFile(file, true);
            if (!Match(file, sha)) throw new InvalidDataException("Incorrect VanaCore file: " + name);
            changes[name] = file;
        }
        return missing.Length;
    }

    public async Task<string> Apply(LauncherManifest manifest, ManifestModernClientPackage pkg, bool verify)
    {
        Safe(profile, ".launcher3/sync.lock");
        Directory.CreateDirectory(cache);
        using var gate = File.Open(Path.Combine(cache, "sync.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        using var transaction = new RetailTransaction(profile,native:true);
        Report("Verifying VanaCore", true);
        int pending = await Runtime(pkg, verify);
        var files = ResolveFiles(ManifestUpdateService.EnumerateActiveFiles(manifest, settings));
        if (!files.ContainsKey(Core + "soulspire_core.lua") || !files.Values.Any(VanaStoreBundle.IsPolicy))
            throw new InvalidDataException("Missing protected addon or store policy.");
        total = files.Count;
        var source = Safe(cache, "store-source");
        foreach (var (dest, e) in files)
        {
            Checkpoint();
            var isStore = dest.StartsWith(Store);
            var target = Safe(isStore ? source : profile, dest);
            Report($"Checking {completed + 1} of {total}");
            completed++;
            if (Match(target, e.Sha256)) continue;
            var legacy = ManifestUpdateService.ResolveTargetFilePath(settings, e);
            var input = Match(legacy, e.Sha256) ? legacy : null;
            if (input == null && (!verify || isStore))
            {
                if (verify) { pending++; continue; }
                var url = VanaStoreBundle.IsPinnedUrl(e.DownloadUrl ?? "") ? e.DownloadUrl! :
                    manifest.Repo.RawBaseUrl.TrimEnd('/') + "/" + e.SourcePath.TrimStart('/');
                if (new Uri(url).GetLeftPart(UriPartial.Authority) != "https://downloads.soulspirexi.com" && !VanaStoreBundle.IsPinnedUrl(url))
                    throw new InvalidDataException("Untrusted asset.");
                input = await Fetch(url, e.Sha256, e.Size);
            }
            if (isStore && input != null)
            {
                Directory.CreateDirectory(Path.GetDirectoryName(target)!);
                File.Copy(input, target, true);
            }
            else
            {
                pending++;
                if (!verify) changes[dest] = input!;
            }
        }
        if (!verify || !files.Any(p => p.Key.StartsWith(Store) && !Match(Safe(source, p.Key), p.Value.Sha256)))
        {
            var generated = Safe(cache, "generated-" + Guid.NewGuid().ToString("N"));
            try
            {
                VanaStoreBundle.Sync(source, generated);
                foreach (var dest in files.Keys.Where(k => k.StartsWith(Store)).Append(Store + ".soulspire-store"))
                {
                    var file = Safe(generated, dest);
                    if (Match(Safe(profile, dest), Hash(file))) continue;
                    pending++;
                    if (!verify) changes[dest] = file;
                }
                if (!verify)
                {
                    foreach (var (dest, e) in files.Where(p => !p.Key.StartsWith(Store)))
                        if (!Match(changes.GetValueOrDefault(dest) ?? Safe(profile, dest), e.Sha256))
                            throw new InvalidDataException("File changed during verification: " + dest);
                    Checkpoint();
                    Report("Applying verified files", true);
                    if (!ModernClientInstallService.IsUpToDate(profile, pkg))
                    {
                        var state = new InstalledModernClientState {
                            Profile = pkg.Profile, Tag = pkg.Tag, Version = pkg.Version,
                            CommitSha = pkg.CommitSha, PackageSha256 = pkg.PackageSha256
                        };
                        var stagedState = Safe(generated, "state.json");
                        File.WriteAllText(stagedState, JsonSerializer.Serialize(state));
                        changes[ModernClientInstallService.StateFileName] = stagedState;
                    }
                    Commit(transaction, () =>
                    {
                        if (runtimeFiles.Any(p=>!Match(Safe(profile,p.Key),p.Value)) ||
                            files.Any(p=>!p.Key.StartsWith(Store) && !Match(Safe(profile,p.Key),p.Value.Sha256)))
                            throw new IOException("Compatibility update failed verification.");
                    });
                    // Only discard our own duplicate staged files after a successful commit.
                    foreach (var (rel, entry) in files)
                    {
                        if (!LauncherPackageVerifier.IsValidSha256Hex(entry.Sha256)) continue;
                        Discard("downloads/" + entry.Sha256.ToLowerInvariant());
                    }
                    foreach (var path in changes.Keys)
                        if (Path.GetFullPath(changes[path]).Equals(Safe(cache, "runtime/" + path), StringComparison.OrdinalIgnoreCase))
                            Discard("runtime/" + path);
                }
            }
            finally { if (Directory.Exists(generated)) Directory.Delete(generated, true); }
        }
        return verify ? (pending == 0 ? "All managed files verified." : pending == 1 ? "One file needs repair." : $"{pending} files need repair.") :
            $"{changes.Count} {(changes.Count == 1 ? "file" : "files")} updated · {received / 1e6:F2} MB downloaded";
    }

    void Discard(string relative)
    {
        try { File.Delete(Safe(cache, relative)); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    void Commit(RetailTransaction transaction, Action validate)
    {
        if (changes.Count == 0) { validate(); return; }
        long space = changes.Values.Sum(path => new FileInfo(path).Length) + (64L << 20);
        if (new DriveInfo(profile).AvailableFreeSpace < space)
            throw new IOException("Free disk space to apply the compatibility update.");
        Report("Applying compatibility update", true);
        foreach (var (name, source) in changes)
        {
            var stage = transaction.Stage(name);
            var digest = Hash(source);
            File.Copy(source, stage, true);
            if (!Match(stage, digest)) throw new IOException("Compatibility package changed.");
        }
        transaction.Commit(changes.Keys.ToArray(),validate:validate);
    }

    // Same fingerprint as scripts/build_flintlock_models.py. Unchanged installations
    // need neither an interpreter download nor regeneration.
    bool ModelsCurrent()
    {
        var pivot = Safe(profile, "pivot");
        var compact = Safe(pivot, "flintlock-akimbo-compact");
        var dest = Safe(pivot, "flintlock-independent-models");
        if (!new[] { "input.sha256", "flintlock-pairs-v1", "FTABLE.DAT", "VTABLE.DAT", "ROM/448/1.DAT" }.All(p => File.Exists(Safe(dest, p)))) return false;
        using var digest = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        void Add(string s) => digest.AppendData(System.Text.Encoding.UTF8.GetBytes(s));
        Add("Flintlock pair layout v1");
        for (int i = 1; i <= 20; i++)
            foreach (var table in new[] { "FTABLE", "VTABLE" })
            {
                var rel = i == 1 ? table + ".DAT" : $@"ROM{i}\{table}{i}.DAT";
                var path = new[] { Safe(pivot, "soulspirexi"), compact, settings.FfxiPath }.Select(root => Safe(root, rel)).FirstOrDefault(File.Exists);
                if (path != null) { Add(rel); digest.AppendData(File.ReadAllBytes(path)); }
            }
        var files = Directory.EnumerateFiles(Safe(compact, "ROM"), "*.DAT", new EnumerationOptions
        {
            RecurseSubdirectories = true,
            AttributesToSkip = FileAttributes.ReparsePoint
        }).OrderBy(p => p.Split('\\')[^2], StringComparer.OrdinalIgnoreCase).ThenBy(Path.GetFileName, StringComparer.OrdinalIgnoreCase).ToArray();
        if (files.Length != 278) return false;
        foreach (var file in files)
        {
            Add(Path.GetRelativePath(compact, file).Replace('\\', '/'));
            digest.AppendData(File.ReadAllBytes(file));
        }
        return Convert.ToHexString(digest.GetHashAndReset()).Equals(File.ReadAllText(Safe(dest, "input.sha256")).Trim(), StringComparison.OrdinalIgnoreCase);
    }

    public async Task Models()
    {
        Report("Checking native character models", true);
        if (ModelsCurrent()) return;
        Report("Preparing native character models", true);
        // Use the existing game-data builder from this release, isolated from user Python installations.
        var archive = await Fetch("https://www.python.org/ftp/python/3.13.9/python-3.13.9-embed-amd64.zip",
            "91D828C2DA3A029B41699E918674A0CB379C02CF20DAB9C501306885F837402A", 10926675);
        var work = Directory.CreateTempSubdirectory("Soulspire-Models-");
        try
        {
            ZipFile.ExtractToDirectory(archive, work.FullName);
            foreach (var script in new[] { "build_flintlock_models.py", "flintlock_pair.py" })
            {
                using var stream = Resource(script);
                using var dest = File.Create(Path.Combine(work.FullName, script));
                stream.CopyTo(dest);
            }
            var start = new ProcessStartInfo(Path.Combine(work.FullName, "python.exe"))
            {
                WorkingDirectory = work.FullName,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                ArgumentList = { "-I", "build_flintlock_models.py", "--game", settings.FfxiPath, "--sync-profile", profile }
            };
            using var child = Process.Start(start)!;
            child.StandardInput.Close();
            var output = child.StandardOutput.ReadToEndAsync();
            var errors = child.StandardError.ReadToEndAsync();
            await child.WaitForExitAsync();
            await output;
            if (child.ExitCode != 0) throw new InvalidDataException("Native model preparation failed. " + (await errors).Trim().Split('\n').Last());
        }
        finally { work.Delete(true); }
    }
}
