"""
SQL Server Performance Tuning Agent - Claude API Agentic Loop
"""

import json
import logging
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, Optional
import subprocess
import sys

from anthropic import Anthropic
from config import Config
from tools import get_tool_definitions, process_tool_call

# Set up logging
logging.basicConfig(
    level=logging.INFO if Config.ENABLE_LOGGING else logging.WARNING,
    format="%(asctime)s - %(name)s - %(levelname)s - %(message)s"
)
logger = logging.getLogger(__name__)


class SQLServerPerformanceAgent:
    """Agentic AI framework for SQL Server performance tuning using Claude"""

    def __init__(self):
        Config.validate()
        Config.ensure_directories()
        self.client = Anthropic()
        self.model = Config.MODEL
        self.max_iterations = Config.MAX_ITERATIONS
        self.conversation_history = []
        self.session_id = datetime.now().strftime("%Y%m%d_%H%M%S")
        self.recommendations = []

    def collect_metrics(self) -> Dict[str, Any]:
        """Execute PowerShell scripts to collect SQL Server metrics"""
        logger.info("Starting metrics collection...")
        metrics = {}

        try:
            # Collect server metrics
            logger.info("Collecting general metrics...")
            result = subprocess.run(
                ["pwsh", "-File", str(Config.POWERSHELL_DIR / "Get-SQLServerMetrics.ps1"),
                 "-ServerName", Config.SQL_SERVER,
                 "-OutputDir", str(Config.ANALYSIS_RESULTS_DIR)],
                capture_output=True,
                text=True,
                timeout=Config.ANALYSIS_TIMEOUT
            )
            if result.returncode != 0:
                logger.warning(f"Metrics collection warning: {result.stderr}")
            metrics["queries"] = "Collected"

            # Collect blocking analysis
            logger.info("Collecting blocking analysis...")
            result = subprocess.run(
                ["pwsh", "-File", str(Config.POWERSHELL_DIR / "Get-BlockingAnalysis.ps1"),
                 "-ServerName", Config.SQL_SERVER,
                 "-OutputDir", str(Config.ANALYSIS_RESULTS_DIR)],
                capture_output=True,
                text=True,
                timeout=Config.ANALYSIS_TIMEOUT
            )
            if result.returncode != 0:
                logger.warning(f"Blocking collection warning: {result.stderr}")
            metrics["blocking"] = "Collected"

            # Collect resource metrics
            logger.info("Collecting resource metrics...")
            result = subprocess.run(
                ["pwsh", "-File", str(Config.POWERSHELL_DIR / "Get-ResourceMetrics.ps1"),
                 "-OutputDir", str(Config.ANALYSIS_RESULTS_DIR)],
                capture_output=True,
                text=True,
                timeout=Config.ANALYSIS_TIMEOUT
            )
            if result.returncode != 0:
                logger.warning(f"Resource collection warning: {result.stderr}")
            metrics["resources"] = "Collected"

            logger.info("Metrics collection completed")
            return {"status": "success", "metrics": metrics}
        except subprocess.TimeoutExpired:
            logger.error("Metrics collection timed out")
            return {"status": "error", "error": "Collection timeout"}
        except Exception as e:
            logger.error(f"Metrics collection error: {e}")
            return {"status": "error", "error": str(e)}

    def prepare_context(self) -> str:
        """Prepare context from collected metrics for the agent"""
        context = f"""You are an expert SQL Server Database Administrator using AI to analyze performance metrics and provide optimization recommendations.

Current Analysis Session: {self.session_id}
SQL Server: {Config.SQL_SERVER}
Model: {self.model}

Your responsibilities:
1. Analyze SQL Server performance metrics provided
2. Identify performance bottlenecks and issues
3. Generate specific, actionable recommendations
4. Use available tools to deep-dive into specific areas
5. Provide optimization strategies

Guidelines:
- Be specific: reference actual metric values
- Prioritize recommendations by impact
- Consider system constraints and workload patterns
- Suggest both immediate and long-term solutions
- Focus on query optimization, resource management, and blocking resolution

Available tools for deeper analysis:
- analyze_query_performance: Review slow queries and index opportunities
- analyze_resource_usage: Understand CPU, memory, and disk bottlenecks
- detect_blocking_issues: Investigate blocking and locking scenarios
- get_index_fragmentation: Review index maintenance needs
- recommend_statistics_update: Identify stale statistics
- generate_execution_plan_analysis: Dive into execution plan details

Start by analyzing the available metrics, then use tools as needed."""

        return context

    def run_analysis(self) -> Dict[str, Any]:
        """Run the agentic loop for performance analysis"""
        logger.info(f"Starting SQL Server Performance Analysis (Session: {self.session_id})")

        # Collect metrics first
        collection_result = self.collect_metrics()
        if collection_result["status"] != "success":
            logger.error("Failed to collect metrics")
            return {"status": "error", "error": "Metrics collection failed"}

        # Prepare initial context
        context = self.prepare_context()
        system_prompt = "You are an expert SQL Server performance tuning AI agent."

        # Start conversation with Claude
        initial_message = f"""{context}

Please analyze the current SQL Server performance metrics and provide a comprehensive performance tuning report.
Start with a brief overview of the current state, identify key issues, and then provide detailed recommendations."""

        self.conversation_history.append({
            "role": "user",
            "content": initial_message
        })

        logger.info("Sending initial analysis request to Claude...")
        iteration = 0

        while iteration < self.max_iterations:
            iteration += 1
            logger.info(f"Iteration {iteration}/{self.max_iterations}")

            try:
                # Call Claude API with tool definitions
                response = self.client.messages.create(
                    model=self.model,
                    max_tokens=4096,
                    system=system_prompt,
                    tools=get_tool_definitions(),
                    messages=self.conversation_history
                )

                # Process response
                has_tool_calls = False
                for block in response.content:
                    if block.type == "text":
                        logger.info(f"Claude response: {block.text[:200]}...")
                        # Append assistant response
                        self.conversation_history.append({
                            "role": "assistant",
                            "content": response.content
                        })
                    elif block.type == "tool_use":
                        has_tool_calls = True
                        logger.info(f"Tool call: {block.name}")
                        # Execute tool
                        tool_result = process_tool_call(block.name, block.input)
                        logger.info(f"Tool result: {str(tool_result)[:100]}...")

                        # Add tool result to conversation
                        self.conversation_history.append({
                            "role": "user",
                            "content": [{
                                "type": "tool_result",
                                "tool_use_id": block.id,
                                "content": json.dumps(tool_result)
                            }]
                        })

                # If no tool calls and stop reason is end_turn, we're done
                if not has_tool_calls and response.stop_reason == "end_turn":
                    logger.info("Analysis complete - Claude finished investigation")
                    break
                elif not has_tool_calls:
                    logger.info("No more tool calls - analysis complete")
                    break

            except Exception as e:
                logger.error(f"Error in iteration {iteration}: {e}")
                break

        # Extract final recommendations
        final_analysis = self._extract_final_analysis()
        return final_analysis

    def _extract_final_analysis(self) -> Dict[str, Any]:
        """Extract and structure final recommendations from conversation"""
        final_response = ""

        for message in reversed(self.conversation_history):
            if message["role"] == "assistant":
                for block in message["content"]:
                    if hasattr(block, 'text'):
                        final_response = block.text
                        break
                if final_response:
                    break

        analysis = {
            "status": "success",
            "session_id": self.session_id,
            "timestamp": datetime.now().isoformat(),
            "server": Config.SQL_SERVER,
            "analysis": final_response,
            "recommendations_generated": len(self.recommendations)
        }

        return analysis

    def save_report(self, analysis: Dict[str, Any]) -> str:
        """Save analysis report to file"""
        report_file = Config.RECOMMENDATIONS_DIR / f"report_{self.session_id}.json"
        with open(report_file, "w") as f:
            json.dump(analysis, f, indent=2)
        logger.info(f"Report saved to: {report_file}")
        return str(report_file)


def main():
    """Main entry point"""
    try:
        logger.info("SQL Server Performance Tuning Agent Started")
        agent = SQLServerPerformanceAgent()
        analysis = agent.run_analysis()
        report_path = agent.save_report(analysis)

        print("\n" + "="*60)
        print("SQL SERVER PERFORMANCE TUNING ANALYSIS")
        print("="*60)
        print(f"Session ID: {agent.session_id}")
        print(f"Server: {Config.SQL_SERVER}")
        print(f"Report: {report_path}")
        print("\nAnalysis Output:")
        print("-"*60)
        print(analysis.get("analysis", "No analysis generated"))
        print("-"*60)
        print("\nAnalysis complete! Check the report file for full details.")

        return 0
    except KeyboardInterrupt:
        logger.warning("Analysis interrupted by user")
        return 130
    except Exception as e:
        logger.error(f"Fatal error: {e}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
