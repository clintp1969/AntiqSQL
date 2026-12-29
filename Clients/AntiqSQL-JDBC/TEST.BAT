@echo off
cd /d "%~dp0"
call BUILD.BAT
if errorlevel 1 exit /b 1
javac --release 17 -cp out -d out *Test.java
if errorlevel 1 exit /b 1
java -cp out MetadataTest
if errorlevel 1 exit /b 1
for %%T in (Normalize Compatibility Update Compact Hardening) do (
 java -cp out org.antiqsql.jdbc.%%TTest
 if errorlevel 1 exit /b 1
)
