using System.Diagnostics;

namespace Launcher3;

internal static class WebViewSetup
{
    const string Bootstrapper = "https://go.microsoft.com/fwlink/p/?LinkId=2124703";
    const int MaxBytes = 10 * 1024 * 1024;

    internal static bool Ensure() => Ensure(Upgrade.HasWebView2, Upgrade.Confirm,
        () => InstallAsync().GetAwaiter().GetResult(), Upgrade.Warn);

    internal static bool Ensure(Func<bool> present, Func<string, bool> confirm,
        Func<int> install, Action<string> warn)
    {
        if (present()) return true;
        if (!confirm("SoulspireXI needs Microsoft Edge WebView2 to open. Download and install it from Microsoft now?"))
            return false;
        try
        {
            int exit = install();
            // An overlapping Edge update can finish the install first.
            if (present()) return true;
            warn(exit == 3010 ? "Restart Windows, then open SoulspireXI again." :
                $"WebView2 is still unavailable (installer code {exit}). Retry or repair Microsoft Edge WebView2 Runtime in Windows Settings.");
        }
        catch (Exception ex)
        {
            warn($"WebView2 setup could not finish. {ex.Message}\n\nCheck your connection and open SoulspireXI again to retry.");
        }
        return false;
    }

    internal static async Task DownloadAsync(HttpClient http, Stream output, CancellationToken token)
    {
        var url = new Uri(Bootstrapper);
        for (int hop = 0; hop < 5; hop++)
        {
            using var response = await http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, token);
            if ((int)response.StatusCode is 301 or 302 or 303 or 307 or 308)
            {
                if (response.Headers.Location is not { } location || !Uri.TryCreate(url, location, out var next) ||
                    next.Scheme != "https" || !next.IsDefaultPort || next.UserInfo.Length != 0 ||
                    !next.Host.EndsWith(".microsoft.com", StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Unexpected WebView2 download location.");
                url = next;
                continue;
            }
            response.EnsureSuccessStatusCode();
            await response.Content.LoadIntoBufferAsync(MaxBytes).WaitAsync(token);
            await response.Content.CopyToAsync(output, token);
            return;
        }
        throw new InvalidDataException("Too many WebView2 download redirects.");
    }

    static async Task<int> InstallAsync()
    {
        var folder = Directory.CreateTempSubdirectory("Soulspire-WebView2-");
        try
        {
            var path = Path.Combine(folder.FullName, "MicrosoftEdgeWebview2Setup.exe");
            using var http = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false });
            using var timeout = new CancellationTokenSource(TimeSpan.FromMinutes(2));
            await using (var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                await DownloadAsync(http, output, timeout.Token);
            using var hold = File.OpenRead(path);
            InstallerTrust.RequirePublisher(path, "Microsoft Corporation");
            using var setup = Process.Start(new ProcessStartInfo(path, "/silent /install")
            {
                UseShellExecute = false, WorkingDirectory = folder.FullName
            }) ?? throw new IOException("Windows could not start the WebView2 installer.");
            await setup.WaitForExitAsync();
            return setup.ExitCode;
        }
        finally
        {
            try { folder.Delete(true); }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
        }
    }
}
