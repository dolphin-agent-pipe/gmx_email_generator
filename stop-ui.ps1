param(
    [int]$Port = 18790,
    [switch]$Wait
)

$ErrorActionPreference = "SilentlyContinue"

function Test-LocalPortOpen {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $client.ConnectAsync("127.0.0.1", $Port)
        if (-not $task.Wait(600)) {
            return $false
        }
        return $client.Connected
    }
    catch {
        return $false
    }
    finally {
        $client.Close()
        $client.Dispose()
    }
}

function Stop-StudioProcesses {
    Get-CimInstance Win32_Process | ForEach-Object {
        $line = $_.CommandLine
        if (-not $line) {
            return
        }
        if ($line -match "studio\.py" -or $line -match "StudioServer") {
            Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
        }
    }
}

function Stop-PortListeners {
    Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.OwningProcess) {
            Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue
        }
    }

  netstat -ano | ForEach-Object {
    $row = $_.Trim()
    if ($row -notmatch "LISTENING") {
      return
    }
    if ($row -notmatch ":$Port\s") {
      return
    }
    if ($row -match "\s+(\d+)\s*$") {
      Stop-Process -Id [int]$Matches[1] -Force -ErrorAction SilentlyContinue
    }
  }
}

function Stop-Mailbox {
    Stop-StudioProcesses
    Stop-PortListeners
}

function Show-PortDiagnostics {
    Write-Host ""
    Write-Host "Port $Port diagnostics (netstat):"
    $rows = netstat -ano | Select-String ":$Port"
    if (-not $rows) {
        Write-Host "  No netstat rows for :$Port (TCP may still accept connects via another stack)."
        return
    }
    $rows | ForEach-Object { Write-Host "  $($_.Line.Trim())" }
    $pids = @()
    $rows | ForEach-Object {
        if ($_.Line -match "\s+(\d+)\s*$") {
            $pids += [int]$Matches[1]
        }
    }
    $pids = $pids | Sort-Object -Unique
    foreach ($procId in $pids) {
        $proc = Get-Process -Id $procId -ErrorAction SilentlyContinue
        if ($proc) {
            $path = try { $proc.Path } catch { "" }
            Write-Host "  PID $procId -> $($proc.ProcessName) $path"
        }
        else {
            Write-Host "  PID $procId -> (not found or access denied)"
        }
    }
}

Stop-Mailbox

if (-not $Wait) {
    return
}

$deadline = (Get-Date).AddSeconds(12)
while ((Get-Date) -lt $deadline) {
    if (-not (Test-LocalPortOpen)) {
        return
    }
    Stop-Mailbox
    Start-Sleep -Milliseconds 400
}

if (Test-LocalPortOpen) {
    Write-Host "Port $Port is still in use."
    Show-PortDiagnostics
    Write-Host ""
    Write-Host "If this is not Mailbox, set STUDIO_PORT to another free port in .env (e.g. 18791), then run start-ui.bat again."
    exit 1
}