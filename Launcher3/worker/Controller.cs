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
        return parts.Length == count && parts.All(p => int.TryParse(p, out int n) && n >= min && n <= max && p == n.ToString());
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

    internal static FfxiGamepadConfig Resolve(LauncherSettings s, string old, FfxiGamepadConfig? imported = null)
    {
        if (s.PendingController is { } pending)
        {
            Validate(pending);
            return new(pending.Mode, pending.Buttons, pending.Extended, pending.Guid, "Saved for next Play");
        }
        var sections = SettingsImportService.ParseIni(old);
        var named = SettingsImportService.ParseVanaCoreIniGamepadConfig(old);
        var registry = sections.GetValueOrDefault("ffxi.registry");
        string? Read(string key) => registry?.GetValueOrDefault(key) is { } v && v != "-1" ? v : null;
        var numbered = new FfxiGamepadConfig(Read("padmode000"), Read("padsin000"), Read("padexsin000"), Read("padguid000"), "");
        if (named != null || numbered.HasAny)
        {
            var first = sections.GetValueOrDefault("ffxi")?.GetValueOrDefault("registry.override") == "1";
            var account = named == null ? numbered : first ? Merge(numbered, named) : Merge(named, numbered);
            return account with { Source = "VanaCore account" };
        }
        var saved = Clean(new(s.PadMode, s.PadSin, s.PadExSin, s.PadGuid, "Launcher profile"));
        imported ??= new SettingsImportService().ReadBestExistingGamepadConfig(s, includeSaved: false);
        return Merge(Clean(imported), saved);
    }

    internal static object Preview(string profile, LauncherSettings s)
    {
        var path = NativeSync.Safe(profile, ModernClientConfigGenerator.GetAccountIniFileName(s.Username));
        var old = File.Exists(path) ? File.ReadAllText(path) : "";
        var imported = Clean(new SettingsImportService().ReadBestExistingGamepadConfig(s, includeSaved: false));
        var pad = Clean(Resolve(s, old, imported));
        var input = SettingsImportService.ParseIni(old).GetValueOrDefault("input");
        var disabled = s.PendingController?.DisableDetection ?? (s.GamepadDisableEnumeration ||
            input?.GetValueOrDefault("gamepad.disable") == "1" || input?.GetValueOrDefault("gamepad.disableenumeration") == "1");
        return new { layout = Display(pad, disabled), source = pad.HasAny ? pad.Source : "VanaCore defaults",
            defaults = Defaults, importSource = imported.Source,
            detected = imported.HasAny ? Display(Merge(imported, pad), false) : null };
    }
}
