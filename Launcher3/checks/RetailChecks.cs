using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text.Json;
using Launcher3;
using Microsoft.Win32;

internal static class RetailChecks
{
    static void Verify(bool ok, string description)
    {
        if (!ok) throw new InvalidDataException(description);
    }

    sealed class Stub(Func<HttpRequestMessage, HttpResponseMessage> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
            => Task.FromResult(send(request));
    }

    internal static async Task Run(string root)
    {
        using var probe = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(12) };
        foreach (string region in new[] { "US", "EU", "JP" })
        {
            var parts = RetailDownload.Parts(region);
            Verify(parts.Length == 5 && parts.All(p => p.Size > 0 && Convert.FromHexString(p.Sha).Length == 32), "Bad pins");
            Verify(parts.Sum(p => p.Size) > int.MaxValue, "Installer size truncated");
            if (Environment.GetEnvironmentVariable("SOULSPIRE_PROBE_RETAIL") == "1")
                for (int i = 0; i < parts.Length; i++)
                {
                    try
                    {
                        using var request = new HttpRequestMessage(HttpMethod.Head, RetailDownload.Source(region, i));
                        using var reply = await probe.SendAsync(request, HttpCompletionOption.ResponseHeadersRead);
                        bool match = reply.StatusCode == HttpStatusCode.OK && reply.Content.Headers.ContentLength == parts[i].Size;
                        Console.WriteLine($"FFXI archive {region} part {i+1}: HTTP {(int)reply.StatusCode}, size match {match}, ranges {reply.Headers.AcceptRanges}");
                        if (!match) break;
                    }
                    catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException)
                    {
                        Console.WriteLine($"FFXI archive {region} probe inconclusive: {ex.Message}");
                        break;
                    }
                }
        }
        Verify(RetailInstall.Key("JP") == @"SOFTWARE\PlayOnline\InstallFolder", "Wrong regional key");
        try { RetailInstall.Key("../"); throw new Exception("Invalid region accepted"); }
        catch (InvalidDataException) { }
        try
        {
            await RetailInstall.Run(JsonSerializer.SerializeToElement(new { region = "US", operation = "download", agreed = false }));
            throw new Exception("Missing agreement accepted");
        }
        catch (InvalidOperationException) { }
        var file = Path.Combine(root, "vol");
        byte[] data = [1,2,3,4,5];
        var part = new RetailDownload.Part(data.Length, Convert.ToHexString(SHA256.HashData(data)));
        var uri = new Uri("https://fixture.invalid/vol");
        long done = 0;
        async Task Get(Func<HttpRequestMessage,HttpResponseMessage> handler, string target)
        {
            using var client = new HttpClient(new Stub(handler));
            await RetailDownload.GetPart(client, uri, target, part, n => done += n, CancellationToken.None);
        }
        HttpResponseMessage Full(byte[] bytes) => new(HttpStatusCode.OK) { Content = new ByteArrayContent(bytes) };
        File.WriteAllBytes(file + ".partial", data[..2]);
        await Get(req =>
        {
            Verify(req.Headers.Range?.Ranges.Single().From == 2, "Wrong resume offset");
            var response = new HttpResponseMessage(HttpStatusCode.PartialContent) { Content = new ByteArrayContent(data[2..]) };
            response.Content.Headers.ContentRange = new ContentRangeHeaderValue(2, 4, 5);
            return response;
        }, file);
        Verify(done == 5 && File.ReadAllBytes(file).SequenceEqual(data), "Resume failed");
        await Get(_ => throw new Exception("Verified cache downloaded twice"), file);
        File.WriteAllBytes(file + "2.partial", [0]);
        await Get(_ => Full(data), file + "2");
        Verify(File.ReadAllBytes(file + "2").SequenceEqual(data), "Range fallback failed");
        try { await Get(_ => Full([0,0,0,0,0]), file + "bad"); throw new Exception("Bad hash accepted"); }
        catch (InvalidDataException) { }
        Verify(!File.Exists(file + "bad"), "Published corrupt volume");
        try { await Get(_ => new HttpResponseMessage(HttpStatusCode.Redirect), file + "redirect"); throw new Exception("Redirect accepted"); }
        catch (IOException) { }
        File.WriteAllBytes(file + "wrong.partial", [1]);
        try
        {
            await Get(_ => new HttpResponseMessage(HttpStatusCode.PartialContent) { Content = new ByteArrayContent(data[1..]) }, file + "wrong");
            throw new Exception("Missing range accepted");
        }
        catch (IOException) { }
        Verify(!RetailInstall.Game(root), "Empty folder accepted");
        Directory.CreateDirectory(Path.Combine(root, "ROM", "0"));
        foreach (var name in new[] { "ROM/0/0.DAT", "FFXiMain.dll", "FTABLE.DAT", "VTABLE.DAT" })
            File.WriteAllBytes(Path.Combine(root, name), [1]);
        Verify(RetailInstall.Game(root), "Game files not detected");
        File.WriteAllBytes(Path.Combine(root, "patch.txt"), data);
        File.WriteAllText(Path.Combine(root, "patch.cfg"), "file patch.txt {\n30261006_0 4 x\n30261102_0 5 x\n}\n");
        Verify(RetailInstall.VersionLabel(root) == "30261102_0", "Local version missing");
        File.AppendAllText(Path.Combine(root, "patch.txt"), "!");
        Verify(RetailInstall.VersionLabel(root) == "Unknown", "Unmatched version reported");
        try { RetailInstall.RequirePublisher(file); throw new Exception("Unsigned executable accepted"); }
        catch (InvalidDataException) { }
        Console.WriteLine("Retail archive, consent, region, cache, resume, tamper, detection and publisher checks passed.");
        if (Environment.GetEnvironmentVariable("SOULSPIRE_CHECK_RETAIL_REGISTRY") == "1")
        {
            string name = @"Software\SoulspireXI-Checks-" + Guid.NewGuid().ToString("N");
            using var hkcu = RegistryKey.OpenBaseKey(RegistryHive.CurrentUser, RegistryView.Registry32);
            using var test = hkcu.CreateSubKey(name, true, RegistryOptions.Volatile);
            try
            {
                test.SetValue("other", "keep");
                RetailInstall.WritePair(test, "Game", "Viewer");
                Verify((string?)test.GetValue("other") == "keep" && (string?)test.GetValue("0001") == "Game" &&
                    (string?)test.GetValue("1000") == "Viewer", "Registration mismatch");
                Console.WriteLine("Isolated registry write passed.");
            }
            finally { hkcu.DeleteSubKey(name); }
        }
        if (Environment.GetEnvironmentVariable("SOULSPIRE_CHECK_INSTALLED_US") == "1")
        {
            var state = RetailInstall.Scan("US", "", "");
            Verify(state.Registered, "Expected registered US installation");
            RetailInstall.RequirePublisher(Path.Combine(state.GamePath, "polboot.exe"));
            RetailInstall.RequirePublisher(Path.Combine(state.PolPath, "pol.exe"));
            Console.WriteLine($"Registered US client found. Manifest {state.Build}, viewer {state.PolVersion}, both signatures verified.");
        }
    }
}
