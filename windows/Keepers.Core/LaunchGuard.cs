namespace Keepers.Core;

/// <summary>
/// Decides which environment Keepers must run with so that other programs can't hook into the .NET runtime.
///
/// The .NET runtime reads settings such as DOTNET_PROFILER_PATH or DOTNET_STARTUP_HOOKS from the environment before
/// Keepers' own code runs, and by default it opens a "diagnostics" channel that any program running as the same user
/// can use to attach a profiler (that is, load its own code into Keepers). Those can only be turned off before the
/// runtime starts, so Keepers checks its environment on launch and, if needed, starts itself again with a clean one.
/// </summary>
public static class LaunchGuard
{
    static readonly string[] RuntimePrefixes = ["DOTNET_", "COMPlus_", "CORECLR_"];

    /// <summary>Kept because a developer build needs them to find the runtime; a published Keepers.exe ignores them.</summary>
    static readonly string[] Kept = ["DOTNET_ROOT", "DOTNET_ROOT(x86)", "DOTNET_ROOT_X86", "DOTNET_ROOT_X64", "DOTNET_ROOT_ARM64"];

    public const string DisableDiagnostics = "DOTNET_EnableDiagnostics";

    /// <summary>The environment Keepers should run with: no runtime settings from outside, diagnostics off.</summary>
    public static Dictionary<string, string> Clean(IReadOnlyDictionary<string, string> env)
    {
        var clean = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var (k, v) in env)
        {
            var runtime = RuntimePrefixes.Any(p => k.StartsWith(p, StringComparison.OrdinalIgnoreCase));
            if (!runtime || Kept.Contains(k, StringComparer.OrdinalIgnoreCase)) clean[k] = v;
        }
        clean[DisableDiagnostics] = "0";
        return clean;
    }

    /// <summary>True if Keepers was started with an environment other than <see cref="Clean"/> and must start itself again.</summary>
    public static bool NeedsRelaunch(IReadOnlyDictionary<string, string> env)
    {
        var clean = Clean(env);
        if (clean.Count != env.Count) return true;
        foreach (var (k, v) in env)
            if (!clean.TryGetValue(k, out var c) || c != v) return true;
        return false;
    }
}
