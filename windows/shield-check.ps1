# Starts the built Keepers.exe and checks, from outside, that other programs can't get into it.
# Usage: shield-check.ps1 <path to Keepers.exe> <empty work folder>
param([string]$Exe, [string]$Work)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Work | Out-Null
$report = Join-Path $Work 'shield.txt'
$failures = 0
function Check($ok, $what) {
    if ($ok) { Write-Host "  ok    $what" } else { Write-Host "  FAIL  $what"; $script:failures++ }
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class Native {
    [DllImport("kernel32.dll", SetLastError = true)] public static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetWindowDisplayAffinity(IntPtr hwnd, out uint affinity);
    public static int TryOpen(int pid, uint access) {
        var h = OpenProcess(access, false, pid);
        if (h == IntPtr.Zero) return Marshal.GetLastWin32Error();
        CloseHandle(h);
        return 0;
    }
}
'@

# Started the way an attacker might: with a startup hook and diagnostics forced on.
$env:KEEPERS_SHIELD_REPORT = $report
$env:DOTNET_STARTUP_HOOKS = 'C:\nothing\hook.dll'
$env:DOTNET_EnableDiagnostics = '1'
$first = Start-Process -FilePath $Exe -PassThru
Remove-Item Env:DOTNET_STARTUP_HOOKS, Env:DOTNET_EnableDiagnostics, Env:KEEPERS_SHIELD_REPORT

$app = $null
for ($i = 0; $i -lt 30 -and -not $app; $i++) {
    Start-Sleep -Seconds 1
    $app = Get-Process -Name Keepers -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $first.Id -and $_.MainWindowHandle -ne 0 } | Select-Object -First 1
}
Check ($null -ne $app) 'Keepers restarted itself and shows its window'
if (-not $app) { Get-Process -Name Keepers -ErrorAction SilentlyContinue | Stop-Process -Force; exit 1 }
Start-Sleep -Seconds 3
function Running($id) { [bool](Get-Process -Id $id -ErrorAction SilentlyContinue) }
Check (Running $app.Id) 'still running a few seconds later'
Check (-not (Running $first.Id)) 'first copy quit after restarting'

Write-Host '--- report written by Keepers'
Get-Content $report | ForEach-Object { Write-Host "      $_" }
$text = Get-Content $report -Raw
Check ($text -match 'environment: clean') 'restarted copy runs with a clean environment'
Check ($text -match 'extension points disabled: on') 'extension points (global hooks, AppInit DLLs) blocked'
Check ($text -match 'image load restricted: on') 'DLLs from network shares and low-trust folders blocked'
Check ($text -match 'process lock: on') 'process lock applied'

$pipes = [System.IO.Directory]::GetFiles('\\.\pipe\') | Where-Object { $_ -like "*dotnet-diagnostic-$($app.Id)*" }
Check (-not $pipes) '.NET diagnostics channel is closed'

$debug = (whoami /priv | Select-String 'SeDebugPrivilege') -match 'Enabled'
$denied = 5
$vmRead = [Native]::TryOpen($app.Id, 0x0010)     # PROCESS_VM_READ
$vmWrite = [Native]::TryOpen($app.Id, 0x0028)    # PROCESS_VM_WRITE | PROCESS_VM_OPERATION
$thread = [Native]::TryOpen($app.Id, 0x0002)     # PROCESS_CREATE_THREAD
$dup = [Native]::TryOpen($app.Id, 0x0040)        # PROCESS_DUP_HANDLE
$dac = [Native]::TryOpen($app.Id, 0x40000)       # WRITE_DAC
if ($debug) {
    Write-Host '  note  this account has debug rights switched on, which get past any process lock; skipping access checks'
} else {
    Check ($vmRead -eq $denied) "reading its memory refused (error $vmRead)"
    Check ($vmWrite -eq $denied) "writing its memory refused (error $vmWrite)"
    Check ($thread -eq $denied) "starting a thread in it refused (error $thread)"
    Check ($dup -eq $denied) "copying its handles refused (error $dup)"
    Check ($dac -eq $denied) "changing its access list refused (error $dac)"
}
Check ([Native]::TryOpen($app.Id, 0x1000) -eq 0) 'Task Manager style query still allowed'

$aff = 0
[Native]::GetWindowDisplayAffinity($app.MainWindowHandle, [ref]$aff) | Out-Null
Check ($aff -eq 0x11 -or $aff -eq 1) ("window hidden from screen capture (affinity 0x{0:X})" -f $aff)

Stop-Process -Id $app.Id -Force
Start-Sleep -Seconds 1
Check (-not (Running $app.Id)) 'can still be ended (Task Manager works)'

if ($failures) { Write-Host "`n$failures FAILED"; exit 1 }
Write-Host "`nALL PASSED"
