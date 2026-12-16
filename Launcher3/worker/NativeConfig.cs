using SoulspireLauncher.Models;
using SoulspireLauncher.Services;
using System.Text;

namespace Launcher3;

internal static class NativeConfig
{
    // Keep custom sections and unknown game options when refreshing launcher-owned values.
    internal static string Write(string profile, LauncherSettings settings, string host, string? pol)
    {
        var name = ModernClientConfigGenerator.GetAccountIniFileName(settings.Username);
        var ini = NativeSync.Safe(profile, name);
        var boot = NativeSync.Safe(profile, "scripts/boot.txt");
        var old = File.Exists(ini) ? File.ReadAllText(ini) : "";
        var script = File.Exists(boot) ? File.ReadAllText(boot) : "";
        var scratch = Directory.CreateTempSubdirectory("Soulspire-Config-");
        try
        {
            if (old.Length > 0) File.WriteAllText(Path.Combine(scratch.FullName, name), old);
            new ModernClientConfigGenerator().WriteAllConfigs(scratch.FullName, settings, ClientEngineMode.ModernNative, host, pol, settings.FfxiPath);
            var generated = File.ReadAllText(Path.Combine(scratch.FullName, name));
            var sections = SettingsImportService.ParseIni(generated);
            var extra = SettingsImportService.ParseIni(old);
            foreach (var (section, pairs) in extra)
            {
                if (section.ToLowerInvariant() is "pivot.order" or "server" or "addons" or "login") continue;
                if (!sections.TryGetValue(section, out var values)) sections[section] = values = new(StringComparer.OrdinalIgnoreCase);
                foreach (var (key, value) in pairs)
                {
                    if (key.ToLowerInvariant() is "password" or "bootloader" or "retail" or "gamepad.disableenumeration") continue;
                    values.TryAdd(key, value);
                }
            }
            var merged = new StringBuilder();
            foreach (var (section, pairs) in sections)
            {
                merged.AppendLine($"[{section}]");
                foreach (var (key, value) in pairs) merged.AppendLine($"{key}={value}");
                merged.AppendLine();
            }
            var commands = File.ReadAllText(Path.Combine(scratch.FullName, "scripts", "boot.txt")) +
                VanaStoreBundle.RetainedLoads(profile, script.Split('\n').Select(l => l.TrimEnd('\r')));
            Replace(ini, merged.ToString());
            Replace(boot, commands);
            return name;
        }
        finally { scratch.Delete(true); }
    }

    static void Replace(string target, string text)
    {
        if (File.Exists(target) && File.ReadAllText(target) == text) return;
        Directory.CreateDirectory(Path.GetDirectoryName(target)!);
        var temp = target + Guid.NewGuid().ToString("N");
        File.WriteAllText(temp, text);
        if (File.Exists(target)) File.Replace(temp, target, File.Exists(target + ".pre3") ? null : target + ".pre3");
        else File.Move(temp, target);
    }
}
