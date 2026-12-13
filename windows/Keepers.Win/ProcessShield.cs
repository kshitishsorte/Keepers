using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Windows;
using System.Windows.Interop;
using Keepers.Core;

namespace Keepers.Win;

/// <summary>
/// Keeps other programs from interfering with Keepers while it runs:
/// <list type="bullet">
/// <item>restarts with a clean environment so nothing can hook into the .NET runtime (see <see cref="LaunchGuard"/>);</item>
/// <item>turns on Windows' exploit protections that stop DLLs being pushed into the process
///       (global hooks, AppInit DLLs and other "extension points"; DLLs from network shares or low-trust folders);</item>
/// <item>locks the process so other programs running as the same user can't read or write its memory,
///       start threads in it, or attach a debugger (they can still see it and end it, as Task Manager does);</item>
/// <item>hides its windows from screenshots, screen recording and screen sharing by other apps (a setting, on by default).</item>
/// </list>
/// Nothing here stops software running as administrator or as the system, which can always get around it.
/// </summary>
public static class ProcessShield
{
    static readonly string SettingsDir =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Keepers");
    /// <summary>Exists when the user chose to let other apps capture Keepers' windows.</summary>
    static readonly string AllowCaptureFile = Path.Combine(SettingsDir, "allow-screen-capture");

    static readonly List<string> Report = [];

    // ───────────── relaunch with a clean environment

    /// <summary>Starts Keepers again with a clean environment if needed. Returns true if this copy should quit.</summary>
    public static bool RelaunchIfNeeded()
    {
        var env = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (System.Collections.DictionaryEntry e in Environment.GetEnvironmentVariables())
            env[(string)e.Key] = (string?)e.Value ?? "";
        if (!LaunchGuard.NeedsRelaunch(env)) { Report.Add("environment: clean"); return false; }
        if (Environment.ProcessPath is not { } exe) return false;
        try
        {
            var psi = new ProcessStartInfo(exe) { UseShellExecute = false, WorkingDirectory = Environment.CurrentDirectory };
            foreach (var a in Environment.GetCommandLineArgs().Skip(1)) psi.ArgumentList.Add(a);
            psi.Environment.Clear();
            foreach (var (k, v) in LaunchGuard.Clean(env)) psi.Environment[k] = v;
            return Process.Start(psi) is not null;
        }
        catch { return false; }   // couldn't restart: carry on unprotected rather than not open at all
    }

    // ───────────── exploit protections and process lock

    public static void Apply()
    {
        Mitigate();
        LockProcess();
        WriteReport();
    }

    const int ProcessImageLoadPolicy = 10, ProcessExtensionPointDisablePolicy = 6;

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetProcessMitigationPolicy(int policy, ref uint flags, nint size);

    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)]
    static extern bool PathIsNetworkPathW(string path);

    static void Mitigate()
    {
        // Blocks AppInit DLLs, global window hooks, legacy input methods and Winsock providers from loading into Keepers.
        uint extension = 1;   // DisableExtensionPoints
        Set("extension points disabled", ProcessExtensionPointDisablePolicy, extension);

        // DLLs must come from this PC (not a network share), must not be low-trust downloads, and Windows' own copies win.
        // When Keepers itself is run from a network share its runtime files are there too, so remote DLLs stay allowed.
        var remote = Environment.ProcessPath is { } p && PathIsNetworkPathW(p);
        uint image = (remote ? 0u : 1u) /* NoRemoteImages */ | 2u /* NoLowMandatoryLabelImages */ | 4u /* PreferSystem32Images */;
        Set("image load restricted" + (remote ? " (network share: remote DLLs allowed)" : ""), ProcessImageLoadPolicy, image);

        // Left out on purpose, because they break Keepers:
        //  • Dynamic code prohibited: .NET compiles code as it runs (JIT), so the app couldn't start.
        //  • Microsoft-signed DLLs only: graphics drivers (used to draw the window) and photo codecs such as HEIC
        //    come from other publishers, so the window or HEIC photos would fail.
        static void Set(string name, int policy, uint flags)
        {
            var ok = SetProcessMitigationPolicy(policy, ref flags, sizeof(uint));
            Report.Add($"{name}: {(ok ? "on" : $"failed ({Marshal.GetLastWin32Error()})")}");
        }
    }

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool ConvertStringSecurityDescriptorToSecurityDescriptorW(string sddl, uint revision, out nint sd, out uint size);

    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool GetSecurityDescriptorDacl(nint sd, out bool present, out nint dacl, out bool defaulted);

    [DllImport("advapi32.dll")]
    static extern uint SetSecurityInfo(nint handle, int type, uint info, nint owner, nint group, nint dacl, nint sacl);

    [DllImport("kernel32.dll")]
    static extern nint GetCurrentProcess();

    [DllImport("kernel32.dll")]
    static extern nint LocalFree(nint mem);

    /// <summary>
    /// Replaces the process's access list. Other programs running as the user may only see that Keepers is running,
    /// wait for it and end it (Task Manager still works). Reading or writing its memory, starting threads in it,
    /// copying its handles or attaching a debugger is refused. "Owner rights" stops them from simply changing the list back.
    /// </summary>
    static void LockProcess()
    {
        const uint Terminate = 0x0001, QueryLimited = 0x1000, ReadControl = 0x20000, Synchronize = 0x100000;
        var user = WindowsIdentity.GetCurrent().User?.Value;
        if (user is null) { Report.Add("process lock: failed (no user)"); return; }
        var sddl = $"D:P(A;;0x1FFFFF;;;SY)(A;;0x{ReadControl | Synchronize:X};;;OW)(A;;0x{Terminate | QueryLimited | ReadControl | Synchronize:X};;;{user})";
        if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl, 1, out var sd, out _))
        {
            Report.Add($"process lock: failed ({Marshal.GetLastWin32Error()})");
            return;
        }
        try
        {
            GetSecurityDescriptorDacl(sd, out _, out var dacl, out _);
            const int KernelObject = 6;
            const uint Dacl = 0x4, ProtectedDacl = 0x80000000;
            var err = SetSecurityInfo(GetCurrentProcess(), KernelObject, Dacl | ProtectedDacl, 0, 0, dacl, 0);
            Report.Add($"process lock: {(err == 0 ? "on" : $"failed ({err})")}");
        }
        finally { LocalFree(sd); }
    }

    /// <summary>KEEPERS_SHIELD_REPORT=file writes what was turned on, for the automated checks.</summary>
    static void WriteReport()
    {
        if (Environment.GetEnvironmentVariable("KEEPERS_SHIELD_REPORT") is not { Length: > 0 } path) return;
        try { File.WriteAllLines(path, Report); } catch { }
    }

    // ───────────── screen capture

    [DllImport("user32.dll", SetLastError = true)]
    static extern bool SetWindowDisplayAffinity(nint hwnd, uint affinity);

    const uint WDA_NONE = 0, WDA_MONITOR = 1, WDA_EXCLUDEFROMCAPTURE = 0x11;

    public static bool HideFromCapture
    {
        get => !File.Exists(AllowCaptureFile);
        set
        {
            try
            {
                if (value) File.Delete(AllowCaptureFile);
                else { Directory.CreateDirectory(SettingsDir); File.WriteAllText(AllowCaptureFile, ""); }
            }
            catch { }
            foreach (Window w in Application.Current.Windows) ApplyCapture(w);
        }
    }

    /// <summary>Covers every Keepers window, including dialogs, as soon as it has a handle.</summary>
    public static void WatchWindows() =>
        EventManager.RegisterClassHandler(typeof(Window), FrameworkElement.LoadedEvent,
            new RoutedEventHandler((s, _) => { if (s is Window w) ApplyCapture(w); }));

    public static void ApplyCapture(Window w)
    {
        var hwnd = new WindowInteropHelper(w).Handle;
        if (hwnd == 0) return;
        if (!HideFromCapture) { SetWindowDisplayAffinity(hwnd, WDA_NONE); return; }
        // Windows 10 2004 and later leave the window out of captures; older versions show it as a black box instead.
        if (!SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE)) SetWindowDisplayAffinity(hwnd, WDA_MONITOR);
    }
}
