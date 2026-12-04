WithRun edge nginx (Windows) — double-click install
==================================================

SUPPORTED PLATFORMS
-------------------
The installer checks your PC before setup:
  - Windows 10 or later (build 10240+), or Windows 11
  - Windows Server 2016 or later (build 14393+)
  - PowerShell 5.1+ (included on supported releases)

Not supported: Windows 7, 8, 8.1, Server 2012 R2.

On Windows 10 builds before 1809, nginx may need to be installed manually
(winget is often missing).

FOR OPERATORS (no terminal commands required)
---------------------------------------------
1. Edit config\environments.ps1 — set NAS host:port (replace REPLACE_*). App URLs default to beta / palmonas.
2. Double-click ONE of:
   - Install-Production.bat  → palmonas-wms.elastic.run presets
   - Install-Testing.bat   → beta-withrun.elastic.run presets
3. Click Yes on the Windows admin (UAC) prompt. If you click No, an error dialog explains that admin is required.
4. Wait for "Done." — press Enter to close the window.
5. Open in browser: http://127.0.0.1/check_nginx_health

ERRORS AND LOGS
---------------
- If not running as Administrator, a message box explains to use Install-*.bat and accept UAC.
- Every run writes:
    logs\withrun-edge-nginx-YYYYMMDD-HHmmss.log  (this folder)
    %TEMP%\withrun-edge-nginx\latest.log          (always — use if logs\ is empty)
- On failure, the console stays open until you press Enter; Install-*.bat also prints the
  last lines of the fallback log and pauses.

WHAT IT DOES
------------
- Installs nginx automatically (winget, Chocolatey, or download to C:\nginx) if missing
- Stops IIS (W3SVC) on port 80 when needed so nginx can bind (sets IIS startup to Manual)
- Writes nginx conf: /webapi/ → NAS, / → app upstream
- Adds /check_nginx_health HTML page
- Runs nginx -t, reload, and verifies the health page (not an IIS default site)
- Copies boot scripts to C:\ProgramData\WithRun-EdgeNginx (so SYSTEM can run them after reboot;
  not from Downloads). Registers scheduled task "WithRunEdgeNginx"; boot log:
  C:\ProgramData\WithRun-EdgeNginx\logs\nginx-startup.log

Public sites (beta-withrun.elastic.run / palmonas-wms.elastic.run) usually use the same routing on your Linux TLS edge; this Windows package is for local/jump-box nginx with the same rules.

FILES
-----
Install-Production.bat / Install-Testing.bat  — start here (double-click)
withrun-edge-nginx-setup.ps1                  — main logic (called by .bat)
platform-requirements.ps1                     — OS / PowerShell preflight
installer-logging.ps1                         — local + TEMP logging
installer-automation.ps1                      — nginx install discovery, IIS/port 80, health check
start-withrun-nginx.ps1                       — boot helper (scheduled task)
config\nginx-edge.state.json                  — written by installer (nginx paths)
config\environments.ps1                       — NAS + app URLs per environment
templates\withrun-edge-server.conf.template   — nginx server block
static\check_nginx_health.html              — health page template