using System.Globalization;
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
        Require(XInputRuntime.Enabled(defaults) &&
            !XInputRuntime.Enabled(defaults with { Mode = "" }) &&
            !XInputRuntime.Enabled(defaults with { Mode = "1,1" }) &&
            !XInputRuntime.Enabled(defaults with { DisableDetection = true }) &&
            !XInputRuntime.Enabled(defaults with { Mode = "0,0,0,0,1,1" }) &&
            !XInputRuntime.Enabled(defaults with { Mode = "1,0,0,1,1,0" }), "Runtime prompt scope");
        var missing = Path.Combine(root, "missing-xinput.dll");
        Require(!XInputRuntime.IsX86Library(missing), "Missing runtime reported installed");
        File.WriteAllText(missing, "not a Windows DLL");
        Require(!XInputRuntime.IsX86Library(missing), "Broken runtime reported installed");
        // Minimal PE headers with one section. Never load or execute these fixtures.
        bool Probe(bool x64 = false, bool dll = true, int exportRva = 0x1000, int size = 40)
        {
            var bytes = new byte[1024];
            using var writer = new BinaryWriter(new MemoryStream(bytes));
            void At(int offset, int value)
            {
                writer.Seek(offset, SeekOrigin.Begin);
                writer.Write(value);
            }
            At(0, 0x5a4d);
            At(0x3c, 128);
            At(128, 0x4550);
            At(132, (1 << 16) | (x64 ? 0x8664 : 0x14c));
            int optional = x64 ? 240 : 224;
            At(148, optional | ((dll ? 0x2002 : 2) << 16));
            At(152, x64 ? 0x20b : 0x10b);
            int section = 152 + optional;
            At(section - 132, 16);
            At(section - 128, exportRva);
            At(section - 124, size);
            At(section + 8, 512);
            At(section + 12, 0x1000);
            At(section + 16, 512);
            At(section + 20, 512);
            File.WriteAllBytes(missing, bytes);
            return XInputRuntime.IsX86Library(missing);
        }
        Require(Probe() && !Probe(x64: true) && !Probe(dll: false) && !Probe(exportRva: 0) &&
            !Probe(size: 0) && !Probe(size: 513), "Runtime PE architecture or export bounds check failed");
        if (OperatingSystem.IsWindows())
        {
            Require(XInputRuntime.IsX86Library(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.SystemX86),
                "xinput1_4.dll")), "Could not recognize a 32-bit DLL");
            Require(!XInputRuntime.IsX86Library(Path.Combine(Environment.SystemDirectory, "xinput1_4.dll")),
                "Accepted a 64-bit DLL");
        }
        var map = defaults.Buttons.Replace("8,9,13", "4,5,11");
        const string guid = "{11111111-2222-3333-4444-555555555555}";
        var external = new FfxiGamepadConfig("1,1,0,0,0,0", map, defaults.Buttons, guid, "FFXI");
        var culture = CultureInfo.CurrentCulture;
        try
        {
            CultureInfo.CurrentCulture = CultureInfo.GetCultureInfo("fi-FI");
            Controller.Validate(defaults);
            Require(Controller.Resolve(s, "", external) == external, "Fresh account should inherit FFXI in any locale");
        }
        finally { CultureInfo.CurrentCulture = culture; }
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
        Require(Controller.Resolve(s, old.Replace("padmode000=0,0,0,0,0,0", "padmode000="), external).PadMode ==
            "0,0,0,0,0,1", "Blank override shadowed named mode");
        var device = $"[gamepads]\n{guid}.mode=1,1,0,0,0,1\n{guid}.buttons={map}\nauto.mode=1,0,0,1,1,1\n";
        File.WriteAllText(path, old + "\n" + device);
        var preview = Controller.Preview(profile, s, external with { PadGuid = null, PadExSin = null, PadSin = null });
        Require(preview.Layout is { Mode: "1,1,0,0,0,1", DisableDetection: true } && preview.Layout.Buttons == map &&
            preview.Source == "VanaCore controller profile", "Active VanaCore overrides missing");
        Require(preview.Detected is { Guid: null, Extended: null } && preview.Detected.Buttons == defaults.Buttons,
            "Partial re-import inherited old bindings");
        NativeConfig.Write(profile, s, "localhost", null);
        var untouched = File.ReadAllText(path);
        Require(untouched.Contains("gamepad.mode=0,0,0,0,0,1") && untouched.Contains(guid + ".buttons=" + map),
            "Preview or ordinary launch flattened controller layers");
        s.PendingController = defaults with { Guid = guid };
        NativeConfig.Write(profile, s, "localhost", null);
        var edited = File.ReadAllText(path);
        Require(!edited.Contains(guid + ".") && edited.Contains("auto.mode="), "Edit should only clear active device overrides");
        s.PendingController = null;
        File.WriteAllText(path, device);
        Require(Controller.Preview(profile, s, external).Layout.Mode == "1,0,0,1,1,1", "Missing automatic profile");
        File.WriteAllText(path, old + "\n" + device);
        s.PendingController = defaults with { Buttons = map };
        var store = new SettingsService(root, Path.Combine(root, "pad-settings"));
        store.Save(s, null);
        Require(store.Load().PendingController == s.PendingController, "Controller profile roundtrip");
        NativeConfig.Write(profile, s, "localhost", null);
        var saved = File.ReadAllText(path);
        Require(saved.Contains("gamepad.mode=" + defaults.Mode) && saved.Contains("gamepad.buttons=" + map) &&
            !saved.Contains("auto.mode=") && saved.Contains(guid + ".buttons=") && !saved.Contains("gamepad.disable") && !saved.Contains("padmode000") && !saved.Contains("gamepad.guid") &&
            !saved.Contains("gamepad.buttons_ex") && saved.Contains("0011=42") && saved.Contains("gamepad.searchinterval=300"),
            "Explicit controller edits should replace stale bindings only");
        s.PendingController = null;
        File.WriteAllText(path, saved.Replace("gamepad.mode=" + defaults.Mode, "gamepad.mode=1,1,1,1,1,0"));
        NativeConfig.Write(profile, s, "localhost", null);
        Require(File.ReadAllText(path).Contains("gamepad.mode=1,1,1,1,1,0"), "Lost in-game changes");
        s.PendingController = defaults with { DisableDetection = true };
        NativeConfig.Write(profile, s, "localhost", null);
        var disabled = File.ReadAllText(path);
        Require(disabled.Contains("gamepad.disableenumeration=1"), "Detection setting missing from account");
        s.PendingController = null;
        s.GamepadDisableEnumeration = true;
        File.WriteAllText(path, disabled.Replace("gamepad.disableenumeration=1", "gamepad.disableenumeration=0"));
        NativeConfig.Write(profile, s, "localhost", null);
        Require(!Controller.Preview(profile, s, external).Layout.DisableDetection &&
            File.ReadAllText(path).Contains("gamepad.disableenumeration=0"), "Legacy detection flag overrode later edits");
        var second = new LauncherSettings { Username = "second" };
        var other = NativeConfig.Write(profile, second, "localhost", null);
        Require(!File.ReadAllText(Path.Combine(profile, other)).Contains("gamepad.disableenumeration=1"), "Detection leaked across accounts");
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
