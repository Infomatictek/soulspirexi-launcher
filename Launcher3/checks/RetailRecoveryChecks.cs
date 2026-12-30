using Launcher3;

internal static class RetailRecoveryChecks
{
    static void Check(bool ok, string why)
    {
        if (!ok) throw new InvalidDataException(why);
    }

    internal static async Task Run(string root)
    {
        string game = Directory.CreateDirectory(Path.Combine(root, "Shared Game")).FullName;
        string viewer = Directory.CreateDirectory(Path.Combine(root, "Shared Viewer")).FullName;
        var state = new RetailInstall.State(game, viewer, "", "", true, true, true, game, viewer, "", false, false);
        var copy = state with { Registered = false, LocalCopy = true };
        var command = RetailRecovery.Command("US", state);
        Check(command.UseShellExecute && command.Verb == "runas" && command.FileName == Environment.ProcessPath &&
            command.ArgumentList.SequenceEqual(new[] { "--patch-retail", "US", RetailRecovery.Identity(state) }),
            "Elevation must be scoped to the updater and registered pair");
        Check(RetailRecovery.Identity(state) != RetailRecovery.Identity(state with { PreviousPol = "changed" }), "Viewer identity ignored");
        Check(RetailRecovery.AccessDenied(new AggregateException(new UnauthorizedAccessException())), "Parallel denial missed");
        Check(!RetailRecovery.AccessDenied(new AggregateException(new UnauthorizedAccessException(), new InvalidDataException())), "Mixed error elevated");
        var current = new RetailVersions.Result("1", "1", "current");
        var pair = new RetailVersions.Pair(current, current);
        RetailRecovery.RequireCurrent(pair);
        foreach (var incomplete in new RetailVersions.Result[] { new("1", null, "unknown"), new("1", "2", "different") })
        foreach (var retry in new[] { pair with { Game = incomplete }, pair with { Viewer = incomplete } })
        {
            try { RetailRecovery.RequireCurrent(retry); throw new Exception("Incomplete retry accepted"); }
            catch (IOException ex) when (ex.Message.Contains("both current")) { }
        }
        Check(RetailRecovery.AccessDenied(new IOException("access", unchecked((int)0x80070005))), "Windows denial missed");
        Task<RetailVersions.Pair> Deny() => throw new UnauthorizedAccessException();
        Task<bool> Unexpected() => throw new Exception("Unexpected elevation");
        Task<RetailVersions.Pair> NoRetry(bool _) => throw new Exception("Unexpected recovery");
        Check(await RetailRecovery.Retry(state, () => Task.FromResult(pair), Unexpected, NoRetry) == pair, "Normal update failed");
        foreach (var granted in new[] { false, true })
        {
            int prompts = 0;
            bool? result = null;
            await RetailRecovery.Retry(state, Deny, () => { prompts++; return Task.FromResult(granted); },
                success => { result = success; return Task.FromResult(pair); });
            Check(prompts == 1 && result == granted, "Wrong UAC retry branch");
        }
        try { await RetailRecovery.Retry(copy, Deny, Unexpected, NoRetry); throw new Exception("Recursive retry"); }
        catch (UnauthorizedAccessException) { }
        try { await RetailRecovery.Retry(state, () => throw new InvalidDataException("digest"), Unexpected, NoRetry); throw new Exception("Tamper ignored"); }
        catch (InvalidDataException e) when (e.Message == "digest") { }

        var local = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "SoulspireXI", "RetailCopies", "US", Guid.NewGuid().ToString("N"));
        var localGame = Path.Combine(local, "FINAL FANTASY XI");
        Check(RetailRecovery.ViewerForCopy("US", localGame) == Path.Combine(local, "PlayOnlineViewer") &&
            RetailRecovery.ViewerForCopy("EU", localGame) == null && RetailRecovery.ViewerForCopy("US", game) == null,
            "Copy path or region mismatch");

        string destination = Path.Combine(root, "Writable");
        Directory.CreateDirectory(Path.Combine(game, "USER"));
        File.WriteAllText(Path.Combine(game, "USER", "player.ini"), "personal");
        File.WriteAllText(Path.Combine(viewer, "pol.exe"), "viewer");
        File.WriteAllText(Path.Combine(game, "patch.ver"), "original");
        var work = Directory.CreateDirectory(Path.Combine(game, ".soulspire-retail")).FullName;
        var pending = Path.Combine(work, "pending.json");
        File.WriteAllText(pending, "unfinished");
        try { await RetailRecovery.Copy(state, destination, (_, _) => throw new Exception("Copied pending game")); }
        catch (IOException e) when (e.Message.Contains("interrupted")) { }
        File.Delete(pending);
        var external = Directory.CreateDirectory(Path.Combine(viewer, ".xi-updater")).FullName;
        File.WriteAllText(Path.Combine(external, "transaction.json"), "unfinished");
        try { await RetailRecovery.Copy(state, destination, (_, _) => throw new Exception("Copied pending viewer")); }
        catch (IOException e) when (e.Message.Contains("interrupted")) { }
        Directory.Delete(external, true);
        try { await RetailRecovery.Copy(state, Path.Combine(game, "inside"), (_, _) => throw new Exception("Nested copy")); }
        catch (IOException e) when (e.Message.Contains("inside")) { }
        try { await RetailRecovery.Copy(state, destination, (_, _) => throw new IOException("patch failed")); }
        catch (IOException e) when (e.Message == "patch failed") { }
        Check(!Directory.EnumerateFileSystemEntries(destination).Any(), "Partial copy was kept");
        await RetailRecovery.Copy(state, destination, (g, v) =>
        {
            Check(File.ReadAllText(Path.Combine(g, "USER", "player.ini")) == "personal" &&
                File.ReadAllText(Path.Combine(v, "pol.exe")) == "viewer" &&
                !Directory.Exists(Path.Combine(g, ".soulspire-retail")), "Bad copied data or inherited journal");
            File.WriteAllText(Path.Combine(g, "patch.ver"), "patched");
            copy = copy with { GamePath = g, PolPath = v };
            Check(RetailPatcher.Enabled(root, "US", copy, true), "Cannot enroll copy");
            return Task.FromResult(pair);
        });
        Check(File.ReadAllText(Path.Combine(game, "patch.ver")) == "original" &&
            File.ReadAllText(Path.Combine(copy.GamePath, "patch.ver")) == "patched", "Original changed or copy removed");
        Check(RetailPatcher.Enabled(root, "US", copy) && !RetailPatcher.Enabled(root, "US", state) &&
            !RetailPatcher.Enabled(root, "US", copy, false), "Copy opt-in not isolated");
        if (!OperatingSystem.IsWindows())
        {
            Directory.CreateSymbolicLink(Path.Combine(game, "redirect"), viewer);
            try { await RetailRecovery.Copy(state, destination, (_, _) => throw new Exception("Followed link")); }
            catch (IOException e) when (e.Message.Contains("linked")) { }
        }
        Console.WriteLine("Retail permission recovery checks passed.");
    }
}
