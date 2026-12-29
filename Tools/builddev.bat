@echo off
rem Everyday debugging build: default device H1:.
rem The banner's second line shows the build time and DEV (see BUILDID.ASM).

rem Get the current folder name
set "CurrentPath=%CD%"
if "%CurrentPath:~-1%"=="\" set "CurrentPath=%CurrentPath:~0,-1%"
for %%I in ("%CurrentPath%") do set "FolderName=%%~nxI"

rem Exit if not in the Tools folder (case-insensitive)
if /I not "%FolderName%"=="Tools" (
    echo Error: You must run this script from the Tools folder.
    echo Current folder is: %FolderName%
    exit /b 1
)

cd /d ..\Source
if not exist "..\Output" mkdir "..\Output"
if exist z:\hostdrive\antiqsql.xex del z:\HostDrive\Antiqsql.xex

for /f "usebackq delims=" %%i in (`powershell -NoProfile -Command "Get-Date -Format 'yyyy-MM-dd HH:mm'"`) do set BID=%%i
> BUILDID.ASM echo.    dta c'BUILD %BID% DEV'

echo Building AntiqSQL (DEVELOPMENT, default H1:) %BID%...
Z:\CompilerTools\Mad-Assembler-2.1.9\bin\windows_x86_64\mads.exe ANTIQSQL.ASM -o:z:\HostDrive\ANTIQSQL.XEX -l:..\Output\antiqsql.lst -t:..\Output\antiqsql.lab -d:STAMP=1

cd /d ..\Tools

echo MADS exit: %ERRORLEVEL%
if exist z:\HostDrive\ANTIQSQL.XEX (echo OUTPUT OK) else (echo NO OUTPUT)
echo Wrote z:\HostDrive\ANTIQSQL.XEX

