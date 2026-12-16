using System.Net.Sockets;
using System.Numerics;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32;
using static System.Buffers.Binary.BinaryPrimitives;

namespace Launcher3;

// Read-only POLP interoperability. A result describes version records, never
// authorizes a file download, code execution, or change to a retail install.
internal static class RetailVersions
{
    internal record Result(string? Local, string? Remote, string Status);
    internal record Pair(Result Game, Result Viewer);
    internal static bool Valid(string version, bool viewer) =>
        Regex.IsMatch(version, viewer ? @"\A2[0-9]{7}_[a-zA-Z0-9]{1,16}\z" : @"\A3[0-9]{7}_[0-9]{1,10}\z");

    // patch.ver stores a title-specific, checksummed 288-byte applied record.
    // patch.cfg is only an inventory and can be newer than the deployed files.
    internal static string? Decode(ReadOnlySpan<byte> encoded, ulong seed, bool viewer)
    {
        if (encoded.Length != 288) return null;
        ulong first = Initial(seed), key = first;
        Span<byte> data = stackalloc byte[288];
        uint check = 0;
        for (int pos = 0; pos < data.Length; pos += 8)
        {
            if (pos == 256) key = first;
            int bias = 960;
            for (ulong k = key; k != 0; k >>= 8) bias -= (byte)k;
            ulong word = 0;
            for (int i = pos + 7; i >= pos; i--)
            {
                int prev = i == pos ? (pos / 8 ^ 69) : encoded[i-1];
                word = (word << 8) | (byte)((encoded[i] ^ prev) + bias);
            }
            ulong mask = (ulong)pos * 0x40100401UL + 0xa1652347UL;
            WriteUInt64LittleEndian(data[pos..], BitOperations.RotateRight((word - key) ^ mask ^ key, 32));
            if (pos < 280) check += (uint)(data[pos] + data[pos + 4]);
            key *= 5;
        }
        if (ReadUInt32LittleEndian(data[280..]) != 280 || ReadUInt32LittleEndian(data[284..]) != check
            || data[..24].ContainsAnyExcept((byte)0)) return null;
        var field = data[24..280];
        int end = field.IndexOf((byte)0);
        if (end < 1 || field[end..].ContainsAnyExcept((byte)0)) return null;
        string stamp = Encoding.ASCII.GetString(field[..end]);
        return Valid(stamp, viewer) ? stamp : null;
    }

    static ulong Initial(ulong seed)
    {
        Span<byte> material = stackalloc byte[8];
        WriteUInt32LittleEndian(material, BitOperations.RotateLeft((uint)(seed >> 32), 16));
        WriteUInt32LittleEndian(material[4..], BitOperations.RotateLeft((uint)seed, 8));
        material[0] += 69;
        for (int n = 1; n < 8; n++)
        {
            int last = material[n-1];
            material[n] = (byte)((material[n] + last - 44) ^ (last * 4) ^ 69);
        }
        return ReadUInt64LittleEndian(material);
    }

    // Inverse of Decode. Only commit after all corresponding files are verified.
    internal static byte[] Record(string stamp,ulong seed,bool viewer)
    {
        if(!Valid(stamp,viewer)) throw new InvalidDataException("Unexpected retail version.");
        var data=new byte[288];
        Encoding.ASCII.GetBytes(stamp,data.AsSpan(24));
        uint check=0;
        for(int i=0;i<280;i+=4) check+=data[i];
        WriteUInt32LittleEndian(data.AsSpan(280),280);
        WriteUInt32LittleEndian(data.AsSpan(284),check);
        ulong first=Initial(seed),key=first;
        for(int pos=0;pos<data.Length;pos+=8)
        {
            if(pos==256) key=first;
            int bias=960;
            for(ulong k=key;k!=0;k>>=8) bias-=(byte)k;
            ulong mask=(ulong)pos*0x40100401UL+0xa1652347UL;
            ulong word=(BitOperations.RotateLeft(ReadUInt64LittleEndian(data.AsSpan(pos)),32)^mask^key)+key;
            int prev=pos/8^69;
            for(int i=pos;i<pos+8;i++,word>>=8)
                prev=data[i]=(byte)(((byte)word-bias)^prev);
            key*=5;
        }
        if(Decode(data,seed,viewer)!=stamp) throw new InvalidDataException("Could not verify retail record.");
        return data;
    }

    internal static string? Installed(string region, string root, bool viewer)
    {
        if (string.IsNullOrWhiteSpace(root) || File.Exists(NativeSync.Safe(root, ".xi-updater/transaction.json"))) return null;
        var path = NativeSync.Safe(root, "patch.ver");
        if (!File.Exists(path)) return "";
        using var reader = File.OpenRead(path);
        if (reader.Length != 288) return null;
        Span<byte> bytes = stackalloc byte[288];
        reader.ReadExactly(bytes);
        ulong product = viewer ? 1000UL : 1UL;
        if (Decode(bytes, product, viewer) is string basic) return basic;
        return Decode(bytes,Seed(region,viewer),viewer);
    }

    internal static ulong Seed(string region,bool viewer)
    {
        ulong product=viewer?1000UL:1UL;
        using var hive = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry32);
        using var key = hive.OpenSubKey(RetailInstall.Key(region).Replace("InstallFolder", "Interface"));
        if (key?.GetValue(viewer ? "1000" : "0001") is not string id || id.Length > 128 || id.Any(c => c > 127))
            return product;
        Span<byte> seed = stackalloc byte[8];
        seed.Clear();
        for (int i = 0; i < id.Length; i++) seed[i % 8] += (byte)id[i];
        return ReadUInt64LittleEndian(seed) + product;
    }

    internal static byte[] Request(string region, string stamp, bool viewer)
    {
        _ = RetailInstall.Key(region);
        if (stamp != "" && !Valid(stamp, viewer)) throw new InvalidDataException("Unexpected client version.");
        var frame = new byte[88];
        WriteInt32LittleEndian(frame, frame.Length);
        "POLP"u8.CopyTo(frame.AsSpan(8));
        frame[12] = 7;
        Encoding.ASCII.GetBytes(viewer && region != "JP" ? "W2U" : "W20", frame.AsSpan(16));
        Encoding.ASCII.GetBytes(viewer ? "1000" : "0001", frame.AsSpan(20));
        Encoding.ASCII.GetBytes(stamp, frame.AsSpan(24));
        MD5.HashData(frame.AsSpan(8)).AsSpan(0, 4).CopyTo(frame.AsSpan(4)); // protocol checksum only
        return frame;
    }

    internal static string Reply(ReadOnlySpan<byte> frame, bool viewer)
    {
        if (frame.Length is < 93 or > 4096 || ReadInt32LittleEndian(frame) != frame.Length
            || !frame[8..12].SequenceEqual("POLP"u8) || ReadInt32LittleEndian(frame[12..]) != 8
            || !frame[4..8].SequenceEqual(MD5.HashData(frame[8..]).AsSpan(0,4))
            || frame[24..].StartsWith("unknown"u8))
            throw new InvalidDataException("Invalid version response.");
        int n = ReadInt32LittleEndian(frame[88..]);
        if (n is <= 0 or > 255 || n > frame.Length - 92) throw new InvalidDataException("Bad version length.");
        string stamp = Encoding.ASCII.GetString(frame.Slice(92, n)).TrimEnd('\0');
        return Valid(stamp, viewer) ? stamp : throw new InvalidDataException("Wrong product version.");
    }

    internal static async Task<string> Query(string region, bool viewer, string stamp, CancellationToken token)
    {
        var request = Request(region, stamp, viewer);
        var (host,port) = Server(region,viewer);
        return await Exchange(request,host,port,viewer,token);
    }

    internal static (string,int) Server(string region,bool viewer)
    {
        string host = (viewer, region == "JP") switch
        {
            (true, true) => "pt004.pol.com", (true, false) => "pt008.pol.com",
            (false, true) => "pc001W20.pol.com", _ => "pc001W2U.pol.com"
        };
        return (host,viewer ? 54000 : 53001);
    }

    static async Task<string> Exchange(byte[] request,string host,int port,bool viewer,CancellationToken token)
    {
        using var client = new TcpClient();
        await client.ConnectAsync(host, port, token);
        using var stream = client.GetStream();
        await stream.WriteAsync(request, token);
        var response = new byte[4096];
        await stream.ReadExactlyAsync(response.AsMemory(0, 4), token);
        int size = ReadInt32LittleEndian(response);
        if (size is < 93 or > 4096) throw new InvalidDataException("Bad version packet size.");
        await stream.ReadExactlyAsync(response.AsMemory(4, size - 4), token);
        return Reply(response.AsSpan(0, size), viewer);
    }

    internal static async Task<Pair> Check(string region, string game, string pol)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(Worker.Token);
        deadline.CancelAfter(TimeSpan.FromSeconds(4));
        async Task<Result> One(string path, bool viewer)
        {
            string? stamp = null;
            try
            {
                stamp = Installed(region, path, viewer);
                if (stamp is null) return new(null, null, "unknown");
                var remote = await Query(region, viewer, stamp, deadline.Token);
                return new(stamp, remote, stamp == remote ? "current" : stamp == "" ? "fresh" : "different");
            }
            catch (Exception ex) when (ex is IOException or SocketException or InvalidDataException
                or UnauthorizedAccessException or OperationCanceledException or ArgumentException)
            {
                return new(stamp, null, "unknown");
            }
        }
        var both = await Task.WhenAll(One(game, false), One(pol, true));
        return new(both[0], both[1]);
    }
}
