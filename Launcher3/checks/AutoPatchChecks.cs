using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Launcher3;
using static System.Buffers.Binary.BinaryPrimitives;

internal static class AutoPatchChecks
{
    static void Assert(bool ok) { if(!ok) throw new Exception("Automatic patch assertion failed."); }
    static void Reject(Action work)
    {
        try { work(); throw new Exception("Bad patch accepted."); }
        catch(InvalidDataException) { }
    }
    static string Digest(byte[] bytes)=>Convert.ToHexString(SHA256.HashData(bytes));

    internal static async Task Run(string root)
    {
        var dir=Directory.CreateDirectory(Path.Combine(root,"Patch Test")).FullName;
        string PathOf(string name)=>Path.Combine(dir,name);
        const string before="30261102_0", after="30261204_0";
        foreach(var seed in new ulong[]{1,1000,0x1425364787abUL})
        foreach(bool viewer in new[]{false,true})
        {
            string stamp=viewer?"20261022_0":after;
            byte[] blob=RetailVersions.Record(stamp,seed,viewer);
            Assert(RetailVersions.Decode(blob,seed,viewer)==stamp);
            blob[0]^=1;
            Assert(RetailVersions.Decode(blob,seed,viewer)==null);
        }
        Assert(!RetailPatcher.Newer(before,after,false));
        Assert(RetailPatcher.Newer(after,"",false));
        Assert(!RetailPatcher.Newer(after,before,true));
        foreach(string bad in new[]{"../test","C:/test","dir/.","AUX.dat","test/../config","/evil","foo:bar","test./abc"})
            Reject(()=>RetailCatalog.Validate(bad));
        Assert(RetailWire.Expand(new byte[]{1,4,5},2).SequenceEqual(new byte[]{4,5}));
        Reject(()=>RetailWire.Expand(new byte[]{2,9,0,0,0,0},64));
        Reject(()=>RetailWire.Expand(new byte[]{2,25,0,0,0,1,0,0,0},64));
        Reject(()=>RetailWire.CopyRange(new byte[27],[],new byte[4]));
        var range=new byte[32];range[20]=4;range[24]=5;
        Reject(()=>RetailWire.CopyRange(range,[],new byte[4]));

        var setup=PathOf("FFXISetup.exe");
        File.WriteAllText(setup,"mock");
        foreach(string d in new[]{"PlayOnline","FINAL_FANTASY_XI"}) Directory.CreateDirectory(PathOf(d));
        File.WriteAllText(PathOf("PlayOnline/PlayOnlineViewer.msi"),"mock");
        File.WriteAllText(PathOf("FINAL_FANTASY_XI/FINAL_FANTASY_XI.msi"),"mock");
        var plan=QuietSetup.Plan(setup,false,false);
        Assert(plan.Length==2 && plan[0].Viewer && !plan[1].Viewer);
        Assert(QuietSetup.Plan(setup,true,false).Single()==plan[1]);
        Assert(QuietSetup.Plan(setup,false,true).Single()==plan[0]);
        Assert(QuietSetup.Plan(setup,true,true).Length==0);
        foreach(var package in plan)
        {
            var dest=PathOf(package.Viewer?"PlayOnlineViewer":"FINAL FANTASY XI");
            var command=QuietSetup.Command(package,dest);
            Assert(command.FileName==Path.Combine(Environment.SystemDirectory,"msiexec.exe"));
            Assert(command.UseShellExecute && command.Verb=="runas" && command.WorkingDirectory==Path.GetDirectoryName(package.File));
            Assert(command.ArgumentList.Count==0);
            Assert(command.Arguments==$"/i \"{package.File}\" /quiet /norestart INSTALLDIR=\"{dest}\"");
            foreach(var bad in new[]{"", " ", dest+"\" /passive", dest+"\\", dest+"\r\n", dest+"\0"})
            {
                Reject(()=>QuietSetup.Command(package,bad));
                Reject(()=>QuietSetup.Command(package with { File=bad },dest));
            }
        }
        File.WriteAllText(PathOf("PlayOnline/unknown.msi"),"mock");
        Assert(QuietSetup.Plan(setup,false,false).Length==0);
        Assert(RetailDownload.Extractor(setup,dir,PathOf("missing")).ArgumentList.Contains("-s1"));
        Assert(RetailDownload.Extractor(setup,dir,setup).ArgumentList.Contains("-o"+dir));

        var old=RetailVersions.Record(before,1,false);
        File.WriteAllBytes(PathOf("patch.ver"),old);
        File.WriteAllText(PathOf("original.dat"),"original");
        using(var tx=new RetailTransaction(dir))
        {
            tx.Put("original.dat","changed"u8.ToArray());
            tx.Put("new.dat","new"u8.ToArray());
            tx.Put("patch.ver",RetailVersions.Record(after,1,false));
            try
            {
                tx.Commit(["original.dat","new.dat","patch.ver"],n=>{ if(n==2) throw new IOException("locked"); });
                throw new Exception("Rollback was not tested.");
            }
            catch(IOException e) when(e.Message=="locked") { }
            Assert(!File.Exists(PathOf("new.dat")) && File.ReadAllText(PathOf("original.dat"))=="original");
            Assert(File.ReadAllBytes(PathOf("patch.ver")).SequenceEqual(old));
        }
        var id=Guid.NewGuid().ToString("N");
        var folder=PathOf(".soulspire-retail");
        var backup=Directory.CreateDirectory(Path.Combine(folder,"backup",id)).FullName;
        File.Replace(Path.Combine(folder,"new","original.dat"),PathOf("original.dat"),Path.Combine(backup,"original.dat"));
        var interrupted=new{Id=id,Items=new[]{
            new{Name="original.dat",Original=Digest("original"u8.ToArray()),Replacement=Digest("changed"u8.ToArray())},
            new{Name="patch.ver",Original=Digest(old),Replacement=Digest(RetailVersions.Record(after,1,false))}}};
        File.WriteAllBytes(Path.Combine(folder,"pending.json"),JsonSerializer.SerializeToUtf8Bytes(interrupted));
        Assert(RetailTransaction.Pending(dir));
        using(var recover=new RetailTransaction(dir))
            Assert(!RetailTransaction.Pending(dir) && File.ReadAllText(PathOf("original.dat"))=="original");

        var patch="example update"u8.ToArray();
        var md=ReadInt32LittleEndian(MD5.HashData(patch));
        string Entry(string name,string stamp=after)=>$"file {name} {{\n{stamp} {patch.Length} {patch.Sum(b=>(int)b)} {md} {stamp}/Direct/foo.slc 20\n}}\n";
        var cfg=Encoding.ASCII.GetBytes(Entry("original.dat")+Entry("ToolsUS/sample.dll")+Entry("unchanged.dat",before)
            +"Option {\n"+Entry("optional.dat")+"}\n"+Entry("__W20__JP.dat")+"end\n");
        var pins=new RetailPins(Digest(cfg),new(){{"ToolsUS/sample.dll",Digest(patch)}});
        async Task Apply(byte[] sample,RetailPins expected,byte[] list)
        {
            await RetailPatcher.StageAndCommit("US",false,dir,before,after,expected,list,(_,_)=>Task.FromResult(sample));
        }
        async Task Bad(byte[] sample,RetailPins expected,byte[] list)
        {
            try { await Apply(sample,expected,list); throw new Exception("Invalid download accepted."); }
            catch(InvalidDataException) { }
            Assert(File.ReadAllBytes(PathOf("patch.ver")).SequenceEqual(old));
            Assert(File.ReadAllText(PathOf("original.dat"))=="original");
        }
        await Bad(patch,pins,cfg[..^1]);
        await Bad(patch,pins with {Files=new()},cfg);
        await Bad("damaged"u8.ToArray(),pins,cfg);
        try
        {
            await RetailPatcher.StageAndCommit("US",false,dir,before,after,pins,cfg,
                (_,_)=>Task.FromResult(patch),()=>throw new IOException("destination mismatch"));
            throw new Exception("Rejected destination committed");
        }
        catch(IOException e) when(e.Message=="destination mismatch") { }
        Assert(RetailVersions.Installed("US",dir,false)==before);
        Assert(File.ReadAllText(PathOf("original.dat"))=="original" && !File.Exists(PathOf("ToolsUS/sample.dll")));
        await Apply(patch,pins,cfg);
        Assert(RetailVersions.Installed("US",dir,false)==after);
        Assert(File.ReadAllBytes(PathOf("original.dat")).SequenceEqual(patch));
        Assert(File.ReadAllBytes(PathOf("ToolsUS/sample.dll")).SequenceEqual(patch));
        Assert(!File.Exists(PathOf("optional.dat")) && !File.Exists(PathOf("unchanged.dat")) && !File.Exists(PathOf("JP.dat")));
        File.WriteAllText(PathOf("player.ini"),"personal");
        using (var tx = new RetailTransaction(dir))
        {
            var record=JsonDocument.Parse(File.ReadAllBytes(Path.Combine(folder,"last.json")));
            var original=Path.Combine(folder,"backup",record.RootElement.GetProperty("Id").GetString()!,"original.dat");
            File.WriteAllText(original,"corrupt");
            try { tx.Rollback(); throw new Exception("Damaged rollback accepted"); }
            catch(IOException) { }
            Assert(File.ReadAllBytes(PathOf("original.dat")).SequenceEqual(patch));
            File.WriteAllText(original,"original");
            tx.Rollback();
            Assert(!File.Exists(PathOf("ToolsUS/sample.dll")) && !File.Exists(PathOf("patch.cfg")));
            Assert(File.ReadAllText(PathOf("original.dat"))=="original" && File.ReadAllText(PathOf("player.ini"))=="personal");
            Assert(File.ReadAllBytes(PathOf("patch.ver")).SequenceEqual(old));
        }
        using (var tx = new RetailTransaction(dir,native:true))
        {
            tx.Put("VanaCore.Core.dll","stub"u8.ToArray());
            tx.Put(".soulspire-modern-state.json","{}"u8.ToArray());
            try
            {
                tx.Commit(["VanaCore.Core.dll",".soulspire-modern-state.json"],validate:()=>throw new IOException("postcheck"));
                throw new Exception("Postcheck was ignored");
            }
            catch(IOException e) when(e.Message=="postcheck") { }
            Assert(!File.Exists(PathOf("VanaCore.Core.dll")) && !File.Exists(PathOf(".soulspire-modern-state.json")));
        }
        try { RetailCompatibility.Select(new(),"US",after); throw new Exception("Unsigned profile accepted"); }
        catch(IOException e) when(e.Message==RetailCompatibility.Hold) { }
        var bundle = new string('A',64);
        foreach (var region in new[] { "US", "EU", "JP" })
        {
            var targetPins = RetailPins.Find(region,false,after)!;
            var current = new RetailCompatibility(1,region,after,"dec26",bundle,"test","test",
                targetPins.Files["FFXiMain.dll"],1,1,1,targetPins,new() {
                    ["FTABLE.DAT"]=bundle, ["VTABLE.DAT"]=bundle, ["ROM/118/111.DAT"]=bundle });
            var feed = new SoulspireLauncher.Models.LauncherManifest {
                Registry=new(){Hash="test"},ModernClient=new(){Native=new(){PackageSha256=bundle}},
                RetailCompatibility=JsonSerializer.SerializeToElement(new[]{current}) };
            foreach (var source in new[]{"",before,after})
                Assert(RetailPatcher.UpdateTarget(feed,region,new(source,after,"different")).Version == after);
            try { RetailPatcher.UpdateTarget(feed,region,new(after,"30270101_0","different")); throw new Exception("Unknown update"); }
            catch(IOException) { }
            try { RetailPatcher.UpdateTarget(feed,region,new("30270101_0",after,"different")); throw new Exception("Downgrade"); }
            catch(IOException) { }
            void ExpectBlocked(string? local, bool play, string message)
            {
                try { RetailCompatibility.Select(feed,region,local,play); throw new Exception("Unapproved version"); }
                catch(IOException e) when(e.Message==message) { }
            }
            foreach (var source in new[]{"",before})
            {
                ExpectBlocked(source,true,RetailCompatibility.UpdateRequired);
                ExpectBlocked(source,false,RetailCompatibility.Hold);
            }
            ExpectBlocked(null,true,RetailCompatibility.Hold);
            ExpectBlocked("30270101_0",true,RetailCompatibility.Hold);
            foreach (var invalid in new[]{current with {Version=null!},current with {Schema=2}})
            {
                feed.RetailCompatibility=JsonSerializer.SerializeToElement(new[]{invalid});
                ExpectBlocked(before,true,RetailCompatibility.Hold);
            }
            feed.RetailCompatibility=JsonSerializer.SerializeToElement(new[]{current,current with {Version=before}});
            ExpectBlocked(after,true,RetailCompatibility.Hold);
            ExpectBlocked(before,true,RetailCompatibility.Hold);
        }
        Console.WriteLine("Quiet setup, patch staging, digests, rollback, restart recovery, version commit and region checks passed.");
    }
}
