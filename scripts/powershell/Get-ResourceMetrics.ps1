param (
    [string]$ServerName = "localhost",
    [string]$OutputDir = "./reports/analysis-results"
)

Set-StrictMode -Version Latest

function Get-ResourceMetrics {
    <#
    .SYNOPSIS
    Collects system resource metrics for SQL Server performance analysis
    #>

    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $metrics = @{
        timestamp = Get-Date -Format "o"
        server = $ServerName
        system = @{}
    }

    Write-Host "[*] Collecting CPU metrics..."
    try {
        $cpuMetrics = @{
            timestamp = Get-Date
        }

        # Get CPU utilization
        $cpuCounter = Get-Counter -Counter "\Processor(_Total)\% Processor Time" -SampleInterval 1 -MaxSamples 5 -ErrorAction SilentlyContinue
        if ($cpuCounter) {
            $cpuMetrics.avgProcessorTime = [Math]::Round(($cpuCounter.CounterSamples.CookedValue | Measure-Object -Average).Average, 2)
            $cpuMetrics.maxProcessorTime = [Math]::Round(($cpuCounter.CounterSamples.CookedValue | Measure-Object -Maximum).Maximum, 2)
        }

        # Context switches
        $contextSwitches = Get-Counter -Counter "\System\Context Switches/sec" -SampleInterval 1 -MaxSamples 3 -ErrorAction SilentlyContinue
        if ($contextSwitches) {
            $cpuMetrics.avgContextSwitches = [Math]::Round(($contextSwitches.CounterSamples.CookedValue | Measure-Object -Average).Average, 2)
        }

        $metrics.system.cpu = @{ status = "success"; data = $cpuMetrics }
    } catch {
        $metrics.system.cpu = @{ status = "error"; error = $_.Exception.Message }
    }

    Write-Host "[*] Collecting memory metrics..."
    try {
        $memMetrics = @{}

        # Physical memory
        $physMem = Get-Counter -Counter "\Memory\Available MBytes" -SampleInterval 1 -MaxSamples 3 -ErrorAction SilentlyContinue
        if ($physMem) {
            $memMetrics.availableMB = [Math]::Round(($physMem.CounterSamples.CookedValue | Measure-Object -Average).Average, 2)
        }

        # Memory pages
        $pagesFault = Get-Counter -Counter "\Memory\Pages/sec" -SampleInterval 1 -MaxSamples 3 -ErrorAction SilentlyContinue
        if ($pagesFault) {
            $memMetrics.pageFaultsPerSec = [Math]::Round(($pagesFault.CounterSamples.CookedValue | Measure-Object -Average).Average, 2)
        }

        $metrics.system.memory = @{ status = "success"; data = $memMetrics }
    } catch {
        $metrics.system.memory = @{ status = "error"; error = $_.Exception.Message }
    }

    Write-Host "[*] Collecting disk I/O metrics..."
    try {
        $diskMetrics = @{}

        # Disk queue length
        $diskQueue = Get-Counter -Counter "\PhysicalDisk(_Total)\Current Disk Queue Length" -SampleInterval 1 -MaxSamples 3 -ErrorAction SilentlyContinue
        if ($diskQueue) {
            $diskMetrics.avgDiskQueueLength = [Math]::Round(($diskQueue.CounterSamples.CookedValue | Measure-Object -Average).Average, 2)
        }

        # Disk read/write bytes per sec
        $diskRead = Get-Counter -Counter "\PhysicalDisk(_Total)\Disk Read Bytes/sec" -SampleInterval 1 -MaxSamples 3 -ErrorAction SilentlyContinue
        if ($diskRead) {
            $diskMetrics.avgDiskReadBytesPerSec = [Math]::Round(($diskRead.CounterSamples.CookedValue | Measure-Object -Average).Average, 2)
        }

        $diskWrite = Get-Counter -Counter "\PhysicalDisk(_Total)\Disk Write Bytes/sec" -SampleInterval 1 -MaxSamples 3 -ErrorAction SilentlyContinue
        if ($diskWrite) {
            $diskMetrics.avgDiskWriteBytesPerSec = [Math]::Round(($diskWrite.CounterSamples.CookedValue | Measure-Object -Average).Average, 2)
        }

        $metrics.system.disk = @{ status = "success"; data = $diskMetrics }
    } catch {
        $metrics.system.disk = @{ status = "error"; error = $_.Exception.Message }
    }

    Write-Host "[*] Collecting network metrics..."
    try {
        $netMetrics = @{}

        # Network bytes per sec
        $netBytes = Get-Counter -Counter "\Network Interface(*)\Bytes Total/sec" -SampleInterval 1 -MaxSamples 3 -ErrorAction SilentlyContinue
        if ($netBytes) {
            $netMetrics.avgNetworkBytesPerSec = [Math]::Round(($netBytes.CounterSamples.CookedValue | Measure-Object -Average).Average, 2)
        }

        $metrics.system.network = @{ status = "success"; data = $netMetrics }
    } catch {
        $metrics.system.network = @{ status = "error"; error = $_.Exception.Message }
    }

    Write-Host "[*] Collecting process-specific metrics..."
    try {
        $sqlProcess = Get-Process sqlservr -ErrorAction SilentlyContinue
        if ($sqlProcess) {
            $processMetrics = @{
                processId = $sqlProcess.Id
                workingSetMB = [Math]::Round($sqlProcess.WorkingSet / 1MB, 2)
                privateMB = [Math]::Round($sqlProcess.PrivateMemorySize64 / 1MB, 2)
                threadCount = $sqlProcess.Threads.Count
                handleCount = $sqlProcess.HandleCount
            }
            $metrics.system.sqlServerProcess = @{ status = "success"; data = $processMetrics }
        } else {
            $metrics.system.sqlServerProcess = @{ status = "warning"; message = "SQL Server process not found" }
        }
    } catch {
        $metrics.system.sqlServerProcess = @{ status = "error"; error = $_.Exception.Message }
    }

    New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
    $outputFile = Join-Path $OutputDir "resources_$timestamp.json"
    $metrics | ConvertTo-Json -Depth 10 | Set-Content -Path $outputFile
    Write-Host "[+] Resource metrics saved to: $outputFile"

    return $metrics
}

try {
    Write-Host "[*] SQL Server Resource Metrics Collection`n"
    $resourceMetrics = Get-ResourceMetrics
    Write-Host "`n[+] Resource collection completed"
    return $resourceMetrics
} catch {
    Write-Error "Fatal error: $_"
    exit 1
}
