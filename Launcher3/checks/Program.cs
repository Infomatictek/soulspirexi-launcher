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
    var service = new SettingsService(root, root);
    var s = LauncherSettings.CreateDefault(root);
    s.Username = "Fixture";
    s.RememberPassword = true;
    var secret = Convert.ToHexString(RandomNumberGenerator.GetBytes(18));
    service.Save(s, secret);
    Require(!File.ReadAllText(service.SettingsPath).Contains(secret) && service.UnprotectPassword(service.Load()) == secret, "DPAPI round trip failed");

    if (args.Length == 2)
    {
        var old = Path.GetFullPath(args[0]);
        var candidate = Path.GetFullPath(args[1]);
        string[] names = ["SoulspireLauncher.exe", "SoulspireUpdater.exe"];
        foreach(var name in names) File.Copy(Path.Combine(old,name),Path.Combine(root,name));
        var plan = new LauncherUpdatePlan
        {
            InstallRoot=root, TargetExePath=Path.Combine(root,names[0]), StagedExePath=Path.Combine(candidate,names[0]),
            StagedUpdaterPath=Path.Combine(candidate,names[1]), CurrentVersion="2.2.3-testing.55",
            TargetVersion="3.0.0-testing.1", Channel="testing"
        };
        plan.ExpectedExeSha256=Hash(plan.StagedExePath);
        plan.ExpectedUpdaterSha256=new string('0',64);
        Require(!LauncherInstallationService.ApplyStagedUpdate(plan).Success,"Tampered updater accepted");
        plan.ExpectedUpdaterSha256=Hash(plan.StagedUpdaterPath);
        var result=LauncherInstallationService.ApplyStagedUpdate(plan);
        Require(result.Success,result.Message);
        LauncherInstallationService.RecoverFromInterruptedUpdate(root);
        foreach(var name in names) Require(Hash(Path.Combine(root,name))==Hash(Path.Combine(candidate,name)),"Installed pair mismatch");
        Require(LauncherInstallationService.CanRollback(root,out _),"No verified rollback");
        result=LauncherInstallationService.RollbackToPrevious(root);
        Require(result.Success,result.Message);
        foreach(var name in names) Require(Hash(Path.Combine(root,name))==Hash(Path.Combine(old,name)),"Restored pair mismatch");
        Require(service.UnprotectPassword(service.Load())==secret,"Settings changed on rollback");
        Console.WriteLine("Bad updater rejected. Installed new pair and restored both original binaries byte-for-byte.");
    }
    var url="https://downloads.soulspirexi.com/channels/testing/";
    using var http=new HttpClient(new HttpClientHandler{AllowAutoRedirect=false});
    var bytes=await http.GetByteArrayAsync(url+"release-approval.json");
    var key=LauncherPackageVerifier.LoadEmbeddedTrustedPublicKeyPem();
    var approval=ReleaseApproval.Verify(bytes,"testing",key);
    var manifest=await http.GetByteArrayAsync(url+"manifest.json");
    var parsed=JsonSerializer.Deserialize<LauncherManifest>(manifest)!;
    approval.RequireManifest(parsed,Convert.ToHexString(SHA256.HashData(manifest)),"3.0.0-testing.1");
    bool rejected=false;
    try{approval.RequireManifest(parsed,new string('0',64),"3.0.0-testing.1");}
    catch(InvalidDataException){rejected=true;}
    Require(rejected,"Tampered manifest accepted");
    Console.WriteLine("DPAPI, signed approval and manifest tampering checks passed.");
}
finally { temp.Delete(true); }
