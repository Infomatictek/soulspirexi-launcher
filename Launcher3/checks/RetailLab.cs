using Launcher3;
using SoulspireLauncher.Models;
using System.Reflection.PortableExecutable;
using System.Text.Json;

internal static class RetailLab
{
    internal static void TestInstalledProfile(string root)
    {
        // Exercise selection with a test-only manifest in memory. No approval or installation is written.
        string Hash(string file) => RetailTransaction.Hash(NativeSync.Safe(root,file));
        var version=RetailVersions.Installed("US",root,false)!;
        var pins=RetailPins.Find("US",false,version)!;
        using var input=File.OpenRead(NativeSync.Safe(root,"FFXiMain.dll"));
        using var pe=new PEReader(input);
        string bundle=new string('A',64);
        var profile=new RetailCompatibility(1,"US",version,"test",bundle,"test","test",Hash("FFXiMain.dll"),input.Length,
            (uint)pe.PEHeaders.CoffHeader.TimeDateStamp,(uint)pe.PEHeaders.PEHeader!.SizeOfImage,pins,
            new[]{"FTABLE.DAT","VTABLE.DAT","ROM/118/111.DAT"}.ToDictionary(x=>x,Hash));
        var manifest=new LauncherManifest { Registry=new(){Hash="test"},ModernClient=new(){Native=new(){PackageSha256=bundle}} };
        void Verify(params RetailCompatibility[] rows)
        {
            manifest.RetailCompatibility=JsonSerializer.SerializeToElement(rows);
            RetailCompatibility.Select(manifest,"US",version).Verify(root);
        }
        Verify(profile);
        foreach(var row in new[]{ profile with {Timestamp=0}, profile with {ImageSize=0},
            profile with {PackageSha256=new string('B',64)},profile with {IdentityHash="mismatch"},
            profile with {Sha256=new string('C',64)},profile with {Resources=new()},
            profile with {Pins=new RetailPins(pins.Hash,new(pins.Files) { ["missing-program.dll"]=bundle })} })
        {
            try { Verify(row); throw new Exception("Profile mismatch accepted"); }
            catch(IOException) { }
        }
        try { Verify(profile,profile); throw new Exception("Duplicate profile accepted"); }
        catch(IOException) { }
        Console.WriteLine("Installed profile metadata, registry, package, resource and ambiguity checks passed.");
    }

    internal static async Task Replay(string scratch, string previous, string current)
    {
        // Only read the user's backup and current files. All writes stay in a disposable test root.
        TestInstalledProfile(current);
        var old = Directory.EnumerateFiles(previous,"*",SearchOption.AllDirectories)
            .Select(p => Path.GetRelativePath(previous,p).Replace('\\','/')).ToList();
        foreach (var rel in old)
        {
            var dest = NativeSync.Safe(scratch,rel);
            Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
            File.Copy(NativeSync.Safe(previous,rel),dest);
        }
        var before=RetailVersions.Installed("US",scratch,false)!;
        var after=RetailVersions.Installed("US",current,false)!;
        if (!RetailPatcher.Newer(after,before,false) || string.IsNullOrEmpty(before))
            throw new Exception("Backup version missing");
        var pins=RetailPins.Find("US",false,after) ?? throw new Exception("Catalog missing");
        var cfg=File.ReadAllBytes(NativeSync.Safe(current,"patch.cfg"));
        await RetailPatcher.StageAndCommit("US",false,scratch,before,after,pins,cfg,
            (e,token)=>File.ReadAllBytesAsync(NativeSync.Safe(current,e.Name),token));
        var applied=JsonDocument.Parse(File.ReadAllBytes(NativeSync.Safe(scratch,".soulspire-retail/last.json")));
        var items=applied.RootElement.GetProperty("Items").EnumerateArray()
            .Select(i=>i.GetProperty("Name").GetString()!).ToArray();
        if (old.Except(items,StringComparer.OrdinalIgnoreCase).Any()) throw new Exception("Incomplete backup coverage");
        foreach (var rel in items)
            if (RetailTransaction.Hash(NativeSync.Safe(scratch,rel))!=RetailTransaction.Hash(NativeSync.Safe(current,rel)))
                throw new Exception("Applied file mismatch: "+rel);
        using var tx=new RetailTransaction(scratch);
        tx.Rollback();
        foreach (var rel in old)
            if (RetailTransaction.Hash(NativeSync.Safe(scratch,rel))!=RetailTransaction.Hash(NativeSync.Safe(previous,rel)))
                throw new Exception("Restore mismatch: "+rel);
        if (items.Except(old,StringComparer.OrdinalIgnoreCase).Any(f=>File.Exists(NativeSync.Safe(scratch,f))))
            throw new Exception("New file survived rollback");
        Console.WriteLine($"Verified {before} to {after}, {items.Length} changed, {old.Count} restored, {items.Length-old.Count} additions removed.");
    }

    // Runs only in the private test executable. Never use the registered installation as a patch target.
    internal static async Task Run(string action,string region,string root,string output,
        string? catalogs=null,string? sha=null)
    {
        var full=Path.TrimEndingDirectorySeparator(Path.GetFullPath(root));
        if (action is "apply" or "rollback")
        {
            var registered=RetailInstall.Scan(region,"","").GamePath;

            if (string.IsNullOrWhiteSpace(registered) ||
                (full+"\\").StartsWith(Path.TrimEndingDirectorySeparator(registered)+"\\",StringComparison.OrdinalIgnoreCase) ||
                !File.Exists(NativeSync.Safe(full,".soulspire-isolated-qa")))
                throw new IOException("Isolated QA installation required");
            RetailInstall.RequireIdle();
            using var recovery = new RetailTransaction(full);
            if (action=="rollback")
            {
                recovery.Rollback();
                return;
            }
        }
        var current=RetailVersions.Installed(region,root,false);
        if (string.IsNullOrEmpty(current)) throw new IOException("Missing installation");
        using var deadline=new CancellationTokenSource(TimeSpan.FromSeconds(15));
        var remote=await RetailVersions.Query(region,false,current,deadline.Token);
        var pins=RetailPins.Find(region,false,remote);
        // Private QA may consume the reviewed checkout's catalog before a new Checks build.
        // The regular worker accepts only the signed channel profile.
        if (catalogs!=null)
        {
            var source=File.ReadAllBytes(catalogs);
            if (Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(source))!=sha)
                throw new IOException("QA catalog changed");
            var key=(region=="JP"?"JP":"US")+"-game-"+remote;
            pins=JsonSerializer.Deserialize<Dictionary<string,RetailPins>>(source)!.GetValueOrDefault(key);
        }
        using var wire=new RetailWire(region,false);
        var cfg=await wire.Catalog(deadline.Token);
        string hash=Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(cfg));
        var delta=RetailCatalog.Parse(cfg,region).Where(e=>RetailPatcher.Newer(e.Stamp,current,false)).ToArray();
        var approved=pins!=null && pins.Hash==hash && pins.Files.ContainsKey("FFXiMain.dll");
        void Write() => File.WriteAllBytes(output,JsonSerializer.SerializeToUtf8Bytes(new {
            current, remote, hash, approved, changes=delta.Select(e=>new{e.Name,e.Size}) }));
        Write();
        if (action=="probe") return;
        if (action!="apply" || !approved) throw new IOException("Awaiting verified catalog");
        void Verify()
        {
            if (RetailVersions.Installed(region,full,false)!=remote ||
                RetailTransaction.Hash(NativeSync.Safe(full,"patch.cfg"))!=hash ||
                pins!.Files.Any(pair=>RetailTransaction.Hash(NativeSync.Safe(full,pair.Key))!=pair.Value))
                throw new IOException("QA version or program mismatch");
        }
        if (RetailPatcher.Newer(remote,current,false))
            await RetailPatcher.StageAndCommit(region,false,full,current,remote,pins!,cfg,validate:Verify);
        else Verify();
    }
}
