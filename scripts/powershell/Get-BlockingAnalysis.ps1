param (
    [string]$ServerName = "localhost",
    [string]$DatabaseName = "master",
    [string]$OutputDir = "./reports/analysis-results"
)

Set-StrictMode -Version Latest

function New-DatabaseConnection {
    param([string]$ServerName, [string]$DatabaseName)
    $connectionString = "Server=$ServerName;Database=$DatabaseName;Connection Timeout=30;Integrated Security=true;Encrypt=true;TrustServerCertificate=true;"
    $sqlConnection = New-Object System.Data.SqlClient.SqlConnection
    $sqlConnection.ConnectionString = $connectionString
    $sqlConnection.Open()
    return $sqlConnection
}

function Execute-SQLQuery {
    param([System.Data.SqlClient.SqlConnection]$Connection, [string]$QueryText)
    $command = $Connection.CreateCommand()
    $command.CommandText = $QueryText
    $command.CommandTimeout = 300
    $adapter = New-Object System.Data.SqlClient.SqlDataAdapter $command
    $dataTable = New-Object System.Data.DataTable
    $adapter.Fill($dataTable) | Out-Null
    return $dataTable
}

function ConvertTo-Hashtable {
    param([System.Data.DataTable]$DataTable)
    if ($DataTable.Rows.Count -eq 0) { return @() }
    $result = @()
    foreach ($row in $DataTable.Rows) {
        $hashtable = @{}
        foreach ($column in $DataTable.Columns) {
            $hashtable[$column.ColumnName] = $row[$column.ColumnName]
        }
        $result += $hashtable
    }
    return $result
}

try {
    $connection = New-DatabaseConnection -ServerName $ServerName -DatabaseName $DatabaseName
    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $analysis = @{
        timestamp = Get-Date -Format "o"
        server = $ServerName
        database = $DatabaseName
        blocking = @{}
    }

    Write-Host "[*] Analyzing blocking and deadlock scenarios..."

    # Current blocking sessions
    $blockingQuery = @"
SELECT
    blocking_session_id,
    COUNT(*) AS BlockedSessionCount,
    MAX(session_id) AS MaxBlockedSessionID,
    MIN(session_id) AS MinBlockedSessionID
FROM sys.dm_exec_requests
WHERE blocking_session_id <> 0
GROUP BY blocking_session_id
"@
    $blockingSessions = Execute-SQLQuery -Connection $connection -QueryText $blockingQuery
    $analysis.blocking["CurrentSessions"] = @{
        status = "success"
        recordCount = $blockingSessions.Rows.Count
        data = ConvertTo-Hashtable -DataTable $blockingSessions
    }
    Write-Host "[+] Found $($blockingSessions.Rows.Count) blocking scenarios"

    # Detailed blocking chain
    $chainQuery = @"
WITH BlockingHierarchy AS (
    SELECT
        session_id,
        blocking_session_id,
        CONVERT(VARCHAR(MAX), session_id) AS BlockingChain,
        1 AS Level
    FROM sys.dm_exec_sessions
    WHERE blocking_session_id = 0

    UNION ALL

    SELECT
        ses.session_id,
        ses.blocking_session_id,
        CONVERT(VARCHAR(MAX), bh.BlockingChain + ' -> ' + CONVERT(VARCHAR, ses.session_id)),
        bh.Level + 1
    FROM sys.dm_exec_sessions ses
    INNER JOIN BlockingHierarchy bh ON ses.blocking_session_id = bh.session_id
    WHERE bh.Level < 10
)
SELECT TOP 100
    bh.session_id,
    bh.blocking_session_id,
    bh.BlockingChain,
    bh.Level,
    s.login_name,
    s.host_name,
    r.command,
    r.status,
    r.wait_type,
    r.wait_resource,
    r.cpu_time,
    r.total_elapsed_time
FROM BlockingHierarchy bh
LEFT JOIN sys.dm_exec_sessions s ON bh.session_id = s.session_id
LEFT JOIN sys.dm_exec_requests r ON bh.session_id = r.session_id
WHERE bh.blocking_session_id <> 0
ORDER BY bh.Level, bh.session_id
"@
    $blockingChain = Execute-SQLQuery -Connection $connection -QueryText $chainQuery
    $analysis.blocking["BlockingChain"] = @{
        status = "success"
        recordCount = $blockingChain.Rows.Count
        data = ConvertTo-Hashtable -DataTable $blockingChain
    }

    # Lock information
    $lockQuery = @"
SELECT TOP 50
    r.session_id,
    l.request_type,
    l.request_mode,
    l.request_status,
    OBJECT_NAME(l.resource_associated_entity_id) AS ResourceName,
    r.command,
    s.login_name,
    r.wait_type,
    r.wait_time_ms
FROM sys.dm_tran_locks l
INNER JOIN sys.dm_exec_requests r ON l.request_session_id = r.session_id
INNER JOIN sys.dm_exec_sessions s ON r.session_id = s.session_id
ORDER BY r.session_id
"@
    $locks = Execute-SQLQuery -Connection $connection -QueryText $lockQuery
    $analysis.blocking["LockInfo"] = @{
        status = "success"
        recordCount = $locks.Rows.Count
        data = ConvertTo-Hashtable -DataTable $locks
    }

    # Transaction info
    $transQuery = @"
SELECT TOP 50
    tst.session_id,
    tst.transaction_id,
    tst.transaction_begin_time,
    DATEDIFF(ms, tst.transaction_begin_time, GETDATE()) AS TransactionDurationMS,
    tst.transaction_type,
    tst.transaction_state,
    dtst.database_transaction_log_bytes_used,
    r.command,
    s.login_name
FROM sys.dm_tran_session_transactions tst
LEFT JOIN sys.dm_tran_database_transactions dtst ON tst.transaction_id = dtst.transaction_id
LEFT JOIN sys.dm_exec_requests r ON tst.session_id = r.session_id
LEFT JOIN sys.dm_exec_sessions s ON tst.session_id = s.session_id
WHERE dtst.database_id = DB_ID()
ORDER BY DATEDIFF(ms, tst.transaction_begin_time, GETDATE()) DESC
"@
    $transactions = Execute-SQLQuery -Connection $connection -QueryText $transQuery
    $analysis.blocking["Transactions"] = @{
        status = "success"
        recordCount = $transactions.Rows.Count
        data = ConvertTo-Hashtable -DataTable $transactions
    }

    New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
    $outputFile = Join-Path $OutputDir "blocking_$timestamp.json"
    $analysis | ConvertTo-Json -Depth 10 | Set-Content -Path $outputFile
    Write-Host "[+] Blocking analysis saved to: $outputFile"

    $connection.Close()
    return $analysis
} catch {
    Write-Error "Error: $_"
    exit 1
}
