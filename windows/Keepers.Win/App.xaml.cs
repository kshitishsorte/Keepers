using System.Windows;

namespace Keepers.Win;

public partial class App : Application
{
    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        // Restarts with a clean environment first (see ProcessShield); this copy then just quits.
        if (ProcessShield.RelaunchIfNeeded()) { Shutdown(); return; }
        ProcessShield.Apply();
        ProcessShield.WatchWindows();
        MainWindow = new MainWindow();
        MainWindow.Show();
    }
}
