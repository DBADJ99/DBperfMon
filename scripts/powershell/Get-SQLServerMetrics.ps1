param (
    [string]$ServerName = "localhost",
    [string]$DatabaseName = "master",
    [string]$OutputDir = "./reports/analysis-results",
    [string]$Credential = $null
)

#Requires -Version 7.0

<#
.SYNOPSIS
    Collects comprehensive SQL Server performance metrics and outputs as JSON.

.DESCRIPTION
    Connects to SQL Server and gathers metrics on:
    - Top resource-consuming queries
    - Wait statistics
    - Index usage patterns
    - Active sessions
    - Missing and unused indexes

.PARAMETER ServerName
    SQL Server instance name (default: localhost)

.PARAMETER DatabaseName
    Database to analyze (default: master)

.PARAMETER OutputDir
    Directory to store JSON output files

.PARAMETER Credential
    PSCredential for SQL Auth (if using Windows Auth, omit this parameter)
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function New-DatabaseConnection {
    param(
        [string]$ServerName,
        [string]$DatabaseName,
        [pscredential]$Credential
    )

    $connectionString = "Server=$ServerName;Database=$DatabaseName;Connection Timeout=30;Encrypt=true;TrustServerCertificate=true;"

    if ($Credential) {
        $connectionString += "User ID=$($Credential.Username);Password=$($Credential.GetNetworkCredential().Password);"
    } else {
        $connectionString += "Integrated Security=true;"
    }

    $sqlConnection = New-Object System.Data.SqlClient.SqlConnection
    $sqlConnection.ConnectionString = $connectionString
    try {
        $sqlConnection.Open()
        return $sqlConnection
    } catch {
        Write-Error "Failed to connect to $ServerName : $_"
        throw
    }
}

function Execute-SQLQuery {
    param(
        [System.Data.SqlClient.SqlConnection]$Connection,
        [string]$QueryText,
        [int]$CommandTimeout = 300
    )

    $command = $Connection.CreateCommand()
    $command.CommandText = $QueryText
    $command.CommandTimeout = $CommandTimeout

    $adapter = New-Object System.Data.SqlClient.SqlDataAdapter $command
    $dataTable = New-Object System.Data.DataTable
    $adapter.Fill($dataTable) | Out-Null

    return $dataTable
}

function ConvertTo-Hashtable {
    param([System.Data.DataTable]$DataTable)

    if ($DataTable.Rows.Count -eq 0) {
        return @()
    }

    $result = @()
    foreach ($row in $DataTable.Rows) {
        $hashtable = @{}
        foreach ($column in $DataTable.Columns) {
            $value = $row[$column.ColumnName]
            $hashtable[$column.ColumnName] = if ($null -eq $value) { $null } else { $value }
        }
        $result += $hashtable
    }
    return $result
}

function Get-SQLServerMetrics {
    param(
        [System.Data.SqlClient.SqlConnection]$Connection,
        [string]$OutputDir
    )

    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $metrics = @{
        timestamp = Get-Date -Format "o"
        server = $Connection.DataSource
        database = $Connection.Database
        checks = @{}
    }

    Write-Host "[*] Collecting top resource-consuming queries..."
    $sqlContent = Get-Content -Path "./scripts/sql/dmv-queries.sql" -Raw
    $queries = $sqlContent -split "-- ============================================================================" | `
        Where-Object { $_.Trim() } | `
        ForEach-Object { $_ -replace "^.*?^", "" }

    try {
        $queryStatsQuery = @"
SELECT TOP 50
    DB_NAME(qs.database_id) AS DatabaseName,
    SUBSTRING(st.text, (qs.statement_start_offset / 2) + 1,
        ((CASE WHEN qs.statement_end_offset = -1
          THEN LEN(CONVERT(NVARCHAR(MAX), st.text)) * 2
          ELSE qs.statement_end_offset
          END - qs.statement_start_offset) / 2) + 1) AS QueryText,
    qs.execution_count,
    qs.total_elapsed_time / 1000000.0 AS TotalElapsedTimeSeconds,
    CAST(qs.total_elapsed_time AS FLOAT) / qs.execution_count / 1000 AS AvgElapsedTimeMS,
    qs.total_logical_reads,
    CAST(qs.total_logical_reads AS FLOAT) / qs.execution_count AS AvgLogicalReads,
    qs.total_physical_reads,
    qs.total_worker_time / 1000000.0 AS TotalCPUTimeSeconds,
    qs.creation_time,
    qs.last_execution_time,
    qs.query_hash,
    qs.query_plan_hash
FROM sys.dm_exec_query_stats qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) st
WHERE DB_NAME(qs.database_id) NOT IN ('master', 'model', 'msdb', 'tempdb')
  AND qs.execution_count > 5
ORDER BY qs.total_elapsed_time DESC
"@
        $queryStats = Execute-SQLQuery -Connection $Connection -QueryText $queryStatsQuery
        $metrics.checks["TopQueries"] = @{
            status = "success"
            recordCount = $queryStats.Rows.Count
            data = ConvertTo-Hashtable -DataTable $queryStats
        }
    } catch {
        $metrics.checks["TopQueries"] = @{ status = "error"; error = $_.Exception.Message }
    }

    Write-Host "[*] Collecting wait statistics..."
    try {
        $waitStatsQuery = @"
SELECT TOP 25
    wait_type,
    wait_time_ms,
    signal_wait_time_ms,
    waiting_tasks_count,
    wait_time_ms - signal_wait_time_ms AS ResourceWaitTimeMS,
    CAST(100.0 * (wait_time_ms - signal_wait_time_ms) / SUM(wait_time_ms)
        OVER() AS NUMERIC(5, 2)) AS PercentageOfTotalWaits
FROM sys.dm_os_wait_stats
WHERE wait_type NOT IN (
    'CLR_SEMAPHORE', 'DBMIRROR_EVENTS_QUEUE', 'LAZYWRITER_SLEEP',
    'SLEEP_TASK', 'SLEEP_SYSTEMTASK', 'SQLTRACE_BUFFER_FLUSH'
)
ORDER BY wait_time_ms DESC
"@
        $waitStats = Execute-SQLQuery -Connection $Connection -QueryText $waitStatsQuery
        $metrics.checks["WaitStatistics"] = @{
            status = "success"
            recordCount = $waitStats.Rows.Count
            data = ConvertTo-Hashtable -DataTable $waitStats
        }
    } catch {
        $metrics.checks["WaitStatistics"] = @{ status = "error"; error = $_.Exception.Message }
    }

    Write-Host "[*] Collecting index usage statistics..."
    try {
        $indexUsageQuery = @"
SELECT
    OBJECT_NAME(i.object_id) AS TableName,
    i.name AS IndexName,
    i.type_desc,
    ISNULL(ius.user_seeks, 0) AS UserSeeks,
    ISNULL(ius.user_scans, 0) AS UserScans,
    ISNULL(ius.user_lookups, 0) AS UserLookups,
    ISNULL(ius.user_updates, 0) AS UserUpdates,
    ius.last_user_seek,
    ius.last_user_scan,
    ISNULL(ius.user_seeks + ius.user_scans + ius.user_lookups, 0) AS TotalReads,
    ISNULL(ps.used_page_count * 8, 0) AS UsedPageCountKB
FROM sys.indexes i
LEFT JOIN sys.dm_db_index_usage_stats ius ON i.object_id = ius.object_id
    AND i.index_id = ius.index_id
    AND ius.database_id = DB_ID()
LEFT JOIN sys.dm_db_partition_stats ps ON i.object_id = ps.object_id
    AND i.index_id = ps.index_partition_num
WHERE OBJECTPROPERTY(i.object_id, 'IsUserTable') = 1
  AND i.index_id > 0
ORDER BY ISNULL(ius.user_seeks + ius.user_scans + ius.user_lookups, 0) DESC
"@
        $indexUsage = Execute-SQLQuery -Connection $Connection -QueryText $indexUsageQuery
        $metrics.checks["IndexUsage"] = @{
            status = "success"
            recordCount = $indexUsage.Rows.Count
            data = ConvertTo-Hashtable -DataTable $indexUsage
        }
    } catch {
        $metrics.checks["IndexUsage"] = @{ status = "error"; error = $_.Exception.Message }
    }

    Write-Host "[*] Collecting active sessions and requests..."
    try {
        $sessionsQuery = @"
SELECT TOP 20
    s.session_id,
    s.login_name,
    s.host_name,
    s.program_name,
    r.command,
    r.status,
    r.cpu_time / 1000.0 AS CPUTimeMs,
    r.total_elapsed_time / 1000.0 AS ElapsedTimeMs,
    r.reads,
    r.writes,
    r.logical_reads,
    ISNULL(r.granted_query_memory * 8, 0) AS GrantedMemoryKB,
    r.start_time,
    SUBSTRING(st.text, ISNULL(r.statement_start_offset, 0) / 2 + 1,
        (CASE WHEN ISNULL(r.statement_end_offset, -1) = -1
          THEN LEN(CONVERT(NVARCHAR(MAX), st.text)) * 2
          ELSE ISNULL(r.statement_end_offset, 0)
          END - ISNULL(r.statement_start_offset, 0)) / 2 + 1) AS QueryText
FROM sys.dm_exec_sessions s
LEFT JOIN sys.dm_exec_requests r ON s.session_id = r.session_id
LEFT JOIN sys.dm_exec_sql_text(r.sql_handle) st ON 1=1
WHERE s.session_id > 50
ORDER BY r.cpu_time DESC
"@
        $sessions = Execute-SQLQuery -Connection $Connection -QueryText $sessionsQuery
        $metrics.checks["ActiveSessions"] = @{
            status = "success"
            recordCount = $sessions.Rows.Count
            data = ConvertTo-Hashtable -DataTable $sessions
        }
    } catch {
        $metrics.checks["ActiveSessions"] = @{ status = "error"; error = $_.Exception.Message }
    }

    New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
    $outputFile = Join-Path $OutputDir "metrics_$timestamp.json"
    $metrics | ConvertTo-Json -Depth 10 | Set-Content -Path $outputFile
    Write-Host "[+] Metrics saved to: $outputFile"
    return $metrics
}

# Main execution
try {
    Write-Host "[*] SQL Server Performance Metrics Collection"
    Write-Host "[*] Target: $ServerName\$DatabaseName`n"

    $connection = New-DatabaseConnection -ServerName $ServerName `
                                          -DatabaseName $DatabaseName `
                                          -Credential $Credential

    $metrics = Get-SQLServerMetrics -Connection $Connection -OutputDir $OutputDir

    $connection.Close()
    Write-Host "`n[+] Collection completed successfully"
    return $metrics
} catch {
    Write-Error "Fatal error: $_"
    exit 1
}
