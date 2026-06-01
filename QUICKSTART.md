# Quick Start Guide

Get the SQL Server Performance Tuning Agent up and running in 5 minutes.

## Prerequisites Check

```powershell
# Check PowerShell version (need 7.0+)
pwsh --version

# Check Python version (need 3.9+)
python --version

# Check SQL Server connectivity
sqlcmd -S localhost -Q "SELECT @@VERSION"
```

## 1. Setup (2 minutes)

```bash
# Clone or navigate to repo
cd DevOps

# Copy environment template
cp .env.example .env

# Edit .env with your values
# - Add your ANTHROPIC_API_KEY from https://console.anthropic.com
# - Set SQL_SERVER to your instance (localhost, hostname, or Azure)
```

## 2. Install Dependencies (1 minute)

```bash
# Install Python packages
cd agent
python -m pip install -r requirements.txt
cd ..
```

## 3. Test Connection (1 minute)

```powershell
# Verify SQL Server access
pwsh -Command "& 'scripts/powershell/Get-SQLServerMetrics.ps1' -ServerName localhost"
```

Expected output: JSON file created in `reports/analysis-results/metrics_*.json`

## 4. Run Analysis (1 minute)

```bash
# From project root
python agent/agent.py
```

Expected output:
- Collects metrics from SQL Server
- Sends to Claude for analysis
- Generates recommendations in `reports/recommendations/`

## Full Example Walkthrough

### Windows PowerShell

```powershell
# Set your API key
$env:ANTHROPIC_API_KEY = "sk-ant-your-key-here"
$env:SQL_SERVER = "localhost"

# Run the orchestrator
.\scripts\powershell\Start-PerformanceAgent.ps1 -Mode full
```

### Bash/Linux (with WSL or remote)

```bash
export ANTHROPIC_API_KEY="sk-ant-your-key-here"
export SQL_SERVER="myserver.database.windows.net"

python agent/agent.py
```

## Verify Success

After running analysis:

1. Check `reports/analysis-results/` for JSON metrics
2. Check `reports/recommendations/` for analysis report
3. Open report JSON to see Claude's recommendations

Example report location:
```
reports/recommendations/report_20240101_120000.json
```

## Common Issues & Fixes

| Issue | Fix |
|-------|-----|
| "Cannot find SQL Server" | Check `$env:SQL_SERVER` - use `localhost` or full hostname |
| "Python not found" | Install Python 3.9+ from python.org, restart terminal |
| "API key invalid" | Check key in console.anthropic.com, update .env |
| "PowerShell version too old" | Install PowerShell 7: `winget install --id Microsoft.PowerShell` |
| "Connection timeout" | Check SQL Server is running, firewall allows port 1433 |

## Next Steps

1. **Schedule Regular Analysis**: See README.md for Task Scheduler setup
2. **Customize Thresholds**: Edit SQL queries in `scripts/sql/`
3. **Integrate Reports**: Parse JSON output for monitoring systems
4. **Review Recommendations**: Check reports for optimization opportunities

## Documentation

- **Full Setup**: See [README.md](README.md)
- **Architecture**: See section in README.md
- **Configuration**: See [.env.example](.env.example)
- **SQL Queries**: See `scripts/sql/dmv-queries.sql`

## Getting Help

1. Check logs in agent output
2. Run with `DEBUG_MODE=true` for verbose output
3. Test PowerShell scripts individually:
   ```powershell
   .\scripts\powershell\Get-SQLServerMetrics.ps1
   .\scripts\powershell\Get-BlockingAnalysis.ps1
   .\scripts\powershell\Get-ResourceMetrics.ps1
   ```
4. Verify API key: `$env:ANTHROPIC_API_KEY`

---

**Now you're ready!** Run `python agent/agent.py` and watch Claude analyze your SQL Server 🚀
