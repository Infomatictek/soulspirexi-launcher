using System.Text.Json;

namespace Launcher3;

// The legacy patch protocol alone does not authenticate a release. Only accept
// catalogs and program files listed in the signed launcher pair.
internal sealed record RetailPins(string Hash,Dictionary<string,string> Files)
{
    static readonly Lazy<Dictionary<string,RetailPins>> Pins=new(()=>
    {
        using var input=typeof(RetailPins).Assembly.GetManifestResourceStream("RetailPins.json")
            ?? throw new InvalidDataException("Missing retail release list.");
        return JsonSerializer.Deserialize<Dictionary<string,RetailPins>>(input)
            ?? throw new InvalidDataException("Invalid retail release list.");
    });

    internal static RetailPins? Find(string region,bool viewer,string stamp)
    {
        _=RetailInstall.Key(region);
        string id=(region=="JP"?"JP":"US")+(viewer?"-viewer":"-game")+"-"+stamp;
        return Pins.Value.GetValueOrDefault(id);
    }
}
