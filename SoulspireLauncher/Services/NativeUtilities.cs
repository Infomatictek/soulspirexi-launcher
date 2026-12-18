using System.IO;

namespace SoulspireLauncher.Services;

// The launcher owns these files. Players own the switches in /vana > Addons.
internal static class NativeUtilities
{
    static readonly string[] Names =
    [
        "soulspire_check", "soulspire_guide", "soulspire_status", "soulspire_meter", "soulspire_loadouts", "soulspire_levels"
    ];

    internal static IEnumerable<string> Paths =>
        Names.SelectMany(name => new[] { $"vanacore/{name}/{name}.lua", $"vanacore/{name}/README.md" })
            .Append("vanacore/soulspire_loadouts/armor.json");

    internal static bool IsInstalled(string addons, string name) =>
        Names.Contains(name, StringComparer.OrdinalIgnoreCase) &&
        File.Exists(Path.Combine(addons, name, name + ".lua"));
}
