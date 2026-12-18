using System.Text.Json;
using Launcher3;
using SoulspireLauncher.Services;
using SoulspireLauncher.Models;

// Testing launcher qualification only. No gameplay certification or publishing authority.
internal static class TestingProfileChecks
{
    internal static void Run(string manifestPath, string? region = null, string? game = null)
    {
        var feed = JsonSerializer.Deserialize<LauncherManifest>(File.ReadAllBytes(manifestPath));
        if (feed?.Channel != "testing" || feed.RetailCompatibility is not { ValueKind: JsonValueKind.Array } rows
            || rows.GetArrayLength() != 3)
            throw new InvalidDataException("Expected one Testing target per region.");

        if (!ManifestUpdateService.ValidateManifestForChannel(feed, UpdateChannel.Testing, out var reason))
            throw new InvalidDataException(reason);
        if (game != null && !Directory.Exists(game)) throw new DirectoryNotFoundException(game);
        string[] regions = ["US", "EU", "JP"];
        if (region != null && !regions.Contains(region)) throw new InvalidDataException("Unknown region.");
        foreach (var market in regions)
        {
            var version = rows.EnumerateArray().Single(r => r.GetProperty("region").GetString() == market)
                .GetProperty("version").GetString();
            var target = RetailCompatibility.Select(feed, market, version, forPlay: true);
            var pins = RetailPins.Find(market, false, target.Version);
            if (pins == null || pins.Hash != target.Pins.Hash || pins.Files.Count != target.Pins.Files.Count ||
                pins.Files.Any(p => target.Pins.Files.GetValueOrDefault(p.Key) != p.Value) ||
                target.Size <= 0 || target.Timestamp == 0 || target.ImageSize == 0 ||
                target.Resources.Values.Any(hash => hash is not { Length: 64 } || !hash.All(char.IsAsciiHexDigitUpper)))
                throw new InvalidDataException($"Invalid {market} Testing profile.");
            foreach (var key in target.Resources.Keys) RetailCatalog.Validate(key);
            RetailPatcher.UpdateTarget(feed, market, new("", version, "fresh"));
            RetailPatcher.UpdateTarget(feed, market, new(version, version, "current"));
            if (region == market)
            {
                target.Verify(Path.GetFullPath(game!));
                var cfg = File.ReadAllBytes(Path.Combine(game!, "patch.cfg"));
                foreach (var other in regions)
                {
                    var row = rows.EnumerateArray().Single(r => r.GetProperty("region").GetString() == other);
                    var peer = RetailCompatibility.Select(feed, other, row.GetProperty("version").GetString());
                    if (peer.Pins.Hash != target.Pins.Hash) continue;
                    var files = RetailCatalog.Parse(cfg, other).ToDictionary(e => e.Name, StringComparer.OrdinalIgnoreCase);
                    foreach (var (key, hash) in peer.Resources)
                    {
                        if (!target.Resources.TryGetValue(key, out var measured) || hash != measured ||
                            !files.TryGetValue(key, out var entry) || !entry.Matches(File.ReadAllBytes(Path.Combine(game!, key))))
                            throw new InvalidDataException($"Unverified {other} resource {key}");
                    }
                }
            }
            Console.WriteLine($"{market} {version} {target.Adapter} profile passed, installed files checked={region == market}");
        }
    }
}
