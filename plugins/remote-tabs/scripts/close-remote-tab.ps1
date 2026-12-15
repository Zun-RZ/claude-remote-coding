# Windows side of `close-remote-tab` (invoked by bin/close-remote-tab).
# Ends the CURRENT Claude Code session by walking up the process tree from this
# script to the first `claude.exe` (or `node.exe`) ancestor.
#
# Two ways to end it:
#   (1) bridge session (open-remote-tab's ConPTY host, the claude's parent is
#       `pty_host.py <marker>.inbox`): schedule a graceful `/exit` - a detached
#       helper waits until this session is idle (its turn - the one running this
#       script - has ended), then types `/exit` through the bridge inbox.
#       Why: a session that kills ITSELF from inside its own turn stays in the
#       claude.ai/code session list, while one that exits via `/exit` (or is
#       killed from outside) is moved to the Archived tab. Observed 2026-12-15/16:
#       self-kill 2/2 stayed in the list; `/exit` 3/3, kills from outside 6/6
#       (idle or mid-turn) and this helper 1/1 were archived. The archive rule
#       itself is server-side and undocumented.
#   (2) anything else (no-pywinpty minimized fallback, or the helper gives up):
#       terminate claude directly, as before.
#
# We kill ONLY that process (no tree kill): the in-flight killer is itself a
# descendant of claude, and when claude exits the minimized launcher window
# closes on its own (its `-Command "claude --remote-control"` completes). So a
# tree kill would both risk a race and is unnecessary.
#
# -DryRun: print the target and the way it would end, without doing it.
# -ExitWhenIdle: internal - the detached helper of way (1).
param(
    [switch]$DryRun,
    [switch]$ExitWhenIdle,
    [int]$ClaudePid,
    [string]$Inbox
)

$IdleTimeoutSec = 300   # longer than any final reply; past it (e.g. a question dialog is open) fall back to the kill
$ExitTimeoutSec = 30    # /exit ended the session within 4s in every observed run

if ($ExitWhenIdle) {
    $cfg = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude' }
    $stateFile = Join-Path $cfg "sessions\$ClaudePid.json"
    $deadline = (Get-Date).AddSeconds($IdleTimeoutSec)
    $status = ''
    do {
        Start-Sleep -Seconds 1
        if (-not (Get-Process -Id $ClaudePid -ErrorAction SilentlyContinue)) { exit 0 }   # already gone
        $status = try { [string](Get-Content -LiteralPath $stateFile -Raw -ErrorAction Stop | ConvertFrom-Json).status } catch { '' }
    } while ($status -ne 'idle' -and (Get-Date) -lt $deadline)
    if ($status -eq 'idle') {
        [IO.File]::AppendAllText($Inbox, "/exit`n", [Text.UTF8Encoding]::new($false))
        $deadline = (Get-Date).AddSeconds($ExitTimeoutSec)
        while ((Get-Process -Id $ClaudePid -ErrorAction SilentlyContinue) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 1 }
    }
    # Never idle, or /exit did not end it: the user still asked to close - kill as before.
    if (Get-Process -Id $ClaudePid -ErrorAction SilentlyContinue) { Stop-Process -Id $ClaudePid -Force }
    exit 0
}

$p = Get-CimInstance Win32_Process -Filter "ProcessId=$PID"
$target = $null
while ($p) {
    # claude.exe is unambiguous. node.exe (npm/nvm/volta installs) only counts
    # when its command line references claude, so we never kill an unrelated
    # node ancestor (e.g. a version-manager shim) instead of the session.
    if ($p.Name -ieq 'claude.exe' -or
        ($p.Name -ieq 'node.exe' -and $p.CommandLine -and $p.CommandLine -match 'claude')) {
        $target = $p; break
    }
    if (-not $p.ParentProcessId -or $p.ParentProcessId -eq 0) { break }
    $p = Get-CimInstance Win32_Process -Filter "ProcessId=$($p.ParentProcessId)" -ErrorAction SilentlyContinue
}

if (-not $target) {
    [Console]::Error.WriteLine('close-remote-tab: could not locate the current claude session process')
    exit 1
}

# Way (1) needs the bridge inbox: the claude's parent is the pty_host.py host.
$inboxPath = ''
$bridgeHost = Get-CimInstance Win32_Process -Filter "ProcessId=$($target.ParentProcessId)" -ErrorAction SilentlyContinue
if ($bridgeHost -and $bridgeHost.CommandLine -match 'pty_host\.py' -and $bridgeHost.CommandLine -match '(?:"([^"]+\.inbox)"|(\S+\.inbox))') {
    $inboxPath = $matches[1] + $matches[2]
    if (-not (Test-Path -LiteralPath $inboxPath)) { $inboxPath = '' }
}

if ($DryRun) {
    if ($inboxPath) { Write-Output "would /exit $($target.Name) (pid $($target.ProcessId)) when idle, via $inboxPath" }
    else { Write-Output "would terminate $($target.Name) (pid $($target.ProcessId))" }
    exit 0
}

if ($inboxPath) {
    $shell = (Get-Process -Id $PID).Path   # same host this script runs in (powershell.exe or pwsh)
    Start-Process -FilePath $shell -WindowStyle Hidden -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"",
        '-ExitWhenIdle', '-ClaudePid', $target.ProcessId, '-Inbox', "`"$inboxPath`"")
    Write-Output "session will exit when this turn ends (pid $($target.ProcessId)) - end the turn now"
    exit 0
}

Stop-Process -Id $target.ProcessId -Force
Write-Output "session terminated (pid $($target.ProcessId))"
