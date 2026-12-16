using Launcher3;
using System.Security.Cryptography;

internal static class CatalogChecks
{
    internal static async Task Run()
    {
        if(Environment.GetEnvironmentVariable("SOULSPIRE_CHECK_INSTALLED_US")=="1")
        {
            var state=RetailInstall.Scan("US","","");
            foreach(string folder in new[]{state.GamePath,state.PolPath})
            {
                var list=RetailCatalog.Parse(File.ReadAllBytes(Path.Combine(folder,"patch.cfg")),"US");
                Console.WriteLine($"Local retail catalog: {list.Count} targets, {list.Count(e=>e.Program)} program files");
                var first=list.First(e=>e.Name=="patch.txt");
                if(!first.Matches(File.ReadAllBytes(Path.Combine(folder,first.Name)))) throw new Exception("Invalid patch metrics.");
            }
        }
        if(Environment.GetEnvironmentVariable("SOULSPIRE_PROBE_RETAIL")!="1") return;
        // Never run downloaded files or touch registered installations.
        if(Environment.GetEnvironmentVariable("SOULSPIRE_PATCH_SMOKE")!="1") return;
        using var limit=new CancellationTokenSource(TimeSpan.FromMinutes(3));
        await Task.WhenAll((from region in new[]{"US","JP"} from viewer in new[]{true,false} select Probe(region,viewer,limit.Token)));
    }

    static async Task Probe(string region,bool viewer,CancellationToken token)
    {
        string id=region+(viewer?"-viewer":"-game");
        try
        {
            using var wire=new RetailWire(region,viewer);
            string stamp=await RetailVersions.Query(region,viewer,"",token);
            byte[] cfg=await wire.Catalog(token);
            Console.WriteLine($"Catalog {id} {stamp} {Convert.ToHexString(SHA256.HashData(cfg))}");
            var pins=RetailPins.Find(region,viewer,stamp);
            if(pins==null || pins.Hash!=Convert.ToHexString(SHA256.HashData(cfg)))
                throw new InvalidDataException("Regional catalog is not approved.");
            var list=RetailCatalog.Parse(cfg,region);
            Console.WriteLine($"Parsed {id} {list.Count} files, {list.Count(e=>e.Program)} programs, {list.Max(e=>e.Size)} largest");
            foreach(var item in list.Where(e=>e.Program || e.Name=="patch.txt").OrderBy(e=>e.Packed))
            {
                var digest=Convert.ToHexString(SHA256.HashData(await wire.Fetch(item,token)));
                if(!pins.Files.TryGetValue(item.Name,out var expected) || digest!=expected)
                    throw new InvalidDataException("Program verification failed: "+item.Name);
            }
            Console.WriteLine($"Verified range responses {id}");
            if(region!="US") return;
            string old=viewer?"20260929_0":"30261102_0";
            var delta=list.Where(e=>RetailPatcher.Newer(e.Stamp,old,viewer)).ToList();
            long bytes=delta.Sum(e=>(long)e.Packed);
            Console.WriteLine($"Delta {id} {delta.Count} entries {bytes} bytes");
            if(bytes>256L<<20 || delta.Count>2000 || delta.Count==0) return;
            var scratch=Directory.CreateTempSubdirectory("Soulspire-Retail-Test-");
            try
            {
                File.WriteAllBytes(Path.Combine(scratch.FullName,"patch.ver"),RetailVersions.Record(old,viewer?1000UL:1UL,viewer));
                await RetailPatcher.StageAndCommit(region,viewer,scratch.FullName,old,stamp,pins,cfg);
                if(RetailVersions.Installed(region,scratch.FullName,viewer)!=stamp)
                    throw new InvalidDataException("Unexpected applied version.");
                foreach(var entry in delta.Where(e=>!e.Optional))
                    if(!entry.Matches(File.ReadAllBytes(NativeSync.Safe(scratch.FullName,entry.Name))))
                        throw new InvalidDataException("Patched file failed readback.");
                Console.WriteLine($"Verified disposable update {id} {old} to {stamp}");
            }
            finally { scratch.Delete(true); }
        }
        catch(Exception e) { Console.WriteLine($"Catalog probe {id} inconclusive: {e.Message}"); throw; }
    }
}
