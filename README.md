# Screenshot Auto-Paste for OpenCode

Watches the Windows clipboard for new screenshots and pastes them (Ctrl+V only) into the OpenCode desktop app when it is focused. It never presses Enter, so you still review and send manually.

## Files

| File | Purpose |
| --- | --- |
| `screenshot-autopaste.ps1` | Watcher script (PowerShell 5.1+, no dependencies). |
| `start.cmd` | Starts the watcher hidden in the background. |
| `run-hidden.vbs` | GUI-subsystem launcher so no PowerShell console window flashes (used by `start.cmd` and the scheduled task). |
| `stop.cmd` | Stops the watcher. |

## Usage

1. Double-click `start.cmd` (runs hidden; takes the screenshot, then switches back to OpenCode as usual).
2. Take a screenshot (Win+Shift+S, or PrtScn if enabled).
3. Once OpenCode is focused, the image is pasted into the prompt input automatically. Press Enter yourself to send.
4. Double-click `stop.cmd` to stop the watcher.

Log (when started via `start.cmd`): `%TEMP%\screenshot-autopaste.log`

## Options

Run directly to see live output:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\screenshot-autopaste.ps1
```

- `-DryRun` - log detections without sending Ctrl+V.
- `-ProcessNames opencode-desktop` - add other target processes (comma-separated array from PowerShell).
- `-WindowClasses RuneWindow` - match by window class instead of/in addition to process name.
- `-FocusWaitMs 2500` - how long to wait for OpenCode to regain focus after a screenshot.
- `-PollMs 120` - clipboard poll interval.

## Permanent / self-healing setup

Two layers keep the watcher alive:

1. **Startup shortcut** (`shell:startup` → `Screenshot Auto-Paste.lnk`) launches it at every login.
2. **Scheduled task** named `Screenshot Auto-Paste`:
   - Triggers at logon.
   - Runs the watcher hidden directly, with no execution time limit.
   - Re-checks every 2 minutes; because the watcher is single-instance, this is a no-op while it is alive and relaunches it within 2 minutes if it ever gets killed or crashes.
   - Task Scheduler also restarts it on failure (3 tries, 1 minute apart).

The watcher also catches per-cycle errors and keeps polling instead of exiting, and rotates its log at ~512 KB.

To stop it permanently: `Stop-ScheduledTask -TaskName 'Screenshot Auto-Paste'`, `Unregister-ScheduledTask -TaskName 'Screenshot Auto-Paste' -Confirm:$false`, then delete the startup shortcut and run `stop.cmd`.

## Optional: start at login manually

Press Win+R, run `shell:startup`, and drop a shortcut to `start.cmd` in the folder that opens.
