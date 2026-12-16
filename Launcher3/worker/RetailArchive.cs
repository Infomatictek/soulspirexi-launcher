using System.Diagnostics;
using System.Formats.Tar;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using static Launcher3.Worker;

namespace Launcher3;

// Square Enix's Windows installer uses a split FXPK stream. Decode it as
// data with Windows' buffer-mode LZMS API. Never run a downloaded extractor.
internal static class RetailArchive
{
    internal record Volume(int Index, string Name, long Size, string Sha256);
    internal record Manifest(int FormatVersion, string Archive, string Compression, int BlockSize,
        long TotalCompressedSize, long TotalUncompressedSize, string ArchiveSha256, Volume[] Parts);

    // Send the FFXIDownloader v1 compatibility token and our own product
    // identity on both the manifest and every volume, including resumed GETs.
    static readonly HttpClient Client = new(new HttpClientHandler { AllowAutoRedirect = false })
    {
        Timeout = TimeSpan.FromSeconds(45), MaxResponseContentBufferSize = 128 * 1024,
        DefaultRequestHeaders = { UserAgent = { new("FFXIDownloader", "1.0"), new("SoulspireXI", "3.0") } }
    };

    static Uri Origin(string region)
    {
        _ = RetailInstall.Key(region);
        return new Uri($"https://download.playonline.com/installer/{region.ToLowerInvariant()}/");
    }

    internal static Manifest Parse(string region, byte[] json)
    {
        _ = Origin(region);
        var m = JsonSerializer.Deserialize<Manifest>(json, new JsonSerializerOptions(JsonSerializerDefaults.Web));
        static bool Digest(string? s) => s is { Length: 64 } && s.All(char.IsAsciiHexDigit);
        if (m is not { FormatVersion: 1, Archive: "tar", Compression: "lzms-block",
                BlockSize: > 0 and <= 64 * 1024 * 1024, Parts.Length: > 0 and <= 64,
                TotalCompressedSize: > 0 and <= 32L << 30, TotalUncompressedSize: > 0 and <= 48L << 30 }
            || !Digest(m.ArchiveSha256) || m.Parts.Any(p => p == null))
            throw new InvalidDataException("Unsupported Square Enix installer format.");
        Array.Sort(m.Parts, (a, b) => a.Index.CompareTo(b.Index));
        for (int i = 0; i < m.Parts.Length; i++)
        {
            var p = m.Parts[i];
            if (p.Index != i + 1 || !string.Equals(p.Name, $"FFXI_{region}.p{i+1:00}", StringComparison.OrdinalIgnoreCase)
                || p.Size is <= 0 or > 8L << 30 || !Digest(p.Sha256))
                throw new InvalidDataException("Invalid regional installer part.");
        }
        if (m.Parts.Sum(p => p.Size) != m.TotalCompressedSize)
            throw new InvalidDataException("Incomplete installer list.");
        return m;
    }

    internal static async Task<Manifest> Fetch(string region)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get,
            new Uri(Origin(region), $"manifest_{region.ToLowerInvariant()}.json"));
        using var reply = await Client.SendAsync(request, Token);
        reply.EnsureSuccessStatusCode();
        return Parse(region, await reply.Content.ReadAsByteArrayAsync(Token));
    }

    internal static async Task<Manifest?> SelectArchive(Func<Task<Manifest>> fetch)
    {
        try { return await fetch(); }
        catch (HttpRequestException e) when (e.StatusCode is System.Net.HttpStatusCode.Forbidden
            or System.Net.HttpStatusCode.NotFound or System.Net.HttpStatusCode.Gone)
        {
            // Only fall back on a missing/unavailable manifest. Never retry
            // elsewhere on cancellation, TLS errors or failed verification.
            return null;
        }
    }

    internal static async Task ProbeHeader(string region, Manifest m, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(Origin(region), m.Parts[0].Name));
        request.Headers.Range = new(0, 15);
        using var reply = await Client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct);
        reply.EnsureSuccessStatusCode();
        using var stream = await reply.Content.ReadAsStreamAsync(ct);
        var header = new byte[16];
        await stream.ReadExactlyAsync(header, ct);
        if (!header.AsSpan(0,4).SequenceEqual("FXPK"u8) || BitConverter.ToInt32(header,4) != 1 ||
            BitConverter.ToInt32(header,8) != m.BlockSize || BitConverter.ToInt32(header,12) != 0)
            throw new InvalidDataException("Unexpected live FXPK header.");
    }

    internal static void Report(string stage, string progress, long completed = 0, long total = 0) =>
        Send(new { stage, progress, completed, total, speed = 0, received = 0 });

    internal static async Task Install(string region, Func<string, Task> runSetup)
    {
        Report("download", "Checking available space and saved downloads…");
        var m = await SelectArchive(() => Fetch(region));
        if (m == null)
        {
            Report("download", "Using the earlier Square Enix download. Its extractor may ask for Windows approval.");
            await RetailDownload.Download(region);
            Checkpoint();
            Report("extract", "Unpacking verified Square Enix media. Windows may ask for approval.");
            string scratch=NativeSync.Safe(RetailDownload.Folder(region),"unpack-"+Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(scratch);
            try
            {
                await RetailDownload.Extract(region,scratch);
                string setupPath=NativeSync.Safe(scratch,$"FFXIFullSetup_{region}/FFXISetup.exe");
                if(!File.Exists(setupPath)) setupPath=NativeSync.Safe(scratch,"FFXISetup.exe");
                if(!File.Exists(setupPath))
                    throw new IOException("The archive did not extract into the expected folder. Use Open extractor under troubleshooting.");
                await runSetup(setupPath);
            }
            finally
            {
                try { Directory.Delete(scratch,true); }
                catch(Exception e) when(e is IOException or UnauthorizedAccessException) { }
            }
            return;
        }
        string dir = NativeSync.Safe(RetailDownload.Folder(region), m.ArchiveSha256.ToLowerInvariant());
        Directory.CreateDirectory(dir);
        using var gate = File.Open(NativeSync.Safe(dir, "install.lock"), FileMode.OpenOrCreate, FileAccess.Write, FileShare.None);
        var paths = m.Parts.Select(p => NativeSync.Safe(dir, p.Name)).ToArray();
        long needed = m.TotalCompressedSize + m.TotalUncompressedSize + (256L << 20);
        for (int i = 0; i < paths.Length; ++i)
        {
            string cache = File.Exists(paths[i]) ? paths[i] : NativeSync.Safe(dir, m.Parts[i].Name + ".partial");
            if (File.Exists(cache)) needed -= Math.Min(new FileInfo(cache).Length, m.Parts[i].Size);
        }
        var disk = new DriveInfo(dir);
        if (disk.AvailableFreeSpace < needed)
            throw new IOException($"Free up {(needed - disk.AvailableFreeSpace) / 1e9:F1} GB more on {disk.Name} to prepare setup. The game needs additional space.");

        long done = 0;
        var clock = Stopwatch.StartNew();
        var mutex = new object();
        void Advance(long n)
        {
            lock (mutex)
            {
                done += n;
                if (clock.ElapsedMilliseconds < 250 && done < m.TotalCompressedSize) return;
                clock.Restart();
                Report("download", $"Downloading and verifying · {done/1e9:F2} of {m.TotalCompressedSize/1e9:F2} GB", done, m.TotalCompressedSize);
            }
        }
        await Parallel.ForEachAsync(m.Parts,
            new ParallelOptions { MaxDegreeOfParallelism = 4, CancellationToken = Token },
            async (p, ct) => await RetailDownload.GetPart(Client, new Uri(Origin(region), p.Name),
                paths[p.Index - 1], new(p.Size, p.Sha256), Advance, ct));
        Checkpoint();
        Report("extract", "Unpacking FINAL FANTASY XI…");
        var stage = Directory.CreateDirectory(NativeSync.Safe(dir, "setup-" + Guid.NewGuid().ToString("N")));
        try
        {
            string setup = Extract(m, paths, stage.FullName);
            Token.ThrowIfCancellationRequested();
            Report("setup", "Checking Square Enix setup. Windows may ask for approval.");
            await runSetup(setup);
        }
        finally
        {
            // Only remove the private scratch directory created above. Keep resumable downloads.
            try { stage.Delete(true); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
    }

    internal static string Extract(Manifest manifest, string[] files, string root)
    {
        using var source = new Blocks(manifest, files);
        using var tar = new TarReader(source, leaveOpen: true);
        string? setup = null;
        int entries = 0;
        while (tar.GetNextEntry(copyData: false) is { } entry)
        {
            Token.ThrowIfCancellationRequested();
            string name = entry.Name.Replace('\\', '/');
            while (name.StartsWith("./", StringComparison.Ordinal)) name = name[2..];
            if (++entries > 10000) throw new InvalidDataException("Too many installer entries.");
            if (entry.EntryType == TarEntryType.Directory && name is "" or ".") continue;
            string dest = NativeSync.Safe(root, name.TrimEnd('/'));
            if (entry.EntryType == TarEntryType.Directory)
            {
                Directory.CreateDirectory(dest);
                continue;
            }
            if (entry.EntryType is not (TarEntryType.RegularFile or TarEntryType.V7RegularFile))
                throw new InvalidDataException("Unsupported installer entry.");
            Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
            using var output = new FileStream(dest, FileMode.CreateNew, FileAccess.Write, FileShare.None);
            entry.DataStream?.CopyTo(output);
            if (output.Length != entry.Length) throw new InvalidDataException("Truncated installer file.");
            if (Path.GetFileName(dest).Equals("FFXISetup.exe", StringComparison.OrdinalIgnoreCase))
            {
                if (setup != null) throw new InvalidDataException("Multiple installers found.");
                setup = dest;
            }
        }
        source.Verify();
        return setup ?? throw new InvalidDataException("Square Enix setup is missing from the archive.");
    }

    [DllImport("cabinet.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern bool CreateDecompressor(uint algorithm, IntPtr allocator, out IntPtr handle);
    [DllImport("cabinet.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern bool Decompress(IntPtr handle, byte[] data, nuint size, [Out] byte[] output, nuint capacity, out nuint length);
    [DllImport("cabinet.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern bool CloseDecompressor(IntPtr handle);

    // Headers and compressed blocks may straddle two volumes. Keep memory bounded
    // to one compressed and one expanded block, with no temporary multi-GB tar.
    sealed class Blocks(Manifest manifest, string[] files) : Stream
    {
        readonly IncrementalHash hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        readonly Stopwatch clock = Stopwatch.StartNew();
        readonly byte[] plain = new byte[manifest.BlockSize];
        byte[] packed = [];
        FileStream? file;
        int index, position, length;
        long consumed, expanded;

        void Take(Span<byte> buffer)
        {
            while (!buffer.IsEmpty)
            {
                if (file == null)
                {
                    if (index >= files.Length) throw new InvalidDataException("Missing installer volume.");
                    file = File.OpenRead(files[index]);
                    if (file.Length != manifest.Parts[index++].Size) throw new InvalidDataException("Installer size changed.");
                }
                int n = file.Read(buffer);
                if (n == 0) { file.Dispose(); file = null; continue; }
                hash.AppendData(buffer[..n]);
                consumed += n;
                buffer = buffer[n..];
            }
        }

        int Number()
        {
            Span<byte> bytes = stackalloc byte[4];
            Take(bytes);
            return System.Buffers.Binary.BinaryPrimitives.ReadInt32LittleEndian(bytes);
        }

        bool Next()
        {
            Checkpoint();
            if (consumed == 0 && (Number() != 0x4B505846 || Number() != 1 ||
                Number() != manifest.BlockSize || Number() != 0))
                throw new InvalidDataException("Invalid FXPK installer header.");
            if (consumed == manifest.TotalCompressedSize) return false;
            int compressed = Number();
            length = Number();
            position = 0;
            if (compressed <= 0 || compressed > plain.Length * 2 || length <= 0 || length > plain.Length ||
                expanded + length > manifest.TotalUncompressedSize)
                throw new InvalidDataException("Invalid installer block.");
            if (packed.Length < compressed) packed = new byte[Math.Min(plain.Length * 2, compressed + 65536)];
            Take(packed.AsSpan(0, compressed));
            if (!CreateDecompressor(5, IntPtr.Zero, out var decoder))
                throw new IOException("Windows LZMS decompression is unavailable.");
            try
            {
                if (!Decompress(decoder, packed, (nuint)compressed, plain, (nuint)length, out var written)
                    || written != (nuint)length) throw new InvalidDataException("Damaged installer block.");
            }
            finally { CloseDecompressor(decoder); }
            expanded += length;
            if (clock.ElapsedMilliseconds >= 250)
            {
                clock.Restart();
                Report("extract", $"Unpacking · {expanded * 100 / manifest.TotalUncompressedSize}%", expanded, manifest.TotalUncompressedSize);
            }
            return true;
        }

        internal void Verify()
        {
            while (Next()) { }
            if (expanded != manifest.TotalUncompressedSize ||
                !Convert.ToHexString(hash.GetHashAndReset()).Equals(manifest.ArchiveSha256, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Installer archive checksum or size mismatch.");
        }
        public override int Read(byte[] buffer, int offset, int count) => Read(buffer.AsSpan(offset, count));
        public override int Read(Span<byte> dest)
        {
            if (dest.IsEmpty || (position == length && !Next())) return 0;
            int count = Math.Min(dest.Length, length - position);
            plain.AsSpan(position, count).CopyTo(dest);
            position += count;
            return count;
        }
        protected override void Dispose(bool disposing)
        {
            if (disposing) { file?.Dispose(); hash.Dispose(); }
            base.Dispose(disposing);
        }
        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() { }
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] data, int offset, int count) => throw new NotSupportedException();
    }
}
