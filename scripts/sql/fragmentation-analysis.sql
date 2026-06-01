-- Index Fragmentation Analysis
-- Identify fragmented indexes that need maintenance

-- ============================================================================
-- QUERY 1: Index Fragmentation Summary
-- ============================================================================
SELECT
    OBJECT_NAME(ips.object_id) AS TableName,
    i.name AS IndexName,
    i.type_desc,
    ips.index_type_desc,
    ips.avg_fragmentation_in_percent,
    ips.page_count,
    CASE
        WHEN ips.avg_fragmentation_in_percent < 10 THEN 'OK'
        WHEN ips.avg_fragmentation_in_percent < 30 THEN 'REORGANIZE'
        ELSE 'REBUILD'
    END AS RecommendedAction,
    ps.used_page_count * 8 AS UsedKB
FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, NULL, NULL, 'LIMITED') ips
INNER JOIN sys.indexes i ON ips.object_id = i.object_id
    AND ips.index_id = i.index_id
LEFT JOIN sys.dm_db_partition_stats ps ON ips.object_id = ps.object_id
    AND ips.index_id = ps.index_partition_num
WHERE ips.alloc_unit_type_desc = 'IN_ROW_DATA'
  AND ips.avg_fragmentation_in_percent > 5
  AND ips.page_count > 100
  AND OBJECTPROPERTY(ips.object_id, 'IsUserTable') = 1
ORDER BY ips.avg_fragmentation_in_percent DESC;

-- ============================================================================
-- QUERY 2: Top Fragmented Indexes with Impact
-- ============================================================================
SELECT TOP 50
    OBJECT_NAME(ips.object_id) AS TableName,
    i.name AS IndexName,
    ips.avg_fragmentation_in_percent,
    ips.page_count,
    ips.page_count * 8 AS SizeKB,
    ius.user_seeks + ius.user_scans + ius.user_lookups AS TotalReads,
    ius.user_updates,
    CASE
        WHEN ips.avg_fragmentation_in_percent < 10 THEN 'LOW'
        WHEN ips.avg_fragmentation_in_percent < 30 THEN 'MEDIUM'
        ELSE 'HIGH'
    END AS FragmentationLevel,
    CASE
        WHEN ips.avg_fragmentation_in_percent < 10 THEN 'NONE'
        WHEN ips.avg_fragmentation_in_percent < 30 THEN 'ALTER INDEX ' + QUOTENAME(i.name) +
            ' ON ' + QUOTENAME(OBJECT_NAME(ips.object_id)) + ' REORGANIZE;'
        ELSE 'ALTER INDEX ' + QUOTENAME(i.name) + ' ON ' +
            QUOTENAME(OBJECT_NAME(ips.object_id)) + ' REBUILD;'
    END AS MaintenanceScript
FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, NULL, NULL, 'LIMITED') ips
INNER JOIN sys.indexes i ON ips.object_id = i.object_id
    AND ips.index_id = i.index_id
LEFT JOIN sys.dm_db_index_usage_stats ius ON ips.object_id = ius.object_id
    AND ips.index_id = ius.index_id
    AND ius.database_id = DB_ID()
WHERE ips.alloc_unit_type_desc = 'IN_ROW_DATA'
  AND ips.avg_fragmentation_in_percent > 5
  AND OBJECTPROPERTY(ips.object_id, 'IsUserTable') = 1
ORDER BY ips.page_count * ips.avg_fragmentation_in_percent DESC;

-- ============================================================================
-- QUERY 3: Fragmentation Impact Analysis
-- ============================================================================
SELECT
    ips.avg_fragmentation_in_percent,
    COUNT(*) AS IndexCount,
    SUM(ips.page_count) AS TotalPages,
    SUM(ips.page_count * 8) AS TotalSizeKB,
    COUNT(DISTINCT ips.object_id) AS TableCount
FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, NULL, NULL, 'LIMITED') ips
WHERE ips.alloc_unit_type_desc = 'IN_ROW_DATA'
  AND ips.avg_fragmentation_in_percent > 0
  AND OBJECTPROPERTY(ips.object_id, 'IsUserTable') = 1
GROUP BY CAST(ips.avg_fragmentation_in_percent / 10 AS INT) * 10
ORDER BY CAST(ips.avg_fragmentation_in_percent / 10 AS INT) * 10;

-- ============================================================================
-- QUERY 4: Heap Fragmentation (for heaps without clustered index)
-- ============================================================================
SELECT
    OBJECT_NAME(ips.object_id) AS TableName,
    ips.index_id,
    ips.avg_fragmentation_in_percent,
    ips.page_count,
    'Consider creating a clustered index or rebuilding heap' AS Recommendation
FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, 0, NULL, 'LIMITED') ips
WHERE ips.alloc_unit_type_desc = 'IN_ROW_DATA'
  AND ips.avg_fragmentation_in_percent > 10
  AND OBJECTPROPERTY(ips.object_id, 'IsUserTable') = 1;

-- ============================================================================
-- QUERY 5: Statistics Freshness
-- ============================================================================
SELECT TOP 50
    OBJECT_NAME(stat.object_id) AS TableName,
    stat.name AS StatisticName,
    STATS_DATE(stat.object_id, stat.stats_id) AS LastUpdateTime,
    DATEDIFF(DAY, STATS_DATE(stat.object_id, stat.stats_id), GETDATE()) AS DaysSinceUpdate,
    sp.modification_counter,
    CASE
        WHEN DATEDIFF(DAY, STATS_DATE(stat.object_id, stat.stats_id), GETDATE()) > 7
            AND sp.modification_counter > 100
        THEN 'UPDATE STATISTICS ' + QUOTENAME(OBJECT_NAME(stat.object_id)) +
            ' ' + QUOTENAME(stat.name) + ';'
        ELSE 'OK'
    END AS Action
FROM sys.stats stat
LEFT JOIN sys.dm_db_stats_properties(stat.object_id, stat.stats_id) sp ON 1=1
WHERE OBJECTPROPERTY(stat.object_id, 'IsUserTable') = 1
  AND stat.object_id > 0
ORDER BY DATEDIFF(DAY, STATS_DATE(stat.object_id, stat.stats_id), GETDATE()) DESC;
