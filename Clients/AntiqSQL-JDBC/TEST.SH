#!/bin/sh
set -eu
cd "$(dirname "$0")"
sh BUILD.SH
javac --release 17 -cp out -d out *Test.java
java -cp out MetadataTest
for t in Normalize Compatibility Update Compact Hardening; do java -cp out org.antiqsql.jdbc.${t}Test; done
