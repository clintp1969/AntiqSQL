@echo off


setlocal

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

echo .
echo Building distribution disk
echo .

rem Distribution build: default device D1: (banner shows "(D1:)").
rem The banner's second line shows the build time and REL (see BUILDID.ASM).
cd /d ..\Source
if not exist "..\Output" mkdir "..\Output"

rem Empty the Staging area
echo Clearing Z:\Staging
del /q z:\Staging\*.*

for /f "usebackq delims=" %%i in (`powershell -NoProfile -Command "Get-Date -Format 'yyyy-MM-dd HH:mm'"`) do set BID=%%i
> BUILDID.ASM echo.    dta c'BUILD %BID% REL'

echo Building AntiqSQL (RELEASE, default D1:) %BID%...
Z:\CompilerTools\Mad-Assembler-2.1.9\bin\windows_x86_64\mads.exe ANTIQSQL.ASM -o:Z:\Staging\ANTIQSQL.XEX -l:..\Output\antiqsql.lst -t:..\Output\antiqsql.lab -d:RELEASE=1 -d:STAMP=1

cd /d ..\Tools

echo MADS exit: %ERRORLEVEL%
if exist Z:\Staging\ANTIQSQL.XEX (echo OUTPUT OK) else (echo NO OUTPUT)
echo Wrote z:\Staging\Antiqsql.xex

rem Now image stuff
copy z:\Networking\N_HANDLER_AUTORUN.SYS z:\Staging\AUTORUN.SYS

rem Static files
copy ..\Extra\*.* z:\Staging

rem Now build the disk image
cd /d ..
perl Tools\builddisk.pl AntiqSQL-
cd /d Tools

echo .
echo Building Tests disk (no runnable code on it)
echo .

echo Clearing Z:\Staging
del /q z:\Staging\*.*

copy z:\Networking\N_HANDLER_AUTORUN.SYS z:\Staging\AUTORUN.SYS
copy ..\Tests\*.* z:\Staging

cd /d ..
perl Tools\builddisk.pl Tests-
cd /d Tools

