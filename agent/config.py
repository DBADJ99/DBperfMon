"""
Configuration management for SQL Server Performance Tuning Agent
"""

import os
from pathlib import Path
from typing import Optional

class Config:
    """Agent configuration"""

    # API Configuration
    ANTHROPIC_API_KEY: str = os.getenv("ANTHROPIC_API_KEY", "")
    MODEL: str = os.getenv("CLAUDE_MODEL", "claude-opus-4-7")

    # SQL Server Configuration
    SQL_SERVER: str = os.getenv("SQL_SERVER", "localhost")
    SQL_DATABASE: str = os.getenv("SQL_DATABASE", "master")
    SQL_USERNAME: Optional[str] = os.getenv("SQL_USERNAME")
    SQL_PASSWORD: Optional[str] = os.getenv("SQL_PASSWORD")

    # Path Configuration
    PROJECT_ROOT: Path = Path(__file__).parent.parent
    SCRIPTS_DIR: Path = PROJECT_ROOT / "scripts"
    POWERSHELL_DIR: Path = SCRIPTS_DIR / "powershell"
    REPORTS_DIR: Path = PROJECT_ROOT / "reports"
    ANALYSIS_RESULTS_DIR: Path = REPORTS_DIR / "analysis-results"
    RECOMMENDATIONS_DIR: Path = REPORTS_DIR / "recommendations"

    # Agent Configuration
    AGENT_NAME: str = "SQL Server Performance Tuning Agent"
    AGENT_VERSION: str = "1.0.0"
    MAX_ITERATIONS: int = int(os.getenv("MAX_ITERATIONS", "10"))
    ANALYSIS_TIMEOUT: int = int(os.getenv("ANALYSIS_TIMEOUT", "300"))

    # Feature Flags
    AUTO_REMEDIATE: bool = os.getenv("AUTO_REMEDIATE", "false").lower() == "true"
    ENABLE_LOGGING: bool = os.getenv("ENABLE_LOGGING", "true").lower() == "true"
    DEBUG_MODE: bool = os.getenv("DEBUG_MODE", "false").lower() == "true"

    @classmethod
    def validate(cls) -> bool:
        """Validate required configuration"""
        if not cls.ANTHROPIC_API_KEY:
            raise ValueError("ANTHROPIC_API_KEY environment variable not set")
        if not cls.SQL_SERVER:
            raise ValueError("SQL_SERVER environment variable not set")
        return True

    @classmethod
    def ensure_directories(cls) -> None:
        """Ensure all required directories exist"""
        cls.ANALYSIS_RESULTS_DIR.mkdir(parents=True, exist_ok=True)
        cls.RECOMMENDATIONS_DIR.mkdir(parents=True, exist_ok=True)
