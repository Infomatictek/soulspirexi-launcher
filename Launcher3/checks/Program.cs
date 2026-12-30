using System.Security.Cryptography;
using System.Text.Json;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;

static void Require(bool ok, string message)
{
    if (!ok) throw new InvalidDataException(message);
}
static string Hash(string f) => LauncherPackageVerifier.ComputeSha256Hex(f);
var temp = Directory.CreateTempSubdirectory("Soulspire-Checks-");
try
{
    var root = temp.FullName;
    if (args is ["--retail-recovery-checks"]) { await RetailRecoveryChecks.Run(root); return; }
    await OnboardingChecks.Run(root, args is ["--onboarding-live"]);
    if (args is ["--onboarding-live"] or ["--onboarding-checks"]) return;
    ControllerChecks.Run(root);
    if (args is ["--controller-checks"]) return;
    NativeDataChecks.Run(root);
    if (args is ["--whm-sync", var repo])
    {
        var channel = Path.Combine(repo, "channels", "testing");
        var whmFeed = JsonSerializer.Deserialize<LauncherManifest>(
            File.ReadAllBytes(Path.Combine(channel, "manifest.json")), new JsonSerializerOptions(JsonSerializerDefaults.Web))!;
        Require(ManifestUpdateService.ValidateManifestForChannel(whmFeed, UpdateChannel.Testing, out var why), why);
        var files = Launcher3.NativeSync.ResolveFiles(whmFeed.Files);
        const string core = "addons/vanacore/soulspire_core/";
        var targets = new List<string> { core + "soulspire_core.lua", core + "core/whm_test.lua", core + "whm/clips.lua" };
        foreach (var n in new[] {77,78,79,80,83,84,85}) targets.Add($"pivot/soulspirexi/ROM/68/{n}.DAT");
        for (var n = 1; n <= 7; n++) targets.Add($"{core}whm/pose{n}.lua");
        foreach (var c in "abcdefghijklmnop") targets.Add($"{core}whm/qx{c}.wav");
        foreach (var name in targets)
        {
            var entry = files[name];
            Require(entry.SourcePath.StartsWith("channels/testing/payload/") && !entry.SourcePath.Contains(".."), name);
            var file = Path.Combine(root, "clean", name);
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            File.Copy(Path.Combine(repo, entry.SourcePath), file);
            Require(Hash(file).Equals(entry.Sha256, StringComparison.OrdinalIgnoreCase), name);
        }
        Console.WriteLine($"Testing sync resolved and verified {targets.Count} WHM files.");
        return;
    }
    if (args is ["--testing-profile", var feed]) { TestingProfileChecks.Run(feed); return; }
    if (args is ["--testing-profile", var path, var area, var install]) { TestingProfileChecks.Run(path, area, install); return; }
    if (args is ["--native-data-checks"]) return;
    if (args.FirstOrDefault() == "--testing-profile") throw new ArgumentException("Expected manifest [region game-directory]");
    if (args.Length == 2 && args[0] == "baseline") TestingProfileChecks.Run("channels/testing/manifest.json");
    var launcherVersion = LauncherSelfUpdateService.GetCurrentInformationalVersion();
    if (args is ["--retail-replay",var previous,var current]) { await RetailLab.Replay(root,previous,current); return; }
    if (args is ["--retail-lab",var action,var region,var game,var output]) { await RetailLab.Run(action,region,game,output); return; }
    if (args is ["--retail-lab",var mode,var market,var isolated,var report,var catalogs,var sha])
    {
        await RetailLab.Run(mode,market,isolated,report,catalogs,sha);
        return;
    }
    await StartupChecks.Run();
    if (args is ["--startup-checks"]) return;
    await SetupChecks.Run(root);
    await RetailChecks.Run(root);
    await RetailRecoveryChecks.Run(root);
    if (args is ["--retail-checks"]) return;
    var service = new SettingsService(root, root);
    var s = LauncherSettings.CreateDefault(root);
    s.Username = "Fixture";
    s.RememberPassword = true;
    var secret = Convert.ToHexString(RandomNumberGenerator.GetBytes(18));
    service.Save(s, secret);
    Require(!File.ReadAllText(service.SettingsPath).Contains(secret) && service.UnprotectPassword(service.Load()) == secret, "DPAPI round trip failed");

    var offline = args.Length == 3 && args[2] == "--offline";
    if (args.Length == 2 || offline)
    {
        var old = Path.GetFullPath(args[0]);
        var candidate = Path.GetFullPath(args[1]);
        string[] names = ["SoulspireLauncher.exe", "SoulspireUpdater.exe"];
        foreach(var name in names) File.Copy(Path.Combine(old,name),Path.Combine(root,name));
        var plan = new LauncherUpdatePlan
        {
            InstallRoot=root, TargetExePath=Path.Combine(root,names[0]), StagedExePath=Path.Combine(candidate,names[0]),
            StagedUpdaterPath=Path.Combine(candidate,names[1]), CurrentVersion="2.2.3-testing.55",
            TargetVersion=launcherVersion, Channel="testing"
        };
        plan.ExpectedExeSha256=Hash(plan.StagedExePath);
        plan.ExpectedUpdaterSha256=Hash(plan.StagedUpdaterPath);
        UpgradeChecks.Run(root, plan);
        plan.ExpectedUpdaterSha256=new string('0',64);
        Require(!LauncherInstallationService.ApplyStagedUpdate(plan).Success,"Tampered updater accepted");
        plan.ExpectedUpdaterSha256=Hash(plan.StagedUpdaterPath);
        // Deny replacement of the second file so recovery must finish a mixed pair.
        using (File.Open(Path.Combine(root,names[1]),FileMode.Open,FileAccess.Read,FileShare.Read))
        {
            var interrupted=LauncherInstallationService.ApplyStagedUpdate(plan,maxLockRetries:1);
            Require(!interrupted.Success && LauncherInstallationService.HasPendingReleasePair(root),"Missing interruption journal");
            Require(Hash(Path.Combine(root,names[0]))==plan.ExpectedExeSha256,"First file not switched");
            Require(Hash(Path.Combine(root,names[1]))==Hash(Path.Combine(old,names[1])),"Second file changed unexpectedly");
        }
        var recovery=LauncherInstallationService.GetVerifiedRecoveryUpdater(root);
        Require(recovery!=null && Hash(recovery)==plan.ExpectedUpdaterSha256,"Missing verified recovery helper");
        LauncherInstallationService.RecoverFromInterruptedUpdate(root);
        Require(!LauncherInstallationService.HasPendingReleasePair(root),"Unfinished recovery");
        foreach(var name in names) Require(Hash(Path.Combine(root,name))==Hash(Path.Combine(candidate,name)),"Installed pair mismatch");
        Require(LauncherInstallationService.CanRollback(root,out _),"No verified rollback");
        var result=LauncherInstallationService.RollbackToPrevious(root);
        Require(result.Success,result.Message);
        foreach(var name in names) Require(Hash(Path.Combine(root,name))==Hash(Path.Combine(old,name)),"Restored pair mismatch");
        Require(service.UnprotectPassword(service.Load())==secret,"Settings changed on rollback");
        Console.WriteLine("Bad updater rejected. Recovered interrupted pair and restored both original binaries byte-for-byte.");
    }
    if (offline) return;
    var url="https://downloads.soulspirexi.com/channels/testing/";
    using var http=new HttpClient(new HttpClientHandler{AllowAutoRedirect=false});
    var bytes=await http.GetByteArrayAsync(url+"release-approval.json");
    var key=LauncherPackageVerifier.LoadEmbeddedTrustedPublicKeyPem();
    var approval=ReleaseApproval.Verify(bytes,"testing",key);
    var manifest=await http.GetByteArrayAsync(url+"manifest.json");
    var parsed=JsonSerializer.Deserialize<LauncherManifest>(manifest)!;
    approval.RequireManifest(parsed,Convert.ToHexString(SHA256.HashData(manifest)),launcherVersion);
    bool rejected=false;
    try{approval.RequireManifest(parsed,new string('0',64),launcherVersion);}
    catch(InvalidDataException){rejected=true;}
    Require(rejected,"Tampered manifest accepted");
    Console.WriteLine("DPAPI, signed approval and manifest tampering checks passed.");
}
finally { temp.Delete(true); }
