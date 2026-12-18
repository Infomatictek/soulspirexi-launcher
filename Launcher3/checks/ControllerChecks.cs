using Launcher3;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;

internal static class ControllerChecks
{
    internal static void Run(string root)
    {
        static void Require(bool ok, string message)
        {
            if (!ok) throw new InvalidDataException(message);
        }
        var profile = Path.Combine(root, "pad");
        Directory.CreateDirectory(profile);
        var s = new LauncherSettings { Username = "test", PadMode = "0,0,0,0,0,0" };
        var defaults = Controller.Defaults;
        var map = defaults.Buttons.Replace("8,9,13", "4,5,11");
        const string guid = "{11111111-2222-3333-4444-555555555555}";
        var external = new FfxiGamepadConfig("1,1,0,0,0,0", map, defaults.Buttons, guid, "FFXI");
        Require(Controller.Resolve(s, "", external) == external, "Fresh account should inherit FFXI");
        Require(Controller.Resolve(s, "", external with { PadMode = "-1", PadSin = "1,2" }) is
            { PadMode: "0,0,0,0,0,0", PadSin: null }, "Malformed import or passthrough");
        var path = Path.Combine(profile, ModernClientConfigGenerator.GetAccountIniFileName(s.Username));
        var old = $"""
            [ffxi]
            gamepad.mode=0,0,0,0,0,1
            gamepad.guid={guid}
            gamepad.buttons_ex={map}
            registry.override=1
            [ffxi.registry]
            padmode000=0,0,0,0,0,0
            0011=42
            [input]
            gamepad.disable=1
            gamepad.disableenumeration=1
            gamepad.searchinterval=300
            """;
        File.WriteAllText(path, old);
        Require(Controller.Resolve(s, old, external).PadMode == "0,0,0,0,0,0", "Registry override priority");
        s.PendingController = defaults with { Buttons = map };
        var store = new SettingsService(root, Path.Combine(root, "pad-settings"));
        store.Save(s, null);
        Require(store.Load().PendingController == s.PendingController, "Controller profile roundtrip");
        NativeConfig.Write(profile, s, "localhost", null);
        var saved = File.ReadAllText(path);
        Require(saved.Contains("gamepad.mode=" + defaults.Mode) && saved.Contains("gamepad.buttons=" + map) &&
            !saved.Contains("gamepad.disable") && !saved.Contains("padmode000") && !saved.Contains("gamepad.guid") &&
            !saved.Contains("gamepad.buttons_ex") && saved.Contains("0011=42") && saved.Contains("gamepad.searchinterval=300"),
            "Explicit controller edits should replace stale bindings only");
        s.PendingController = null;
        File.WriteAllText(path, saved.Replace("gamepad.mode=" + defaults.Mode, "gamepad.mode=1,1,1,1,1,0"));
        NativeConfig.Write(profile, s, "localhost", null);
        Require(File.ReadAllText(path).Contains("gamepad.mode=1,1,1,1,1,0"), "Lost in-game changes");
        foreach (var bad in new[] { defaults with { Mode = "1,0,0,0,1,2" }, defaults with { Buttons = "0,1" },
            defaults with { Guid = guid + "\n[server]" }, defaults with { Extended = defaults.Buttons + ",9" } })
        {
            try { Controller.Validate(bad); }
            catch (InvalidDataException) { continue; }
            throw new Exception("Invalid controller layout accepted");
        }
        Console.WriteLine("Controller checks passed.");
    }
}
