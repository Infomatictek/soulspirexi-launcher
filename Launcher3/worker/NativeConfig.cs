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
            var pending = settings.PendingController;
            var pad = Controller.Resolve(settings, old, forWrite: true);
            new ModernClientConfigGenerator().WriteAllConfigs(scratch.FullName, settings, ClientEngineMode.ModernNative,
                host, pol, settings.FfxiPath, pad);
            var generated = File.ReadAllText(Path.Combine(scratch.FullName, name));
            var sections = SettingsImportService.ParseIni(generated);
            // The shared 2.x generator fills missing fields from legacy settings.
            // Keep only values selected by this account's controller resolver.
            if (pad.PadMode == null) sections["ffxi"].Remove("gamepad.mode");
            if (pad.PadSin == null) sections["ffxi"].Remove("gamepad.buttons");
            if (pad.PadGuid == null) sections["ffxi"].Remove("gamepad.guid");
            if (pad.PadExSin == null) sections["ffxi"].Remove("gamepad.buttons_ex");
            // Detection belongs to the account INI once it exists. The 2.x flag only seeds a new account.
            if (sections.TryGetValue("input", out var input)) input.Remove("gamepad.disableenumeration");
            if (pending?.DisableDetection ?? (old.Length == 0 && settings.GamepadDisableEnumeration))
            {
                if (input == null) sections["input"] = input = new(StringComparer.OrdinalIgnoreCase);
                input["gamepad.disableenumeration"] = "1";
            }
            var extra = SettingsImportService.ParseIni(old);
            if (pending != null && extra.TryGetValue("gamepads", out var devices))
            {
                var prefix = Controller.DevicePrefix(pending.Guid);
                foreach (var field in new[] { "mode", "buttons", "buttons_ex" }) devices.Remove(prefix + field);
            }
            foreach (var (section, pairs) in extra)
            {
                if (section.ToLowerInvariant() is "pivot.order" or "server" or "addons" or "login") continue;
                if (!sections.TryGetValue(section, out var values)) sections[section] = values = new(StringComparer.OrdinalIgnoreCase);
                foreach (var (key, value) in pairs)
                {
                    if (key.ToLowerInvariant() is "password" or "bootloader" or "retail") continue;
                    if (pending != null)
                    {
                        var k = key.ToLowerInvariant();
                        if (section.Equals("input", StringComparison.OrdinalIgnoreCase) && k is "gamepad.disable" or "gamepad.disableenumeration") continue;
                        if (section.Equals("ffxi", StringComparison.OrdinalIgnoreCase) && k is "gamepad.guid" or "gamepad.buttons_ex") continue;
                        if (section.Equals("ffxi.registry", StringComparison.OrdinalIgnoreCase) &&
                            k is "padmode000" or "padsin000" or "padexsin000" or "padguid000") continue;
                    }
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
            var commands = File.ReadAllText(Path.Combine(scratch.FullName, ModernClientConfigGenerator.BootScriptRelativePath)) +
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
