# AntiqSQL JDBC 0.1.0 hardening preview

Requires Java 17 or later; no runtime dependencies. Build with BUILD.BAT (Windows) or `sh BUILD.SH` (Linux/macOS). Run TEST.BAT or `sh TEST.SH` for six regression programs. Open the directory in IntelliJ and mark src as Sources Root.

DataGrip: exit before replacing the JAR. Configure a custom driver with antiqsql-jdbc.jar, class org.antiqsql.jdbc.AntiqDriver, URL jdbc:antiqsql://192.168.68.110:6502 (replace address). No credentials. Start .NET on the Atari. Fix 4 was live-tested for query execution, schema discovery, grid edits, filtering, sorting, autocomplete and export; this hardening preview requires live retesting.

## Important limitations

All writes are immediate. By default transactionCompatibility=true preserves DataGrip compatibility: setAutoCommit(false) is accepted, commit is a no-op, rollback throws. For strict behavior supply JDBC Properties transactionCompatibility=false (disabling auto-commit is rejected). Batches are not atomic. Never retry a modification after an ambiguous network failure without checking the data.

SQL is compacted and checked against the 254-byte ASCII limit before transmission. Meta-commands bypass compaction. Prepared parameters support basic numbers, strings and NULL; apostrophes and line breaks are rejected. INSERT VALUES counts as one; UPDATE/DELETE counts are parsed. INSERT SELECT counts remain unknown. No generated keys or cancellation.

Results are buffered in memory. Fixed connection/read timeouts; validation currently uses a schema request and does not honor its requested timeout. One physical connection at a time per host/port within this JVM. No authentication or encryption: trusted isolated networks only. Output uses ISO-8859-1 byte preservation, not full ATASCII translation. Unknown server messages are conservatively treated as errors; shell response classification is partial. JDBC compliance and lifecycle coverage remain partial. Read-only checking is conservative, not a security boundary.

## DDL generation compatibility note

AntiqSQL accepts `INT AUTO` and `REAL` without a size parameter. Catalog metadata (`DatabaseMetaData.getColumns()`) reports `INT AUTO` as the native TYPE_NAME for AUTO columns, retaining SMALLINT and IS_AUTOINCREMENT=YES. COLUMN_SIZE is deliberately -1 for INT AUTO and REAL, 5 for ordinary INT, and the declared width for CHAR.

Live DataGrip experiments on 2026-12-28:

| Catalog size | Generated AUTO declaration | Generated REAL declaration |
| --- | --- | --- |
| Positive precision | INT AUTO(5) | REAL(10) |
| SQL NULL | INT AUTO(0) | REAL(0) |
| Positive precision with getTypeInfo() | INT AUTO(5) | REAL(10) |
| -1 | INT AUTO | REAL |

The final variant generated correct DDL for BIGCITY and FAMILY; grid insertion and mixed INT/REAL SELECT results also passed live testing. Negative COLUMN_SIZE is a nonstandard JDBC metadata compromise relying on observed, potentially undocumented client behavior, not a guaranteed JDBC or DataGrip contract. Other JDBC clients remain untested. Do not normalize this value to zero or positive precision without retesting DDL generation. `getTypeInfo()` and `ResultSetMetaData` retain actual numeric precision; only CHAR advertises a length declaration parameter in CREATE_PARAMS. No JetBrains-specific code is required.

## Smoke test

    javac -cp antiqsql-jdbc.jar Smoke.java
    java -cp ".;antiqsql-jdbc.jar" Smoke 192.168.68.110 "SELECT * FROM FAMILY LIMIT 5;"

Use colon instead of semicolon in the classpath on Linux/macOS.
