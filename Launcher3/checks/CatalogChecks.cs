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
        // Read-only interoperability checks. Keep only digests, never write or run downloaded files.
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
            var list=RetailCatalog.Parse(cfg,region);
            Console.WriteLine($"Parsed {id} {list.Count} files, {list.Count(e=>e.Program)} programs, {list.Max(e=>e.Size)} largest");
            foreach(var item in list.Where(e=>e.Program || e.Name=="patch.txt").OrderBy(e=>e.Packed))
            {
                var digest=Convert.ToHexString(SHA256.HashData(await wire.Fetch(item,token)));
                Console.WriteLine($"FileDigest {id} {digest} {item.Name}");
            }
            Console.WriteLine($"Verified range responses {id}");
        }
        catch(Exception e) { Console.WriteLine($"Catalog probe {id} inconclusive: {e.Message}"); }
    }
}
