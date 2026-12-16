using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using static System.Buffers.Binary.BinaryPrimitives;

namespace Launcher3;

internal static class RetailCatalog
{
    internal record Entry(string Name,string Stamp,int Size,int Sum,int Word,string Remote,int Packed,bool Optional)
    {
        internal bool Matches(byte[] data)
        {
            if (data.Length!=Size || ReadInt32LittleEndian(MD5.HashData(data))!=Word) return false;
            int total=0;
            foreach(byte x in data) total+=unchecked((sbyte)x);
            return total==Sum;
        }
        internal bool Program => Path.GetExtension(Name).ToLowerInvariant() is ".dll" or ".exe" or ".sys" or ".manifest" or ".chm";
    }

    static readonly Regex Marker = new(@"__([a-zA-Z0-9]{3})__",RegexOptions.CultureInvariant);
    static readonly Regex Device = new(@"^(CON|PRN|AUX|NUL|COM\d|LPT\d)(\.|$)",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant);
    internal static void Validate(string path)
    {
        if(path.Length is 0 or > 480 || path.Contains('\\') || path.Split('/').Any(x=>
            x is "" or "." or ".." || x.EndsWith('.') || x.EndsWith(' ') || x.Contains(':') ||
            x.IndexOfAny(Path.GetInvalidFileNameChars())>=0 || Device.IsMatch(x)))
            throw new InvalidDataException("Unsafe retail patch path.");
    }

    internal static List<Entry> Parse(byte[] data,string region)
    {
        string filter=region=="JP"?"W20":"W2U";
        using var reader=new StringReader(Encoding.Latin1.GetString(data).Replace('\a',' '));
        var names=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var result=new List<Entry>();
        string? group=null, name=null, latest=null;
        while(reader.ReadLine() is string raw)
        {
            string line=raw.Trim();
            if(line=="") continue;
            if(name!=null)
            {
                if(line!="}") { latest=line.Trim('"'); continue; }
                string path=name;
                name=null;
                if(Marker.Matches(path).Any(m=>m.Groups[1].Value!=filter)) continue;
                path=Marker.Replace(path,"");
                Validate(path);
                if (!names.Add(path) || path.ToLowerInvariant() is "patch.ver" or "patch.cfg" ||
                    path.StartsWith(".soulspire",StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Duplicate or reserved retail target.");
                var c=(latest??"").Split(' ',StringSplitOptions.RemoveEmptyEntries);
                int last=Array.FindIndex(c,x=>x.EndsWith(".slc",StringComparison.OrdinalIgnoreCase));
                if(last<4 || last+1>=c.Length || !int.TryParse(c[1],out int size) || size is <0 or > (256<<20)
                    || !int.TryParse(c[2],out int sum) || !int.TryParse(c[3],out int word)
                    || !int.TryParse(c[last+1],out int packed) || packed is <1 or > (256<<20))
                    throw new InvalidDataException("Invalid retail file metadata for "+path);
                string remote=string.Join(" ",c,4,last-3);
                Validate(remote);
                result.Add(new(path,c[0],size,sum,word,remote,packed,group=="Option"));
                if(result.Count>100000) throw new InvalidDataException("Oversized retail catalog.");
                continue;
            }
            if(line.StartsWith("file ") && line.EndsWith('{')) { name=line[5..^1].Trim();latest=null; }
            else if(line=="}" && group!=null) group=null;
            else if(line is "Option {" or "Reset {" or "Reset2 {" or "Select {" && group==null) group=line[..^2];
            else if(line=="end" && group==null && result.Count>0 && reader.ReadToEnd().Trim()=="") return result;
            else throw new InvalidDataException("Unexpected retail catalog entry.");
        }
        throw new InvalidDataException("Incomplete retail catalog.");
    }
}
