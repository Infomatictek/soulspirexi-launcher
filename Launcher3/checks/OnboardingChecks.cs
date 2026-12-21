using System.Net;
using Launcher3;
using SoulspireLauncher.Services;

internal static class OnboardingChecks
{
    static void Check(bool ok, string reason)
    {
        if (!ok) throw new InvalidDataException(reason);
    }

    sealed class Redirect(string next) : HttpMessageHandler
    {
        internal int Hits;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            if (++Hits == 1)
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.Redirect)
                    { Headers = { Location = new Uri(next) } });
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                { Content = new ByteArrayContent("fixture"u8.ToArray()) });
        }
    }

    internal static async Task Run(string root, bool live)
    {
        bool ready = true;
        int prompts = 0, installs = 0, warnings = 0;
        bool Ensure(bool consent, Func<int> run) => WebViewSetup.Ensure(() => ready,
            _ => { prompts++; return consent; }, () => { installs++; return run(); }, _ => warnings++);
        Check(Ensure(true, () => 0) && prompts == 0 && installs == 0, "Reinstalled present runtime");
        ready = false;
        Check(!Ensure(false, () => 0) && prompts == 1 && installs == 0 && warnings == 0, "Ignored decline");
        Check(!Ensure(true, () => 0) && warnings == 1, "Trusted installer exit without recheck");
        Check(!Ensure(true, () => throw new HttpRequestException()) && warnings == 2, "Ignored network error");
        Check(Ensure(true, () => { ready = true; return 0; }) && installs == 3, "Did not resume after setup");

        foreach (var host in new[] { "http://download.microsoft.com/", "https://microsoft.com.example.org/",
                     "https://download.microsoft.com:8443/", "https://user@download.microsoft.com/" })
        {
            var redirect = new Redirect(host);
            using var client = new HttpClient(redirect);
            try
            {
                await WebViewSetup.DownloadAsync(client, Stream.Null, default);
                throw new Exception("Unsafe installer redirect accepted");
            }
            catch (InvalidDataException) { Check(redirect.Hits == 1, "Followed unsafe redirect"); }
        }
        using var valid = new HttpClient(new Redirect("https://msedge.sf.dl.delivery.mp.microsoft.com/setup.exe"));
        using var data = new MemoryStream();
        await WebViewSetup.DownloadAsync(valid, data, default);
        Check(data.Length == 7, "Missing WebView2 download");
        if (OperatingSystem.IsWindows())
        {
            var path = Path.Combine(root, "unsigned.exe");
            File.WriteAllBytes(path, data.ToArray());
            try { InstallerTrust.RequirePublisher(path, "Microsoft Corporation"); throw new Exception("Unsigned installer accepted"); }
            catch (InvalidDataException) { }
        }
        Console.WriteLine("WebView2 detection, consent, retry, download and recheck passed.");
        if (!live) return;

        using var http = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false });
        var installer = Path.Combine(root, "MicrosoftEdgeWebview2Setup.exe");
        await using (var file = File.Create(installer))
            await WebViewSetup.DownloadAsync(http, file, default);
        if (OperatingSystem.IsWindows()) InstallerTrust.RequirePublisher(installer, "Microsoft Corporation");
        var service = new LauncherSelfUpdateService(http);
        var folder = Path.Combine(root, "launcher");
        Task<string> Install() => LauncherSetup.Install(service, folder, null, default);
        var exe = await Install();
        var state = LauncherInstallationService.LoadInstallState(folder)!;
        Check(File.Exists(exe) && File.Exists(Path.Combine(folder, "SoulspireUpdater.exe")), "Missing installed pair");
        Check(await Install() == exe && !LauncherInstallationService.CanRollback(folder, out _), "Repeated setup replaced pair");
        Console.WriteLine($"Installed and rechecked signed Testing {state.CurrentVersion} in temporary storage. No executables launched.");
    }
}
