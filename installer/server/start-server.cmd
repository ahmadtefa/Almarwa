@echo off
rem Starts the Almarwa server (private PostgreSQL + API) with data in ProgramData.
set ALMARWA_DATA=%ProgramData%\AlmarwaLite
set PORT=3100
set WORKERS=1
cd /d "%~dp0backend"
"%~dp0node.exe" dist\main.js >> "%ALMARWA_DATA%\server.log" 2>&1
