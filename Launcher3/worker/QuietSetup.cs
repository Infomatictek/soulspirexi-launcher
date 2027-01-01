using System.Diagnostics;
using System.ComponentModel;

namespace Launcher3;

// Invoked only from a freshly verified archive under a unique extraction root.
// Never elevate this worker, a downloaded script or a user-selected setup path.
internal static class QuietSetup
{
    internal record Package(bool Viewer,string File);

    internal static Package[] Plan(string setup,bool hasViewer,bool hasGame)
    {
        string root=Path.GetDirectoryName(setup)!;
        var result=new List<Package>();
        foreach(bool viewer in new[]{true,false})
        {
            if(viewer ? hasViewer : hasGame) continue;
            string folder=NativeSync.Safe(root,viewer?"PlayOnline":"FINAL_FANTASY_XI");
            if(!Directory.Exists(folder)) return [];
            var files=Directory.GetFiles(folder,"*.msi");
            if(files.Length!=1) return [];
            string product=Path.GetFileNameWithoutExtension(files[0]).Replace("_","").Replace(" ","").ToUpperInvariant();
            if(viewer ? product is not ("PLAYONLINEVIEWER" or "PLAYONLINEVIEWERUS" or "PLAYONLINEVIEWEREU")
                      : product!="FINALFANTASYXI") return [];
            result.Add(new(viewer,NativeSync.Safe(folder,Path.GetFileName(files[0]))));
        }
        return result.ToArray();
    }

    internal static ProcessStartInfo Command(Package package,string destination)
    {
        // msiexec expects INSTALLDIR="path with spaces". ArgumentList would
        // quote the whole assignment, which Windows Installer rejects with 1639.
        static bool InvalidPath(string path) => string.IsNullOrWhiteSpace(path) ||
            path.Contains('"') || path.EndsWith('\\') || path.Any(char.IsControl);
        if(InvalidPath(package.File) || InvalidPath(destination))
            throw new InvalidDataException("Invalid Windows Installer path.");
        var parent=Path.GetDirectoryName(package.File)!;
        return new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"msiexec.exe"))
        {
            UseShellExecute=true, Verb="runas", WorkingDirectory=parent,
            Arguments=$"/i \"{package.File}\" /quiet /norestart INSTALLDIR=\"{destination}\""
        };
    }

    internal static async Task Install(string region,string setup,Func<string,Task> standard)
    {
        RetailInstall.RequireIdle();
        using var hold=File.OpenRead(setup);
        RetailInstall.RequirePublisher(setup);
        var found=RetailInstall.Scan(region,"","");
        if(found.Registered) return;
        var plan=Plan(setup,found.ViewerFound,found.GameFound);
        if(plan.Length==0)
        {
            RetailArchive.Report("setup","This edition needs the Square Enix wizard. Finish the viewer and game there.");
            await standard(setup);
            return;
        }

        // Keep the MSI and its external cabinets locked through the installation.
        var locks=new List<FileStream>();
        try
        {
            foreach(var pkg in plan)
            {
                var folder=Path.GetDirectoryName(pkg.File)!;
                foreach(string file in Directory.EnumerateFiles(folder))
                    locks.Add(File.OpenRead(NativeSync.Safe(folder,Path.GetFileName(file))));
            }
            foreach(var pkg in plan)
            {
                Worker.Token.ThrowIfCancellationRequested();
                var name=pkg.Viewer?"PlayOnline Viewer":"FINAL FANTASY XI";
                string parent=NativeSync.Safe(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "SoulspireXI/Retail/"+region);
                string dest=NativeSync.Safe(parent,pkg.Viewer?"PlayOnlineViewer":"FINAL FANTASY XI");
                Directory.CreateDirectory(parent);
                if(Directory.Exists(dest) && Directory.EnumerateFileSystemEntries(dest).Any())
                    throw new IOException($"Existing files found in {dest}. Check folders before installing.");
                RetailArchive.Report("setup",$"Installing {name}. Approve Windows Installer if asked.");
                using var child=Process.Start(Command(pkg,dest)) ?? throw new IOException("Could not start Windows Installer.");
                await child.WaitForExitAsync();
                if(child.ExitCode==1602) throw new IOException("Setup cancelled. Your downloads are saved.");
                if(child.ExitCode is 3010 or 1641)
                    throw new IOException("Restart Windows and reopen FFXI setup to finish.");
                if(child.ExitCode==1618)
                    throw new IOException("Another installation is running. Wait for it to finish, then retry.");
                found=RetailInstall.Scan(region,"","");
                if(child.ExitCode!=0 || !(pkg.Viewer ? found.ViewerFound : found.GameFound))
                    throw new IOException($"Quiet setup couldn't confirm {name} (Windows Installer {child.ExitCode}). Select the Square Enix wizard and retry.");
            }
        }
        catch(Win32Exception ex) when(ex.NativeErrorCode==1223)
        {
            throw new IOException("Windows approval declined. Your downloads are saved. Retry when ready.");
        }
        finally { foreach(var file in locks) file.Dispose(); }
    }
}
