using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Threading;
using SoulspireLauncher.Services;

namespace SoulspireLauncher;

public partial class App : Application
{
    public const string ApplicationTitle = "SoulspireXI Launcher";
    public static Stopwatch StartupStopwatch { get; } = Stopwatch.StartNew();

    protected override void OnStartup(StartupEventArgs e)
    {
        var executable = LauncherSelfUpdateService.GetCurrentExecutablePath();
        var root = executable is null ? null : Path.GetDirectoryName(executable);
        if (root is not null &&
            (LauncherInstallationService.HasPendingReleasePair(root) || File.Exists(LauncherInstallationService.GetInstallStatePath(root))))
        {
            try
            {
                LauncherInstallationService.RecoverFromInterruptedUpdate(root);
            }
            catch (Exception ex)
            {
                try
                {
                    if (LauncherInstallationService.HasPendingReleasePair(root) &&
                        LauncherInstallationService.GetVerifiedRecoveryUpdater(root) is { } updater)
                    {
                        var stage = Directory.CreateTempSubdirectory("Soulspire-Recover-");
                        var runner = Path.Combine(stage.FullName, LauncherInstallationService.CanonicalUpdaterExeName);
                        File.Copy(updater, runner);
                        var start = new ProcessStartInfo(runner) { UseShellExecute = false, CreateNoWindow = true };
                        start.ArgumentList.Add("--recover");
                        start.ArgumentList.Add("--install-root");
                        start.ArgumentList.Add(root);
                        start.ArgumentList.Add("--parent-pid");
                        start.ArgumentList.Add(Environment.ProcessId.ToString());
                        using var recovery = Process.Start(start) ?? throw new IOException("Could not start the updater.");
                        Shutdown();
                        return;
                    }
                }
                catch (Exception recoveryError)
                {
                    ex = recoveryError;
                }

                MessageBox.Show($"Launcher release recovery could not complete. {ex.Message}",
                    ApplicationTitle, MessageBoxButton.OK, MessageBoxImage.Error);
                Shutdown(1);
                return;
            }
        }

        DispatcherUnhandledException += OnDispatcherUnhandledException;
        base.OnStartup(e);
    }

    private static void OnDispatcherUnhandledException(object sender, DispatcherUnhandledExceptionEventArgs e)
    {
        MessageBox.Show(
            $"SoulspireXI Launcher encountered an unexpected error:\n\n{e.Exception.Message}",
            $"{ApplicationTitle} — Error",
            MessageBoxButton.OK,
            MessageBoxImage.Error);
        e.Handled = true;
    }
}
