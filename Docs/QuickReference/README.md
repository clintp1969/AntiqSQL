# AntiqSQL v1.0 — SQL Quick Reference

*Atari 8-bit SQL database engine and server · December 2026*

Companion to the [User's Manual](../AntiqSQL-Manual/README.md) and [Technical Reference](../AntiqSQL-TechRef/README.md). Syntax blocks describe grammar; example blocks contain executable statements (assuming the referenced tables exist).

## Contents

[1. Getting started](#1-getting-started) · [2. Data types](#2-data-types) · [3. SQL statements](#3-sql-statements) · [4. SELECT clauses](#4-select-clauses) · [5. Operators](#5-operators) · [6. Scalar functions](#6-scalar-functions) · [7. Aggregates](#7-aggregates) · [8. Meta-commands](#8-meta-commands) · [9. Scripts](#9-scripts) · [10. Networking](#10-networking) · [11. Limits](#11-limits) · [12. Compatibility](#12-compatibility)

## 1. Getting started

Requires 64 KB RAM, BASIC disabled and writable DOS storage. Configure DOS 2.5 for at least six open files. Both storage devices default to `D1:`.

```text
.LOAD HELP.SQL
.SCHEMA
.DRIVE D1:
.TEMP D8:
```

Use D8: only if a RAMdisk is available. H1: is an optional emulator host device. Enter SQL at `SQL>` and press RETURN. Interactive statements occupy one logical line (maximum 117 characters), even when the screen wraps. A trailing semicolon is optional interactively, mandatory in scripts. Meta-commands do not require semicolons.

Keywords and stored identifiers are uppercase-normalized; character data retains case. Use single quotes for strings. Syntax notation: `[ ]` optional, `|` alternatives, `...` repetition; lowercase names denote placeholders.

See [installation](../AntiqSQL-Manual/README.md#chapter-3) and [shell usage](../AntiqSQL-Manual/README.md#chapter-4).

## 2. Data types

| Type | Meaning | Field bytes |
|---|---|---:|
| `INT` | Signed −32768 through 32767 | 2 |
| `INT AUTO` | Table-specific generated integer | 2 |
| `REAL` | Native Atari BCD floating point | 6 |
| `CHAR(n)` | Up to n characters; longer values truncated | n+1 |
| `NULL` | Missing value; distinct from zero or empty string | Normal field width reserved |

AUTO generates an identifier for NULL or an omitted field. Explicit larger values advance the counter. DELETE and VACUUM do not reset it. Keep AUTO values within signed INT range.

Stored row bytes = 1 + ceil(columns/8) + sum of field widths. Maximum 255 bytes and 15 columns. Projected rows have a two-byte prefix instead of one; keep projected width within 255 bytes, including hidden grouping fields. A maximum-width stored row may be too wide for SELECT *.

See [data types](../AntiqSQL-Manual/README.md#chapter-7).

## 3. SQL statements

### CREATE TABLE / DROP TABLE

```sql
CREATE TABLE [IF NOT EXISTS] table (column type [, column type ...]);
CREATE TABLE [IF NOT EXISTS] table AS SELECT ...;
DROP TABLE [IF EXISTS] table;
```

Types: INT, INT AUTO, REAL, CHAR(n). IF NOT EXISTS leaves an existing definition unchanged. DROP removes both schema and data files.

Examples:

```sql
CREATE TABLE STOCK (ID INT AUTO,NAME CHAR(20),QTY INT,PRICE REAL);
CREATE TABLE COPY AS SELECT NAME,QTY FROM STOCK;
DROP TABLE IF EXISTS COPY;
```

CREATE AS SELECT derives names, types and widths; AUTO is not inherited. Use unique aliases for calculated or duplicate column names. Derived tables are persistent on `.DRIVE`.

### INSERT

```sql
INSERT INTO table [(column [, column ...])] VALUES (value [, value ...]);
INSERT INTO table SELECT ...;
```

VALUES accepts literals, NULL and special LAST_ID forms, not arbitrary expressions. INSERT SELECT maps values by destination column order; trailing fields receive NULL or generated AUTO values. A destination column list is not supported in INSERT SELECT.

| Special value | Meaning in INSERT VALUES |
|---|---|
| `LAST_ID()` | Current AUTO counter of target table |
| `LAST_ID(table)` | Current AUTO counter of named table |

Examples:

```sql
INSERT INTO STOCK VALUES (NULL,'APPLE',5,1.50);
INSERT INTO STOCK (NAME,QTY) VALUES ('PEAR',2);
INSERT INTO MOONS VALUES (NULL,LAST_ID(SYSTEMS),'IO');
INSERT INTO COPY SELECT NAME,QTY FROM STOCK WHERE QTY>0;
```

### UPDATE

```sql
UPDATE table [alias] SET column=expression [, column=expression ...]
 [FROM table2 [alias] ON condition] [WHERE condition];
```

Examples:

```sql
UPDATE STOCK SET QTY=QTY+1 WHERE ID=1;
UPDATE STOCK SET PRICE=PRICE*2;
UPDATE ORD O SET TOTAL=O.QTY*P.PRICE FROM PROD P ON O.PRODID=P.PID;
```

Only target columns may be assigned; self-join UPDATE is unsupported. Use equality-based ON conditions. Without WHERE, ordinary UPDATE modifies all live rows.

### DELETE

```sql
DELETE FROM table [WHERE condition];
```

Examples:

```sql
DELETE FROM STOCK WHERE QTY=0;
DELETE FROM STOCK;
```

DELETE marks rows deleted; `.VACUUM STOCK` physically compacts the file. `.SCHEMA` reports physical rows, COUNT(*) counts live rows. No general rollback is available; back up before destructive operations.

See [table creation](../AntiqSQL-Manual/README.md#chapter-8), [insertion](../AntiqSQL-Manual/README.md#chapter-9), [updates](../AntiqSQL-Manual/README.md#chapter-17), [deletion](../AntiqSQL-Manual/README.md#chapter-18) and [materialization](../AntiqSQL-Manual/README.md#chapter-19).

## 4. SELECT clauses

```sql
SELECT [DISTINCT] * | item [, item ...]
 [FROM table [alias] [join-clause]]
 [WHERE condition]
 [GROUP BY key [, key ...]]
 [ORDER BY key [ASC | DESC] [, key [ASC | DESC] ...]]
 [LIMIT count]
 [INTO OUTFILE('filename', TEXT | CSV)];
```

An item is a column, expression or aggregate, optionally followed by `[AS] alias`. FROM may be omitted for a one-row result from expressions (`SELECT 3*15;`); `SELECT *` and column names need it. Qualified column references use `table.column` or `alias.column`. A qualified wildcard is supported in the single-table case.

| Clause | Rule |
|---|---|
| DISTINCT | Compare complete visible result rows; NULLs compare equal for deduplication |
| WHERE | Only true predicates qualify; false and NULL do not |
| GROUP BY | Up to four keys; keys may be hidden from output |
| ORDER BY | Up to four projected keys; name, alias or one-based position |
| LIMIT | Zero returns no rows; applied after result processing |
| INTO OUTFILE | Export on `.DRIVE`; filename uppercased, no automatic extension |

### Joins

```sql
[INNER] JOIN table [alias] ON condition
LEFT [OUTER] JOIN table [alias] ON condition
RIGHT [OUTER] JOIN table [alias] ON condition
CROSS JOIN table [alias]
```

| Join | Result |
|---|---|
| INNER | Matching pairs |
| LEFT | Matching pairs plus unmatched left rows |
| RIGHT | Matching pairs plus unmatched right rows |
| CROSS | Every pair of live rows |

Maximum two source tables. Use supported equality-based ON conditions for non-CROSS joins; CROSS has no ON. Unmatched fields are NULL. WHERE filters after matching and can remove unmatched outer-join rows.

Examples:

```sql
SELECT NAME,QTY*PRICE AS VALUE FROM STOCK WHERE QTY>0;
SELECT DISTINCT NAME FROM STOCK;
SELECT M.TITLE,C.FNAME FROM MOVIES M JOIN CAST C ON M.ID=C.MOVID;
SELECT M.TITLE,C.FNAME FROM MOVIES M LEFT JOIN CAST C ON M.ID=C.MOVID;
SELECT M.TITLE,C.FNAME FROM MOVIES M RIGHT JOIN CAST C ON M.ID=C.MOVID;
SELECT M.TITLE,C.FNAME FROM MOVIES M CROSS JOIN CAST C;
SELECT FAMID,COUNT(*) AS N FROM MEMBERS GROUP BY FAMID ORDER BY N DESC;
SELECT NAME,PRICE FROM STOCK ORDER BY PRICE DESC LIMIT 5;
SELECT NAME,PRICE FROM STOCK ORDER BY 2 DESC;
```

ASC is default. NULL sorts first ascending, last descending. CHAR sorting is case-sensitive. ORDER BY keys must be projected. LIMIT does not avoid the preceding scan or sort. Without ORDER BY, grouped results appear in grouping-key order.

### Output and export

```sql
SELECT * FROM STOCK INTO OUTFILE('STOCK.CSV',CSV);
SELECT NAME,QTY FROM STOCK INTO OUTFILE('STOCK.TXT',TEXT);
```

| Destination | Formatting |
|---|---|
| Screen | Inverse headings; aligned vertical bars if combined displayed widths including headings total fewer than 40 characters; otherwise compact output |
| TEXT | Padded columns separated by vertical bars; NULL printed as NULL |
| CSV / network SELECT | Quoted CHAR fields, doubled embedded quotes, empty NULL fields |

Files include headings and CR LF endings. RETURN continues paged output; ESC stops output and can stop a script.

See [SELECT](../AntiqSQL-Manual/README.md#chapter-10), [joins](../AntiqSQL-Manual/README.md#chapter-13), [grouping](../AntiqSQL-Manual/README.md#chapter-15), [sorting](../AntiqSQL-Manual/README.md#chapter-16) and [export](../AntiqSQL-Manual/README.md#chapter-23).

## 5. Operators

Precedence, highest first:

| Level | Operators |
|---:|---|
| 1 | Unary minus |
| 2 | `*`, `/` |
| 3 | `+`, `-` |
| 4 | `\|\|` (concatenation) |
| 5 | `=`, `<>`, `!=`, `<`, `>`, `<=`, `>=`, LIKE, NOT LIKE, IS NULL, IS NOT NULL |
| 6 | NOT |
| 7 | AND |
| 8 | OR |

Parentheses override precedence. LIKE uses `%` for zero or more characters and `_` for one character. Integer division truncates toward zero (7/2 = 3); mixed INT/REAL arithmetic promotes to REAL (7.0/2 = 3.5). Integer results can wrap; division by zero returns NULL. Arithmetic and concatenation propagate NULL. Boolean operations do not short-circuit.

| Expression | Result |
|---|---|
| `NULL = NULL` | NULL |
| `NULL IS NULL` | True |
| `FALSE AND NULL` (conceptual) | False |
| `TRUE OR NULL` (conceptual) | True |
| `NOT NULL` | NULL |

TRUE/FALSE in the table denote logical results, not SQL literal keywords.

See [expressions](../AntiqSQL-Manual/README.md#chapter-11).

## 6. Scalar functions

| Syntax | Args | Result | Example / behavior |
|---|---:|---|---|
| `COALESCE(a[,b,...])` | 1–8 | Compatible argument type | First non-NULL value; COALESCE(NULL,5) = 5 |
| `IF(cond,a,b)` | 3 | Type of a / b | a if cond is true, else b; false or NULL cond gives b |
| `LEN(s)` | 1 | INT | LEN('HELLO') = 5 |
| `UPPER(s)` | 1 | CHAR | UPPER('hello') = HELLO |
| `LOWER(s)` | 1 | CHAR | LOWER('HELLO') = hello |
| `SUBSTR(s,start[,length])` | 2–3 | CHAR | SUBSTR('HELLO',2,3) = ELL; one-based |
| `ABS(n)` | 1 | Numeric | ABS(-42) = 42 |
| `ROUND(n[,places])` | 1–2 | Numeric | ROUND(3.14159,2) = 3.14 |
| `CHR(n)` | 1 | CHAR | CHR(65) = A; CHR(300) = NULL |
| `ASC(s)` | 1 | INT | ASC('A') = 65 |
| `RAND()` | 0 | REAL | Random value between zero and one |
| `TRIM(mode,c,s)` | 3 | CHAR | Strip c from left (1), right (2) or both (3); TRIM(3,'*','**HI*') = HI |
| `INSTR(s,f[,start])` | 2–3 | INT | Position of f in s from start; 0 if absent; INSTR('HELLO','L') = 3 |

SUBSTR without length returns the remainder; out-of-range start or zero length produces an empty string. ROUND defaults to zero places and rounds halves away from zero; INT remains INT. NULL generally propagates except COALESCE and IF. TRIM uses mode bits 1 (left) and 2 (right); other bits are ignored. Only c's first character is used; an empty c trims nothing. INSTR is case-sensitive. TRIM requires an INT mode and CHAR trim/source arguments. INSTR requires CHAR source/search arguments and an INT start when supplied. NULL or incompatible argument types return NULL. INSTR defaults to start 1; starts below 1 are treated as 1. An empty search matches at start if start is at most LEN(s)+1; otherwise the result is 0. A nonempty search beyond the last possible match returns 0. CHR and ASC use Atari character codes. Concatenation converts values to text. LAST_ID forms are INSERT VALUES facilities, not general scalar functions.

IF takes exactly three arguments. Nonzero INT or REAL conditions select `a`; zero, NULL and CHAR conditions select `b`. A selected NULL remains NULL. Both value arguments are evaluated before selection (no short-circuit). Use compatible branch types; INT/REAL branches infer REAL and CHAR branches reserve the wider width. Bare conditions are accepted in SELECT expressions; in WHERE use a comparison. Avoid a leading parenthesized arithmetic expression in the condition (use `IF(A+1>2,a,b)`).

Examples (FT is the supplied function test table):

```sql
SELECT LEN(S),UPPER(S),LOWER(S) FROM FT;
SELECT ROUND(R),ROUND(R,2) FROM FT;
SELECT ID,ROUND(RAND()*6+0.5) AS DIE FROM FT;
SELECT NAME || ': ' || COALESCE(QTY,0) FROM STOCK;
```

See [scalar functions](../AntiqSQL-Manual/README.md#chapter-12).

## 7. Aggregates

| Function | Result type | NULL handling |
|---|---|---|
| `COUNT(*)` | INT | Count all qualifying rows |
| `COUNT(expr)` | INT | Count non-NULL values |
| `SUM(expr)` | REAL | Ignore NULL |
| `AVG(expr)` | REAL | Ignore NULL |
| `MIN(expr)` | Argument type | Ignore NULL; supports CHAR |
| `MAX(expr)` | Argument type | Ignore NULL; supports CHAR |

Without GROUP BY, aggregate queries return one result row; no qualifying rows produce COUNT=0 and other aggregates=NULL. Ordinary selected source columns alongside aggregates must be grouping keys. In an outer join, count a non-NULL matched field instead of COUNT(*) to obtain zero for unmatched groups. HAVING is unsupported.

Examples:

```sql
SELECT COUNT(*),SUM(QTY),AVG(PRICE) FROM STOCK;
SELECT SUM(QTY*PRICE) AS TOTAL FROM STOCK;
SELECT FAMID,COUNT(*) AS N,AVG(AGE) AS MEAN FROM MEMBERS GROUP BY FAMID;
SELECT COUNT(*) AS N FROM MEMBERS GROUP BY FAMID;
```

See [aggregates](../AntiqSQL-Manual/README.md#chapter-14) and [grouping](../AntiqSQL-Manual/README.md#chapter-15).

## 8. Meta-commands

One command per line, without a terminating semicolon.

| Syntax | Purpose |
|---|---|
| `.DRIVE [device]` | Show/set persistent storage; default D1: |
| `.TEMP [device]` | Show/set temporary storage; default D1: |
| `.SCHEMA [table]` | List tables or inspect a table |
| `.LOAD file` | Execute SQL script from data device |
| `.IMPORT file table` | Append CSV to existing table |
| `.VACUUM table` | Physically remove deleted records |
| `.PRINT text` | Print raw text |
| `.PAUSE` | Wait for RETURN locally; bypassed for remote client |
| `.EXPECTERR` | Script only: next SQL statement must fail; script continues |
| `.PAGE` | Toggle screen paging |
| `.NET` | Toggle network server |
| `.BYE` | Disconnect current client; keep listener |
| `.QUIT` | Exit locally, stop script, or disconnect remote client |

`.SCHEMA table` displays VER (format version), COLS, STRIDE (row bytes), NULLB (bitmap bytes), ROWS (physical count), NEXT_ID (last AUTO value), and column NAME, TYPE, SZ (bytes), OFS (offset).

### CSV import

```text
.IMPORT STOCK.CSV STOCK
```

Create destination first. Fields follow schema order. Matching first-line column names are skipped. Empty fields mean NULL (or generated AUTO); quoted empty CHAR means empty string. Quote embedded commas and double embedded quotes. INT must fit signed range; REAL must parse completely; CHAR truncates. Blank lines are skipped; multiline fields unsupported. Maximum line length 255 characters; excess is cut. LF, CR LF and ATASCII EOL supported.

Import validates all rows before appending; keep the file unchanged between passes. Validation failure prevents insertion, but write-phase I/O errors are not transactional.

See [commands](../AntiqSQL-Manual/README.md#chapter-20), [import](../AntiqSQL-Manual/README.md#chapter-22) and [maintenance](../AntiqSQL-Manual/README.md#chapter-24).

## 9. Scripts

`.LOAD file` executes plain text from `.DRIVE`. SQL statements may span physical lines but must end with semicolons. Meta-commands start with a period in column one and end at the physical line ending.

| Rule | Behavior |
|---|---|
| Statement length | 254 characters; excess discarded, truncated SQL may execute |
| Line endings | LF, CR LF or ATASCII EOL ($9B); CR alone is not a boundary |
| Comments | `--` through end of line (scripts, prompt, network); not inside quotes |
| Quoted delimiters | Script reader is not quote-aware; avoid semicolons and consecutive hyphens inside literals |
| EOF | Pending unterminated text is not executed |
| Nested .LOAD | Rejected; active script terminates |
| SQL error | Stops script; previous successful statements remain effective |
| .EXPECTERR | Next SQL statement must fail; on success or EOF the script stops with EXPECTED ERROR |
| .QUIT | Stops script without exiting to DOS |
| .PAUSE | Waits locally; skipped with connected client |

Example INIT.SQL:

```text
.PRINT Initializing
CREATE TABLE IF NOT EXISTS STOCK (ID INT AUTO,NAME CHAR(20),QTY INT,PRICE REAL);
SELECT * FROM STOCK;
.PAUSE
```

`AUTORUN.SQL` on the startup data device (D1:) runs automatically if present. It is distinct from DOS `AUTORUN.SYS`. Use it for initialization or `.TEMP D8:` and `.NET` when the relevant devices are installed.

See [scripts](../AntiqSQL-Manual/README.md#chapter-21).

## 10. Networking

Install FujiNet N: handler and enter `.NET`. Connect to the Atari's IP address on TCP port **6502**. One active client; no authentication or encryption. Use a trusted isolated network.

```text
nc 192.168.1.50 6502
```

Replace the example IP address. Wait for a complete `SQL>` ready line, send one command terminated by LF or ATASCII EOL, then read until the next ready line. CR LF works because CR is discarded. Output uses CR LF; SELECT results use CSV. Status and error messages may also appear. TCP reads may split or combine lines.

Network table response: `*T1,2,3-10,1` followed by CR LF, CSV headings, CSV rows, status and the next `SQL>` ready line. Entries correspond to visible columns: `1` INT, `2` REAL, `3-n` CHAR(n). Numeric types have no suffix; CHAR width excludes the length byte. Empty results still have metadata and headings. No descriptor is written to local output or INTO OUTFILE. A remote script can return multiple tables.

Maximum command length 254 characters; excess discarded. Remote `.LOAD` runs a script on the Atari; `.PAUSE` is bypassed. `.BYE` or direct remote `.QUIT` disconnects the client and resumes listening. `.QUIT` within a script stops only that script. `.NET` stops network mode; local ESC stops the listener during polling. SQL errors ordinarily preserve the connection.

See [networking](../AntiqSQL-Manual/README.md#chapter-25) and [protocol internals](../AntiqSQL-TechRef/README.md#18-fujinet-networking-implementation).

## 11. Limits

| Resource | Capacity / restriction |
|---|---|
| Interactive logical line | 117 characters |
| Script / network statement | 254 characters |
| Tokens | 62 |
| Expression bytecode | 128 bytes per statement |
| Evaluation stack | 8 slots |
| Guarded parenthesis nesting | 8 levels |
| Table / stored column name | 8 / 10 characters |
| Stored columns | 15 |
| Explicit SELECT items | 16 plan entries; other width limits apply |
| Stored / projected row width | Keep each within 255 bytes |
| Source tables | 2 |
| GROUP BY / ORDER BY keys | 4 each |
| Aggregate slots | 16 |
| COALESCE arguments | 1–8 |
| Temporary expression strings | 256-byte pool |
| Character aggregate storage | 192-byte pool |
| Physical row counter | 16 bits; not a verified safe row maximum |
| CSV input line | 255 characters |
| Projection buffer | 1024 bytes |
| Primary / secondary join buffers | 4096 / 2560 bytes |
| Network clients / port | 1 / 6502 |
| Default data / temporary device | D1: / D1: |

Physical capacities are not necessarily independently enforced runtime limits. Avoid extreme boundary combinations. The token and bytecode limits can be reached before the character limit.

See [system limits](../AntiqSQL-Manual/README.md#appendix-a) and [resource budgets](../AntiqSQL-TechRef/README.md#appendix-e--implementation-limits-and-resource-budgets).

## 12. Compatibility

| Unsupported feature | Alternative |
|---|---|
| Three or more joined tables | Materialize intermediate joins |
| Subqueries / CTEs | Persistent intermediate tables |
| PIVOT / CASE WHEN | Conditional aggregation using IF; categories must be explicit |
| HAVING | Materialize grouped results, then WHERE |
| FULL OUTER JOIN | Separate outer-join queries and combine results manually |
| Indexes | Full scans; narrow projections for sorting |
| Transactions / rollback | Back up both .SCH and .DAT before modifications |
| Views | Saved SQL scripts |
| Window functions | Grouped summaries and intermediate tables where applicable |
| BOOLEAN / DATE types | INT or CHAR representation |
| Foreign-key enforcement / triggers | Application-managed integrity |
| ALTER TABLE | Create replacement table and copy data; ALTER gives UNKNOWN COMMAND |
| Concurrent sessions | Sequential client connections |

Example HAVING alternative:

```sql
CREATE TABLE SUMMARY AS SELECT FAMID,COUNT(*) AS N FROM MEMBERS GROUP BY FAMID;
SELECT FAMID,N FROM SUMMARY WHERE N>3;
DROP TABLE SUMMARY;
```

Performance: use a fast `.TEMP` device, select only needed columns, and filter early. Sorting repeatedly merges each new batch with the accumulated result; wide projections increase disk I/O. Back up schema and data files together. CSV is an interchange format, not a complete physical backup.

See [performance](../AntiqSQL-Manual/README.md#chapter-26), [workarounds](../AntiqSQL-Manual/README.md#chapter-27) and [troubleshooting](../AntiqSQL-Manual/README.md#appendix-c).
