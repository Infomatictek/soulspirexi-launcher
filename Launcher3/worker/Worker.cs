using System.Text;
using System.Text.Json;
using System.Security.Cryptography;
using SoulspireLauncher.Services;
using SoulspireLauncher.Models;
using static SoulspireLauncher.Models.ClientEngineMode;

namespace Launcher3;

internal static class Worker
{
    static readonly string Root = Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory);
    static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    static readonly HttpClient Http = new(new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromMinutes(3) };
    static readonly ManualResetEventSlim Ready = new(true);
    static readonly CancellationTokenSource Stop = new();
    internal static CancellationToken Token => Stop.Token;
    internal static void Checkpoint() => Ready.Wait(Token);
    internal static void Send(object value) => Console.WriteLine(JsonSerializer.Serialize(value, Json));

    internal static async Task<LauncherManifest> ApprovedManifest(LauncherSelfUpdateService updater)
    {
        var approval = await ReleaseApproval.FetchAsync(Http, "testing", updater.TrustedPublicKeyPem, Token)
            ?? throw new InvalidDataException("Missing signed channel approval.");
        var bytes = await Http.GetByteArrayAsync("https://downloads.soulspirexi.com/channels/testing/manifest.json", Token);
        var m = JsonSerializer.Deserialize<LauncherManifest>(bytes, Json)!;
        approval.RequireManifest(m, Convert.ToHexString(SHA256.HashData(bytes)), LauncherSelfUpdateService.GetCurrentInformationalVersion());
        if (!ManifestUpdateService.ValidateManifestForChannel(m, UpdateChannel.Testing, out var reason))
            throw new InvalidDataException(reason);
        return m;
    }

    public static int Main(string[] args)
    {
        if (args is ["--ensure-webview"])
            return WebViewSetup.Ensure() ? 0 : 1;
        if (args is ["--patch-retail", var market, var installation])
            return RetailRecovery.Elevated(market, installation).GetAwaiter().GetResult();
        if (args is ["--register-retail", var region, var game, var pol])
            return RetailInstall.Register(region, game, pol);
        if (args is not ["--worker"])
        {
            var status = SoulspireUpdater.Program.Run(args, Upgrade.Apply);
            if (status != 0 && args.FirstOrDefault() is "--rollback" or "--recover")
                Upgrade.Warn("Recovery could not finish or restart the launcher. See logs\\updater.log in the launcher folder.");
            return status;
        }
        Console.InputEncoding = Console.OutputEncoding = new UTF8Encoding(false);
        try
        {
            var request = JsonSerializer.Deserialize<Request>(Console.ReadLine()!, Json)!;
            var control = new Thread(() =>
            {
                while (Console.ReadLine() is { } signal)
                {
                    if (signal == "pause") Ready.Reset();
                    if (signal == "resume") Ready.Set();
                }
                Stop.Cancel();
            })
            { IsBackground = true };
            control.Start();
            Send(new { result = Run(request).GetAwaiter().GetResult() });
            return 0;
        }
        catch (Exception ex)
        {
            Send(new { error = ex.Message });
            return 1;
        }
    }

    record Request(string Action, string Home, int Parent, JsonElement Options, string? Password);
    static async Task<object> Run(Request r)
    {
        var launcher = Path.Combine(Root, "SoulspireLauncher.exe");
        // Only acknowledge the new pair once WebView2 has rendered the local profile.
        if (r.Action == "startup" && (LauncherInstallationService.HasPendingReleasePair(Root) ||
            File.Exists(LauncherInstallationService.GetInstallStatePath(Root))))
            LauncherInstallationService.RecoverFromInterruptedUpdate(Root);

        if (LauncherInstallationService.HasPendingReleasePair(Root))
            throw new InvalidDataException("Recover the interrupted launcher update before continuing.");

        Directory.CreateDirectory(r.Home);
        using var gate = File.Open(Path.Combine(r.Home, "launcher.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        string? retail = r.Action == "retail" ? r.Options.GetProperty("operation").GetString() : null;
        bool useRetail = retail == "use";
        bool saveAccount = retail == "account";
        if (retail=="restore")
        {
            var region = r.Options.GetProperty("region").GetString()!;
            var game = r.Options.GetProperty("gamePath").GetString()!;
            var state = RetailInstall.Scan(region, game, "");
            if (!state.CanManage || string.IsNullOrWhiteSpace(game))
                throw new IOException("Check the game folders before repairing.");
            RetailInstall.RequireIdle();
            try
            {
                using var tx = new RetailTransaction(state.GamePath);
                tx.Rollback();
            }
            catch (Exception ex) when (RetailRecovery.AccessDenied(ex))
            {
                throw new IOException("Windows blocked the restore. Ask an administrator for write access to the FFXI folder, then retry Restore.");
            }
            RetailPatcher.Enabled(r.Home, region, state, false);
            return new { message = "Files restored for recovery. Automatic updates paused. Update FFXI in setup before playing." };
        }
        if (r.Action == "retail" && !useRetail && !saveAccount && retail != "autopatch") return await RetailInstall.Run(r.Options);
        var store = new SettingsService(Root, r.Home);
        var fresh = !File.Exists(store.SettingsPath);
        if (!fresh) _ = JsonSerializer.Deserialize<LauncherSettings>(File.ReadAllText(store.SettingsPath), Json)
            ?? throw new InvalidDataException("Unreadable profile. Restore the settings backup.");
        var s = store.Load();
        if (fresh)
        {
            s.UpdateChannel = UpdateChannel.Testing;
            new SettingsImportService().ImportBestAvailable(s);
        }
        else if (string.IsNullOrWhiteSpace(s.ModernClientPath))
        {
            // 2.x sometimes persisted an empty native root, relative to the old launcher.
            var old = JsonSerializer.Deserialize<LauncherSettings>(File.ReadAllText(store.SettingsPath), Json)!;
            if (Path.IsPathFullyQualified(old.AshitaPath) && !old.AshitaPath.StartsWith(@"\\") &&
                Directory.GetParent(old.AshitaPath) is { } parent)
            {
                var candidate = Path.Combine(parent.FullName, "ModernClient");
                if (File.Exists(Path.Combine(candidate, "native", "VanaCore.exe")))
                {
                    s.ModernClientPath = candidate;
                    s.AshitaPath = old.AshitaPath;
                }
            }
        }
        s.ClientEngine = ModernNative;
        if (string.IsNullOrWhiteSpace(s.ModernClientPath)) s.ModernClientPath = Path.Combine(Root, "ModernClient");
        if (saveAccount)
        {
            string name = r.Options.GetProperty("username").GetString()?.Trim() ?? "";
            if (name.Length is 0 or > 64 || name.Any(char.IsControl) || name.Contains('"'))
                throw new InvalidDataException("Check the SoulspireXI account name.");
            if (!string.IsNullOrWhiteSpace(s.Username) && s.Username != name)
                throw new IOException("The profile changed. Select it again before signing in.");
            if (s.Username != name) s.EncryptedPasswordBase64 = "";
            s.Username = name;
        }
        if (useRetail)
        {
            string region = r.Options.GetProperty("region").GetString()!;
            var game = r.Options.GetProperty("gamePath").GetString()!;
            var found = RetailInstall.Scan(region, game, "");
            if (!found.CanManage || string.IsNullOrWhiteSpace(game))
                throw new IOException("The client changed. Check folders before continuing.");
            s.FfxiPath = found.GamePath;
            s.Language = region;
        }
        bool previewController = r.Action == "load" && r.Options.ValueKind == JsonValueKind.Object &&
            r.Options.TryGetProperty("controller", out var preview) && preview.GetBoolean();
        if (r.Action == "save" || previewController)
        {
            var edits = r.Options.Deserialize<LauncherSettings>(Json)!;
            if (string.IsNullOrWhiteSpace(edits.ModernClientPath) || edits.Username.Any(char.IsControl) || edits.Username.Contains('"') || edits.Username.Length > 64 ||
                edits.Language is not ("US" or "EU" or "JP"))
                throw new InvalidDataException("Check the account, region and VanaCore folder.");
            if (!previewController && (!Enum.IsDefined(edits.WindowMode) ||
                edits.UpdateChannel is not (UpdateChannel.Testing or UpdateChannel.Stable) ||
                edits.WindowWidth is < 640 or > 16384 || edits.WindowHeight is < 480 or > 16384 ||
                edits.MenuWidth is < 640 or > 16384 || edits.MenuHeight is < 480 or > 16384))
                throw new InvalidDataException("Check account, display and channel values.");
            foreach (var path in new[] { edits.ModernClientPath, edits.FfxiPath })
                if (path.Length > 0 && (!Path.IsPathFullyQualified(path) || path.StartsWith(@"\\") || path.Any(char.IsControl)))
                    throw new InvalidDataException("Choose an absolute local folder.");
            if (edits.Username != s.Username)
            {
                s.EncryptedPasswordBase64 = "";
                if (s.Username.Length > 0)
                {
                    s.PendingController = null;
                    s.GamepadDisableEnumeration = false;
                }
            }
            s.Username = edits.Username;
            s.FfxiPath = edits.FfxiPath;
            s.ModernClientPath = edits.ModernClientPath;
            s.Language = edits.Language;
            if (previewController)
                return Controller.Preview(ModernClientConfigGenerator.ResolveProfileDirectory(s.ModernClientPath, ModernNative), s);
            if (edits.PendingController is { } controller)
            {
                s.PendingController = Controller.Validate(controller);
                s.GamepadDisableEnumeration = false;
            }
            s.RememberPassword = edits.RememberPassword;
            s.UpdateChannel = edits.UpdateChannel;
            s.WindowMode = edits.WindowMode;
            s.WindowWidth = edits.WindowWidth;
            s.WindowHeight = edits.WindowHeight;
            s.MenuWidth = edits.MenuWidth;
            s.MenuHeight = edits.MenuHeight;
            s.ModernClientUseD3D11Fallback = edits.ModernClientUseD3D11Fallback;
            s.HardwareMouse = edits.HardwareMouse;
            s.AutoCloseOnLaunch = edits.AutoCloseOnLaunch;
            if (r.Options.TryGetProperty("production", out var production) && production.GetBoolean())
            {
                s.ServerTarget = ServerTargetMode.Production;
                s.UseCustomServer = false;
            }
        }
        void SaveProfile(string? password)
        {
            var temp = Directory.CreateTempSubdirectory("Soulspire-Profile-");
            try
            {
                var staged = new SettingsService(Root, temp.FullName);
                staged.Save(s, password);
                var local = store.SettingsPath + "." + Guid.NewGuid().ToString("N");
                File.Copy(staged.SettingsPath, local);
                File.Move(local, store.SettingsPath, true);
            }
            finally
            {
                // Cleanup must not undo a successful switch after settings.json was replaced.
                try { temp.Delete(true); }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
            }
        }
        if (r.Action == "save" || useRetail || saveAccount) SaveProfile(r.Action == "save" ? r.Password : null);
        var profile = ModernClientConfigGenerator.ResolveProfileDirectory(s.ModernClientPath, ModernNative);
        var fallback = new LauncherManifest();
        var diag = new FfxiInstallDetector().Inspect(s, fallback);
        if (string.IsNullOrWhiteSpace(s.FfxiPath)) s.FfxiPath = diag.DetectedFfxiPath ?? "";
        if (retail == "autopatch")
        {
            var region = r.Options.GetProperty("region").GetString()!;
            var game = r.Options.GetProperty("gamePath").GetString()!;
            if (s.Language != region || !SettingsService.PathsEqual(s.FfxiPath, game))
                throw new IOException("The selected game changed. Check folders before updating.");
            var state = RetailInstall.Scan(region, game, "");
            if (!state.CanManage) throw new IOException("Check the game folders before updating.");
            bool? enable = r.Options.TryGetProperty("enable", out var pref) ? pref.GetBoolean() : null;
            if (!RetailPatcher.Enabled(r.Home, region, state, enable)) return new { skipped = true };
            RetailInstall.State? relocated = null;
            var versions = await RetailRecovery.Update(region, state, copy =>
            {
                RetailPatcher.Enabled(r.Home, region, copy, true);
                s.FfxiPath = copy.GamePath;
                try { SaveProfile(null); }
                catch
                {
                    RetailPatcher.Enabled(r.Home, region, state, true);
                    throw;
                }
                relocated = copy;
            });
            return new { versions.Game, versions.Viewer, relocated };
        }
        if (useRetail || saveAccount || r.Action is "load" or "save")
            return new
            {
                s.Username,
                s.RememberPassword,
                saved = s.EncryptedPasswordBase64.Length > 0,
                s.FfxiPath,
                gameInstalled = RetailInstall.Game(s.FfxiPath),
                retailManaged = s.Language is "US" or "JP" or "EU" &&
                    RetailPatcher.Enabled(r.Home,s.Language,RetailInstall.Scan(s.Language,s.FfxiPath,"")),
                s.ModernClientPath,
                s.WindowWidth,
                s.WindowHeight,
                s.MenuWidth,
                s.MenuHeight,
                s.WindowMode,
                s.ModernClientUseD3D11Fallback,
                s.Language,
                s.HardwareMouse,
                s.AutoCloseOnLaunch,
                s.UpdateChannel,
                s.ServerTarget,
                installed = File.Exists(Path.Combine(profile, "VanaCore.exe")),
                rollback = LauncherInstallationService.CanRollback(Root, out _)
            };
        var updater = new LauncherSelfUpdateService();
        if (r.Action == "rollback")
            return new { exit = updater.LaunchRollbackAndPrepareRestart(launcher, r.Parent) };
        if (r.Action is "startup" or "play-update" or "update")
        {
            bool automatic = r.Action != "update";
            if (automatic && r.Options.TryGetProperty("skip", out var skip) && skip.GetBoolean())
                return new { message = r.Action == "startup" ? "" : "Update failed earlier. Retry in Settings." };
            return await StartupUpdate.Run(updater, s.UpdateChannel, launcher, r.Parent, automatic);
        }
        if (s.UpdateChannel != UpdateChannel.Testing)
            throw new InvalidOperationException("Stable has no signed native VanaCore package. Select Testing in Settings or use your previous launcher.");
        var m = await ApprovedManifest(updater);
        if (ModernClientConfigGenerator.ResolveEngineForLaunch(s, m) != ModernNative || m.ModernClient?.Native is not { } pkg)
            throw new InvalidDataException("Native VanaCore is unavailable on this channel.");
        var plan = StagingRelayService.ResolveConnectionPlan(s, m);
        if (r.Action == "refresh")
        {
            var status = await new ServerStatusService().CheckAsync(plan.StatusProbeHost, plan.StatusProbeLobbyPort, plan.StatusProbeSearchPort, Token);
            return new { m.ManifestVersion, pkg.Tag, pkg.Notes, m.News, status.IsOnline, status.SummaryText };
        }
        if (r.Action is not ("play" or "verify" or "sync")) throw new InvalidOperationException("Unknown action.");
        if (r.Action == "play" && (s.ServerTarget != ServerTargetMode.Production || plan.RequiresLoopbackRelay))
            throw new InvalidOperationException("Use the previous launcher for custom or staging connections, or select Production in Settings.");
        if (System.Diagnostics.Process.GetProcessesByName("VanaCore").Length > 0 && r.Action != "verify")
            throw new IOException("Close VanaCore before updating this installation.");
        RetailCompatibility? compatibility = null;
        var viewer = diag.DetectedPolPath;
        if (r.Action == "play")
        {
            Send(new { progress = "Checking game compatibility" });
            var state = RetailInstall.Scan(s.Language,s.FfxiPath,"");
            if (state.CanManage) viewer = state.PolPath;
            foreach (var path in new[]{s.FfxiPath,state.PolPath})
                if (RetailTransaction.Pending(path))
                {
                    RetailInstall.RequireIdle();
                    Send(new { progress = "Repairing installation" });
                    try { using var recovery = new RetailTransaction(path); }
                    catch (Exception ex) when (RetailRecovery.AccessDenied(ex))
                    {
                        throw new IOException("Windows blocked recovery. Open FFXI setup, enable automatic updates, and approve the administrator prompt.");
                    }
                }
            compatibility = RetailCompatibility.Select(m,s.Language,RetailVersions.Installed(s.Language,s.FfxiPath,false),forPlay:true);
            Send(new { progress = "Verifying game files" });
            compatibility.Verify(s.FfxiPath);
        }
        var sync = new NativeSync(profile, s, Http);
        if (r.Action == "play" && !File.Exists(Path.Combine(s.FfxiPath, "FTABLE.DAT")))
            throw new IOException("Select the installed FINAL FANTASY XI folder in Settings.");
        var result = await sync.Apply(m, pkg, r.Action == "verify");
        if (r.Action != "play") return new { message = result };
        if (pkg.IndependentFlintlockModels) await sync.Models();
        compatibility!.Verify(s.FfxiPath);
        compatibility.VerifyIdentity(profile);
        Send(new { progress = "Ready to play" });
        var ini = NativeConfig.Write(profile, s, plan.BootServerHost, viewer);
        if (s.PendingController != null)
        {
            s.PendingController = null;
            SaveProfile(null);
        }
        var protectedPassword = string.IsNullOrEmpty(r.Password)
            ? (s.RememberPassword ? s.EncryptedPasswordBase64 : "")
            : Convert.ToBase64String(ProtectedData.Protect(Encoding.UTF8.GetBytes(r.Password), null, DataProtectionScope.CurrentUser));
        Checkpoint();
        // Private pipe only. The native host consumes the handoff before responding to WebView2.
        return new
        {
            handoff = new
            {
                profile,
                ini,
                host = plan.BootServerHost,
                s.Username,
                protectedPassword,
                s.Language,
                sha256 = sync.ExecutableHash
            },
            message = "VanaCore launched.",
            exit = s.AutoCloseOnLaunch
        };
    }
}
