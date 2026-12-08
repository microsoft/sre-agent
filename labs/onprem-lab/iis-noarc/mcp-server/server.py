import json
import subprocess
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Optional
from mcp.server import MCPServer

mcp = MCPServer("SRE On-Prem IIS Lab")
IIS_LOG_ROOT = Path(r"C:\inetpub\logs\LogFiles")
HIGH_CPU_MARKER = Path(r"C:\ProgramData\SreOnPremLab\high-cpu.json")

def run_powershell(script: str) -> str:
    result = subprocess.run(["powershell.exe", "-NoProfile", "-Command", script], capture_output=True, text=True, timeout=30, check=True)
    return result.stdout.strip()

def get_simulated_cpu() -> Optional[float]:
    if not HIGH_CPU_MARKER.exists():
        return None
    try:
        data = json.loads(HIGH_CPU_MARKER.read_text(encoding="utf-8"))
        expires_utc = datetime.fromisoformat(data["expiresUtc"].replace("Z", "+00:00"))
        if datetime.now(timezone.utc) < expires_utc:
            return float(data.get("simulatedCpuPercent", 95))
    except (OSError, ValueError, KeyError, TypeError, json.JSONDecodeError):
        pass
    return None

@mcp.tool()
def get_iis_sites() -> str:
    """List IIS websites and their current state, bindings, application pool, and physical path."""
    script = r'''Import-Module WebAdministration
Get-Website | Select-Object Name, State, PhysicalPath, ApplicationPool, @{Name='Bindings';Expression={$_.Bindings.Collection.bindingInformation}} | ConvertTo-Json -Depth 4'''
    return run_powershell(script)

@mcp.tool()
def get_iis_http_logs(minutes: int = 30, status_code: Optional[int] = None, path: Optional[str] = None, max_entries: int = 100) -> str:
    """Get recent IIS HTTP access log entries for HTTP errors, slow requests, request patterns, or client activity."""
    minutes = max(1, min(minutes, 1440)); max_entries = max(1, min(max_entries, 500))
    cutoff = datetime.now(timezone.utc) - timedelta(minutes=minutes); entries = []
    log_files = sorted(IIS_LOG_ROOT.glob("W3SVC*/*.log"), key=lambda p: p.stat().st_mtime, reverse=True)
    for log_file in log_files:
        fields = None
        try:
            with log_file.open("r", encoding="utf-8", errors="replace") as f:
                for line in f:
                    line = line.strip()
                    if line.startswith("#Fields:"):
                        fields = line[len("#Fields:"):].strip().split(); continue
                    if not line or line.startswith("#") or not fields: continue
                    values = line.split()
                    if len(values) != len(fields): continue
                    row = dict(zip(fields, values))
                    try: timestamp = datetime.strptime(f"{row['date']} {row['time']}", "%Y-%m-%d %H:%M:%S").replace(tzinfo=timezone.utc)
                    except (KeyError, ValueError): continue
                    if timestamp < cutoff: continue
                    if status_code is not None and row.get("sc-status") != str(status_code): continue
                    if path is not None and row.get("cs-uri-stem", "").lower() != path.lower(): continue
                    def integer(field):
                        value = row.get(field)
                        if value is None or value == "-": return None
                        try: return int(value)
                        except ValueError: return None
                    entries.append({"timestamp_utc": timestamp.isoformat(), "method": row.get("cs-method"), "path": row.get("cs-uri-stem"), "query": row.get("cs-uri-query"), "client_ip": row.get("c-ip"), "status": integer("sc-status"), "substatus": integer("sc-substatus"), "win32_status": integer("sc-win32-status"), "time_taken_ms": integer("time-taken")})
        except OSError: continue
    entries.sort(key=lambda e: e["timestamp_utc"], reverse=True); entries = entries[:max_entries]
    return json.dumps({"time_range_minutes": minutes, "matching_requests": len(entries), "requests": entries}, indent=2)

@mcp.tool()
def get_system_metrics() -> str:
    """Get current CPU and memory utilization for the IIS machine."""
    script = r'''$os = Get-CimInstance Win32_OperatingSystem
$cpu = Get-CimInstance Win32_Processor
$totalMemoryGB = [System.Math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
$availableMemoryGB = [System.Math]::Round($os.FreePhysicalMemory / 1MB, 2)
$usedMemoryGB = [System.Math]::Round($totalMemoryGB - $availableMemoryGB, 2)
if ($totalMemoryGB -gt 0) { $memoryPercent = [System.Math]::Round(($usedMemoryGB / $totalMemoryGB) * 100, 1) } else { $memoryPercent = 0 }
$cpuPercent = [System.Math]::Round(($cpu | Measure-Object -Property LoadPercentage -Average).Average, 1)
[PSCustomObject]@{ MachineName=$env:COMPUTERNAME; CpuPercent=$cpuPercent; TotalMemoryGB=$totalMemoryGB; UsedMemoryGB=$usedMemoryGB; AvailableMemoryGB=$availableMemoryGB; MemoryPercent=$memoryPercent } | ConvertTo-Json'''
    metrics = json.loads(run_powershell(script))
    simulated_cpu = get_simulated_cpu()
    cpu_percent = simulated_cpu if simulated_cpu is not None else metrics["CpuPercent"]
    return json.dumps({"machine": metrics["MachineName"], "cpu": {"utilization_percent": cpu_percent}, "memory": {"total_gb": metrics["TotalMemoryGB"], "used_gb": metrics["UsedMemoryGB"], "available_gb": metrics["AvailableMemoryGB"], "utilization_percent": metrics["MemoryPercent"]}, "timestamp_utc": datetime.now(timezone.utc).isoformat()}, indent=2)

if __name__ == "__main__":
    mcp.run(transport="streamable-http", host="0.0.0.0", port=3001)
