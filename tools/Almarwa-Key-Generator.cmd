@echo off
rem Almarwa licence key tool (vendor only - never install it at a customer).
rem Needs Node.js 20+ on this PC. Keys: ALM1... Request codes: ALMREQ1...
chcp 65001 >nul
set KAYAN_KEY_PREFIX=ALM1
set KAYAN_REQUEST_PREFIX=ALMREQ1
if "%KAYAN_LICENSE_HOME%"=="" set KAYAN_LICENSE_HOME=%USERPROFILE%\.almarwa-license-generator
where node >nul 2>nul
if errorlevel 1 (
  echo Node.js is not installed. Install Node 20 or newer from https://nodejs.org then run this file again.
  echo مفيش Node.js على الجهاز. نزّل Node 20 أو أحدث من https://nodejs.org وبعدين شغّل الملف ده تاني.
  pause
  exit /b 1
)
if "%~1"=="" (
  node "%~dp0license-generator\kayan-license.mjs" gui
) else (
  node "%~dp0license-generator\kayan-license.mjs" %*
)
if errorlevel 1 pause
