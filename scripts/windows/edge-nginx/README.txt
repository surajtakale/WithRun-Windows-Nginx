WithRun edge nginx (Windows)
===========================

FOLDER LAYOUT
-------------
  Install.bat     Double-click to install (run as Administrator via UAC)
  README.txt      This file
  config/         Optional local settings (see install-settings.ps1.example)
  installer/      Internal scripts — do not run manually
  static/         Health check page (copied to C:\nginx\html on install)
  templates/      Nginx config template (rendered to C:\nginx\conf on install)
  logs/             Created after install (installer run logs)

SETUP
-----
1. Double-click Install.bat and accept UAC
2. Your browser should open http://127.0.0.1:9091/check_nginx_health — "Service is ready"

The proxy listens on localhost only. Your WithRun client sends X-Nas-Host (and
optionally X-Nas-Host-Header) on each request; nginx forwards to that upstream.

Optional: copy config\install-settings.ps1.example to config\install-settings.ps1
and uncomment $WithrunDefaultAppUpstream only if you need a fallback when the
header is missing.

LOGS
----
  logs\withrun-edge-nginx-*.log
  %TEMP%\withrun-edge-nginx\latest.log

The health check page shows no routing details.

After reboot, nginx is started automatically via a Windows scheduled task.