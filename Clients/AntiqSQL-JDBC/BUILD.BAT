@echo off
cd /d "%~dp0"
where javac >nul 2>&1 || (echo Missing javac. Add JDK bin to PATH. & exit /b 1)
where jar >nul 2>&1 || (echo Missing jar. Add JDK bin to PATH. & exit /b 1)
if exist out rmdir /s /q out
mkdir out\META-INF\services
javac --release 17 -d out src\org\antiqsql\jdbc\*.java
if errorlevel 1 exit /b 1
echo org.antiqsql.jdbc.AntiqDriver>out\META-INF\services\java.sql.Driver
jar cf antiqsql-jdbc.jar -C out .
