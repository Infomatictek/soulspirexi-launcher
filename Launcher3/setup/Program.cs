using System.Diagnostics;
using Launcher3;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;

try
{
    Console.Title = "SoulspireXI Launcher Setup";
    Console.WriteLine("Setting up SoulspireXI Launcher for Windows (Testing)...");
    Console.WriteLine("Checking Microsoft Edge WebView2. Installation may take a few minutes.");
    if (!WebViewSetup.Ensure()) return 1;

    var root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "SoulspireXI", "Launcher3");
    using var http = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false });
    using var timeout = new CancellationTokenSource(TimeSpan.FromMinutes(10));
    Console.WriteLine("Checking for the latest signed launcher...");
    var launcher = await LauncherSetup.Install(new LauncherSelfUpdateService(http), root, new Status(), timeout.Token);
    try
    {
        var programs = Environment.GetFolderPath(Environment.SpecialFolder.Programs);
        if (string.IsNullOrEmpty(programs)) throw new IOException("No Start menu folder.");
        // Use a separate shortcut so a Stable installation remains available.
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell", true)!)!;
        dynamic shortcut = shell.CreateShortcut(Path.Combine(programs, "SoulspireXI Launcher (Testing).lnk"));
        shortcut.TargetPath = launcher;
        shortcut.WorkingDirectory = root;
        shortcut.Save();
    }
    catch (Exception)
    {
        Upgrade.Warn($"Could not add the Start menu shortcut. You can open the launcher at\n{launcher}");
    }
    Console.WriteLine("Opening SoulspireXI...");
    using var child = Process.Start(new ProcessStartInfo(launcher) { WorkingDirectory = root, UseShellExecute = false })
        ?? throw new IOException("Windows could not open the launcher.");
    return 0;
}
catch (Exception error)
{
    Upgrade.Warn($"Setup could not finish. {error.Message}\n\nClose other launchers and run SoulspireSetup.exe again to retry.");
    return 1;
}

sealed class Status : IProgress<SyncProgress>
{
    int last = -1;
    public void Report(SyncProgress value)
    {
        int step = (int)value.Percent / 10;
        if (step == last) return;
        last = step;
        Console.WriteLine(value.Message);
    }
}
