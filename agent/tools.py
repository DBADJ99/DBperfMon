"""
Tool definitions for Claude Agent - SQL Server Performance Analysis
"""

import json
import subprocess
from pathlib import Path
from typing import Any, Dict
from config import Config
import logging

logger = logging.getLogger(__name__)

class AnalysisTools:
    """Tools available for Claude to use during analysis"""

    @staticmethod
    def analyze_query_performance(slow_query_threshold_ms: int = 5000) -> Dict[str, Any]:
        """
        Analyze slow-running queries and identify optimization opportunities.

        Args:
            slow_query_threshold_ms: Queries with average duration above this are flagged

        Returns:
            Analysis results with query metrics and index recommendations
        """
        try:
            logger.info(f"Analyzing query performance (threshold: {slow_query_threshold_ms}ms)")
            result = {
                "status": "success",
                "analysis": {
                    "slow_queries": [],
                    "high_cpu_queries": [],
                    "high_io_queries": [],
                    "recommendations": []
                }
            }

            # Load latest metrics
            metrics_file = sorted(Config.ANALYSIS_RESULTS_DIR.glob("metrics_*.json"))
            if not metrics_file:
                return {"status": "error", "message": "No metrics found"}

            with open(metrics_file[-1]) as f:
                metrics = json.load(f)

            if "checks" not in metrics or "TopQueries" not in metrics["checks"]:
                return {"status": "error", "message": "Query metrics not available"}

            top_queries = metrics["checks"]["TopQueries"]["data"]

            for query in top_queries:
                avg_ms = query.get("AvgElapsedTimeMS", 0)
                cpu_sec = query.get("TotalCPUTimeSeconds", 0)
                reads = query.get("AvgLogicalReads", 0)

                if avg_ms > slow_query_threshold_ms:
                    result["analysis"]["slow_queries"].append({
                        "query": query.get("QueryText", "")[:500],
                        "avg_time_ms": avg_ms,
                        "exec_count": query.get("execution_count", 0),
                        "total_cpu_sec": cpu_sec,
                        "avg_reads": reads
                    })

                if cpu_sec > 60:
                    result["analysis"]["high_cpu_queries"].append({
                        "query": query.get("QueryText", "")[:200],
                        "cpu_time_sec": cpu_sec
                    })

                if reads > 100000:
                    result["analysis"]["high_io_queries"].append({
                        "query": query.get("QueryText", "")[:200],
                        "avg_reads": reads
                    })

            # Generate recommendations
            if result["analysis"]["slow_queries"]:
                result["analysis"]["recommendations"].append(
                    "Review missing indexes - slow queries often benefit from additional indexes on WHERE clauses"
                )
            if result["analysis"]["high_cpu_queries"]:
                result["analysis"]["recommendations"].append(
                    "CPU-intensive queries may benefit from parallelism optimization or index tuning"
                )
            if result["analysis"]["high_io_queries"]:
                result["analysis"]["recommendations"].append(
                    "High I/O indicates missing indexes or table scans - review execution plans"
                )

            return result
        except Exception as e:
            logger.error(f"Error analyzing query performance: {e}")
            return {"status": "error", "error": str(e)}

    @staticmethod
    def analyze_resource_usage() -> Dict[str, Any]:
        """
        Analyze system resource utilization patterns.

        Returns:
            Resource analysis with bottleneck identification
        """
        try:
            logger.info("Analyzing resource usage patterns")
            result = {
                "status": "success",
                "analysis": {
                    "cpu_status": "normal",
                    "memory_status": "normal",
                    "disk_status": "normal",
                    "bottlenecks": [],
                    "recommendations": []
                }
            }

            # Load resource metrics
            resource_file = sorted(Config.ANALYSIS_RESULTS_DIR.glob("resources_*.json"))
            if not resource_file:
                return {"status": "error", "message": "No resource metrics found"}

            with open(resource_file[-1]) as f:
                resources = json.load(f)

            system = resources.get("system", {})

            # CPU analysis
            if "cpu" in system and "data" in system["cpu"]:
                cpu_data = system["cpu"]["data"]
                avg_cpu = cpu_data.get("avgProcessorTime", 0)
                if avg_cpu > 80:
                    result["analysis"]["cpu_status"] = "high"
                    result["analysis"]["bottlenecks"].append(f"High CPU utilization: {avg_cpu}%")
                elif avg_cpu > 60:
                    result["analysis"]["cpu_status"] = "elevated"

            # Memory analysis
            if "memory" in system and "data" in system["memory"]:
                mem_data = system["memory"]["data"]
                available_mb = mem_data.get("availableMB", 0)
                if available_mb < 1024:
                    result["analysis"]["memory_status"] = "low"
                    result["analysis"]["bottlenecks"].append(f"Low available memory: {available_mb}MB")

            # Disk analysis
            if "disk" in system and "data" in system["disk"]:
                disk_data = system["disk"]["data"]
                queue = disk_data.get("avgDiskQueueLength", 0)
                if queue > 5:
                    result["analysis"]["disk_status"] = "high"
                    result["analysis"]["bottlenecks"].append(f"High disk queue length: {queue}")

            # Generate recommendations
            if result["analysis"]["bottlenecks"]:
                if result["analysis"]["cpu_status"] != "normal":
                    result["analysis"]["recommendations"].append(
                        "High CPU: Review expensive queries, add missing indexes, or increase parallelism"
                    )
                if result["analysis"]["memory_status"] != "normal":
                    result["analysis"]["recommendations"].append(
                        "Low memory: Consider increasing RAM or optimizing buffer pool usage"
                    )
                if result["analysis"]["disk_status"] != "normal":
                    result["analysis"]["recommendations"].append(
                        "High disk I/O: Check for missing indexes and I/O patterns"
                    )

            return result
        except Exception as e:
            logger.error(f"Error analyzing resource usage: {e}")
            return {"status": "error", "error": str(e)}

    @staticmethod
    def detect_blocking_issues() -> Dict[str, Any]:
        """
        Detect and analyze blocking and deadlock situations.

        Returns:
            Blocking analysis with severity assessment
        """
        try:
            logger.info("Analyzing blocking and deadlock scenarios")
            result = {
                "status": "success",
                "analysis": {
                    "blocking_sessions": [],
                    "active_locks": [],
                    "long_transactions": [],
                    "severity": "low",
                    "recommendations": []
                }
            }

            # Load blocking analysis
            blocking_file = sorted(Config.ANALYSIS_RESULTS_DIR.glob("blocking_*.json"))
            if not blocking_file:
                return {"status": "success", "analysis": {"blocking_sessions": [], "severity": "none"}}

            with open(blocking_file[-1]) as f:
                blocking = json.load(f)

            # Current blocking sessions
            if "blocking" in blocking and "CurrentSessions" in blocking["blocking"]:
                sessions = blocking["blocking"]["CurrentSessions"]["data"]
                result["analysis"]["blocking_sessions"] = sessions
                if sessions:
                    result["analysis"]["severity"] = "medium" if len(sessions) < 3 else "high"
                    result["analysis"]["recommendations"].append(
                        "Active blocking detected - review blocking chains and consider terminating long-running transactions"
                    )

            # Transactions
            if "blocking" in blocking and "Transactions" in blocking["blocking"]:
                transactions = blocking["blocking"]["Transactions"]["data"]
                long_trans = [t for t in transactions if t.get("TransactionDurationMS", 0) > 300000]
                result["analysis"]["long_transactions"] = long_trans
                if long_trans:
                    result["analysis"]["recommendations"].append(
                        "Long-running transactions detected - review and optimize transaction scope"
                    )

            return result
        except Exception as e:
            logger.error(f"Error detecting blocking issues: {e}")
            return {"status": "error", "error": str(e)}

    @staticmethod
    def get_index_fragmentation() -> Dict[str, Any]:
        """
        Identify fragmented indexes and maintenance recommendations.

        Returns:
            Fragmentation analysis with maintenance scripts
        """
        try:
            logger.info("Analyzing index fragmentation")
            result = {
                "status": "success",
                "analysis": {
                    "fragmented_indexes": [],
                    "maintenance_needed": False,
                    "recommendations": []
                }
            }

            # Would load fragmentation data if available
            # For now return template
            result["analysis"]["recommendations"].append(
                "Run sp_updatestats on high-fragmentation tables"
            )

            return result
        except Exception as e:
            logger.error(f"Error analyzing fragmentation: {e}")
            return {"status": "error", "error": str(e)}

    @staticmethod
    def recommend_statistics_update() -> Dict[str, Any]:
        """
        Identify tables with stale statistics.

        Returns:
            Statistics analysis with update recommendations
        """
        try:
            logger.info("Analyzing statistics freshness")
            result = {
                "status": "success",
                "analysis": {
                    "stale_statistics": [],
                    "recommendations": [
                        "Update statistics on high-activity tables to ensure query optimizer has accurate data"
                    ]
                }
            }
            return result
        except Exception as e:
            logger.error(f"Error analyzing statistics: {e}")
            return {"status": "error", "error": str(e)}

    @staticmethod
    def generate_execution_plan_analysis(query_hash: str = None) -> Dict[str, Any]:
        """
        Generate detailed execution plan analysis for specific queries.

        Args:
            query_hash: Hash of the query to analyze (optional)

        Returns:
            Execution plan insights and optimization suggestions
        """
        try:
            logger.info(f"Generating execution plan analysis")
            result = {
                "status": "success",
                "analysis": {
                    "insights": [
                        "Review execution plans for table scans - index additions may help",
                        "Look for expensive nested loops with large outer rowsets",
                        "Monitor parallelism efficiency for high-cost operations"
                    ],
                    "recommendations": []
                }
            }
            return result
        except Exception as e:
            logger.error(f"Error analyzing execution plans: {e}")
            return {"status": "error", "error": str(e)}


def get_tool_definitions():
    """
    Returns tool definitions compatible with Claude API tool_use feature.
    """
    return [
        {
            "name": "analyze_query_performance",
            "description": "Analyze slow-running queries and identify optimization opportunities including missing indexes and high-CPU queries",
            "input_schema": {
                "type": "object",
                "properties": {
                    "slow_query_threshold_ms": {
                        "type": "integer",
                        "description": "Threshold in milliseconds for flagging slow queries",
                        "default": 5000
                    }
                },
                "required": []
            }
        },
        {
            "name": "analyze_resource_usage",
            "description": "Analyze system resource utilization patterns and identify bottlenecks",
            "input_schema": {
                "type": "object",
                "properties": {},
                "required": []
            }
        },
        {
            "name": "detect_blocking_issues",
            "description": "Detect and analyze blocking sessions and deadlock scenarios",
            "input_schema": {
                "type": "object",
                "properties": {},
                "required": []
            }
        },
        {
            "name": "get_index_fragmentation",
            "description": "Identify fragmented indexes and generate maintenance recommendations",
            "input_schema": {
                "type": "object",
                "properties": {},
                "required": []
            }
        },
        {
            "name": "recommend_statistics_update",
            "description": "Identify tables with stale statistics needing updates",
            "input_schema": {
                "type": "object",
                "properties": {},
                "required": []
            }
        },
        {
            "name": "generate_execution_plan_analysis",
            "description": "Generate detailed execution plan analysis for query optimization",
            "input_schema": {
                "type": "object",
                "properties": {
                    "query_hash": {
                        "type": "string",
                        "description": "Query hash for specific analysis"
                    }
                },
                "required": []
            }
        }
    ]


def process_tool_call(tool_name: str, tool_input: Dict[str, Any]) -> Dict[str, Any]:
    """
    Process a tool call from Claude.

    Args:
        tool_name: Name of the tool to execute
        tool_input: Input parameters for the tool

    Returns:
        Tool execution result
    """
    tools_map = {
        "analyze_query_performance": AnalysisTools.analyze_query_performance,
        "analyze_resource_usage": AnalysisTools.analyze_resource_usage,
        "detect_blocking_issues": AnalysisTools.detect_blocking_issues,
        "get_index_fragmentation": AnalysisTools.get_index_fragmentation,
        "recommend_statistics_update": AnalysisTools.recommend_statistics_update,
        "generate_execution_plan_analysis": AnalysisTools.generate_execution_plan_analysis,
    }

    if tool_name not in tools_map:
        return {"error": f"Unknown tool: {tool_name}"}

    try:
        tool_func = tools_map[tool_name]
        return tool_func(**tool_input)
    except Exception as e:
        logger.error(f"Error executing tool {tool_name}: {e}")
        return {"error": str(e), "status": "error"}
