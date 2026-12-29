# AntiqSQL Atari BASIC Client Library

The AntiqSQL BASIC library allows Atari BASIC programs to execute SQL on a remote AntiqSQL server through FujiNet. It handles connections, parameter substitution, result storage and typed field retrieval. Query results are downloaded to a local file before processing; no network connection is required while fetching rows.

## 1. Getting started

Requirements:

- Atari BASIC with a compatible FujiNet `N:` handler installed.
- An AntiqSQL server listening in `.NET` mode on TCP port 6502.
- A writable local file or RAMdisk for temporary results.

Merge `BASIC.LST` into your BASIC application using `ENTER` with the appropriate device and filename, for example:

```basic
ENTER "D1:BASIC.LST"
```

Use application line numbers below 19000. The library includes its error reference, an `END` at 19999, subroutines and machine-language DATA statements. `BOOKS.LST` is a complete sample application containing the library; it does not require a separate merge.

Initialize the library before using any named entry point:

```basic
10 GOSUB 32000
20 SQLCONN$="N:TCP://192.168.68.109:6502/"
30 SQLTEMPFILE$="D8:SQLTEMP.TMP"
```

Replace the IP address with that of your server. D8: is an example RAMdisk; use any suitable writable local device. Initialization allocates strings, defines the named GOSUB destinations, locates the N: handler notification flag and installs machine-language helpers. An incompatible handler causes initialization to stop the program.

## 2. Library calls

All calls use `GOSUB` and shared BASIC variables. Check `SQLERR` immediately after each operation; subsequent calls reset it.

| Entry point | Line | Purpose |
|---|---:|---|
| `GOSUB 32000` | 32000 | Initialize once per program run |
| `SQLPARAMCHAR` | 22000 | Substitute a quoted character value |
| `SQLPARAMNUM` | 22500 | Substitute a numeric value |
| `SQLPARAMNULL` | 22700 | Substitute SQL NULL |
| `SQLEXECUTECMD` | 23500 | Execute a non-query statement |
| `SQLEXECUTEQUERY` | 23000 | Execute a query and save results |
| `SQLFETCHSTART` | 20000 | Open saved query results |
| `SQLFETCHROW` | 20500 | Read the next row |
| `SQLFETCHFIELD` | 21000 | Retrieve a field by name |
| `SQLFETCHFIELDBYCOL` | 21500 | Retrieve a field by column number |

For example, `GOSUB SQLEXECUTEQUERY` calls line 23000 after initialization.

## 3. SQL statements and parameters

Place the statement in `SQLCMD$` (maximum 254 characters). Parameter routines replace every occurrence of the literal marker in `SQLFIELD$` with the supplied value.

```basic
100 SQLCMD$="INSERT INTO BOOKS (TITLE,YEAR) VALUES (@T@,@Y@);"
110 SQLFIELD$="@T@":SQLCVAL$="DUNE":GOSUB SQLPARAMCHAR
120 IF SQLERR THEN STOP
130 SQLFIELD$="@Y@":SQLNVAL=1965:GOSUB SQLPARAMNUM
140 IF SQLERR THEN STOP
150 GOSUB SQLEXECUTECMD
160 IF SQLERR THEN PRINT SQLLINE$:STOP
```

The example assumes the BOOKS table exists.

| Routine | Value input | Replacement example |
|---|---|---|
| `SQLPARAMCHAR` | `SQLCVAL$` | `'DUNE'` |
| `SQLPARAMNUM` | `SQLNVAL` | `1965` |
| `SQLPARAMNULL` | None | `NULL` |

For NULL, set `SQLFIELD$` to the marker and call `GOSUB SQLPARAMNULL`.

Markers are arbitrary nonempty strings of up to 10 characters. Choose distinctive markers that cannot occur unintentionally in the statement. Substitution is textual, not SQL-aware parameter binding. Character values are surrounded by single quotes but embedded quotes are not escaped. Validate input before substitution. A replacement exceeding 254 characters returns an error; earlier replacements may already have been applied.

## 4. Executing statements

Use `SQLEXECUTECMD` for CREATE, INSERT, UPDATE, DELETE and other non-query operations. Use `SQLEXECUTEQUERY` for SELECT statements returning rows.

Both routines connect, wait for `SQL>`, send the statement, save the response in `SQLTEMPFILE$`, and disconnect. The temporary file is overwritten on each execution. `SQLCMD$` is used for `.BYE` during disconnection; assign it again before executing another statement.

`SQLEXECUTECMD` accepts an empty response or a line beginning with `---` as success. `SQLEXECUTEQUERY` accepts a `*T` metadata line or a `---` status line; only the former is a fetchable result. On a server error, `SQLLINE$` contains the first response line.

## 5. Reading query results

The following example lists book titles and years from an existing BOOKS table. Run it after initialization.

```basic
100 SQLCMD$="SELECT TITLE,YEAR FROM BOOKS ORDER BY TITLE;"
110 GOSUB SQLEXECUTEQUERY:IF SQLERR THEN STOP
120 GOSUB SQLFETCHSTART:IF SQLERR THEN STOP
130 GOSUB SQLFETCHROW:IF SQLERR THEN STOP
140 IF NOT SQLFETCHOK THEN END
150 SQLFIELD$="TITLE":GOSUB SQLFETCHFIELD
160 IF SQLERR THEN STOP
170 PRINT SQLCVAL$;" ";
180 SQLFIELD$="YEAR":GOSUB SQLFETCHFIELD
190 IF SQLERR THEN STOP
200 IF SQLNULL THEN PRINT "UNKNOWN":GOTO 130
210 PRINT SQLNVAL:GOTO 130
```

`SQLFETCHSTART` opens the saved result, reads its `*T` column type descriptor and column headings, and sets `SQLCOLCNT` to the number of columns. Call it before fetching rows.

`SQLFETCHROW` reads one row into `SQLLINE$`. `SQLFETCHOK=1` indicates a row is available. At the end of the result, `SQLFETCHOK=0`, `SQLERR=0`, and the file is closed. Check errors separately from end-of-results. If abandoning a fetch early, use `CLOSE #2` and set `SQLFETCHROWNUM=0`.

Retrieve any number of fields from the current row before advancing. Set `SQLFIELD$` to the exact returned heading (including case), or use the one-based column number:

```basic
SQLCOL=2:GOSUB SQLFETCHFIELDBYCOL
```

Use positive integer column numbers from 1 through `SQLCOLCNT`. Column numbers are useful for duplicate headings or calculated columns; aliases make name-based access easier.

### Field return values

| Variable | Meaning |
|---|---|
| `SQLTYPE` | 1 = INT, 2 = REAL, 3 = CHAR |
| `SQLNVAL` | Numeric result for INT or REAL |
| `SQLCVAL$` | Character result for CHAR |
| `SQLNULL` | 1 if the extracted field is empty, otherwise 0 |
| `SQLCOL` | Column number selected |

Both numeric types are returned as BASIC numbers. On successful extraction, the unused value variable is cleared. Empty fields return zero and an empty string; test `SQLNULL` before interpreting these values. The library does not distinguish an empty character string from NULL. Do not rely on returned field values after an error.

## 6. Error reference

`SQLERR=0` indicates success. `SQLCIO` contains the underlying CIO or BASIC error number where captured. Some routines also print diagnostic messages.

| SQLERR | Meaning |
|---:|---|
| 11 | Temporary filename empty |
| 12 | Saved response is not a query result |
| 13 | Cannot read temporary file |
| 21 | Fetch not started |
| 22 | Cannot read row |
| 31 | Column name not found |
| 32 | Column number out of range |
| 33 | Row contains too few fields |
| 41 / 42 / 43 | Character / numeric / NULL substitution exceeds 254 characters |
| 51 / 61 | Server response rejected by query / command execution |
| 52 / 62 | Cannot open saved response for query / command validation |
| 71 | Connection string or temporary filename empty |
| 72 | Cannot open temporary file for writing |
| 73 | Connection lost or receive error while collecting response |
| 81 | Network open failed |
| 82 | Connection lost before initial ready marker |
| 91 | Send failed after three attempts |
| 95 | Low-level receive error |
| 97 / 98 | Low-level disconnect send / receive failure |

Execution routines ignore disconnect errors after receiving a complete response. They may return connection and send errors directly. A failed execution does not establish that a modifying SQL statement was rolled back; do not blindly retry modifications.

## 7. Resources and restrictions

| Resource | Reservation or limit |
|---|---|
| BASIC lines | 19000 and above for library code and DATA |
| CIO channels | #1 network; #2 temporary result file |
| Page 6 | $0600-$06D3 (1536-1747), receive helper and state |
| SQL statement | 254 characters |
| Connection specification | 40 characters |
| Temporary filename | 15 characters |
| Field name / parameter marker | 10 characters |
| Fetch row | 255 characters |
| Header lookup | 178 characters (16 slots of 11 characters) |

Reserve variables beginning with `SQL`, plus `INSTR$` and `CSVFLD$`. The library changes BASIC's `TRAP` destination and normally resets it to 40000 rather than restoring the caller's trap. Machine-language helpers use zero-page scratch storage. Do not overlap these resources with other extensions.

Only one saved result is active at a time. A new execution invalidates the previous fetch. Keep CSV result lines within 255 characters even though the transport can spool longer lines. There is no application-level receive timeout. The server accepts one client at a time; the library disconnects after each statement to release it for other clients.

## 8. Sample application: BOOKS.LST

The supplied sample creates a BOOKS table with an AUTO integer ID, title, author, publication year and REAL rating. Its menu supports adding, editing, listing, deleting and searching books. It demonstrates character and numeric substitution, typed field retrieval and a search using concatenation and LIKE.

Configure `SQLCONN$` and `SQLTEMPFILE$` in lines 20 and 30 before running. The application creates the table if it does not exist and operates on the server's BOOKS table; use a test database when experimenting.
