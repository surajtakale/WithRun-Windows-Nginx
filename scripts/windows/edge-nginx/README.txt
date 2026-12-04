WithRun edge nginx (Windows) — localhost proxy
================================================

FOR OPERATORS
-------------
1. Double-click Install.bat
2. Click Yes on the UAC prompt
3. Open http://127.0.0.1:9091/check_nginx_health

HOW ROUTING WORKS (team convention)
-----------------------------------
nginx listens on 127.0.0.1:9091 and [::1]:9091 (loopback only).

The app on the PC calls http://127.0.0.1:9091/...

| Headers | Behaviour |
|---------|-----------|
| X-Nas-Host: full URL with scheme | proxy_pass to that URL (URI path preserved) |
| X-Nas-Host-Header | Host header sent to upstream |
| (no X-Nas-Host) | Default https://beta-libera.elastic.run (+ same path) |

Examples:

  App traffic:
    X-Nas-Host: https://beta-libera.elastic.run
    X-Nas-Host-Header: beta-libera.elastic.run

  NAS traffic:
    X-Nas-Host: http://14.99.243.70:5000
    X-Nas-Host-Header: 14.99.243.70:5000

HTTPS upstream uses proxy_ssl_verify off.

Change port or default app (advanced):

  withrun-edge-nginx-setup.ps1 -ListenPort 9091 -DefaultAppUpstream https://palmonas-wms.elastic.run

LOGS
----
  logs\withrun-edge-nginx-*.log
  %TEMP%\withrun-edge-nginx\latest.log

Install-Testing.bat / Install-Production.bat call Install.bat (legacy names).