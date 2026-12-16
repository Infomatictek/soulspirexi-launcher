using System.Diagnostics;
using System.Text.Json;
using Launcher3;
using SoulspireLauncher.Models;
using static SoulspireLauncher.Services.LauncherInstallationService;
using static SoulspireLauncher.Services.LauncherPackageVerifier;

internal static class UpgradeChecks
{
    static void Require(bool condition, string message)
    {
        if (!condition) throw new InvalidDataException(message);
    }

    static void CheckStandaloneWorker(string root, string exe)
    {
        var profile = Directory.CreateDirectory(Path.Combine(root, "worker-profile")).FullName;
        File.WriteAllText(Path.Combine(profile, "settings.json"), "{}");
        var start = new ProcessStartInfo(exe, "--worker")
        {
            UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardInput = true, RedirectStandardOutput = true
        };
        var empty = Directory.CreateDirectory(Path.Combine(root, "empty-dotnet")).FullName;
        start.Environment["DOTNET_ROOT_X64"] = start.Environment["DOTNET_ROOT"] = empty;
        start.Environment["DOTNET_MULTILEVEL_LOOKUP"] = "0";
        start.Environment["DOTNET_DISABLE_GUI_ERRORS"] = "1";
        using var child = Process.Start(start) ?? throw new InvalidDataException("Worker failed to start");
        var output = child.StandardOutput.ReadToEndAsync();
        child.StandardInput.WriteLine(JsonSerializer.Serialize(new
        {
            action = "load", home = profile, parent = Environment.ProcessId, options = new { }
        }));
        child.StandardInput.Close();
        if (!child.WaitForExit(30000))
        {
            child.Kill();
            throw new TimeoutException("Worker did not return");
        }
        Require(child.ExitCode == 0, $"Worker needs a shared runtime or failed ({child.ExitCode})");
        using var response = JsonDocument.Parse(output.GetAwaiter().GetResult());
        Require(response.RootElement.TryGetProperty("result", out _), "Missing worker response");
        Console.WriteLine("Worker ran with shared .NET discovery pointed at an empty folder.");
    }

    internal static void Run(string root, LauncherUpdatePlan plan)
    {
        CheckStandaloneWorker(root, plan.StagedUpdaterPath!);
        var launcher = plan.TargetExePath;
        var updater = Path.Combine(root, CanonicalUpdaterExeName);
        var original = ComputeSha256Hex(launcher);
        var companion = ComputeSha256Hex(updater);
        SaveInstallState(root, new LauncherInstallState
        {
            SchemaVersion = 2, InstallRoot = root, CurrentVersion = "v" + plan.CurrentVersion,
            Channel = "testing", ActiveExecutableSha256 = original, ActiveUpdaterSha256 = companion
        });
        var stateHash = ComputeSha256Hex(GetInstallStatePath(root));
        plan.RestartArguments = "--just-updated";
        var planFile = Path.Combine(root, "fixture-plan.json");
        File.WriteAllText(planFile, JsonSerializer.Serialize(plan));
        int restarts = 0, warnings = 0;
        void CheckOriginal()
        {
            Require(ComputeSha256Hex(launcher) == original && ComputeSha256Hex(updater) == companion,
                "The original pair was not restored");
            Require(!HasPendingReleasePair(root), "Unexpected pending journal");
        }
        bool Restart(string path, string args, bool watch)
        {
            Require(!watch && path == launcher && args == "--update-failed", "Wrong failure restart");
            CheckOriginal();
            restarts++;
            return true;
        }
        int RunApply(bool ready, Func<string, string, bool, bool> start) =>
            SoulspireUpdater.Program.Run(["--apply", "--plan", planFile], (request, dir, log) =>
                Upgrade.Run(request, dir, log, () => ready, start, message =>
                {
                    Require(ready || message.Contains("WebView2"), "Missing runtime guidance");
                    warnings++;
                }));

        Require(RunApply(false, Restart) == 1 && restarts == 1 && warnings == 1, "Missing runtime was not handled");
        Require(ComputeSha256Hex(GetInstallStatePath(root)) == stateHash &&
            !Directory.Exists(Path.Combine(root, ReleasesFolderName)), "Preflight modified the install");
        CheckOriginal();
        Console.WriteLine($"Missing WebView2 simulation passed. Local runtime detected: {Upgrade.HasWebView2()}.");

        Require(RunApply(true, (path, args, watch) =>
        {
            if (!watch) return Restart(path, args, false);
            Require(path == launcher && args == plan.RestartArguments &&
                ComputeSha256Hex(launcher) == plan.ExpectedExeSha256 &&
                ComputeSha256Hex(updater) == plan.ExpectedUpdaterSha256, "Wrong first launch");
            return false;
        }) == 1 && restarts == 2 && warnings == 2, "Failed startup did not restore the old pair");
        CheckOriginal();
        Require(LoadInstallState(root)?.RolledBackFrom == plan.TargetVersion, "Failed version not remembered");
        Console.WriteLine("Simulated startup failure restored both original binaries and requested a restart.");

        Require(RunApply(true, (_, _, watch) => watch) == 0 && warnings == 2, "Successful startup rejected");
        RecoverFromInterruptedUpdate(root);
        Require(!RollbackFailedStartup(root, plan, _ => { }).Success, "Late exit undid a verified launch");
        Require(RollbackToPrevious(root).Success, "Manual rollback unavailable");
        Require(LoadInstallState(root)?.RolledBackFrom == plan.TargetVersion, "Manual rollback not retained");
        CheckOriginal();
        Console.WriteLine("Verified startup protected from delayed rollback. Manual rollback passed.");
    }
}
