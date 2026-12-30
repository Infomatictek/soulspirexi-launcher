using System.ComponentModel;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using SoulspireLauncher.Models;
using SoulspireLauncher.Services;
using static Launcher3.RetailArchive;
using static Launcher3.RetailInstall;

namespace Launcher3;

internal static class RetailRecovery
{
    const string GameFolder = "FINAL FANTASY XI", ViewerFolder = "PlayOnlineViewer";
    const int Denied = 5, Failed = 1;

    static string Copies(string region) => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SoulspireXI", "RetailCopies", region);

    // Only recognize the two siblings we create. A manually chosen game folder
    // must never enroll an unrelated viewer or become an elevation target.
    internal static string? ViewerForCopy(string region, string game)
    {
        if (!Path.IsPathFullyQualified(game)) return null;
        var path = Path.TrimEndingDirectorySeparator(game);
        if (!string.Equals(Path.GetFileName(path), GameFolder, StringComparison.OrdinalIgnoreCase)) return null;
        var parent = Path.GetDirectoryName(path)!;
        return Guid.TryParseExact(Path.GetFileName(parent), "N", out _) &&
            SettingsService.PathsEqual(Path.GetDirectoryName(parent), Copies(region))
            ? Path.Combine(parent, ViewerFolder) : null;
    }

    internal static bool AccessDenied(Exception error) =>
        error is UnauthorizedAccessException || error is IOException { HResult: unchecked((int)0x80070005) } ||
        error is AggregateException group && group.Flatten().InnerExceptions is { Count: > 0 } causes && causes.All(AccessDenied);

    internal static string Identity(State state) => Convert.ToHexString(SHA256.HashData(
        Encoding.UTF8.GetBytes(state.PreviousGame + "\0" + state.PreviousPol)));

    static State RegisteredPair(string region, string expected)
    {
        var current = Scan(region, "", "");
        if (!current.Registered || Identity(current) != expected)
            throw new IOException("The registered installation changed. Check folders again.");
        return current;
    }

    // Normal version checks can return an offline or held pair. Neither is
    // sufficient evidence to finish an administrator retry or adopt a copy.
    internal static void RequireCurrent(RetailVersions.Pair pair)
    {
        static bool Current(RetailVersions.Result version) =>
            version.Status == "current" && !string.IsNullOrEmpty(version.Remote) && version.Local == version.Remote;
        if (!Current(pair.Game) || !Current(pair.Viewer))
            throw new IOException("Could not confirm that FFXI and PlayOnline are both current. Retry in FFXI setup.");
    }

    // The elevated process accepts no paths, profile, password, or download
    // instructions. It independently checks HKLM and the signed release.
    internal static async Task<int> Elevated(string region, string expected)
    {
        try
        {
            var current = RegisteredPair(region, expected);
            RequireCurrent(await RetailPatcher.Apply(region, current, () => Worker.ApprovedManifest(new LauncherSelfUpdateService())));
            return 0;
        }
        catch (Exception ex) when (AccessDenied(ex)) { return Denied; }
        catch (Exception ex) { Upgrade.Warn(ex.Message); return Failed; }
    }

    internal static ProcessStartInfo Command(string region, State state) => new(Environment.ProcessPath!)
    {
        UseShellExecute = true, Verb = "runas", WorkingDirectory = Environment.SystemDirectory,
        WindowStyle = ProcessWindowStyle.Hidden,
        ArgumentList = { "--patch-retail", region, Identity(state) }
    };

    static async Task<bool> Elevate(string region, State state)
    {
        Report("sync", "Approve the Windows prompt to update here. If declined, Soulspire will make a writable copy.");
        Process? process;
        try { process = Process.Start(Command(region, state)); }
        catch (Win32Exception) { return false; }
        if (process == null) return false;
        using (process)
        {
            Report("sync", "Updating FFXI and PlayOnline with administrator approval…");
            // Never start copying while the helper could still be writing.
            await process.WaitForExitAsync();
            return process.ExitCode switch
            {
                0 => true,
                Denied => false,
                _ => throw new IOException("The administrator update stopped. Check FFXI setup and retry.")
            };
        }
    }

    internal static async Task<RetailVersions.Pair> Update(string region, State state, Action<State> select)
    {
        Task<LauncherManifest>? approved = null;
        Task<LauncherManifest> Manifest() => approved ??= Worker.ApprovedManifest(new LauncherSelfUpdateService());
        return await Retry(state,
            () => RetailPatcher.Apply(region, state, Manifest),
            () => Elevate(region, state),
            async elevated =>
            {
                var source = RegisteredPair(region, Identity(state));
                if (elevated) return await RetailVersions.Check(region, source.GamePath, source.PolPath);
                return await Copy(source, Copies(region), async (game, viewer) =>
                {
                    var copy = Scan(region, game, viewer);
                    if (!copy.LocalCopy) throw new IOException("Could not verify the copied installation.");
                    var result = await RetailPatcher.Apply(region, copy, Manifest);
                    RequireCurrent(result);
                    RetailCompatibility.Select(await Manifest(), region, RetailVersions.Installed(region, game, false)).Verify(game);
                    RequireIdle();
                    Worker.Checkpoint();
                    var ready = Scan(region, game, viewer);
                    if (!ready.LocalCopy) throw new IOException("The copied game or viewer is missing.");
                    select(ready);
                    return result;
                });
            });
    }

    internal static async Task<RetailVersions.Pair> Retry(State state, Func<Task<RetailVersions.Pair>> apply,
        Func<Task<bool>> elevate, Func<bool, Task<RetailVersions.Pair>> finish)
    {
        try { return await apply(); }
        catch (Exception ex) when (AccessDenied(ex) && state.Registered && !state.LocalCopy)
        {
            Worker.Checkpoint();
            var elevated = await elevate();
            Worker.Checkpoint();
            return await finish(elevated);
        }
    }

    internal static async Task<RetailVersions.Pair> Copy(State source, string parent,
        Func<string, string, Task<RetailVersions.Pair>> patchAndSelect)
    {
        RequireIdle();
        string Version(string path)
        {
            if (RetailTransaction.Pending(path) || File.Exists(NativeSync.Safe(path, ".xi-updater/transaction.json")))
                throw new IOException("Finish the interrupted update before copying the installation.");
            var record = NativeSync.Safe(path, "patch.ver");
            return File.Exists(record) ? RetailTransaction.Hash(record) : "";
        }
        var before = (Version(source.GamePath), Version(source.PolPath));
        var root = NativeSync.Safe(parent, Guid.NewGuid().ToString("N"));
        var directories = new List<string>();
        var files = new List<(string From, string To, long Size)>();
        long total = 0;
        void Plan(string path, string dest, bool top)
        {
            Worker.Checkpoint();
            if (top && root.StartsWith(Path.TrimEndingDirectorySeparator(Path.GetFullPath(path)) +
                Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                throw new IOException("The copy destination is inside the existing installation.");
            directories.Add(dest);
            foreach (var entry in new DirectoryInfo(path).EnumerateFileSystemInfos())
            {
                if (top && entry.Name.Equals(".soulspire-retail", StringComparison.OrdinalIgnoreCase)) continue;
                if (entry.Attributes.HasFlag(FileAttributes.ReparsePoint))
                    throw new IOException("Cannot copy a linked game file or folder: " + entry.Name);
                string target = Path.Combine(dest, entry.Name);
                if (entry is DirectoryInfo dir) Plan(dir.FullName, target, false);
                else if (entry is FileInfo file)
                {
                    total = checked(total + file.Length);
                    files.Add((file.FullName, target, file.Length));
                }
            }
        }
        Report("sync", "Checking space for a writable copy of FFXI and PlayOnline…");
        Plan(source.GamePath, Path.Combine(root, GameFolder), true);
        Plan(source.PolPath, Path.Combine(root, ViewerFolder), true);
        var disk = new DriveInfo(Path.GetPathRoot(parent)!);
        long needed = total + (256L << 20) - disk.AvailableFreeSpace;
        if (needed > 0) throw new IOException($"Free {needed / 1e9:F1} GB more on {disk.Name} for a writable copy, or retry with administrator approval.");
        Directory.CreateDirectory(parent);
        if (Directory.Exists(root)) throw new IOException("The destination already exists.");
        Directory.CreateDirectory(root);
        bool selected = false;
        try
        {
            foreach (var dir in directories) Directory.CreateDirectory(dir);
            long done = 0, last = 0;
            foreach (var file in files)
            {
                Worker.Checkpoint();
                // Fresh files inherit the player's permissions, even for read-only originals.
                using var input = File.OpenRead(file.From);
                using var output = File.Open(file.To, FileMode.CreateNew, FileAccess.Write, FileShare.None);
                input.CopyTo(output);
                if (output.Length != file.Size) throw new IOException("Game files changed while copying. Retry setup.");
                done += file.Size;
                if (done < total && Environment.TickCount64 - last < 250) continue;
                last = Environment.TickCount64;
                Report("sync", $"Copying FFXI and PlayOnline · {done/1e9:F1} of {total/1e9:F1} GB", done, total);
            }
            RequireIdle();
            if (before != (Version(source.GamePath), Version(source.PolPath)))
                throw new IOException("An update started while copying. Retry setup.");
            var result = await patchAndSelect(Path.Combine(root, GameFolder), Path.Combine(root, ViewerFolder));
            selected = true;
            return result;
        }
        finally
        {
            if (!selected)
            {
                try { Directory.Delete(root, true); }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
            }
        }
    }
}
