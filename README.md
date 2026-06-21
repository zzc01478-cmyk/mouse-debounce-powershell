# Mouse Debounce for Windows PowerShell

A small, configurable PowerShell script that filters very fast repeated mouse
clicks. It can help reduce accidental double-clicks caused by aging mouse
switches.

This is a software workaround. It does not repair mouse hardware.

## What it does

- Installs a low-level mouse hook while the script is running.
- Suppresses repeated button-down events that arrive inside a configurable
  debounce window.
- Drops the matching button-up event for suppressed clicks.
- Does not connect to the network.
- Does not record mouse coordinates, window titles, process names, or telemetry.

## Requirements

- Windows 10 or later.
- Windows PowerShell 5.1 or PowerShell 7+.
- No administrator rights are required for normal use.

The script is intentionally not designed for games, click-speed tools,
professional drawing workflows, or software that depends on very fast repeated
clicks.

## Quick start

Open PowerShell in this folder and run:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\MouseDebounce.ps1
```

Default behavior:

- Filters the left mouse button.
- Uses an 80 ms debounce window.
- Keeps running until you press `Ctrl+C` or close the PowerShell window.

## Examples

Use a 120 ms debounce window:

```powershell
.\MouseDebounce.ps1 -DebounceMs 120
```

Filter left and right buttons:

```powershell
.\MouseDebounce.ps1 -Button Left,Right -DebounceMs 100
```

Filter all supported buttons:

```powershell
.\MouseDebounce.ps1 -Button All -DebounceMs 90
```

Observe what would be suppressed without actually blocking clicks:

```powershell
.\MouseDebounce.ps1 -DryRun
```

Run quietly:

```powershell
.\MouseDebounce.ps1 -Quiet
```

## Parameters

| Parameter | Default | Description |
| --- | --- | --- |
| `-DebounceMs` | `80` | Milliseconds below which repeated clicks are treated as bounce. Try 60-150 ms. |
| `-Button` | `Left` | One or more of `Left`, `Right`, `Middle`, `XButton1`, `XButton2`, or `All`. |
| `-DryRun` | Off | Count would-be suppressed clicks without blocking them. |
| `-Quiet` | Off | Suppress startup and shutdown status messages. |

Start with a small value. If real double-clicks stop working, lower
`-DebounceMs`. If accidental double-clicks still happen, raise it gradually.

## Start at logon

You can create a scheduled task that starts the script when you sign in.
Adjust the path before running these commands:

```powershell
$script = "C:\Tools\MouseDebounce\MouseDebounce.ps1"
$action = New-ScheduledTaskAction `
  -Execute "powershell.exe" `
  -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`" -DebounceMs 80 -Button Left -Quiet"
$trigger = New-ScheduledTaskTrigger -AtLogOn
Register-ScheduledTask `
  -TaskName "MouseDebounce" `
  -Action $action `
  -Trigger $trigger `
  -Description "Filter accidental mouse double-clicks." `
  -Force
```

Remove the scheduled task:

```powershell
Unregister-ScheduledTask -TaskName "MouseDebounce" -Confirm:$false
```

## Safety notes

- Do not run scripts you do not trust.
- `-ExecutionPolicy Bypass` applies only to this process in the examples above.
- This script may interfere with intentional rapid clicking, drag-heavy work,
  accessibility tools, remote desktop sessions, or elevated/secure desktop
  prompts.
- Stop it with `Ctrl+C`, by closing the PowerShell window, or by removing the
  scheduled task if you installed one.

## License

MIT
