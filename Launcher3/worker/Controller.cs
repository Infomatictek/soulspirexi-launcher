using System.Globalization;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;

namespace Launcher3;

internal static class Controller
{
    // VanaCore registry_stand_in.h defaults. A missing extended map is valid.
    internal static readonly ControllerLayout Defaults = new("1,0,0,0,1,1",
        "8,9,13,12,10,0,1,3,2,15,-1,-1,14,-33,-33,32,32,-36,-36,35,35,6,7,5,4,11,-1,-1,-1,-1,-1,-1", null, null, false);

    static bool ValidList(string? raw, int count, int min, int max)
    {
        if (raw is null || raw.Length > 256 || raw.Any(char.IsControl)) return false;
        var parts = raw.Split(',', StringSplitOptions.TrimEntries);
        return parts.Length == count && parts.All(p => int.TryParse(p, NumberStyles.AllowLeadingSign,
            CultureInfo.InvariantCulture, out int n) && n >= min && n <= max && p == n.ToString(CultureInfo.InvariantCulture));
    }

    static bool ValidGuid(string? value) => value is { Length: 36 or 38 } &&
        (Guid.TryParseExact(value, "B", out _) || Guid.TryParseExact(value, "D", out _));

    internal static ControllerLayout Validate(ControllerLayout pad)
    {
        if (!ValidList(pad.Mode, 6, 0, 1) || !ValidList(pad.Buttons, 32, -128, 127) ||
            (pad.Extended != null && !ValidList(pad.Extended, 32, -128, 127)) ||
            (pad.Guid != null && !ValidGuid(pad.Guid)))
            throw new InvalidDataException("Invalid controller layout. Import again or restore defaults.");
        return pad;
    }

    static FfxiGamepadConfig Clean(FfxiGamepadConfig pad) => new(
        ValidList(pad.PadMode, 6, 0, 1) ? pad.PadMode : null,
        ValidList(pad.PadSin, 32, -128, 127) ? pad.PadSin : null,
        ValidList(pad.PadExSin, 32, -128, 127) ? pad.PadExSin : null,
        ValidGuid(pad.PadGuid) ? pad.PadGuid : null, pad.Source);

    static FfxiGamepadConfig Merge(FfxiGamepadConfig pad, FfxiGamepadConfig fallback) => new(
        pad.PadMode ?? fallback.PadMode, pad.PadSin ?? fallback.PadSin,
        pad.PadExSin ?? fallback.PadExSin, pad.PadGuid ?? fallback.PadGuid,
        pad.HasAny ? pad.Source : fallback.Source);

    static ControllerLayout Display(FfxiGamepadConfig pad, bool disabled) => new(
        pad.PadMode ?? Defaults.Mode, pad.PadSin ?? Defaults.Buttons, pad.PadExSin, pad.PadGuid, disabled);

    // Match vana/data.lua gp.profile and the startup selection of [ffxi] gamepad.guid.
    internal static string DevicePrefix(string? guid) =>
        string.IsNullOrWhiteSpace(guid) || guid == Guid.Empty.ToString("B") ? "auto." : guid + ".";

    internal static FfxiGamepadConfig Resolve(LauncherSettings s, string old, FfxiGamepadConfig? imported = null, bool forWrite = false)
    {
        if (s.PendingController is { } pending)
        {
            Validate(pending);
            return new(pending.Mode, pending.Buttons, pending.Extended, pending.Guid, "Saved for next Play");
        }
        var sections = SettingsImportService.ParseIni(old);
        var named = SettingsImportService.ParseVanaCoreIniGamepadConfig(old);
        var registry = sections.GetValueOrDefault("ffxi.registry");
        static string? Read(Dictionary<string, string>? section, string key) =>
            section?.GetValueOrDefault(key) is { Length: > 0 } v && v != "-1" ? v : null;
        var numbered = new FfxiGamepadConfig(Read(registry, "padmode000"), Read(registry, "padsin000"),
            Read(registry, "padexsin000"), Read(registry, "padguid000"), "VanaCore account");
        var devices = sections.GetValueOrDefault("gamepads");
        var prefix = DevicePrefix(named?.PadGuid);
        var device = new FfxiGamepadConfig(Read(devices, prefix + "mode"), Read(devices, prefix + "buttons"),
            Read(devices, prefix + "buttons_ex"), null, "VanaCore controller profile");
        if (named != null || numbered.HasAny || device.HasAny)
        {
            // Only preview combines layers. Never bake a live override into the base layout.
            if (forWrite) return named ?? new(null, null, null, null, "VanaCore account");
            var first = sections.GetValueOrDefault("ffxi")?.GetValueOrDefault("registry.override") == "1";
            var account = named == null ? numbered : first ? Merge(numbered, named) : Merge(named, numbered);
            return Merge(device, account with { Source = "VanaCore account" });
        }
        var saved = Clean(new(s.PadMode, s.PadSin, s.PadExSin, s.PadGuid, "Launcher profile"));
        imported ??= new SettingsImportService().ReadBestExistingGamepadConfig(s, includeSaved: false);
        return Merge(Clean(imported), saved);
    }

    internal sealed record PreviewResult(ControllerLayout Layout, string Source, ControllerLayout Defaults,
        string ImportSource, ControllerLayout? Detected);

    internal static PreviewResult Preview(string profile, LauncherSettings s, FfxiGamepadConfig? external = null)
    {
        var path = NativeSync.Safe(profile, ModernClientConfigGenerator.GetAccountIniFileName(s.Username));
        var old = File.Exists(path) ? File.ReadAllText(path) : "";
        var imported = Clean(external ?? new SettingsImportService().ReadBestExistingGamepadConfig(s, includeSaved: false));
        var pad = Clean(Resolve(s, old, imported));
        var input = SettingsImportService.ParseIni(old).GetValueOrDefault("input");
        var disabled = s.PendingController?.DisableDetection ?? ((old.Length == 0 && s.GamepadDisableEnumeration) ||
            input?.GetValueOrDefault("gamepad.disable") == "1" || input?.GetValueOrDefault("gamepad.disableenumeration") == "1");
        return new(Display(pad, disabled), pad.HasAny ? pad.Source : "VanaCore defaults",
            Defaults, imported.Source, imported.HasAny ? Display(imported, false) : null);
    }
}
