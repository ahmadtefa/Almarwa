@echo off
rem Starts the Almarwa server (private PostgreSQL + API) with data in ProgramData.
set ALMARWA_DATA=%ProgramData%\AlmarwaLite
rem PORT is not forced: the server uses 3100 or the next free port up to 3109 (saved in server.port)
set WORKERS=1
cd /d "%~dp0backend"
"%~dp0almarwa-node.exe" dist\main.js >> "%ALMARWA_DATA%\server.log" 2>&1
