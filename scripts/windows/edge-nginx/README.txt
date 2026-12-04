WithRun edge nginx (Windows)
===========================

SETUP (operators)
-----------------
1. Double-click Install.bat and accept UAC
2. Install finishes by opening http://127.0.0.1:9091/check_nginx_health — should show "Service is ready"

The edge proxy listens on localhost only. Your WithRun client sends X-Nas-Host (and
optionally X-Nas-Host-Header) on each request; nginx forwards to that upstream.

Optional: copy config\install-settings.ps1.example to config\install-settings.ps1 and
uncomment $WithrunDefaultAppUpstream if you need a fallback when the header is missing.

LOGS
----
  logs\withrun-edge-nginx-*.log
  %TEMP%\withrun-edge-nginx\latest.log

The health check page shows no routing details.

Install-Testing.bat / Install-Production.bat call Install.bat (legacy names).