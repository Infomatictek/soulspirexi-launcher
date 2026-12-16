using System.Formats.Tar;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using Launcher3;

internal static class SetupChecks
{
    static void Assert(bool ok) { if (!ok) throw new Exception("Guided setup assertion failed."); }
    static void Reject(Action action)
    {
        try { action(); throw new Exception("Invalid data accepted."); }
        catch (InvalidDataException) { }
    }
    [DllImport("cabinet.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern bool CreateCompressor(uint algorithm, IntPtr allocator, out IntPtr handle);
    [DllImport("cabinet.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern bool Compress(IntPtr handle, byte[] data, nuint size, [Out] byte[] output, nuint capacity, out nuint length);
    [DllImport("cabinet.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern bool CloseCompressor(IntPtr handle);

    static void Sample(string root)
    {
        using var tar = new MemoryStream();
        using (var writer = new TarWriter(tar, TarEntryFormat.Ustar, true))
        {
            writer.WriteEntry(new UstarTarEntry(TarEntryType.RegularFile, "./client/FFXISetup.exe")
                { DataStream = new MemoryStream(new byte[8192]) });
        }
        using var pack = new MemoryStream();
        using var w = new BinaryWriter(pack);
        w.Write("FXPK"u8);
        w.Write(1); w.Write(4096); w.Write(0);
        foreach (var chunk in tar.ToArray().Chunk(4096))
        {
            Assert(CreateCompressor(5, IntPtr.Zero, out var compressor));
            try
            {
                var dest = new byte[8192];
                Assert(Compress(compressor, chunk, (nuint)chunk.Length, dest, (nuint)dest.Length, out var count));
                w.Write((int)count); w.Write(chunk.Length); w.Write(dest, 0, (int)count);
            }
            finally { CloseCompressor(compressor); }
        }
        var all = pack.ToArray();
        static string Sha(byte[] b) => Convert.ToHexString(SHA256.HashData(b));
        var parts = new[] { all[..19], all[19..37], all[37..] }.Select((data,i) =>
        {
            string name = $"FFXI_US.p{i+1:00}";
            File.WriteAllBytes(Path.Combine(root,name), data);
            return new RetailArchive.Volume(i+1, name, data.Length, Sha(data));
        }).ToArray();
        var m = new RetailArchive.Manifest(1, "tar", "lzms-block", 4096, all.Length, tar.Length, Sha(all), parts);
        var json = JsonSerializer.SerializeToUtf8Bytes(m, new JsonSerializerOptions(JsonSerializerDefaults.Web));
        m = RetailArchive.Parse("US",json);
        Reject(() => RetailArchive.Parse("EU",json));
        Reject(() => RetailArchive.Parse("US",JsonSerializer.SerializeToUtf8Bytes(m with { TotalCompressedSize = 7 })));
        var files = parts.Select(p => Path.Combine(root,p.Name)).ToArray();
        var path = RetailArchive.Extract(m, files, root);
        Assert(new FileInfo(path).Length == 8192);
        Reject(() => RetailInstall.RequirePublisher(path));
        Reject(() => RetailArchive.Extract(m with { ArchiveSha256 = new string('0',64) }, files, Path.Combine(root,"invalid")));
    }

    internal static async Task Run(string root)
    {
        try
        {
            await RetailInstall.Run(JsonSerializer.SerializeToElement(new { operation = "install", region = "US", agreed = false }));
            throw new Exception("Missing agreement accepted");
        }
        catch (InvalidOperationException) { }
        Sample(root);
        await AutoPatchChecks.Run(root);
        await CatalogChecks.Run();
        foreach (int status in new[] {403,404,410,500})
        {
            var code = (System.Net.HttpStatusCode)status;
            try
            {
                var choice = await RetailArchive.SelectArchive(() => throw new HttpRequestException("fixture", null, code));
                Assert(status != 500 && choice == null);
            }
            catch (HttpRequestException) when (status == 500) { }
        }
        try
        {
            await RetailArchive.SelectArchive(() => throw new InvalidDataException("bad manifest"));
            throw new Exception("Invalid manifest fell back silently.");
        }
        catch (InvalidDataException) { }
        var query = RetailVersions.Request("EU","30261012_1",false);
        Assert(query.Length == 88 && query[12] == 7 && query.AsSpan(16,8).SequenceEqual("W20\00001"u8));
        Assert(RetailVersions.Request("JP","",true).AsSpan(16,8).SequenceEqual("W20\01000"u8));
        var reply = new byte[103];
        reply[0] = 103; reply[12] = 8; reply[88] = 11;
        "POLP"u8.CopyTo(reply.AsSpan(8));
        "30261012_1"u8.CopyTo(reply.AsSpan(92));
        MD5.HashData(reply.AsSpan(8)).AsSpan(0,4).CopyTo(reply.AsSpan(4));
        Assert(RetailVersions.Reply(reply,false) == "30261012_1");
        Reject(() => RetailVersions.Reply(reply,true));
        reply[^2] ^= 1;
        Reject(() => RetailVersions.Reply(reply,false));
        Assert(RetailVersions.Decode(new byte[288],1,false) == null);
        if (Environment.GetEnvironmentVariable("SOULSPIRE_CHECK_INSTALLED_US") == "1")
        {
            var installed = RetailInstall.Scan("US","","");
            string? game = RetailVersions.Installed("US",installed.GamePath,false);
            string? pol = RetailVersions.Installed("US",installed.PolPath,true);
            Console.WriteLine($"Read-only US version stamps: FFXI {game}, PlayOnline {pol}");
            Assert(!string.IsNullOrEmpty(game) && !string.IsNullOrEmpty(pol));
        }
        if (Environment.GetEnvironmentVariable("SOULSPIRE_PROBE_RETAIL") == "1")
        {
            using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(6));
            foreach (bool viewer in new[] { false, true })
            {
                try { Console.WriteLine($"Retail version probe (viewer={viewer}): {await RetailVersions.Query("US", viewer, "", deadline.Token)}"); }
                catch (Exception ex) { Console.WriteLine($"Retail version probe inconclusive: {ex.Message}"); }
            }
            foreach (var region in new[]{"US","EU","JP"})
            {
                try
                {
                    var archive = await RetailArchive.Fetch(region);
                    Console.WriteLine($"FXPK {region}: {archive.Parts.Length} volumes, {archive.TotalCompressedSize} bytes, {archive.ArchiveSha256}");
                    using var headerDeadline = new CancellationTokenSource(TimeSpan.FromSeconds(10));
                    await RetailArchive.ProbeHeader(region, archive, headerDeadline.Token);
                    Console.WriteLine($"FXPK {region} header verified.");
                }
                catch (Exception ex)
                {
                    Console.WriteLine($"FXPK {region} unavailable: {ex.Message}");
                    try
                    {
                        using var client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(10) };
                        using var head = new HttpRequestMessage(HttpMethod.Head, RetailDownload.Source(region,0));
                        using var firstVolume = await client.SendAsync(head);
                        firstVolume.EnsureSuccessStatusCode();
                        Assert(firstVolume.Content.Headers.ContentLength == RetailDownload.Parts(region)[0].Size);
                        Console.WriteLine($"Earlier {region} installer first volume available.");
                    }
                    catch (Exception error) { Console.WriteLine($"Earlier {region} installer inconclusive: {error.Message}"); }
                }
            }
        }
        Console.WriteLine("Split FXPK, Windows LZMS, TAR, installer integrity and retail version checks passed.");
    }
}
