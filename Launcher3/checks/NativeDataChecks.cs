using Launcher3;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;

internal static class NativeDataChecks
{
    internal static void Run(string root)
    {
        const string core = "vanacore/soulspire_core/data/";
        var source = Path.Combine(root, "source");
        var profile = Path.Combine(root, "native");
        foreach (var name in new[] { "soul-identities.json", "soul-weapon-config.json", "soul_actions.tsv", "visibility.tsv" })
        {
            var json = name.EndsWith(".json");
            var native = new ManifestFileEntry { Category = "addon", TargetPath = core + name };
            var legacy = new ManifestFileEntry {
                Category = json ? "plugin" : "addon",
                TargetPath = (json ? "data/" : "soulspire_soul_actions/data/") + name
            };
            foreach (var order in new[] { new[] { native, legacy }, new[] { legacy, native } })
            {
                var files = NativeSync.ResolveFiles(order);
                if (files["addons/" + core + name] != native || (json && files["data/" + name] != native))
                    throw new Exception("Legacy override for " + name);
            }
            foreach (var entry in new[] { legacy, native })
            {
                var file = Path.Combine(source, entry.Category + "s", entry.TargetPath);
                Directory.CreateDirectory(Path.GetDirectoryName(file)!);
                File.WriteAllText(file, entry == native ? "current" : "stale");
            }
        }
        const string icon = "assets/status_icons/640.png";
        foreach (var addon in new[] { "vanacore/soulspire_core", "soulspire_soulhud" })
        {
            var path = Path.Combine(source, "addons", addon, icon);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path, addon.StartsWith("vanacore") ? "current" : "stale");
        }
        foreach (var path in NativeUtilities.Paths)
        {
            var entry = new ManifestFileEntry { Category = "addon", TargetPath = path };
            if (NativeSync.ResolveFiles([entry])["addons/" + path] != entry)
                throw new Exception("Missing native utility " + path);
            var file = Path.Combine(source, "addons", path);
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            File.WriteAllText(file, "current");
        }
        if (NativeSync.ResolveFiles([new() { Category="addon", TargetPath="vanacore/soulspire_meter/extra.lua" }]).Count != 0)
            throw new Exception("Unexpected file in the utility folder");
        var compat = Path.Combine(root, "compat");
        ModernClientInstallService.SyncCompatibilityOverlayFromAshita(source, compat);
        ModernClientInstallService.SyncNativeOverlayFromAshita(source, profile);
        if (File.ReadAllText(Path.Combine(profile, "addons/vanacore/soulspire_core", icon)) != "current")
            throw new Exception("Legacy artwork overwrote native icon");
        foreach (var name in new[] { "soul-identities.json", "soul-weapon-config.json", "soul_actions.tsv", "visibility.tsv" })
            if (File.ReadAllText(Path.Combine(compat, "addons", core, name)) != "current" ||
                File.ReadAllText(Path.Combine(profile, "addons", core, name)) != "current" ||
                (name.EndsWith(".json") && File.ReadAllText(Path.Combine(profile, "data", name)) != "current"))
                throw new Exception("Incorrect overlay for " + name);
        File.Delete(Path.Combine(source, "addons", core, "visibility.tsv"));
        ModernClientInstallService.SyncNativeOverlayFromAshita(source, profile);
        if (File.ReadAllText(Path.Combine(profile, "addons", core, "visibility.tsv")) != "stale")
            throw new Exception("Missing legacy fallback");

        var enabled = new List<string>();
        foreach (var path in NativeUtilities.Paths)
        {
            if (File.ReadAllText(Path.Combine(profile, "addons", path)) != "current")
                throw new Exception("Missing utility in native overlay");
            if (path.EndsWith(".lua")) enabled.Add("/addon load " + Path.GetFileNameWithoutExtension(path) + " vanacore");
        }
        if (enabled.Count != 6) throw new Exception("Expected six optional utilities");
        foreach (var disabled in enabled)
        {
            var chosen = enabled.Where(line => line != disabled).ToArray();
            var retained = VanaStoreBundle.RetainedLoads(profile, chosen.Concat(chosen).Concat(
                ["/addon load soulspire_core vanacore", "/addon load soulspire_other vanacore", "/addon load soulspire_meter ashita"]));
            var lines = retained.Split(Environment.NewLine, StringSplitOptions.RemoveEmptyEntries);
            if (lines.Length != chosen.Length || !chosen.ToHashSet().SetEquals(lines) ||
                VanaStoreBundle.RetainedLoads(profile, lines) != retained)
                throw new Exception("Independent boot selection lost for " + disabled);
        }
        if (VanaStoreBundle.RetainedLoads(profile, []) != "") throw new Exception("Unexpected auto-load");
        File.Delete(Path.Combine(profile, "addons/vanacore/soulspire_meter/soulspire_meter.lua"));
        if (VanaStoreBundle.RetainedLoads(profile, enabled).Contains("soulspire_meter"))
            throw new Exception("Missing utility was retained");

        using var http = new HttpClient();
        var sync = new NativeSync(profile, LauncherSettings.CreateDefault(root), http);
        try
        {
            sync.Runtime(new() { PackageSha256 = new string('A', 64) }, true).GetAwaiter().GetResult();
            throw new Exception("Missing runtime inventory was reported as verified");
        }
        catch (IOException error) when (error.Message.StartsWith("Runtime inventory unavailable")) { }
    }
}
