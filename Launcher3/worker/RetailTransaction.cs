using System.Security.Cryptography;
using System.Text.Json;

namespace Launcher3;

// Transactions stay on the same volume as their product. Never follow links or
// execute anything in this directory. The applied record is always moved last.
internal sealed class RetailTransaction : IDisposable
{
    readonly string root, work, journal;
    readonly FileStream gate;
    readonly bool native;
    string Last => NativeSync.Safe(work,"last.json");
    const string Folder=".soulspire-retail";
    internal static bool Pending(string root) => !string.IsNullOrWhiteSpace(root) &&
        File.Exists(NativeSync.Safe(root,Folder+"/pending.json"));
    internal static string Hash(string file)
    {
        using var input=File.OpenRead(file);
        return Convert.ToHexString(SHA256.HashData(input));
    }

    internal RetailTransaction(string root, bool native=false)
    {
        this.root=root;
        this.native=native;
        work=NativeSync.Safe(root,native ? ".launcher3/transaction" : Folder);
        Directory.CreateDirectory(work);
        journal=NativeSync.Safe(work,"pending.json");
        gate=File.Open(NativeSync.Safe(work,"update.lock"),FileMode.OpenOrCreate,FileAccess.Write,FileShare.None);
        try { Recover(); }
        catch { Dispose(); throw; }
    }

    internal string Target(string name)
    {
        RetailCatalog.Validate(name);
        if((name.StartsWith(".soulspire",StringComparison.OrdinalIgnoreCase) &&
            !(native && name==SoulspireLauncher.Services.ModernClientInstallService.StateFileName)) ||
            name.StartsWith(".launcher3/",StringComparison.OrdinalIgnoreCase) ||
            name.StartsWith("USER/",StringComparison.OrdinalIgnoreCase) ||
            name.StartsWith("screenshots/",StringComparison.OrdinalIgnoreCase) ||
            (!native && name.StartsWith("addons/",StringComparison.OrdinalIgnoreCase)))
            throw new InvalidDataException("Reserved update path.");
        return NativeSync.Safe(root,name);
    }

    internal string Stage(string name)
    {
        _=Target(name);
        string file=NativeSync.Safe(work,"new/"+name);
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        return file;
    }

    internal void Put(string name,byte[] bytes)
    {
        string file=Stage(name);
        string temp=file+"."+Guid.NewGuid().ToString("N");
        using(var stream=File.Open(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None))
            stream.Write(bytes);
        File.Move(temp,file,true);
    }

    record Item(string Name,string? Original,string Replacement);
    record Batch(string Id,Item[] Items);

    string Backup(string id,string name) => NativeSync.Safe(work,"backup/"+id+"/"+name);

    internal void Commit(IReadOnlyList<string> names,Action<int>? beforeMove=null, Action? validate=null)
    {
        if(names.Count==0 || (!native && names[^1]!="patch.ver") ||
            names.Distinct(StringComparer.OrdinalIgnoreCase).Count()!=names.Count)
            throw new InvalidDataException("Invalid retail commit plan.");
        var batch=new Batch(Guid.NewGuid().ToString("N"),names.Select(name=>{
            var dest=Target(name);
            Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
            return new Item(name,File.Exists(dest)?Hash(dest):null,Hash(Stage(name)));
        }).ToArray());
        string temp=NativeSync.Safe(work,batch.Id+".tmp");
        using(var file=File.Open(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None))
        {
            JsonSerializer.Serialize(file,batch);
            file.Flush(true);
        }
        File.Move(temp,journal);
        try
        {
            int count=0;
            foreach(var item in batch.Items)
            {
                beforeMove?.Invoke(count++);
                string dest=Target(item.Name), source=Stage(item.Name);
                if(Hash(source)!=item.Replacement) throw new IOException("Staged patch changed.");
                if(item.Original==null) File.Move(source,dest);
                else
                {
                    string backup=Backup(batch.Id,item.Name);
                    Directory.CreateDirectory(Path.GetDirectoryName(backup)!);
                    if(Hash(dest)!=item.Original) throw new IOException($"File changed while updating {item.Name}.");
                    File.Replace(source,dest,backup);
                }
            }
            foreach (var item in batch.Items)
            {
                if (Hash(Target(item.Name)) != item.Replacement ||
                    (item.Original != null && Hash(Backup(batch.Id,item.Name)) != item.Original))
                    throw new IOException("Installed file or backup failed verification.");
            }
            validate?.Invoke();
            File.Move(journal,Last,true);
        }
        catch { Recover(); throw; }
    }

    Batch ReadBatch(string path)
    {
        if(new FileInfo(path).Length>96L<<20) throw new InvalidDataException("Oversized retail recovery record.");
        var batch=JsonSerializer.Deserialize<Batch>(File.ReadAllBytes(path));
        if(batch==null || !Guid.TryParseExact(batch.Id,"N",out _) || batch.Items.Length is 0 or >100010 ||
            (!native && batch.Items[^1].Name!="patch.ver") ||
            batch.Items.Select(i=>i.Name).Distinct(StringComparer.OrdinalIgnoreCase).Count()!=batch.Items.Length)
            throw new InvalidDataException("Invalid retail recovery record.");
        return batch;
    }

    internal void Rollback()
    {
        if (!File.Exists(Last)) throw new IOException("No verified rollback is available.");
        var batch=ReadBatch(Last);
        foreach (var item in batch.Items)
        {
            if (Hash(Target(item.Name)) != item.Replacement || File.Exists(Stage(item.Name)) ||
                (item.Original != null && Hash(Backup(batch.Id,item.Name)) != item.Original))
                throw new IOException("Rollback verification failed. No files changed.");
        }
        File.Move(Last,journal);
        Recover();
    }

    void Recover()
    {
        if(!File.Exists(journal)) return;
        var batch=ReadBatch(journal);
        foreach(var item in batch.Items.Reverse())
        {
            string live=Target(item.Name), staged=Stage(item.Name), backup=Backup(batch.Id,item.Name);
            if(item.Original!=null && !File.Exists(backup))
            {
                if(!File.Exists(live) || Hash(live)!=item.Original)
                    throw new IOException("Retail recovery needs the original file: "+item.Name);
                continue;
            }
            if(item.Original==null && !File.Exists(live)) continue;
            if(!File.Exists(live) || Hash(live)!=item.Replacement || File.Exists(staged))
                throw new IOException("Retail recovery paused to protect changed files: "+item.Name);
            if(item.Original==null) File.Move(live,staged);
            else
            {
                if(Hash(backup)!=item.Original) throw new IOException("Retail backup checksum failed.");
                File.Replace(backup,live,staged);
            }
        }
        foreach (var item in batch.Items)
            if (item.Original == null ? File.Exists(Target(item.Name)) : Hash(Target(item.Name)) != item.Original)
                throw new IOException("Rollback integrity check failed.");
        File.Delete(journal);
    }
    public void Dispose()=>gate.Dispose();
}
