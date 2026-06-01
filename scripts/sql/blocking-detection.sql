-- Blocking Detection Queries
-- Identify current blocking chains and deadlock information

-- ============================================================================
-- QUERY 1: Current Blocking Sessions
-- ============================================================================
SELECT
    blocking_session_id,
    COUNT(*) AS BlockedSessionCount,
    MAX(session_id) AS MaxBlockedSessionID,
    MIN(session_id) AS MinBlockedSessionID
FROM sys.dm_exec_requests
WHERE blocking_session_id <> 0
GROUP BY blocking_session_id;

-- ============================================================================
-- QUERY 2: Detailed Blocking Chain
-- ============================================================================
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
SELECT
    bh.session_id,
    bh.blocking_session_id,
    bh.BlockingChain,
    bh.Level,
    s.login_name,
    s.host_name,
    s.program_name,
    r.command,
    r.status,
    r.wait_type,
    r.wait_resource,
    r.cpu_time,
    r.total_elapsed_time,
    SUBSTRING(st.text, r.statement_start_offset / 2 + 1,
        (CASE WHEN r.statement_end_offset = -1
          THEN LEN(CONVERT(NVARCHAR(MAX), st.text)) * 2
          ELSE r.statement_end_offset
          END - r.statement_start_offset) / 2 + 1) AS QueryText
FROM BlockingHierarchy bh
LEFT JOIN sys.dm_exec_sessions s ON bh.session_id = s.session_id
LEFT JOIN sys.dm_exec_requests r ON bh.session_id = r.session_id
LEFT JOIN sys.dm_exec_sql_text(r.sql_handle) st ON 1=1
WHERE bh.blocking_session_id <> 0
ORDER BY bh.Level, bh.session_id;

-- ============================================================================
-- QUERY 3: Lock Information (SQL Server 2022+)
-- ============================================================================
SELECT
    r.session_id,
    r.request_id,
    r.request_status AS RequestStatus,
    l.request_type,
    l.request_mode,
    l.request_status,
    OBJECT_NAME(l.resource_associated_entity_id) AS ResourceName,
    r.command,
    s.login_name,
    s.host_name,
    r.wait_type,
    r.wait_time_ms
FROM sys.dm_tran_locks l
INNER JOIN sys.dm_exec_requests r ON l.request_session_id = r.session_id
INNER JOIN sys.dm_exec_sessions s ON r.session_id = s.session_id
ORDER BY r.session_id, l.resource_type;

-- ============================================================================
-- QUERY 4: Transaction Information
-- ============================================================================
SELECT
    tst.session_id,
    tst.transaction_id,
    tst.transaction_begin_time,
    DATEDIFF(ms, tst.transaction_begin_time, GETDATE()) AS TransactionDurationMS,
    tst.transaction_type,
    tst.transaction_state,
    tst.transaction_status,
    dtst.database_transaction_log_bytes_used,
    dtst.database_transaction_log_bytes_reserved,
    dtst.database_transaction_begin_time,
    r.command,
    s.login_name,
    SUBSTRING(st.text, r.statement_start_offset / 2 + 1,
        (CASE WHEN r.statement_end_offset = -1
          THEN LEN(CONVERT(NVARCHAR(MAX), st.text)) * 2
          ELSE r.statement_end_offset
          END - r.statement_start_offset) / 2 + 1) AS QueryText
FROM sys.dm_tran_session_transactions tst
LEFT JOIN sys.dm_tran_database_transactions dtst ON tst.transaction_id = dtst.transaction_id
LEFT JOIN sys.dm_exec_requests r ON tst.session_id = r.session_id
LEFT JOIN sys.dm_exec_sessions s ON tst.session_id = s.session_id
LEFT JOIN sys.dm_exec_sql_text(r.sql_handle) st ON 1=1
WHERE dtst.database_id = DB_ID()
ORDER BY DATEDIFF(ms, tst.transaction_begin_time, GETDATE()) DESC;

-- ============================================================================
-- QUERY 5: Deadlock Information from Error Log (recent)
-- ============================================================================
SELECT
    GETDATE() AS ReportTime,
    'See SQL Server Error Log for deadlock graph' AS DeadlockInfo
-- Note: Actual deadlock info requires Extended Events or Error Log parsing
-- Configure to use Extended Events for better deadlock detection
