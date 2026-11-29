@echo off
rem Almarwa licence key tool (vendor only - never install it at a customer).
rem Unzip the WHOLE folder first. Keys: ALM1... Request codes: ALMREQ1...
rem Uses the Node that comes with Almarwa Lite if it is installed, else a Node.js on this PC.
rem Arabic instructions are in ACTIVATION-TOOL-AR.md (this file is ASCII only on purpose).
chcp 65001 >nul
set KAYAN_KEY_PREFIX=ALM1
set KAYAN_REQUEST_PREFIX=ALMREQ1
if "%KAYAN_LICENSE_HOME%"=="" set KAYAN_LICENSE_HOME=%USERPROFILE%\.almarwa-license-generator

set "TOOL=%~dp0license-generator\kayan-license.mjs"
if not exist "%TOOL%" (
  echo Cannot find license-generator\kayan-license.mjs next to this file.
  echo Fix: unzip the whole folder, do not run this file from inside the zip, then run it again.
  pause
  exit /b 1
)

set "NODE="
if exist "%ProgramFiles%\AlmarwaLite\server\almarwa-node.exe" set "NODE=%ProgramFiles%\AlmarwaLite\server\almarwa-node.exe"
if not defined NODE if exist "%ProgramFiles(x86)%\AlmarwaLite\server\almarwa-node.exe" set "NODE=%ProgramFiles(x86)%\AlmarwaLite\server\almarwa-node.exe"
if not defined NODE if exist "%LOCALAPPDATA%\Programs\AlmarwaLite\server\almarwa-node.exe" set "NODE=%LOCALAPPDATA%\Programs\AlmarwaLite\server\almarwa-node.exe"
if not defined NODE (
  where node >nul 2>nul
  if not errorlevel 1 set "NODE=node"
)
if not defined NODE (
  echo No Node found. Install Almarwa Lite with the server option on this PC, or install Node 20+ from https://nodejs.org
  echo Then run this file again.
  pause
  exit /b 1
)

if "%~1"=="" (
  "%NODE%" "%TOOL%" gui
) else (
  "%NODE%" "%TOOL%" %*
)
if errorlevel 1 pause
