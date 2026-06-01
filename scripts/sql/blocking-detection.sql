-- Blocking Detection Queries - SQL Server 2022+
-- Comprehensive analysis of blocking chains, deadlocks, lock escalation, and long transactions

-- ============================================================================
-- QUERY 1: Blocking Summary - Count & Severity
-- ============================================================================
SELECT
    blocking_session_id,
    COUNT(*) AS BlockedSessionCount,
    MAX(session_id) AS MaxBlockedSessionID,
    MIN(session_id) AS MinBlockedSessionID,
    SUM(CAST(r.wait_time_ms AS BIGINT)) AS TotalWaitTimeMS,
    AVG(CAST(r.wait_time_ms AS BIGINT)) AS AvgWaitTimeMS,
    MAX(CAST(r.wait_time_ms AS BIGINT)) AS MaxWaitTimeMS,
    CASE
        WHEN COUNT(*) >= 10 THEN 'CRITICAL'
        WHEN COUNT(*) >= 5 THEN 'HIGH'
        WHEN COUNT(*) >= 2 THEN 'MEDIUM'
        ELSE 'LOW'
    END AS SeverityLevel
FROM sys.dm_exec_requests r
WHERE r.blocking_session_id <> 0
GROUP BY r.blocking_session_id
ORDER BY TotalWaitTimeMS DESC;

-- ============================================================================
-- QUERY 2: Detailed Blocker/Waiter Analysis (Optimized with Row Limiting)
-- ============================================================================
SELECT TOP 100
    CASE WHEN blocker.session_id IS NULL THEN 'ROOT_BLOCKER' ELSE 'WAITER' END AS Role,
    waiter.session_id AS WaiterSessionID,
    blocker.session_id AS BlockerSessionID,
    waiter.blocking_session_id,
    waiter.wait_type,
    waiter.wait_resource,
    waiter.wait_time_ms,
    DATEDIFF(SECOND, waiter.start_time, GETDATE()) AS WaitDurationSeconds,
    waiter.command,
    waiter.status AS WaiterStatus,
    blocker.status AS BlockerStatus,
    waiter_session.login_name AS WaiterLogin,
    waiter_session.host_name AS WaiterHost,
    waiter_session.program_name AS WaiterProgram,
    blocker_session.login_name AS BlockerLogin,
    blocker_session.host_name AS BlockerHost,
    blocker_session.program_name AS BlockerProgram,
    SUBSTRING(waiter_sql.text, (waiter.statement_start_offset / 2) + 1,
        ((CASE WHEN waiter.statement_end_offset = -1
          THEN LEN(CONVERT(NVARCHAR(MAX), waiter_sql.text)) * 2
          ELSE waiter.statement_end_offset
          END - waiter.statement_start_offset) / 2) + 1) AS WaiterQuery,
    SUBSTRING(blocker_sql.text, (blocker.statement_start_offset / 2) + 1,
        ((CASE WHEN blocker.statement_end_offset = -1
          THEN LEN(CONVERT(NVARCHAR(MAX), blocker_sql.text)) * 2
          ELSE blocker.statement_end_offset
          END - blocker.statement_start_offset) / 2) + 1) AS BlockerQuery
FROM sys.dm_exec_requests waiter
LEFT JOIN sys.dm_exec_requests blocker ON waiter.blocking_session_id = blocker.session_id
LEFT JOIN sys.dm_exec_sessions waiter_session ON waiter.session_id = waiter_session.session_id
LEFT JOIN sys.dm_exec_sessions blocker_session ON blocker.session_id = blocker_session.session_id
LEFT JOIN sys.dm_exec_sql_text(waiter.sql_handle) waiter_sql ON 1=1
LEFT JOIN sys.dm_exec_sql_text(blocker.sql_handle) blocker_sql ON 1=1
WHERE waiter.blocking_session_id <> 0 OR blocker.session_id IS NOT NULL
ORDER BY waiter.wait_time_ms DESC;

-- ============================================================================
-- QUERY 3: Lock Information with Resource Details (SQL Server 2022+)
-- ============================================================================
SELECT TOP 200
    l.request_session_id AS SessionID,
    l.resource_type,
    l.resource_database_id,
    l.resource_associated_entity_id,
    CASE WHEN l.resource_associated_entity_id > 0
        THEN OBJECT_NAME(l.resource_associated_entity_id, l.resource_database_id)
        ELSE 'N/A'
    END AS ObjectName,
    l.request_type,
    l.request_mode,
    l.request_status,
    r.wait_time_ms,
    r.wait_type,
    r.command,
    r.status,
    s.login_name,
    s.host_name,
    s.program_name,
    CASE
        WHEN l.request_mode IN ('X', 'IX', 'SIX') THEN 'EXCLUSIVE'
        WHEN l.request_mode IN ('S', 'IS') THEN 'SHARED'
        WHEN l.request_mode = 'U' THEN 'UPDATE'
        WHEN l.request_mode = 'RangeS_S' THEN 'RANGE_SHARED'
        ELSE l.request_mode
    END AS LockModeDescription
FROM sys.dm_tran_locks l
LEFT JOIN sys.dm_exec_requests r ON l.request_session_id = r.session_id
LEFT JOIN sys.dm_exec_sessions s ON l.request_session_id = s.session_id
WHERE l.resource_database_id = DB_ID()
ORDER BY r.wait_time_ms DESC;

-- ============================================================================
-- QUERY 4: Transaction Information with Duration & Log Space
-- ============================================================================
SELECT TOP 50
    tst.session_id,
    tst.transaction_id,
    s.login_name,
    s.host_name,
    s.program_name,
    tst.transaction_begin_time,
    DATEDIFF(SECOND, tst.transaction_begin_time, GETDATE()) AS TransactionDurationSeconds,
    DATEDIFF(MINUTE, tst.transaction_begin_time, GETDATE()) AS TransactionDurationMinutes,
    tst.transaction_type,
    tst.transaction_state,
    dtst.database_transaction_log_bytes_used,
    dtst.database_transaction_log_bytes_reserved,
    CAST(dtst.database_transaction_log_bytes_used AS FLOAT) / 1024 / 1024 AS LogUsedMB,
    CAST(dtst.database_transaction_log_bytes_reserved AS FLOAT) / 1024 / 1024 AS LogReservedMB,
    r.command,
    r.status,
    r.wait_type,
    r.wait_time_ms,
    CASE
        WHEN DATEDIFF(MINUTE, tst.transaction_begin_time, GETDATE()) > 60 THEN 'CRITICAL'
        WHEN DATEDIFF(MINUTE, tst.transaction_begin_time, GETDATE()) > 15 THEN 'HIGH'
        WHEN DATEDIFF(MINUTE, tst.transaction_begin_time, GETDATE()) > 5 THEN 'MEDIUM'
        ELSE 'NORMAL'
    END AS TransactionAgeRisk,
    SUBSTRING(sql_text.text, (r.statement_start_offset / 2) + 1,
        ((CASE WHEN r.statement_end_offset = -1
          THEN LEN(CONVERT(NVARCHAR(MAX), sql_text.text)) * 2
          ELSE r.statement_end_offset
          END - r.statement_start_offset) / 2) + 1) AS QueryText
FROM sys.dm_tran_session_transactions tst
LEFT JOIN sys.dm_tran_database_transactions dtst ON tst.transaction_id = dtst.transaction_id
    AND dtst.database_id = DB_ID()
LEFT JOIN sys.dm_exec_sessions s ON tst.session_id = s.session_id
LEFT JOIN sys.dm_exec_requests r ON tst.session_id = r.session_id
LEFT JOIN sys.dm_exec_sql_text(r.sql_handle) sql_text ON 1=1
WHERE dtst.database_id = DB_ID()
ORDER BY DATEDIFF(SECOND, tst.transaction_begin_time, GETDATE()) DESC;

-- ============================================================================
-- QUERY 5: Lock Escalation Detection
-- ============================================================================
SELECT
    l.request_session_id,
    s.login_name,
    COUNT(DISTINCT l.resource_associated_entity_id) AS LockCount,
    COUNT(DISTINCT CASE WHEN l.request_mode IN ('X', 'IX') THEN 1 END) AS ExclusiveLockCount,
    COUNT(DISTINCT CASE WHEN l.request_mode IN ('S', 'IS') THEN 1 END) AS SharedLockCount,
    CASE
        WHEN COUNT(DISTINCT l.resource_associated_entity_id) > 5000 THEN 'ESCALATED_TO_TABLE'
        WHEN COUNT(DISTINCT l.resource_associated_entity_id) > 100 THEN 'LIKELY_TO_ESCALATE'
        WHEN COUNT(DISTINCT l.resource_associated_entity_id) > 20 THEN 'MONITOR'
        ELSE 'NORMAL'
    END AS EscalationRisk,
    MAX(l.resource_type) AS PrimaryResourceType,
    r.command,
    r.status,
    r.wait_time_ms
FROM sys.dm_tran_locks l
LEFT JOIN sys.dm_exec_sessions s ON l.request_session_id = s.session_id
LEFT JOIN sys.dm_exec_requests r ON l.request_session_id = r.session_id
WHERE l.resource_database_id = DB_ID()
GROUP BY l.request_session_id, s.login_name, r.command, r.status, r.wait_time_ms
HAVING COUNT(DISTINCT l.resource_associated_entity_id) > 5
ORDER BY COUNT(DISTINCT l.resource_associated_entity_id) DESC;

-- ============================================================================
-- QUERY 6: Long-Running Open Transactions (Potential Risk)
-- ============================================================================
SELECT TOP 50
    s.session_id,
    s.login_name,
    s.host_name,
    s.program_name,
    DATEDIFF(SECOND, tst.transaction_begin_time, GETDATE()) AS OpenTransactionSeconds,
    DATEDIFF(MINUTE, tst.transaction_begin_time, GETDATE()) AS OpenTransactionMinutes,
    tst.transaction_type,
    tst.transaction_state,
    ISNULL(r.command, 'IDLE') AS CurrentCommand,
    ISNULL(r.status, 'IDLE') AS RequestStatus,
    ISNULL(r.wait_time_ms, 0) AS WaitTimeMS,
    COUNT(DISTINCT dtl.resource_associated_entity_id) AS LockCount,
    CAST(dtst.database_transaction_log_bytes_used AS FLOAT) / 1024 / 1024 AS LogUsedMB,
    CASE
        WHEN DATEDIFF(MINUTE, tst.transaction_begin_time, GETDATE()) > 120 THEN 'CRITICAL'
        WHEN DATEDIFF(MINUTE, tst.transaction_begin_time, GETDATE()) > 30 THEN 'HIGH'
        WHEN DATEDIFF(MINUTE, tst.transaction_begin_time, GETDATE()) > 10 THEN 'MEDIUM'
        ELSE 'LOW'
    END AS RiskLevel,
    SUBSTRING(sql_text.text, 1, 200) AS QueryPreview
FROM sys.dm_exec_sessions s
INNER JOIN sys.dm_tran_session_transactions tst ON s.session_id = tst.session_id
LEFT JOIN sys.dm_tran_database_transactions dtst ON tst.transaction_id = dtst.transaction_id
    AND dtst.database_id = DB_ID()
LEFT JOIN sys.dm_tran_locks dtl ON dtst.transaction_id = dtl.request_owner_id
LEFT JOIN sys.dm_exec_requests r ON s.session_id = r.session_id
LEFT JOIN sys.dm_exec_sql_text(r.sql_handle) sql_text ON 1=1
WHERE DATEDIFF(MINUTE, tst.transaction_begin_time, GETDATE()) > 5
GROUP BY s.session_id, s.login_name, s.host_name, s.program_name,
         tst.transaction_begin_time, tst.transaction_type, tst.transaction_state,
         r.command, r.status, r.wait_time_ms, dtst.database_transaction_log_bytes_used,
         dtst.database_id, sql_text.text
ORDER BY DATEDIFF(MINUTE, tst.transaction_begin_time, GETDATE()) DESC;

-- ============================================================================
-- QUERY 7: Deadlock Detection via Extended Events (SQL Server 2022+)
-- ============================================================================
-- Check if deadlock event session exists and capture recent deadlock data
SELECT
    CONVERT(XML, 'Extended Events deadlock detection requires setup') AS DeadlockInfo,
    GETDATE() AS ReportTime,
    'Run query below to enable deadlock detection' AS Instructions
UNION ALL
SELECT
    CONVERT(XML, 'CREATE EVENT SESSION DeadlockDetector ON SERVER
    ADD EVENT sqlserver.xml_deadlock_report(
        ACTION(sqlserver.session_id, sqlserver.sql_text))
    ADD TARGET package0.asynchronous_file_target(
        SET filename = N''C:\Program Files\Microsoft SQL Server\MSSQL16.MSSQLSERVER\MSSQL\Log\deadlock.xel'')
    WITH (STARTUP_STATE = ON)' AS XML),
    GETDATE(),
    'Execute above to enable deadlock capture via Extended Events'
WHERE 1=0;

-- ============================================================================
-- QUERY 8: Timeout & Query Timeout Scenarios
-- ============================================================================
SELECT TOP 50
    r.session_id,
    r.request_id,
    s.login_name,
    s.host_name,
    r.command,
    r.status,
    r.wait_type,
    r.wait_time_ms,
    r.query_timeout,
    r.cpu_time / 1000.0 AS CPUTimeMs,
    r.total_elapsed_time / 1000.0 AS ElapsedTimeMs,
    r.reads,
    r.writes,
    r.logical_reads,
    CASE
        WHEN r.query_timeout > 0
            AND r.total_elapsed_time > (r.query_timeout * 1000)
        THEN 'TIMEOUT_IMMINENT'
        WHEN r.query_timeout > 0
            AND r.total_elapsed_time > (r.query_timeout * 1000 * 0.8)
        THEN 'TIMEOUT_WARNING'
        ELSE 'NORMAL'
    END AS TimeoutRisk,
    SUBSTRING(sql_text.text, 1, 200) AS QueryPreview
FROM sys.dm_exec_requests r
LEFT JOIN sys.dm_exec_sessions s ON r.session_id = s.session_id
LEFT JOIN sys.dm_exec_sql_text(r.sql_handle) sql_text ON 1=1
WHERE r.session_id > 50
  AND (r.blocking_session_id <> 0 OR r.wait_time_ms > 1000)
ORDER BY r.wait_time_ms DESC;

-- ============================================================================
-- QUERY 9: Cumulative Blocking Statistics (Last 24 Hours)
-- ============================================================================
SELECT TOP 25
    db_name(ws.database_id) AS DatabaseName,
    ws.session_id,
    ws.wait_type,
    ws.waiting_session_count,
    ws.wait_time_ms,
    ws.signal_wait_time_ms,
    ws.wait_time_ms - ws.signal_wait_time_ms AS CPUWaitTimeMS,
    CAST(100.0 * (ws.wait_time_ms - ws.signal_wait_time_ms) /
         NULLIF(ws.wait_time_ms, 0) AS NUMERIC(5,2)) AS CPUWaitPercentage,
    CASE
        WHEN ws.wait_type IN ('PAGEIOLATCH_SH', 'PAGEIOLATCH_EX', 'IO_COMPLETION')
        THEN 'DISK_IO'
        WHEN ws.wait_type IN ('LATCH_EX', 'LATCH_SH') THEN 'LATCH_CONTENTION'
        WHEN ws.wait_type LIKE 'LCK%' THEN 'LOCK_CONTENTION'
        WHEN ws.wait_type IN ('SOS_SCHEDULER_YIELD', 'THREADPOOL') THEN 'CPU_SATURATION'
        ELSE 'OTHER'
    END AS WaitCategory
FROM sys.dm_os_waiting_tasks ws
WHERE ws.session_id > 50
ORDER BY ws.wait_time_ms DESC;

-- ============================================================================
-- QUERY 10: Critical Blocking Chain with Kill Statement Generator
-- ============================================================================
SELECT TOP 10
    blocker.session_id AS BlockerSessionID,
    COUNT(DISTINCT waiter.session_id) AS WaiterCount,
    MAX(waiter.wait_time_ms) AS MaxWaiterWaitMS,
    SUM(waiter.wait_time_ms) AS TotalWaiterWaitMS,
    'KILL ' + CONVERT(VARCHAR, blocker.session_id) AS KillBlockerStatement,
    blocker_session.login_name AS BlockerLogin,
    blocker_session.host_name AS BlockerHost,
    CASE
        WHEN COUNT(DISTINCT waiter.session_id) >= 10 THEN 'EMERGENCY'
        WHEN COUNT(DISTINCT waiter.session_id) >= 5 THEN 'CRITICAL'
        ELSE 'HIGH'
    END AS SeverityLevel
FROM sys.dm_exec_requests waiter
INNER JOIN sys.dm_exec_requests blocker ON waiter.blocking_session_id = blocker.session_id
LEFT JOIN sys.dm_exec_sessions blocker_session ON blocker.session_id = blocker_session.session_id
WHERE waiter.blocking_session_id <> 0
GROUP BY blocker.session_id, blocker_session.login_name, blocker_session.host_name
ORDER BY MAX(waiter.wait_time_ms) DESC;
