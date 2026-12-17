using System.Collections.Concurrent;
using System.Security.Cryptography;
using System.Text.Json;
using static Launcher3.RetailArchive;

namespace Launcher3;

internal static class RetailPatcher
{
    // On-disk opt-in is per launcher profile, region and installation pair.
    record Selection(string Region,string Game,string Viewer);
    internal static bool Enabled(string home,string region,RetailInstall.State s,bool? enabled=null)
    {
        if(!s.Registered) return false;
        var file=NativeSync.Safe(home,"retail-updates.json");
        var selection=new Selection(region,s.GamePath,s.PolPath);
        if(enabled.HasValue)
        {
            if(!enabled.Value) { File.Delete(file); return false; }
            var temp=NativeSync.Safe(home,Guid.NewGuid().ToString("N")+".tmp");
            using(var f=File.Open(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None))
                JsonSerializer.Serialize(f,selection);
            File.Move(temp,file,true);
        }
        if(!File.Exists(file)) return false;
        try { return JsonSerializer.Deserialize<Selection>(File.ReadAllBytes(file))==selection; }
        catch(JsonException) { return false; }
    }

    internal static bool Pending(RetailInstall.State s) =>
        RetailTransaction.Pending(s.GamePath) || RetailTransaction.Pending(s.PolPath);

    internal static async Task<RetailVersions.Pair> Apply(string region,RetailInstall.State state, Func<Task<SoulspireLauncher.Models.LauncherManifest>> approved)
    {
        if(!state.Registered) throw new IOException("Use the registered FFXI and PlayOnline folders to update.");
        RetailInstall.RequireIdle();
        foreach(string path in new[]{state.PolPath,state.GamePath})
            if(RetailTransaction.Pending(path))
            {
                Report("sync","Restoring the interrupted retail update…");
                using var recover=new RetailTransaction(path);
            }
        var pair=await RetailVersions.Check(region,state.GamePath,state.PolPath);
        if (pair.Game.Remote == null || pair.Viewer.Remote == null)
            return pair;
        if (!Newer(pair.Game.Remote,pair.Game.Local ?? "",false) && !Newer(pair.Viewer.Remote,pair.Viewer.Local ?? "",true))
            return pair;
        Report("sync","Checking game compatibility");
        var manifest = await approved();
        RetailCompatibility next;
        try { next = UpdateTarget(manifest,region,pair.Game); }
        catch (IOException) when (!string.IsNullOrEmpty(pair.Game.Local))
        {
            RetailCompatibility.Select(manifest,region,pair.Game.Local).Verify(state.GamePath);
            Report("sync",RetailCompatibility.Hold);
            return pair;
        }
        // An older install is only a source for the patch transaction. Product
        // verifies the entire signed destination profile before committing it.
        if (pair.Game.Local == next.Version) next.Verify(state.GamePath);
        Report("sync","Preparing game updates");
        var viewer=await Product(region,true,state.PolPath,pair.Viewer,null);
        var game=await Product(region,false,state.GamePath,pair.Game,next);
        return new(game,viewer);
    }

    internal static RetailCompatibility UpdateTarget(SoulspireLauncher.Models.LauncherManifest manifest,
        string region, RetailVersions.Result game)
    {
        var target = RetailCompatibility.Select(manifest,region,game.Remote);
        if (game.Local == null || (game.Local != target.Version && !Newer(target.Version,game.Local,false)))
            throw new IOException(RetailCompatibility.Hold);
        return target;
    }

    internal static bool Newer(string remote,string local,bool viewer)
    {
        if(!RetailVersions.Valid(remote,viewer)) return false;
        if(local=="") return true;
        if(!RetailVersions.Valid(local,viewer)) return false;
        int cmp=string.CompareOrdinal(remote,0,local,0,8);
        if(cmp!=0) return cmp>0;
        return ulong.TryParse(remote[9..],out var a) && ulong.TryParse(local[9..],out var b)
            ? a>b : string.CompareOrdinal(remote[9..],local[9..])>0;
    }

    static async Task<RetailVersions.Result> Product(string region,bool viewer,string path,RetailVersions.Result v,RetailCompatibility? profile)
    {
        string product=viewer?"PlayOnline":"FFXI";
        if(v.Remote is not string stamp || v.Local is not string local || !Newer(stamp,local,viewer)) return v;
        var pins=profile?.Pins ?? RetailPins.Find(region,viewer,stamp);
        if(pins==null) throw new IOException($"This {product} release is newer than the verified catalog. Update Soulspire or use PlayOnline.");
        Report("sync","Verifying the "+product+" update list…");
        using var wire=new RetailWire(region,viewer);
        var cfg=await wire.Catalog(Worker.Token);
        return await StageAndCommit(region,viewer,path,local,stamp,pins,cfg,validate:profile==null ? null : () => profile.Verify(path));
    }

    internal static async Task<RetailVersions.Result> StageAndCommit(string region,bool viewer,string path,
        string local,string stamp,RetailPins pins,byte[] cfg,
        Func<RetailCatalog.Entry,CancellationToken,Task<byte[]>>? fetch=null, Action? validate=null)
    {
        if(!Newer(stamp,local,viewer)) throw new InvalidDataException("Refusing retail downgrade.");
        string product=viewer?"PlayOnline":"FFXI";
        if(Convert.ToHexString(SHA256.HashData(cfg))!=pins.Hash)
            throw new InvalidDataException("The "+product+" file list changed. No files were installed.");
        var entries=RetailCatalog.Parse(cfg,region);
        var files=new ConcurrentQueue<RetailCatalog.Entry>();
        using var tx=new RetailTransaction(path);
        if(File.Exists(tx.Target(".xi-updater/transaction.json")))
            throw new IOException("An earlier update is unfinished. Finish it in PlayOnline before continuing.");
        int checkedCount=0;
        var opts=new ParallelOptions{MaxDegreeOfParallelism=3,CancellationToken=Worker.Token};
        Report("sync","Checking changed "+product+" files…");
        Parallel.ForEach(entries,opts,e=>
        {
            Worker.Checkpoint();
            if(!Newer(e.Stamp,local,viewer) && local!="" && RetailVersions.Valid(e.Stamp,viewer)) return;
            string target=tx.Target(e.Name);
            if(File.Exists(target))
            {
                if(Matches(target,e,pins)) return;
            }
            else if(e.Optional && !e.Name.StartsWith("patchfiles/PlayOnlineViewer/viewer/com/",StringComparison.OrdinalIgnoreCase)) return;
            if(File.Exists(target+".tmp2")) throw new IOException("Finish the pending PlayOnline update first.");
            files.Enqueue(e);
            if(Interlocked.Increment(ref checkedCount)%250==0) Report("sync",$"Checking {product} · {checkedCount} updates found");
        });

        var plan=files.OrderByDescending(e=>e.Packed).ToList();
        var remaining=plan.Where(e=>!Matches(tx.Stage(e.Name),e,pins)).ToArray();
        long required=remaining.Sum(e=>(long)e.Size)+cfg.Length+(64L<<20);
        if(new DriveInfo(path).AvailableFreeSpace<required)
            throw new IOException($"Free at least {required/1e9:F1} GB on {Path.GetPathRoot(path)} to stage the {product} update.");
        long total=remaining.Sum(e=>(long)e.Packed),done=0;
        int index=-1;
        long lastReport=0;
        using var stop=CancellationTokenSource.CreateLinkedTokenSource(Worker.Token);
        async Task Download()
        {
            using var client=new RetailWire(region,viewer);
            try
            {
                for(int i=Interlocked.Increment(ref index);i<remaining.Length;i=Interlocked.Increment(ref index))
                {
                    Worker.Checkpoint();
                    var e=remaining[i];
                    var data=fetch==null ? await client.Fetch(e,stop.Token) : await fetch(e,stop.Token);
                    VerifyProgram(data,e,pins);
                    tx.Put(e.Name,data);
                    long n=Interlocked.Add(ref done,e.Packed);
                    long now=Environment.TickCount64;
                    if(n!=total && now-Interlocked.Read(ref lastReport)<250) continue;
                    Interlocked.Exchange(ref lastReport,now);
                    Report("sync",$"Updating {product} · {n/1e6:F1} of {total/1e6:F1} MB",n,total);
                }
            }
            catch { stop.Cancel(); throw; }
        }
        if(remaining.Length!=0) await Task.WhenAll(Enumerable.Range(0,remaining.Max(e=>e.Size)>64<<20?1:4).Select(_=>Download()));
        Worker.Token.ThrowIfCancellationRequested();
        if(fetch==null) RetailInstall.RequireIdle();
        if(RetailVersions.Installed(region,path,viewer)!=local) throw new IOException("Installation changed during update.");
        Report("sync","Applying verified "+product+" files…");
        var names=new List<string>();
        foreach(var e in plan)
        {
            if(!Matches(tx.Stage(e.Name),e,pins)) throw new InvalidDataException("Damaged patch: "+e.Name);
            names.Add(e.Name);
        }
        if(viewer)
        {
            const string prefix="patchfiles/PlayOnlineViewer/viewer/com/";
            foreach(var e in entries.Where(e=>e.Name.StartsWith(prefix,StringComparison.OrdinalIgnoreCase)))
            {
                string file=e.Name[prefix.Length..];
                if(file is not ("app.dll" or "appEU.dll" or "polcore.dll" or "polcoreEU.dll")) continue;
                var source=names.Contains(e.Name)?tx.Stage(e.Name):tx.Target(e.Name);
                var live="viewer/com/"+file;
                if(!File.Exists(source) || Matches(tx.Target(live),e,pins)) continue;
                if(!Matches(source,e,pins))
                {
                    if(!names.Contains(e.Name)) continue;
                    throw new InvalidDataException("Unverified PlayOnline component.");
                }
                tx.Put(live,File.ReadAllBytes(source));
                names.Add(live);
            }
        }
        tx.Put("patch.cfg",cfg);
        tx.Put("patch.ver",RetailVersions.Record(stamp,RetailVersions.Seed(region,viewer),viewer));
        tx.Put("patch2.cfg","\nend\n\n"u8.ToArray());
        names.Add("patch.cfg");
        names.Add("patch2.cfg");
        names.Add("patch.ver");
        tx.Commit(names,validate:validate);
        return new(stamp,stamp,"current");
    }

    internal static void VerifyProgram(byte[] data,RetailCatalog.Entry e,RetailPins pins)
    {
        if((e.Program || e.Name=="patch.txt") && (!pins.Files.TryGetValue(e.Name,out var hash) || Convert.ToHexString(SHA256.HashData(data))!=hash))
            throw new InvalidDataException("Unverified program file: "+e.Name);
    }
    static bool Matches(string path,RetailCatalog.Entry e,RetailPins pins)
    {
        var f=new FileInfo(path);
        if(!f.Exists || f.Length!=e.Size) return false;
        var bytes=File.ReadAllBytes(path);
        if(!e.Matches(bytes)) return false;
        VerifyProgram(bytes,e,pins);
        return true;
    }
}
