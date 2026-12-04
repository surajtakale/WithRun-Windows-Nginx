WithRun edge nginx (Windows)
===========================

SETUP (operators)
-----------------
1. Copy config\install-settings.ps1.example to config\install-settings.ps1
2. Set your app upstream URL in that file (kept local, not on the health page)
3. Double-click Install.bat and accept UAC
4. Install finishes by opening http://127.0.0.1:9091/check_nginx_health — should show "Service is ready"

LOGS
----
  logs\withrun-edge-nginx-*.log
  %TEMP%\withrun-edge-nginx\latest.log

The health check page shows no routing details. Upstream URLs exist only in
install-settings.ps1 and generated nginx config on the machine.

Install-Testing.bat / Install-Production.bat call Install.bat (legacy names).