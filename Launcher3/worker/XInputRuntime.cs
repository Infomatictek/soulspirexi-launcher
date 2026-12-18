using System.Reflection.PortableExecutable;
using System.Runtime.InteropServices;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;

namespace Launcher3;

internal static class XInputRuntime
{
    // The game is 32-bit. Loading a DLL from the x64 updater would test the wrong architecture.
    internal static bool Installed()
    {
        var system = Environment.GetFolderPath(Environment.SpecialFolder.SystemX86);
        return !string.IsNullOrEmpty(system) && IsX86Library(Path.Combine(system, "xinput1_3.dll"));
    }

    internal static bool IsX86Library(string path)
    {
        try
        {
            using var stream = File.OpenRead(path);
            using var image = new PEReader(stream);
            var headers = image.PEHeaders;
            return headers.CoffHeader.Machine == Machine.I386 && headers.PEHeader?.Magic == PEMagic.PE32 &&
                headers.IsDll && headers.PEHeader.ExportTableDirectory is { Size: > 0, RelativeVirtualAddress: > 0 } exports &&
                headers.TryGetDirectoryOffset(exports, out var offset) && offset >= 0 && offset <= stream.Length - exports.Size;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or BadImageFormatException)
        {
            return false;
        }
    }

    // Windows' built-in XInput is useful for detection even when FFXI's legacy version is missing.
    [DllImport("xinput1_4.dll")]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern uint XInputGetState(uint slot, [Out] byte[] state);

    static bool Connected()
    {
        try
        {
            var state = new byte[16];
            for (uint slot = 0; slot < 4; slot++)
                if (XInputGetState(slot, state) == 0) return true;
        }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException or BadImageFormatException) { }
        return false;
    }

    internal static bool Enabled(ControllerLayout layout)
    {
        var mode = layout.Mode.Split(',', StringSplitOptions.TrimEntries);
        return !layout.DisableDetection && mode.Length == 6 && mode[0] == "1" && mode[5] == "1";
    }

    internal static object Check(string profile, LauncherSettings settings)
    {
        var ready = Installed();
        return new { ready, warn = !ready && Connected() && Enabled(Controller.Preview(profile, settings).Layout) };
    }
}
