using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Win32;
using static SoulspireLauncher.Services.SettingsService;

namespace Launcher3;

internal static class RetailInstall
{
    internal static string Key(string region) => region switch
    {
        "US" => @"SOFTWARE\PlayOnlineUS\InstallFolder",
        "EU" => @"SOFTWARE\PlayOnlineEU\InstallFolder",
        "JP" => @"SOFTWARE\PlayOnline\InstallFolder",
        _ => throw new InvalidDataException("Choose US, EU or JP.")
    };

    static string Local(string path)
    {
        if (!Path.IsPathFullyQualified(path) || path.StartsWith('\\') || path.StartsWith('/') ||
            path.Skip(2).Contains(':') || path.Any(char.IsControl)) throw new IOException("Choose a local folder.");
        var full = Path.TrimEndingDirectorySeparator(Path.GetFullPath(path));
        if (new DriveInfo(full).DriveType != DriveType.Fixed) throw new IOException("Select a fixed local disk.");
        return full;
    }

    static bool Has(string? root, params string[] names)
    {
        if (string.IsNullOrWhiteSpace(root)) return false;
        try { return names.All(n => new FileInfo(NativeSync.Safe(Local(root), n)) is { Exists: true, Length: > 0 }); }
        catch (Exception ex) when (ex is IOException or ArgumentException or UnauthorizedAccessException or InvalidDataException)
        { return false; }
    }

    internal static bool Game(string? root) => Has(root, "FFXiMain.dll", "FTABLE.DAT", "VTABLE.DAT", "ROM/0/0.DAT");
    static bool Viewer(string? root) => Has(root, "pol.exe");
    internal static string VersionLabel(string path)
    {
        if (!Has(path, "patch.cfg", "patch.txt")) return "Unknown";
        var size = new FileInfo(Path.Combine(path, "patch.txt")).Length;
        using var input = File.OpenRead(Path.Combine(path, "patch.cfg"));
        byte[] header = new byte[16384];
        int n = input.ReadAtLeast(header, header.Length, throwOnEndOfStream: false);
        var lines = System.Text.Encoding.ASCII.GetString(header, 0, n).Split('\n');
        if (lines[0].Trim() != "file patch.txt {") return "Unknown";
        string label = "Unknown";
        foreach (var line in lines.Skip(1))
        {
            if (line.Trim() == "}") return label;
            var pair = line.Split(' ', StringSplitOptions.RemoveEmptyEntries);
            if (pair.Length >= 2 && Regex.IsMatch(pair[0], @"^[0-9]{8}_[0-9]{1,4}$") &&
                long.TryParse(pair[1], out var bytes) && bytes == size) label = pair[0];
        }
        return "Unknown";
    }

    internal record State(string GamePath, string PolPath, string Build, string PolVersion,
        bool GameFound, bool ViewerFound, bool Registered, string PreviousGame, string PreviousPol,
        string Cache, bool Downloaded, bool Extracted);

    internal static State Scan(string region, string selected, string viewer)
    {
        using var hive = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry32);
        using var key = hive.OpenSubKey(Key(region));
        var registeredGame = key?.GetValue("0001") as string ?? "";
        var registeredPol = key?.GetValue("1000") as string ?? "";
        string game = string.IsNullOrWhiteSpace(selected) ? registeredGame : selected;
        string pol = string.IsNullOrWhiteSpace(viewer) ? registeredPol : viewer;
        bool found = Game(game);
        if (found && !Viewer(pol) && string.IsNullOrWhiteSpace(viewer))
            pol = Path.Combine(Path.GetDirectoryName(Local(game))!, "PlayOnlineViewer");
        bool hasPol = Viewer(pol);
        string dir = RetailDownload.Folder(region);
        return new(game, pol, found ? VersionLabel(game) : "Unknown",
            hasPol ? FileVersionInfo.GetVersionInfo(Path.Combine(pol, "pol.exe")).FileVersion ?? "Unknown" : "Unknown",
            found, hasPol, found && hasPol && PathsEqual(game, registeredGame) && PathsEqual(pol, registeredPol),
            registeredGame, registeredPol, dir, Has(dir, $"FFXIFullSetup_{region}.part1.exe"),
            Has(dir, $"FFXIFullSetup_{region}/FFXISetup.exe"));
    }

    // WinVerifyTrust checks the actual file and certificate chain, including timestamp.
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    sealed class TrustFile
    {
        public uint Size = (uint)Marshal.SizeOf<TrustFile>();
        public string Path = "";
        public IntPtr Handle, Subject;
    }
    [StructLayout(LayoutKind.Sequential)]
    sealed class TrustData
    {
        public uint Size = (uint)Marshal.SizeOf<TrustData>();
        public IntPtr Policy, Client;
        public uint UI = 2, Revocation, Choice = 1;
        public IntPtr File;
        public uint Action;
        public IntPtr State, Url;
        public uint Flags, Context;
        public IntPtr Signature;
    }
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("wintrust.dll", ExactSpelling = true)]
    static extern int WinVerifyTrust(IntPtr hwnd, ref Guid action, [In, Out] TrustData data);

    internal static void RequirePublisher(string path)
    {
        var action = new Guid("00aac56b-cd44-11d0-8cc2-00c04fc295ee");
        var file = new TrustFile { Path = path };
        var memory = Marshal.AllocHGlobal(Marshal.SizeOf<TrustFile>());
        try
        {
            Marshal.StructureToPtr(file, memory, false);
            if (WinVerifyTrust(new IntPtr(-1), ref action, new TrustData { File = memory }) != 0)
                throw new InvalidDataException("The Square Enix file signature could not be verified.");
            using var signed = X509Certificate.CreateFromSignedFile(path);
            using var cert = new X509Certificate2(signed);
            if (!cert.GetNameInfo(X509NameType.SimpleName, false).Equals("SQUARE ENIX CO., LTD.", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Unexpected installer publisher.");
        }
        finally { Marshal.DestroyStructure<TrustFile>(memory); Marshal.FreeHGlobal(memory); }
    }

    static void OpenSigned(string path)
    {
        using var hold = File.OpenRead(path);
        RequirePublisher(path);
        using var process = Process.Start(new ProcessStartInfo(path)
            { WorkingDirectory = Path.GetDirectoryName(path)!, UseShellExecute = true });
    }

    static async Task RunSetup(string path)
    {
        RequireIdle();
        using var hold = File.OpenRead(path);
        RequirePublisher(path);
        Worker.Token.ThrowIfCancellationRequested();
        try
        {
            using var setup = Process.Start(new ProcessStartInfo(path)
            {
                WorkingDirectory = Path.GetDirectoryName(path)!, UseShellExecute = true
            }) ?? throw new IOException("Windows could not start Square Enix setup.");
            // If Soulspire closes, never delete the files under an active installer.
            await setup.WaitForExitAsync();
            if (setup.ExitCode is not (0 or 3010))
                throw new IOException($"Square Enix setup stopped ({setup.ExitCode}). Reopen setup to continue.");
        }
        catch (System.ComponentModel.Win32Exception e) when (e.NativeErrorCode == 1223)
        {
            throw new IOException("Windows approval was declined. The download is saved. Retry when ready.");
        }
    }

    internal static void RequireIdle()
    {
        foreach (var name in new[] { "pol", "polboot", "VanaCore", "FFXISetup" })
            if (Process.GetProcessesByName(name).Length != 0)
                throw new IOException("Close FFXI, VanaCore, PlayOnline and Setup first.");
    }

    internal static async Task<object> Run(JsonElement options)
    {
        string Read(string key) => options.TryGetProperty(key, out var p) ? p.GetString()?.Trim() ?? "" : "";
        string op = Read("operation");
        if (op == "directx-status") return new { ready = XInputRuntime.Installed() };
        if (op == "directx")
        {
            Process.Start(new ProcessStartInfo("https://www.microsoft.com/en-us/download/details.aspx?id=35") { UseShellExecute = true });
            return new { opened = true };
        }
        string region = Read("region");
        _ = Key(region);
        string game = Read("gamePath"), pol = Read("polPath");
        switch (op)
        {
            case "scan": break;
            case "versions":
                var pair = Scan(region, game, pol);
                if (!pair.GameFound || !pair.ViewerFound)
                    throw new IOException("Both client folders must be present to check versions.");
                return await RetailVersions.Check(region, pair.GamePath, pair.PolPath);
            case "signup":
                Process.Start(new ProcessStartInfo("https://soulspirexi.com/register/") { UseShellExecute = true });
                break;
            case "install":
                if (!options.TryGetProperty("agreed", out var accepted) || accepted.ValueKind != JsonValueKind.True)
                    throw new InvalidOperationException("Review and accept the regional Square Enix agreement first.");
                RequireIdle();
                var existing = Scan(region, "", "");
                if (existing.Registered) return existing;
                bool quiet=options.TryGetProperty("quiet",out var mode) && mode.ValueKind==JsonValueKind.True;
                await RetailArchive.Install(region, quiet ? path=>QuietSetup.Install(region,path,RunSetup) : RunSetup);
                return Scan(region, "", "");
            case "license":
                var page = region == "JP" ? "ff11" : "ff11" + region.ToLowerInvariant();
                Process.Start(new ProcessStartInfo($"https://www.playonline.com/{page}/download/media/install_win.html") { UseShellExecute = true });
                break;
            case "download":
                if (!options.TryGetProperty("agreed", out var ok) || ok.ValueKind != JsonValueKind.True)
                    throw new InvalidOperationException("Review and accept the Square Enix agreement first.");
                await RetailDownload.Download(region);
                break;
            case "extract":
                RequireIdle();
                await RetailDownload.Extract(region);
                break;
            case "setup":
                RequireIdle();
                await RunSetup(NativeSync.Safe(RetailDownload.Folder(region), $"FFXIFullSetup_{region}/FFXISetup.exe"));
                return Scan(region, "", "");
            case "patch":
                RequireIdle();
                if (!Scan(region, game, pol).Registered) throw new IOException("Check the registered game folders first.");
                OpenSigned(NativeSync.Safe(Local(pol), "pol.exe"));
                break;
            case "register":
                RequireIdle();
                if (!Game(game) || !Viewer(pol)) throw new IOException("Both client folders must be valid.");
                var start = new ProcessStartInfo(Environment.ProcessPath!) { UseShellExecute = true, Verb = "runas",
                    WorkingDirectory = Environment.SystemDirectory, ArgumentList = { "--register-retail", region, Local(game), Local(pol) } };
                using (var child = Process.Start(start) ?? throw new IOException("Could not start Windows registration."))
                {
                    await child.WaitForExitAsync(Worker.Token);
                    if (child.ExitCode != 0) throw new IOException("Windows registration was cancelled or failed.");
                }
                break;
            default: throw new InvalidOperationException("Unknown client operation.");
        }
        return Scan(region, game, pol);
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int MessageBox(IntPtr hwnd, string text, string title, uint flags);

    internal static int Register(string region, string game, string pol)
    {
        try
        {
            RequireIdle();
            var keyName = Key(region);
            game = Local(game);
            pol = Local(pol);
            if (!Game(game) || !Viewer(pol)) throw new IOException("Invalid game or viewer folder.");
            string boot = NativeSync.Safe(game, "polboot.exe"), viewer = NativeSync.Safe(pol, "pol.exe");
            using var gameHold = File.OpenRead(boot);
            using var polHold = File.OpenRead(viewer);
            RequirePublisher(boot);
            RequirePublisher(viewer);
            using var hive = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry32);
            using var current = hive.OpenSubKey(keyName);
            var previous = ReadPair(current);
            if (Game(previous.game) && !PathsEqual(previous.game, game) || Viewer(previous.pol) && !PathsEqual(previous.pol, pol))
                throw new IOException("Another installation is registered. Use the official installer to switch installations.");
            string message = $"Repair {region} install paths for all Windows users?\n\n0001  {previous.game ?? "(missing)"}\n→ {game}\n\n1000  {previous.pol ?? "(missing)"}\n→ {pol}";
            if (MessageBox(IntPtr.Zero, message, "SoulspireXI • Windows registration", 0x134) != 6) return 2;
            RequireIdle();
            using var key = hive.CreateSubKey(keyName, true);
            if (ReadPair(key) != previous) throw new IOException("Registration changed. Scan again.");
            WritePair(key, game, pol);
            return 0;
        }
        catch (Exception e) { Upgrade.Warn(e.Message); return 1; }
    }

    static (string? game, string? pol) ReadPair(RegistryKey? key)
    {
        string? Read(string name)
        {
            if (key?.GetValue(name) == null) return null;
            if (key.GetValueKind(name) != RegistryValueKind.String) throw new IOException("Unexpected registry type.");
            return (string)key.GetValue(name)!;
        }
        return (Read("0001"), Read("1000"));
    }

    internal static void WritePair(RegistryKey key, string game, string pol)
    {
        var before = ReadPair(key);
        void Restore(string name, string? value)
        {
            if (value == null) key.DeleteValue(name, false);
            else key.SetValue(name, value);
        }
        try
        {
            key.SetValue("0001", game);
            key.SetValue("1000", pol);
            if (ReadPair(key) != (game, pol)) throw new IOException("Registration verification failed.");
        }
        catch
        {
            Restore("0001", before.game);
            Restore("1000", before.pol);
            throw;
        }
    }
}
