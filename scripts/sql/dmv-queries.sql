-- SQL Server 2022 DMV Queries for Performance Metrics Collection
-- These queries extract key performance metrics for AI analysis

-- ============================================================================
-- QUERY 1: Top Resource-Consuming Queries
-- ============================================================================
SELECT TOP 50
    DB_NAME(qs.database_id) AS DatabaseName,
    SUBSTRING(st.text, (qs.statement_start_offset / 2) + 1,
        ((CASE WHEN qs.statement_end_offset = -1
          THEN LEN(CONVERT(NVARCHAR(MAX), st.text)) * 2
          ELSE qs.statement_end_offset
          END - qs.statement_start_offset) / 2) + 1) AS QueryText,
    qs.execution_count,
    qs.total_elapsed_time / 1000000 AS TotalElapsedTimeSeconds,
    qs.total_elapsed_time / qs.execution_count / 1000 AS AvgElapsedTimeMS,
    qs.total_logical_reads,
    qs.total_logical_reads / qs.execution_count AS AvgLogicalReads,
    qs.total_physical_reads,
    qs.total_worker_time / 1000000 AS TotalCPUTimeSeconds,
    qs.creation_time,
    qs.last_execution_time,
    qs.plan_generation_num,
    qs.query_hash,
    qs.query_plan_hash
FROM sys.dm_exec_query_stats qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) st
WHERE DB_NAME(qs.database_id) NOT IN ('master', 'model', 'msdb', 'tempdb')
  AND qs.execution_count > 5
ORDER BY qs.total_elapsed_time DESC;

-- ============================================================================
-- QUERY 2: Wait Statistics
-- ============================================================================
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
    'SLEEP_TASK', 'SLEEP_SYSTEMTASK', 'SQLTRACE_BUFFER_FLUSH',
    'LOGMGR_RESERVE_SAFE_GUARD', 'XE_TIMER_EVENT'
)
ORDER BY wait_time_ms DESC;

-- ============================================================================
-- QUERY 3: Index Usage Statistics
-- ============================================================================
SELECT
    OBJECT_NAME(i.object_id) AS TableName,
    i.name AS IndexName,
    i.type_desc,
    ius.user_seeks,
    ius.user_scans,
    ius.user_lookups,
    ius.user_updates,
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
ORDER BY ISNULL(ius.user_seeks + ius.user_scans + ius.user_lookups, 0) DESC;

-- ============================================================================
-- QUERY 4: Current Sessions and Activity
-- ============================================================================
SELECT
    s.session_id,
    s.login_name,
    s.host_name,
    s.program_name,
    r.command,
    r.status,
    r.cpu_time / 1000 AS CPUTimeMs,
    r.total_elapsed_time / 1000 AS ElapsedTimeMs,
    r.reads,
    r.writes,
    r.logical_reads,
    r.granted_query_memory * 8 AS GrantedMemoryKB,
    r.start_time,
    SUBSTRING(st.text, r.statement_start_offset / 2 + 1,
        (CASE WHEN r.statement_end_offset = -1
          THEN LEN(CONVERT(NVARCHAR(MAX), st.text)) * 2
          ELSE r.statement_end_offset
          END - r.statement_start_offset) / 2 + 1) AS QueryText
FROM sys.dm_exec_sessions s
LEFT JOIN sys.dm_exec_requests r ON s.session_id = r.session_id
LEFT JOIN sys.dm_exec_sql_text(r.sql_handle) st ON 1=1
WHERE s.session_id > 50;

-- ============================================================================
-- QUERY 5: Object Size and Space Usage
-- ============================================================================
SELECT
    OBJECT_NAME(ips.object_id) AS TableName,
    ps.index_id,
    i.name AS IndexName,
    ips.partition_number,
    ps.used_page_count * 8 AS UsedKB,
    ps.total_page_count * 8 AS TotalKB,
    ps.row_count
FROM sys.dm_db_partition_stats ps
INNER JOIN sys.indexes i ON ps.object_id = i.object_id
    AND ps.index_id = i.index_id
INNER JOIN sys.dm_os_buffer_pool_extension_configuration ips
    ON ps.object_id = ips.object_id
WHERE database_id = DB_ID()
ORDER BY ps.used_page_count DESC;

-- ============================================================================
-- QUERY 6: Missing Indexes
-- ============================================================================
SELECT TOP 25
    CONVERT(DECIMAL(18,2),
        (mid.equality_columns + mid.inequality_columns) * mid.user_seeks * 1.0 /
        (CASE WHEN mid.user_seeks + mid.user_scans + mid.user_lookups = 0
          THEN 1 ELSE mid.user_seeks + mid.user_scans + mid.user_lookups
          END)) AS ImprovementMeasure,
    mid.equality_columns,
    mid.inequality_columns,
    mid.included_columns,
    mid.user_seeks,
    mid.user_scans,
    mid.user_lookups,
    mid.user_updates,
    mid.avg_total_user_cost,
    mid.avg_user_impact,
    OBJECT_NAME(mid.object_id) AS TableName,
    'CREATE NONCLUSTERED INDEX IX_' +
        REPLACE(REPLACE(REPLACE(mid.equality_columns, ', ', '_'), '[', ''), ']', '') +
        ' ON ' + OBJECT_NAME(mid.object_id) + '(' + mid.equality_columns +
        CASE WHEN mid.inequality_columns IS NOT NULL
          THEN ', ' + mid.inequality_columns ELSE ''
          END +
        CASE WHEN mid.included_columns IS NOT NULL
          THEN ') INCLUDE (' + mid.included_columns + ')' ELSE ')'
          END AS CreateIndexStatement
FROM sys.dm_db_missing_index_details mid
INNER JOIN sys.dm_db_missing_index_groups mig ON mid.index_handle = mig.index_handle
INNER JOIN sys.dm_db_missing_index_groups_stats migs ON mig.index_group_id = migs.index_group_id
WHERE database_id = DB_ID()
  AND OBJECTPROPERTY(mid.object_id, 'IsUserTable') = 1
ORDER BY ImprovementMeasure DESC;

-- ============================================================================
-- QUERY 7: Unused Indexes
-- ============================================================================
SELECT
    OBJECT_NAME(i.object_id) AS TableName,
    i.name AS IndexName,
    i.type_desc,
    ius.user_updates,
    ius.user_seeks,
    ius.user_scans,
    ius.user_lookups,
    ISNULL(ius.user_seeks + ius.user_scans + ius.user_lookups, 0) AS TotalReads,
    ps.used_page_count * 8 AS UsedKB,
    ius.last_user_seek,
    ius.last_user_scan
FROM sys.indexes i
LEFT JOIN sys.dm_db_index_usage_stats ius ON i.object_id = ius.object_id
    AND i.index_id = ius.index_id
    AND ius.database_id = DB_ID()
LEFT JOIN sys.dm_db_partition_stats ps ON i.object_id = ps.object_id
    AND i.index_id = ps.index_partition_num
WHERE OBJECTPROPERTY(i.object_id, 'IsUserTable') = 1
  AND i.index_id > 0
  AND (ius.user_seeks + ius.user_scans + ius.user_lookups = 0
       OR ius.user_seeks IS NULL)
  AND ius.user_updates > 0
ORDER BY ius.user_updates DESC;
