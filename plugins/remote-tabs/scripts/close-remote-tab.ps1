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
#       Correction (2026-12-24, claude 2.1.357/358): what decides it is whether
#       claude gets to shut down by itself, not inside vs outside. Killing the
#       claude process left the session in the list (3/3). Ending the bridge host
#       (pty_host.py) closes claude's console; claude then exits on its own within
#       2s and leaves the list (10/10: idle, mid-turn, question open, background
#       command, exit dialog). The outside kills above had ended the host first.
#       So when `/exit` does not end the session, the helper ends the host:
#         - `/exit` opens an "Exit and stop tasks?" dialog when a scheduled task
#           or a background command is left. Nobody can answer it here. We press
#           no key in it (its preselected option may change) - end the host.
#         - the session never goes idle (e.g. a question dialog is open).
#       claude itself is killed only if it outlives its host.
#   (2) anything else (no-pywinpty minimized fallback): terminate claude directly,
#       as before.
#
# In way (2) we kill ONLY that process (no tree kill): the in-flight killer is itself a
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
$HostTimeoutSec = 10    # claude exited within 2s of its host in every observed run

# The pty_host.py process that owns this claude's console, or $null (not a bridge session).
function Get-BridgeHost([int]$ChildPid) {
    $c = Get-CimInstance Win32_Process -Filter "ProcessId=$ChildPid" -ErrorAction SilentlyContinue
    if (-not $c) { return $null }
    $h = Get-CimInstance Win32_Process -Filter "ProcessId=$($c.ParentProcessId)" -ErrorAction SilentlyContinue
    if ($h -and $h.CommandLine -match 'pty_host\.py') { return $h }
    return $null
}

if ($ExitWhenIdle) {
    $cfg = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude' }
    $stateFile = Join-Path $cfg "sessions\$ClaudePid.json"
    $deadline = (Get-Date).AddSeconds($IdleTimeoutSec)
    $turnOver = 'idle', 'shell'   # 'shell' = the turn has ended, only a background command is still running
    $state = $null
    do {
        Start-Sleep -Seconds 1
        if (-not (Get-Process -Id $ClaudePid -ErrorAction SilentlyContinue)) { exit 0 }   # already gone
        $state = try { Get-Content -LiteralPath $stateFile -Raw -ErrorAction Stop | ConvertFrom-Json } catch { $null }
    } while ($state.status -notin $turnOver -and (Get-Date) -lt $deadline)
    if ($state.status -in $turnOver) {
        [IO.File]::AppendAllText($Inbox, "/exit`n", [Text.UTF8Encoding]::new($false))
        $deadline = (Get-Date).AddSeconds($ExitTimeoutSec)
        do {
            Start-Sleep -Seconds 1
            if (-not (Get-Process -Id $ClaudePid -ErrorAction SilentlyContinue)) { exit 0 }
            $state = try { Get-Content -LiteralPath $stateFile -Raw -ErrorAction Stop | ConvertFrom-Json } catch { $null }
        } while ($state.waitingFor -ne 'dialog open' -and (Get-Date) -lt $deadline)
    }
    # Never idle, the exit dialog is open, or /exit did nothing: the user still asked to
    # close. End the host so claude shuts down by itself; kill claude only if it stays.
    $bridgeHost = Get-BridgeHost $ClaudePid
    if ($bridgeHost) {
        Stop-Process -Id $bridgeHost.ProcessId -Force -ErrorAction SilentlyContinue
        $deadline = (Get-Date).AddSeconds($HostTimeoutSec)
        while ((Get-Process -Id $ClaudePid -ErrorAction SilentlyContinue) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
    }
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
$bridgeHost = Get-BridgeHost $target.ProcessId
if ($bridgeHost -and $bridgeHost.CommandLine -match '(?:"([^"]+\.inbox)"|(\S+\.inbox))') {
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
