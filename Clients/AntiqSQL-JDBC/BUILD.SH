#!/bin/sh
set -eu
cd "$(dirname "$0")"
for tool in javac jar; do command -v "$tool" >/dev/null || { echo "Missing JDK tool: $tool" >&2; exit 1; }; done
rm -rf out
mkdir -p out/META-INF/services
javac --release 17 -d out src/org/antiqsql/jdbc/*.java
printf '%s\n' org.antiqsql.jdbc.AntiqDriver > out/META-INF/services/java.sql.Driver
jar cf antiqsql-jdbc.jar -C out .
