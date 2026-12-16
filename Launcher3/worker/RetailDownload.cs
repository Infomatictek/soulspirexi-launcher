using System.Diagnostics;
using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using static Launcher3.Worker;

namespace Launcher3;

internal static class RetailDownload
{
    // Size and digest observations only, from Offset437/FFXI-Crystal-Launcher
    // 6087c189d826faa9b98df9049de6e9a5234ae7db, src/installer.rs. Fail closed
    // if the legacy CDN archives change. Only Square Enix hosts are used.
    internal record Part(long Size, string Sha);
    internal static Part[] Parts(string region) => region switch
    {
        "US" => [
            new(1_610_626_088, "8b7abd42aa7c3cc4378f1fa02e3ea1e6019d2041bc8b77931f03a3f8202ceec9"),
            new(1_610_612_736, "e2a0fb85cc33b82bcf40d84bf7b8c6d87e75aaaa7560598479711f3138c7da46"),
            new(1_610_612_736, "ec582b38c52a6656cef569a89457d61d06bf722ad474dc929407bc5688c71983"),
            new(1_610_612_736, "55cc35ee76fae44a2b02d57bd1883aaea535fff39761b995b57bb99c28602013"),
            new(1_291_746_416, "675fa16fdb18ee711174a4f6b5521b1d158786540d28cb4348cce56e16a7f903"),
        ],
        "EU" => [
            new(1_610_626_088, "05b882953f57831cd39af2b3fa042fdc828f84b58f0fd4b3c5aefc63753dbf69"),
            new(1_610_612_736, "6051a2fe46e9f347f92e3ffa852cb43929d4795546c04e34c74f0761226d111e"),
            new(1_610_612_736, "9566805eec715a8d3db4fbf79d810381582134fa1d8445fab1924e0e339cb771"),
            new(1_610_612_736, "1ebcaba1c0ffc7dc1b57ea7a87e255f6d8dbfd472152322052045611b5c60670"),
            new(1_292_087_528, "b08895bf20f6c5b19cbea98b6b09f5669540c496b7d86ff0db725b9c3b7ad034"),
        ],
        "JP" => [
            new(1_610_626_088, "6e843cfa63cf3e04a0452dcacd2b587236ecd37876bb4a0e8802699ee6ebe697"),
            new(1_610_612_736, "ee050f2c54959495adb834bb87450fe60131a146e09e744d94181fc3e8fafe32"),
            new(1_610_612_736, "920b972e3df031718c866ff1a501d6cf26e385f56b30591264965faf647a84e5"),
            new(1_610_612_736, "63e2d56dc5c321f9e7f58671466c15382aae1f90515c7c6205024fb420717250"),
            new(1_339_572_151, "b5e8081da12bd5049e02e0ebde92651baa2f58afb58463804ac53eecb8c7674f"),
        ],
        _ => throw new InvalidDataException("Unsupported region.")
    };

    static readonly HttpClient Client = new(new HttpClientHandler { AllowAutoRedirect = false })
        { Timeout = TimeSpan.FromSeconds(40) };

    internal static async Task<bool> Matches(Stream input, Part part, CancellationToken ct)
    {
        if (input.Length != part.Size) return false;
        input.Position = 0;
        var bytes = await SHA256.HashDataAsync(input, ct);
        return Convert.ToHexString(bytes).Equals(part.Sha, StringComparison.OrdinalIgnoreCase);
    }

    internal static async Task GetPart(HttpClient client, Uri url, string file, Part part,
        Action<long> advance, CancellationToken ct)
    {
        if (File.Exists(file))
        {
            using var current = File.OpenRead(file);
            if (!await Matches(current, part, ct))
                throw new InvalidDataException($"Unexpected cached file. Move {file} out of the cache and retry.");
            advance(part.Size);
            return;
        }
        var tmp = NativeSync.Safe(Path.GetDirectoryName(file)!, Path.GetFileName(file) + ".partial");
        await using (var output = new FileStream(tmp, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None, 131072, true))
        {
            if (output.Length > part.Size) throw new InvalidDataException("Unexpected partial installer size.");
            long offset = output.Length;
            if (offset < part.Size)
            {
                using var request = new HttpRequestMessage(HttpMethod.Get, url);
                if (offset > 0) request.Headers.Range = new RangeHeaderValue(offset, null);
                using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct);
                var range = response.Content.Headers.ContentRange;
                if (response.StatusCode == HttpStatusCode.OK) offset = 0;
                else if (response.StatusCode != HttpStatusCode.PartialContent || range?.Unit != "bytes" ||
                    range.From != offset || range.To != part.Size - 1 || range.Length != part.Size)
                    throw new IOException("Archive unavailable. Use the official downloader on the license page.");
                if (response.Content.Headers.ContentLength != part.Size - offset)
                    throw new InvalidDataException("Archive changed. Use the official downloader.");
                output.Position = offset;
                advance(offset);
                await using var body = await response.Content.ReadAsStreamAsync(ct);
                var buffer = new byte[131072];
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
                while (output.Position < part.Size)
                {
                    Checkpoint();
                    timeout.CancelAfter(TimeSpan.FromSeconds(60));
                    int n = await body.ReadAsync(buffer, timeout.Token);
                    timeout.CancelAfter(Timeout.Infinite);
                    if (n == 0 || output.Position + n > part.Size) throw new IOException("Incomplete installer. Retry to resume.");
                    await output.WriteAsync(buffer.AsMemory(0, n), ct);
                    advance(n);
                }
                await output.FlushAsync(ct);
            }
            else advance(offset);
            if (!await Matches(output, part, ct))
            {
                output.SetLength(0);
                throw new InvalidDataException("Installer checksum failed. Retry or use the official downloader.");
            }
        }
        File.Move(tmp, file);
    }

    internal static string Folder(string region) => NativeSync.Safe(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SoulspireXI/FFXI/" + region);
    static string Name(string region, int index) => $"FFXIFullSetup_{region}.part{index + 1}." + (index == 0 ? "exe" : "rar");

    internal static Uri Source(string region, int i) =>
        new($"https://gdl.square-enix.com/ffxi/download/{region.ToLowerInvariant()}/{Name(region, i)}");

    internal static async Task Download(string region)
    {
        var parts = Parts(region);
        string dir = Folder(region);
        Directory.CreateDirectory(dir);
        using var gate = File.Open(NativeSync.Safe(dir, "download.lock"), FileMode.OpenOrCreate, FileAccess.Write, FileShare.None);
        long total = parts.Sum(p => p.Size), completed = 0, last = -250;
        var clock = Stopwatch.StartNew();
        var mutex = new object();
        void Advance(long count)
        {
            lock (mutex)
            {
                completed += count;
                var now = clock.ElapsedMilliseconds;
                if (now - last < 250 && completed < total) return;
                last = now;
                Send(new { progress = $"FFXI {region} · {completed / 1e9:F2} of {total / 1e9:F2} GB", completed, total, received = completed, speed = 0 });
            }
        }
        var files = Enumerable.Range(0, parts.Length).Select(i => NativeSync.Safe(dir, Name(region, i))).ToArray();
        long remaining = total;
        for (int i = 0; i < files.Length; ++i)
        {
            var candidate = File.Exists(files[i]) ? files[i] : files[i] + ".partial";
            if (File.Exists(candidate)) remaining -= Math.Min(parts[i].Size, new FileInfo(candidate).Length);
        }
        if (new DriveInfo(dir).AvailableFreeSpace < remaining + 128L * 1024 * 1024)
            throw new IOException($"Free up {remaining / 1e9:F1} GB for the archives on {Path.GetPathRoot(dir)}. Setup needs additional space.");
        await Parallel.ForEachAsync(Enumerable.Range(0, parts.Length),
            new ParallelOptions { MaxDegreeOfParallelism = 3, CancellationToken = Token },
            async (i, ct) => await GetPart(Client, Source(region, i),
                files[i], parts[i], Advance, ct));
    }

    internal static ProcessStartInfo Extractor(string archive,string? output,string sevenZip)
    {
        var dir=Path.GetDirectoryName(archive)!;
        if(output!=null && File.Exists(sevenZip))
            return new ProcessStartInfo(sevenZip)
            {
                WorkingDirectory=dir,UseShellExecute=false,CreateNoWindow=true,
                ArgumentList={"x","-y","-bd","-o"+output,"--",archive}
            };
        var info=new ProcessStartInfo(archive) { WorkingDirectory=dir,UseShellExecute=true };
        if(output!=null)
        {
            info.ArgumentList.Add("-s1");
            info.ArgumentList.Add("-d"+output);
        }
        return info;
    }

    internal static async Task Extract(string region,string? output=null)
    {
        var parts = Parts(region);
        var dir = Folder(region);
        var holds = new List<FileStream>();
        try
        {
            for (int i = 0; i < parts.Length; ++i)
            {
                var data = File.OpenRead(NativeSync.Safe(dir, Name(region, i)));
                holds.Add(data);
                if (!await Matches(data, parts[i], Token)) throw new InvalidDataException("Installer verification failed.");
            }
            Token.ThrowIfCancellationRequested();
            try
            {
                var sevenZip=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),"7-Zip","7z.exe");
                using var process = Process.Start(Extractor(holds[0].Name,output,sevenZip))
                    ?? throw new IOException("Could not start the extractor.");
                await process.WaitForExitAsync();
                Token.ThrowIfCancellationRequested();
                if (process.ExitCode != 0) throw new IOException("Extraction did not finish.");
            }
            catch (System.ComponentModel.Win32Exception e) when (e.NativeErrorCode == 1223)
            {
                throw new IOException("Windows approval was declined. Your downloads are saved.");
            }
        }
        finally { foreach (var data in holds) data.Dispose(); }
    }
}
