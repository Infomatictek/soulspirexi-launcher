using System.IO.Compression;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using static System.Buffers.Binary.BinaryPrimitives;

namespace Launcher3;

// POLP checksums detect transmission failures. Release pins are checked separately.
internal sealed class RetailWire(string region, bool viewer) : IDisposable
{
    readonly byte[] ids = RetailVersions.Request(region,"",viewer)[16..24];
    TcpClient? socket;
    public void Dispose() { socket?.Dispose(); socket = null; }

    internal static byte[] Frame(int op, byte[] payload)
    {
        byte[] b = new byte[16 + payload.Length];
        WriteInt32LittleEndian(b,b.Length);
        "POLP"u8.CopyTo(b.AsSpan(8));
        WriteInt32LittleEndian(b.AsSpan(12),op);
        payload.CopyTo(b,16);
        MD5.HashData(b.AsSpan(8)).AsSpan(0,4).CopyTo(b.AsSpan(4));
        return b;
    }

    static async Task<byte[]> Read(NetworkStream stream, int op, int limit, CancellationToken ct)
    {
        var header = new byte[16];
        await stream.ReadExactlyAsync(header,ct);
        int count = ReadInt32LittleEndian(header);
        if (count < 17 || count > limit || !header.AsSpan(8,4).SequenceEqual("POLP"u8)
            || ReadInt32LittleEndian(header.AsSpan(12)) != op)
            throw new InvalidDataException("Invalid PlayOnline response header.");
        var bytes = new byte[count];
        header.CopyTo(bytes,0);
        await stream.ReadExactlyAsync(bytes.AsMemory(16),ct);
        if (!MD5.HashData(bytes.AsSpan(8)).AsSpan(0,4).SequenceEqual(bytes.AsSpan(4,4)))
            throw new InvalidDataException("PlayOnline transmission checksum failed.");
        return bytes;
    }

    async Task<NetworkStream> Connect(CancellationToken ct)
    {
        if (socket == null)
        {
            socket = new TcpClient { NoDelay = true };
            var (host,port) = RetailVersions.Server(region,viewer);
            await socket.ConnectAsync(host,port,ct);
        }
        return socket.GetStream();
    }

    internal async Task<byte[]> Catalog(CancellationToken token)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
        timeout.CancelAfter(TimeSpan.FromSeconds(60));
        var stream = await Connect(timeout.Token);
        await stream.WriteAsync(Frame(1,ids),timeout.Token);
        var raw = await Read(stream,2,32<<20,timeout.Token);
        if (raw[16]!=2) throw new InvalidDataException("Unsupported PlayOnline catalog.");
        return Expand(raw.AsMemory(16),48<<20);
    }

    internal static byte[] Expand(ReadOnlyMemory<byte> data,int limit)
    {
        if (data.Length < 1 || limit < 0 || limit > 256<<20)
            throw new InvalidDataException("Unexpected patch size.");
        var bytes = data.Span;
        if (bytes[0]==1 && bytes.Length-1<=limit) return bytes[1..].ToArray();
        if (bytes[0]==3)
        {
            using var zipped = new ZLibStream(new MemoryStream(bytes[1..].ToArray()),CompressionMode.Decompress);
            using var dest = new MemoryStream();
            var temp = new byte[65536];
            int n;
            while ((n=zipped.Read(temp))!=0)
            {
                if (dest.Length+n>limit) throw new InvalidDataException("Oversized patch.");
                dest.Write(temp,0,n);
            }
            return dest.ToArray();
        }
        if (bytes[0]!=2 || bytes.Length<5) throw new InvalidDataException("Unsupported PlayOnline compression.");
        int bits = ReadInt32LittleEndian(bytes[1..]);
        if (bits<0 || bits>(long)(bytes.Length-5)*8) throw new InvalidDataException("Short patch.");
        var result = new byte[limit];
        int pos=0,bit=0;
        int Take(int n)
        {
            if (bits-bit<n) throw new InvalidDataException("Incomplete patch record.");
            int x=0;
            for (int i=0;i<n;i++,bit++) x |= ((data.Span[5+(bit>>3)]>>(bit&7))&1)<<i;
            return x;
        }
        while (bit<bits)
        {
            if (Take(1)==0)
            {
                if (pos==limit) throw new InvalidDataException("Patch exceeds catalog size.");
                result[pos++]=(byte)Take(8);
            }
            else
            {
                int distance=Take(16), count=Take(8);
                if (distance==0 || distance>pos || count>limit-pos) throw new InvalidDataException("Invalid patch reference.");
                for(int i=0;i<count;i++,pos++) result[pos]=result[pos-distance];
            }
        }
        return pos==limit ? result : result[..pos];
    }

    internal static void CopyRange(byte[] reply,byte[] path,Span<byte> target)
    {
        if (reply.Length<28 || ReadInt32LittleEndian(reply.AsSpan(20))!=target.Length)
            throw new InvalidDataException("Short patch range.");
        int n=ReadInt32LittleEndian(reply.AsSpan(24));
        if (n<0 || n>reply.Length-28-target.Length ||
            (n>0 && !reply.AsSpan(28,n).TrimEnd((byte)0).SequenceEqual(path)))
            throw new InvalidDataException("Wrong patch file.");
        reply.AsSpan(28+n,target.Length).CopyTo(target);
    }

    internal async Task<byte[]> Fetch(RetailCatalog.Entry file,CancellationToken ct)
    {
        var path=Encoding.Latin1.GetBytes(file.Remote);
        var raw=new byte[file.Packed];
        int attempts=0;
        for(int start=0;start<raw.Length;)
        {
            ct.ThrowIfCancellationRequested();
            int end=Math.Min(raw.Length,start+8*65536);
            try
            {
                using var timeout=CancellationTokenSource.CreateLinkedTokenSource(ct);
                timeout.CancelAfter(TimeSpan.FromSeconds(40));
                var stream=await Connect(timeout.Token);
                using var batch=new MemoryStream();
                for(int i=start;i<end;i+=65536)
                {
                    byte[] args=new byte[21+path.Length];
                    WriteInt32LittleEndian(args,i);
                    WriteInt32LittleEndian(args.AsSpan(4),Math.Min(65536,end-i));
                    ids.CopyTo(args,8);
                    WriteInt32LittleEndian(args.AsSpan(16),path.Length+1);
                    path.CopyTo(args,20);
                    batch.Write(Frame(3,args));
                }
                await stream.WriteAsync(batch.ToArray(),timeout.Token);
                for(int i=start;i<end;i+=65536)
                {
                    var reply=await Read(stream,4,70000,timeout.Token);
                    CopyRange(reply,path,raw.AsSpan(i,Math.Min(65536,end-i)));
                }
                start=end;
                attempts=0;
            }
            catch(Exception e) when (!ct.IsCancellationRequested && attempts<2 &&
                e is SocketException or IOException or OperationCanceledException)
            {
                Dispose();
                await Task.Delay(500*++attempts,ct);
            }
        }
        byte[] plain=Expand(raw,file.Size);
        if(!file.Matches(plain)) throw new InvalidDataException("Retail file failed verification: "+file.Name);
        return plain;
    }
}
