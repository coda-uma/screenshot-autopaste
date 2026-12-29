<#
.SYNOPSIS
    Watches the Windows clipboard for new screenshots and pastes them (Ctrl+V)
    into the OpenCode desktop app when it is focused. Never presses Enter.

.DESCRIPTION
    - Polls the clipboard sequence number (cheap, no clipboard locking).
    - When a new image lands on the clipboard, waits briefly for the OpenCode
      window to become foreground (e.g. after the Snipping Tool overlay closes),
      then sends Ctrl+V only.
    - Ignores clipboard changes when another app is focused.
    - Single instance (named mutex).

.PARAMETER DryRun
    Log what would be pasted without sending Ctrl+V.
#>
[CmdletBinding()]
param(
    [string[]]$ProcessNames = @('opencode-desktop'),
    [string[]]$WindowClasses = @('RuneWindow'),
    [int]$PollMs = 120,
    [int]$FocusWaitMs = 2500,
    [int]$SettleMs = 90,
    [switch]$DryRun,
    [switch]$VerboseLog,
    [switch]$Stop,
    [string]$LogPath = (Join-Path $env:TEMP 'screenshot-autopaste.log')
)

$ErrorActionPreference = 'Stop'

if ($Stop) {
    $me = $PID
    Get-CimInstance Win32_Process |
        Where-Object {
            $_.ProcessId -ne $me -and
            $_.Name -match '^(powershell|pwsh)\.exe$' -and
            $_.CommandLine -match '-File\s+"?[^"]*screenshot-autopaste\.ps1' -and
            $_.CommandLine -notmatch '\s-Stop\b'
        } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Write-Host 'Stopped Screenshot Auto-Paste.'
    exit 0
}

if (-not ('Native' -as [type])) {
    Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class Native {
    [DllImport("user32.dll")]
    public static extern uint GetClipboardSequenceNumber();

    [DllImport("user32.dll")]
    public static extern bool IsClipboardFormatAvailable(uint format);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern uint RegisterClipboardFormat(string name);

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetClassName(IntPtr hWnd, StringBuilder sb, int max);

    [DllImport("user32.dll")]
    public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
}
"@
}

$CF_BITMAP = 2
$CF_DIB = 8
$CF_PNG = [Native]::RegisterClipboardFormat('PNG')
$VK_CONTROL = 0x11
$VK_V = 0x56
$KEYUP = 0x2

function Write-Log {
    param([string]$Message)
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $Message
    if ($VerboseLog) {
        try {
            # Keep the log small: rotate once it passes ~512 KB.
            if ((Test-Path -LiteralPath $LogPath) -and ((Get-Item -LiteralPath $LogPath).Length -gt 524288)) {
                Move-Item -LiteralPath $LogPath -Destination "$LogPath.old" -Force -ErrorAction SilentlyContinue
            }
            Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
        } catch { }
    } else {
        Write-Host $line
    }
}

function Test-ClipboardImage {
    if ([Native]::IsClipboardFormatAvailable($CF_DIB)) { return $true }
    if ([Native]::IsClipboardFormatAvailable($CF_BITMAP)) { return $true }
    if ([Native]::IsClipboardFormatAvailable($CF_PNG)) { return $true }
    return $false
}

function Get-ForegroundInfo {
    $h = [Native]::GetForegroundWindow()
    if ($h -eq [IntPtr]::Zero) { return $null }
    $procId = [uint32]0
    [void][Native]::GetWindowThreadProcessId($h, [ref]$procId)
    $procName = ''
    try { $procName = (Get-Process -Id $procId -ErrorAction Stop).ProcessName } catch { }
    $sb = New-Object System.Text.StringBuilder 256
    [void][Native]::GetClassName($h, $sb, $sb.Capacity)
    [pscustomobject]@{
        ProcessName = $procName
        ClassName   = $sb.ToString()
    }
}

function Test-IsTargetFocused {
    $fg = Get-ForegroundInfo
    if (-not $fg) { return $false }
    foreach ($n in $ProcessNames) {
        if ($fg.ProcessName -ieq $n) { return $true }
    }
    foreach ($c in $WindowClasses) {
        if ($fg.ClassName -ieq $c) { return $true }
    }
    return $false
}

function Wait-ForTargetFocus {
    param([int]$TimeoutMs)
    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    while ($true) {
        if (Test-IsTargetFocused) { return $true }
        if ((Get-Date) -ge $deadline) { return $false }
        Start-Sleep -Milliseconds 50
    }
}

function Send-CtrlV {
    [Native]::keybd_event($VK_CONTROL, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 15
    [Native]::keybd_event($VK_V, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 25
    [Native]::keybd_event($VK_V, 0, $KEYUP, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 15
    [Native]::keybd_event($VK_CONTROL, 0, $KEYUP, [UIntPtr]::Zero)
}

# Single instance
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\ScreenshotAutoPaste', [ref]$createdNew)
if (-not $createdNew) {
    Write-Log 'Already running - exiting.'
    exit 0
}

Write-Log ("Watching clipboard (pid={0}; targets: processes=[{1}] classes=[{2}]{3})" -f $PID, ($ProcessNames -join ','), ($WindowClasses -join ','), $(if ($DryRun) { ' DRY RUN' } else { '' }))

$lastSeq = [Native]::GetClipboardSequenceNumber()

$exitCode = 0
try {
    while ($true) {
        try {
            Start-Sleep -Milliseconds $PollMs
            $seq = [Native]::GetClipboardSequenceNumber()
            if ($seq -eq $lastSeq) { continue }
            $lastSeq = $seq

            # Let the clipboard finish rendering the new content.
            Start-Sleep -Milliseconds $SettleMs
            $seq = [Native]::GetClipboardSequenceNumber()
            $lastSeq = $seq

            if (-not (Test-ClipboardImage)) { continue }

            # Snipping overlay may still be closing; wait until OpenCode is foreground.
            if (-not (Wait-ForTargetFocus -TimeoutMs $FocusWaitMs)) {
                Write-Log 'New image on clipboard, but OpenCode not focused - skipped.'
                continue
            }

            # Make sure the clipboard did not change while waiting and still has an image.
            if ([Native]::GetClipboardSequenceNumber() -ne $seq) { continue }
            if (-not (Test-ClipboardImage)) { continue }

            if ($DryRun) {
                Write-Log 'Image detected + OpenCode focused -> WOULD PASTE (dry run).'
                continue
            }

            Send-CtrlV
            Write-Log 'Screenshot pasted into OpenCode (not sent).'

            # Absorb any clipboard change caused by the paste itself.
            Start-Sleep -Milliseconds 350
            $lastSeq = [Native]::GetClipboardSequenceNumber()
        } catch {
            # Never let a transient error kill the watcher; log and keep polling.
            try { Write-Log ("Watcher error (continuing): {0}" -f $_.Exception.Message) } catch { }
            Start-Sleep -Milliseconds 500
        }
    }
} catch {
    try { Write-Log ("FATAL: {0}" -f $_.Exception.Message) } catch { }
    $exitCode = 1
} finally {
    try { $mutex.ReleaseMutex() } catch { }
    try { $mutex.Dispose() } catch { }
}
exit $exitCode
