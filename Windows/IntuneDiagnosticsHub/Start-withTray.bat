@echo off
pwsh.exe -WindowStyle Hidden -Command "Start-Process pwsh.exe -ArgumentList '-STA -ExecutionPolicy Bypass -WindowStyle Hidden -File ""%~dp0Start-EndpointDiagnosticsHub.ps1"" -Tray' -WindowStyle Hidden -Verb RunAs"
exit
