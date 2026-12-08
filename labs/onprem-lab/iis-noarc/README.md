# Arc-Free IIS Investigation Lab

This package demonstrates how Azure SRE Agent can investigate an on-premises Windows/IIS workload through a privately reachable MCP server, without enabling Azure Arc on the IIS machine and without sending IIS logs or machine metrics to Azure Monitor.

## Topology

```text
                                    Azure

                 +----------------------------------------+
                 | Azure SRE Agent                        |
                 | MCP connector and selected IIS tools   |
                 +-------------------+--------------------+
                                     |
                                     | Private VNet connectivity
                                     v
                 +----------------------------------------+
                 | sre-agent-subnet                       |
                 |                                        |
                 |       +------------------------+       |
                 |       | Azure router / NVA     |       |
                 |       | 10.200.2.4             |       |
                 |       +-----------+------------+       |
                 +-------------------|--------------------+
                                     |
                                     | Private routed connection
                                     v
                               On-premises lab

                 +----------------------------------------+
                 | On-prem router                         |
                 | 192.168.200.254                        |
                 +-------------------+--------------------+
                                     |
                                     v
                 +----------------------------------------+
                 | Windows IIS VM                         |
                 | 192.168.200.10                         |
                 |                                        |
                 | IIS + ASP.NET Core sample app :80      |
                 | /api/health /error /slow /cpu          |
                 |                                        |
                 | Python MCP server :3001                |
                 | - get_iis_sites                        |
                 | - get_iis_http_logs                    |
                 | - get_system_metrics                   |
                 +----------------------------------------+
```

The IIS VM is not Arc-enabled. SRE Agent reaches the machine's diagnostic capabilities through the private network and MCP server.

## What the lab includes

- An ASP.NET Core sample application hosted by IIS
- Predictable health, error, latency, and CPU-incident endpoints
- A Python MCP server that exposes:
  - IIS site configuration and state
  - Recent IIS W3C HTTP logs
  - Current CPU and memory usage
- A temporary CPU demo condition that reports 95% CPU for a random 3–5 minutes after `/api/cpu` is called
- A helper script that deploys an Azure SRE Agent using Microsoft's official Infrastructure-as-Code templates

## Package structure

```text
arc-free-iis-demo/
|-- README.md
|-- sample-app/
|   |-- Program.cs
|   |-- SreLabWebApp.csproj
|   `-- setup-sample-app.ps1
|-- mcp-server/
|   |-- requirements.txt
|   |-- server.py
|   |-- setup-mcp-server.ps1
|   `-- start-mcp-server.ps1
`-- sre-agent/
    `-- setup-sre-agent.sh
```

## Prerequisites

Run the application and MCP setup on the Windows Server machine that hosts IIS.

- Windows Server with IIS installed
- An elevated PowerShell session
- .NET 10 SDK
- .NET 10 ASP.NET Core Hosting Bundle
- Python 3.10 or later
- Network access to TCP 3001 from the SRE Agent-connected VNet

Install the .NET SDK from an elevated PowerShell session:

```powershell
winget install Microsoft.DotNet.SDK.10
```

Install the matching ASP.NET Core Hosting Bundle before hosting the app in IIS.

## 1. Install the sample IIS application

From an elevated PowerShell session:

```powershell
cd .\sample-app
.\setup-sample-app.ps1
```

The script:

1. Publishes the application to `C:\inetpub\SreLabWebApp`.
2. Creates the `SreLabWebApp` application pool using **No Managed Code**.
3. Points `Default Web Site` to the published application.
4. Restarts IIS.
5. Verifies `http://localhost/api/health`.

To publish somewhere else or use a different IIS site:

```powershell
.\setup-sample-app.ps1 -PublishPath C:\inetpub\MyLabApp -SiteName "Default Web Site"
```

## 2. Install the MCP server

From an elevated PowerShell session:

```powershell
cd ..\mcp-server
.\setup-mcp-server.ps1
```

The script creates a Python virtual environment, installs `requirements.txt`, and adds a Windows Firewall rule for TCP 3001 when one does not already exist.

Start the MCP server:

```powershell
.\start-mcp-server.ps1
```

The MCP endpoint listens on:

```text
http://0.0.0.0:3001
```

Keep the PowerShell window open while using the lab.

## 3. Deploy an Azure SRE Agent

Microsoft provides supported SRE Agent Infrastructure-as-Code templates in the `microsoft/sre-agent` repository. They support multiple deployment backends, including Terraform and PowerShell.

The included helper uses the official template CLI instead of duplicating the SRE Agent resource schema in this lab.

Run the script from Bash, Git Bash, or WSL:

```bash
cd ./sre-agent

./setup-sre-agent.sh \
  --agent-name onprem-lab-noarc \
  --resource-group rg-sre-onprem \
  --location eastus2 \
  --target-resource-group rg-sre-onprem-network
```

The script:

1. Clones or updates the official `microsoft/sre-agent` repository.
2. Checks the official template prerequisites.
3. Generates a version-controlled agent configuration.
4. Deploys the SRE Agent using the official deployment command.
5. Prints the MCP endpoint and the remaining connector steps.

Required Azure permissions are **Owner**, or **Contributor plus User Access Administrator**, on the target subscription.

### Terraform backend

To use Terraform instead of the default backend:

```bash
./setup-sre-agent.sh \
  --agent-name onprem-lab-noarc \
  --resource-group rg-sre-onprem \
  --location eastus2 \
  --target-resource-group rg-sre-onprem-network \
  --backend terraform
```

Terraform 1.5 or later is required for this option.

## 4. Connect the SRE Agent to the MCP server

The setup script cannot reliably create the MCP connector because the connector configuration schema and supported authentication options can vary with the current SRE Agent template and service version. Add the connector after the agent deployment:

1. Open [Azure SRE Agent](https://sre.azure.com/).
2. Select the deployed agent.
3. Go to **Build + setup > Extensions > Connectors**.
4. Select **+ Add connector**.
5. Choose **MCP Server**.
6. Enter the IIS machine's privately reachable MCP URL, for example:

   ```text
   http://192.168.200.10:3001
   ```

7. Configure the authentication option appropriate for the MCP server.
8. Wait for the connector status to become **Connected**.
9. Edit the connector and select these tools:
   - `get_iis_sites`
   - `get_iis_http_logs`
   - `get_system_metrics`

The SRE Agent must have network access to the MCP endpoint through the VNet, Azure router/NVA, and on-premises router shown in the topology diagram.

## MCP tools

| Tool | Purpose |
|---|---|
| `get_iis_sites` | Lists IIS sites, state, bindings, application pool, and physical path |
| `get_iis_http_logs` | Reads recent W3C logs with optional time, status, path, and count filters |
| `get_system_metrics` | Returns CPU and physical-memory utilization |

## Sample application endpoints

| Endpoint | Result |
|---|---|
| `/` | Basic lab landing page |
| `/api/health` | HTTP 200 health response |
| `/api/error` | Intentional HTTP 500 response |
| `/api/slow` | HTTP 200 after an intentional eight-second delay |
| `/api/cpu` | Activates the temporary 95% CPU demo condition for 3–5 minutes |

## End-to-end test

From the IIS server:

```powershell
curl.exe -i http://localhost/api/health
curl.exe -i http://localhost/api/error
curl.exe -i http://localhost/api/slow
```

From the Azure router or another host using the private route:

```bash
curl http://192.168.200.10/api/health
curl http://192.168.200.10/api/error
curl http://192.168.200.10/api/slow
curl http://192.168.200.10/api/cpu
```

Replace `192.168.200.10` with the IIS machine's address.

## Suggested demo

1. Generate ordinary traffic:

   ```bash
   curl http://192.168.200.10/api/health
   curl http://192.168.200.10/
   ```

2. Generate incident signals:

   ```bash
   curl http://192.168.200.10/api/error
   curl http://192.168.200.10/api/slow
   curl http://192.168.200.10/api/cpu
   ```

3. Ask SRE Agent:

   > Users are reporting that the on-premises web application is slow and intermittently failing. Investigate the issue and identify the likely cause.

The expected investigation uses IIS logs to identify the 500 and slow requests, then checks system metrics and observes high CPU.

## Validate IIS logs manually

The default IIS log directory is:

```text
C:\inetpub\logs\LogFiles\W3SVC1
```

Inspect the newest entries with:

```powershell
Get-ChildItem C:\inetpub\logs\LogFiles\W3SVC1\*.log |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 1 |
    Get-Content -Tail 30
```

The MCP log parser expects standard W3C fields including `cs-method`, `cs-uri-stem`, `c-ip`, `sc-status`, `sc-substatus`, `sc-win32-status`, and `time-taken`.

## CPU demo marker

Calling `/api/cpu` writes:

```text
C:\ProgramData\SreOnPremLab\high-cpu.json
```

The marker contains an expiry timestamp. While it is active, `get_system_metrics` returns 95% CPU. After expiry, the tool automatically returns the machine's measured CPU usage. Physical-memory data is always read from Windows.

To end the demo condition immediately:

```powershell
Remove-Item C:\ProgramData\SreOnPremLab\high-cpu.json -ErrorAction SilentlyContinue
```

## Troubleshooting

### IIS returns HTTP 500.19 with error 0x8007000d

Install the ASP.NET Core Hosting Bundle matching the application's target framework, and then run:

```powershell
iisreset
```

### The MCP server does not start

Run it directly to see the Python error:

```powershell
.\.venv\Scripts\python.exe .\server.py
```

### The MCP endpoint is unreachable remotely

Confirm that:

- The MCP server is running and listening on port 3001.
- The Windows Firewall rule named `SRE On-Prem IIS MCP` exists.
- The Azure-to-on-prem route and NSG rules allow TCP 3001.
- The MCP connection uses the IIS machine's reachable private address.

### The SRE Agent MCP connector does not connect

Confirm that:

- The SRE Agent is connected to the intended VNet and subnet.
- The route table sends `192.168.200.0/24` traffic to the Azure router/NVA.
- IP forwarding is enabled on the Azure router's network interface and operating system.
- TCP 3001 is allowed by the relevant NSGs and Windows Firewall.
- The URL uses the IIS VM's private address rather than `0.0.0.0` or `localhost`.

## Security note

This lab MCP server listens on all interfaces and does not add authentication. Use it only in a controlled lab network. Do not expose TCP 3001 to the public internet.
