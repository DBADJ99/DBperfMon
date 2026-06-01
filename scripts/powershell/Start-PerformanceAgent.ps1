param (
    [string]$Mode = "full",
    [string]$ServerName = $env:SQL_SERVER,
    [string]$DatabaseName = $env:SQL_DATABASE
)

<#
.SYNOPSIS
    Start-PerformanceAgent - Main orchestrator for SQL Server performance tuning
.PARAMETER Mode
    full   - Run all collectors + Python agent
    collect - PowerShell data collection only
    agent  - Python agent analysis only
#>

Set-StrictMode -Version Latest

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$ScriptsDir = Join-Path $ProjectRoot "scripts"
$AgentDir = Join-Path $ProjectRoot "agent"

Write-Host "`n╔════════════════════════════════════════════════════════╗"
Write-Host "║     SQL Server Performance Tuning Agent Orchestrator    ║"
Write-Host "╚════════════════════════════════════════════════════════╝`n"

if ($Mode -in @("full", "collect")) {
    Write-Host "[*] PHASE 1: PowerShell Metrics Collection`n"

    $collectors = @(
        "Get-SQLServerMetrics",
        "Get-BlockingAnalysis",
        "Get-ResourceMetrics"
    )

    foreach ($collector in $collectors) {
        $scriptPath = Join-Path $ScriptsDir "powershell" "$collector.ps1"
        Write-Host "[→] Executing $collector..."
        try {
            if ($collector -eq "Get-ResourceMetrics") {
                & $scriptPath
            } else {
                & $scriptPath -ServerName $ServerName -DatabaseName $DatabaseName
            }
        } catch {
            Write-Warning "Error in $collector: $_"
        }
    }
    Write-Host "`n[✓] Metrics collection complete`n"
}

if ($Mode -in @("full", "agent")) {
    Write-Host "[*] PHASE 2: Claude AI Agent Analysis`n"

    # Check Python and dependencies
    $pythonExe = Get-Command python -ErrorAction SilentlyContinue
    if (-not $pythonExe) {
        Write-Error "Python not found. Please install Python 3.9+"
        exit 1
    }

    Write-Host "[→] Executing Claude AI Agent..."
    Push-Location $AgentDir
    try {
        & python agent.py
    } catch {
        Write-Error "Agent execution failed: $_"
    } finally {
        Pop-Location
    }

    Write-Host "`n[✓] Agent analysis complete`n"
}

Write-Host "[✓] Performance tuning orchestration complete!"
Write-Host "`nCheck reports in: $ProjectRoot\reports\`n"
