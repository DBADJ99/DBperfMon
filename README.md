# SQL Server Agentic Performance Tuning Framework

An intelligent, autonomous framework that uses Claude AI to analyze SQL Server performance and generate optimization recommendations. The framework continuously monitors SQL Server 2022+ and uses agentic loops to investigate performance issues.

## Features

- **Autonomous Performance Analysis**: Claude AI agent analyzes SQL Server metrics automatically
- **Comprehensive Metrics Collection**: Gathers query performance, resource usage, blocking scenarios, and index fragmentation data
- **Intelligent Recommendations**: AI-driven analysis with specific, actionable optimization suggestions
- **Multi-Source Analysis**: Correlates query metrics, resource usage, and blocking patterns
- **Background Execution**: Runs as a scheduled agent for continuous monitoring
- **JSON Output**: Machine-readable reports for integration with other systems

## Architecture

```
SQL Server (DMVs)
    ↓
PowerShell Collectors (scripts/powershell/)
    ├── Get-SQLServerMetrics.ps1
    ├── Get-BlockingAnalysis.ps1
    └── Get-ResourceMetrics.ps1
    ↓
JSON Metrics (reports/analysis-results/)
    ↓
Claude AI Agent (agent/agent.py)
    ├── Analyzes metrics
    ├── Uses tools for deep-dive analysis
    └── Generates recommendations
    ↓
Reports (reports/recommendations/)
```

## Prerequisites

### System Requirements
- Windows Server 2019+ or Windows 10/11
- PowerShell 7.0+
- Python 3.9+
- SQL Server 2022 (or 2019 with modifications)
- Network access to SQL Server instance

### API Requirements
- Anthropic API key (https://console.anthropic.com)

### SQL Server Requirements
- User account with read permissions on DMVs
- Access to sys.dm_exec_* views
- Access to performance-related system objects

## Installation

### 1. Clone/Setup Repository
```bash
cd /path/to/DevOps
git init
git add .
git commit -m "Initial commit: SQL Server agentic tuning framework"
```

### 2. Install Python Dependencies
```bash
cd agent
python -m pip install -r requirements.txt
cd ..
```

### 3. Configure Environment

Create a `.env` file in the project root:

```bash
# Anthropic API
ANTHROPIC_API_KEY=sk-ant-xxx...

# SQL Server
SQL_SERVER=myserver.database.windows.net
SQL_DATABASE=master
# Optional - for SQL Auth
# SQL_USERNAME=myuser
# SQL_PASSWORD=mypass

# Agent Configuration
CLAUDE_MODEL=claude-opus-4-7
MAX_ITERATIONS=10
ANALYSIS_TIMEOUT=300

# Features
DEBUG_MODE=false
AUTO_REMEDIATE=false
```

### 4. Verify SQL Server Access

Test connectivity from PowerShell:
```powershell
$server = $env:SQL_SERVER
$db = $env:SQL_DATABASE
sqlcmd -S $server -Q "SELECT @@VERSION"
```

## Usage

### Run Analysis Manually

```bash
# From project root
python agent/agent.py
```

This will:
1. Collect metrics from SQL Server using PowerShell
2. Send metrics to Claude AI
3. Claude analyzes and uses available tools for deeper investigation
4. Generate comprehensive performance recommendations
5. Save report to `reports/recommendations/`

### Run via PowerShell

```powershell
# From PowerShell in project root
cd scripts/powershell

# Collect metrics individually
.\Get-SQLServerMetrics.ps1 -ServerName "myserver" -DatabaseName "master"
.\Get-BlockingAnalysis.ps1 -ServerName "myserver"
.\Get-ResourceMetrics.ps1
```

### Schedule as Background Job

Use Windows Task Scheduler:

1. Create task in Task Scheduler
2. Trigger: Daily at 2 AM (or your preferred schedule)
3. Action: `python C:\path\to\DevOps\agent\agent.py`
4. Advanced: "Run only if network available"

Or use PowerShell scheduled job:

```powershell
$scriptBlock = {
    cd C:\path\to\DevOps
    python agent/agent.py
}
Register-ScheduledJob -Name "SQLPerfTuning" `
                     -ScriptBlock $scriptBlock `
                     -Trigger (New-JobTrigger -Daily -At 2am) `
                     -RunAs32 $false
```

## Output

### Metrics Files (reports/analysis-results/)
- `metrics_YYYYMMDD_HHMMSS.json` - Query and index metrics
- `blocking_YYYYMMDD_HHMMSS.json` - Blocking and lock information
- `resources_YYYYMMDD_HHMMSS.json` - CPU, memory, disk metrics

### Reports (reports/recommendations/)
- `report_YYYYMMDD_HHMMSS.json` - AI-generated analysis and recommendations

### Report Structure
```json
{
  "status": "success",
  "session_id": "20240101_120000",
  "timestamp": "2024-01-01T12:00:00",
  "server": "myserver",
  "analysis": "Claude's comprehensive analysis...",
  "recommendations_generated": 5
}
```

## Claude AI Tools Available

The agent has access to these analysis tools:

1. **analyze_query_performance** - Slow query detection and index recommendations
2. **analyze_resource_usage** - CPU, memory, disk bottleneck identification
3. **detect_blocking_issues** - Blocking chain analysis and severity assessment
4. **get_index_fragmentation** - Fragmentation analysis and maintenance scripts
5. **recommend_statistics_update** - Stale statistics detection
6. **generate_execution_plan_analysis** - Execution plan optimization insights

## Configuration Options

### Environment Variables
- `ANTHROPIC_API_KEY` - Required. Your Anthropic API key
- `SQL_SERVER` - Target SQL Server instance (default: localhost)
- `SQL_DATABASE` - Target database (default: master)
- `SQL_USERNAME` - For SQL Auth (optional, uses Windows Auth if not set)
- `SQL_PASSWORD` - For SQL Auth (optional)
- `CLAUDE_MODEL` - Claude model to use (default: claude-opus-4-7)
- `MAX_ITERATIONS` - Max agent iterations per run (default: 10)
- `ANALYSIS_TIMEOUT` - Seconds before analysis times out (default: 300)
- `DEBUG_MODE` - Enable debug logging (default: false)
- `AUTO_REMEDIATE` - Auto-execute recommendations (default: false)

### Note on AUTO_REMEDIATE
Currently set to "false" (analysis and recommendations only). This means:
- Agent analyzes issues and provides recommendations
- No automatic index creation or rebuilds
- No automatic statistics updates
- Human review required before execution

To enable auto-remediation in future phases, set `AUTO_REMEDIATE=true` and ensure proper backup procedures are in place.

## Troubleshooting

### Cannot connect to SQL Server
- Verify `SQL_SERVER` environment variable is correct
- Check Windows authentication or SQL credentials
- Ensure firewall allows SQL Server port (default 1433)
- Run: `sqlcmd -S $env:SQL_SERVER -Q "SELECT 1"`

### PowerShell scripts not running
- Ensure PowerShell 7.0+ is installed: `pwsh --version`
- Update execution policy if needed: `Set-ExecutionPolicy -ExecutionPolicy RemoteSigned`
- Run scripts directly: `pwsh -File scripts/powershell/Get-SQLServerMetrics.ps1`

### Claude API errors
- Verify `ANTHROPIC_API_KEY` is set: `$env:ANTHROPIC_API_KEY`
- Check API quota and rate limits at console.anthropic.com
- Ensure internet connectivity to api.anthropic.com

### No metrics collected
- Check `reports/analysis-results/` directory exists
- Run PowerShell scripts individually to diagnose
- Review JSON files in analysis-results directory
- Enable DEBUG_MODE for verbose logging

## Advanced Configuration

### Multiple SQL Server Instances

Create separate environment configurations:

```powershell
# Instance 1
$env:SQL_SERVER = "server1.example.com"
python agent/agent.py

# Instance 2
$env:SQL_SERVER = "server2.example.com"
python agent/agent.py
```

### Custom Metrics Collection

Modify SQL queries in `scripts/sql/`:
- `dmv-queries.sql` - Add custom query metrics
- `blocking-detection.sql` - Extend blocking analysis
- `fragmentation-analysis.sql` - Adjust fragmentation thresholds

Then reference in PowerShell scripts for collection.

### Integration with External Systems

Reports are JSON-formatted and can be:
- Parsed by Python/PowerShell for alerting
- Sent to monitoring platforms
- Stored in data lakes for trend analysis
- Used by dashboards via direct file or API

## Security Considerations

1. **API Key Management**
   - Store in secure location (Azure Key Vault, AWS Secrets Manager)
   - Never commit `.env` to version control
   - Use environment variables in production

2. **SQL Server Credentials**
   - Use Windows authentication when possible
   - If SQL Auth needed, consider AD accounts
   - Avoid storing credentials in scripts

3. **Report Files**
   - Reports contain query text and performance data
   - Restrict access to `reports/` directory
   - Consider encrypting sensitive reports

4. **Network**
   - Run agent from secure network
   - Use encrypted connections to SQL Server (TrustServerCertificate=false in production)
   - Monitor agent API calls to Anthropic

## Performance Impact

The analysis tools are designed to have minimal impact:
- DMV queries read system catalogs only (no table scans)
- Resource metrics use Performance Monitor (low overhead)
- Analysis runs asynchronously from application workload
- Adjust `ANALYSIS_TIMEOUT` if collection is too long

## Support and Contributing

For issues or improvements:
1. Check SQL Server Error Log for permission errors
2. Review agent logs for API issues
3. Validate JSON output files for data quality
4. Test PowerShell scripts individually

## License

[Your License Here]

## Roadmap

- [ ] Phase 4: Enhanced trend detection over time
- [ ] Integration with SQL Server Management Studio
- [ ] Automated index recommendations execution
- [ ] Deadlock graph visualization
- [ ] Performance trend dashboards
- [ ] Custom threshold configuration per database
