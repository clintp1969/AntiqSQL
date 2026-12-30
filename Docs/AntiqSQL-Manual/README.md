# AntiqSQL v1.0 User’s Manual
*An SQL database engine and server for Atari 8-bit computers*
December 2026 | Release documentation (revised)
## Contents

**Part I - Getting Started**

- [1. Introduction](#chapter-1)
- [2. System Requirements](#chapter-2)
- [3. Installation and Configuration](#chapter-3)
- [4. Using the AntiqSQL Shell](#chapter-4)
- [5. Creating Your First Database](#chapter-5)

**Part II - SQL Language Reference**

- [6. SQL Syntax and Conventions](#chapter-6)
- [7. Data Types](#chapter-7)
- [8. Creating and Dropping Tables](#chapter-8)
- [9. Inserting Data](#chapter-9)
- [10. Retrieving Data](#chapter-10)
- [11. Expressions and Operators](#chapter-11)
- [12. Scalar Functions](#chapter-12)
- [13. Joining Tables](#chapter-13)
- [14. Aggregate Functions](#chapter-14)
- [15. Grouping Data](#chapter-15)
- [16. Sorting and Limiting Results](#chapter-16)
- [17. Updating Data](#chapter-17)
- [18. Deleting Data](#chapter-18)
- [19. Creating Tables from Queries](#chapter-19)

**Part III - Operating AntiqSQL**

- [20. Shell Command Reference](#chapter-20)
- [21. SQL Script Files](#chapter-21)
- [22. Importing Data](#chapter-22)
- [23. Exporting Data](#chapter-23)
- [24. Database Storage and Maintenance](#chapter-24)
- [25. Networking with FujiNet](#chapter-25)
- [26. Performance Considerations](#chapter-26)
- [27. Working Around SQL Limitations](#chapter-27)

**Part IV - Examples and Demonstrations**

- [28. The Television Family Database](#chapter-28)
- [29. Creating and Dealing a Deck of Cards](#chapter-29)
- [30. The AntiqSQL Test Suite](#chapter-30)
- [Appendix A — System Limits](#appendix-a)
- [Appendix B — SQL Quick Reference](#appendix-b)
- [Appendix C — Troubleshooting](#appendix-c)
- [Appendix D — Glossary](#appendix-d)

# Part I - Getting Started

<a id="chapter-1"></a>

## 1. Introduction

![SQL processing architecture](images/architecture.png)

*SQL processing architecture.*

AntiqSQL is a relational SQL database engine and server written in 6502 assembly for the Atari 8-bit family. Its name combines Antique and ANTIC. It includes a tokenizer, parser, expression virtual machine, execution engine, batch processor and FujiNet network service.

It is a retrocomputing experiment intended for education and amusement, not mission-critical data. It implements its own SQL dialect rather than claiming compliance with a modern SQL standard. Disk-backed projection, sorting and grouping allow results larger than application memory; indexes and nested queries are deliberately omitted.

<a id="chapter-2"></a>

## 2. System Requirements

A 64 KB Atari configuration is required, with BASIC disabled and writable DOS storage. Development and testing were performed in Altirra using 65XE and 130XE modes with DOS 2.5, H: host drives and D: disk images. Successful tests on physical Atari hardware have also been reported by community testers; see the [project README](../../README.md#development--testing). An 800XL is an intended compatible system.

FujiNet and its N: CIO handler are optional for local operation and required for networking. Only one network client connection is supported at a time.

<a id="chapter-3"></a>

## 3. Installation and Configuration

![Separate permanent and temporary storage](images/storage-devices.png)

*Separate permanent and temporary storage.*

Boot DOS with BASIC disabled. Use DOS 2.5 option L (binary load) to load `D1:ANTIQSQL.XEX`. The startup banner displays the version, data device, build timestamp and help instructions.

![Figure 3-1. AntiqSQL v1.0 startup screen.](images/startup.png)

*Figure 3-1. AntiqSQL v1.0 startup screen.*

If `DOS FILE LIMIT < 6` appears (DOS's open-file limit at location 1801), reboot with BASIC enabled, enter `POKE 1801,6`, enter `DOS`, select Write DOS Files and reboot with BASIC disabled.

Both `.DRIVE` and `.TEMP` default to `D1:` in the release. H1: is an optional emulator host device; D8: may be used for temporary files if a RAMdisk is configured. Changing devices does not move files.

```text
.DRIVE H1:
.TEMP D8:
```

The optional AUTORUN.SYS contains FujiNet's NDEV.COM. Remove it if networking is unnecessary, or combine the driver and executable on Windows:

```cmd
COPY /B NDEV.COM + ANTIQSQL.XEX AUTORUN.SYS
```

At startup, AntiqSQL automatically executes `AUTORUN.SQL` if present on the current data device (D1: by default). This is an optional SQL script, distinct from the DOS binary startup file AUTORUN.SYS. See Chapter 21.

Use `.QUIT` to return to DOS. Restart at hexadecimal address `$2800` if the program remains intact, or reload the executable.

<a id="chapter-4"></a>

## 4. Using the AntiqSQL Shell

Enter SQL at `SQL>`. Each interactive statement must fit on one logical editor line of at most 117 characters; the Atari may wrap it across physical screen lines. Use RETURN to submit. SQL examples use semicolons; interactive input can also omit the final semicolon. Meta-commands start with a period and need no semicolon.

```text
.LOAD HELP.SQL
.SCHEMA
.PAGE
```

Paging pauses with `<return for more>`; RETURN continues and ESC stops output (and a running script).

<a id="chapter-5"></a>

## 5. Creating Your First Database

![Logical game-to-score relationship](images/example-schema.png)

*Logical game-to-score relationship.*

Enter each line separately. This example uses an arcade game catalog and related high scores. AUTO generates IDs when NULL is supplied. REAL is used for scores beyond 32767.

```sql
CREATE TABLE GAMES (ID INT AUTO, TITLE CHAR(20), YEAR INT);
INSERT INTO GAMES VALUES (NULL,'ASTEROIDS',1979);
INSERT INTO GAMES VALUES (NULL,'PAC-MAN',1980);
INSERT INTO GAMES VALUES (NULL,'TEMPEST',1981);
INSERT INTO GAMES VALUES (NULL,'DEFENDER',1981);
SELECT * FROM GAMES;
SELECT TITLE,YEAR FROM GAMES WHERE YEAR>=1980 ORDER BY TITLE;
CREATE TABLE SCORES (ID INT AUTO,GAMEID INT,PLAYER CHAR(10),POINTS REAL);
INSERT INTO SCORES VALUES (NULL,1,'ACE',12500);
INSERT INTO SCORES VALUES (NULL,1,'MAX',22000);
INSERT INTO SCORES VALUES (NULL,2,'ACE',34000);
INSERT INTO SCORES VALUES (NULL,3,'ZAP',18500);
SELECT G.TITLE,S.PLAYER,S.POINTS FROM GAMES G JOIN SCORES S ON G.ID=S.GAMEID ORDER BY S.POINTS DESC;
```

Expected joined scores in descending order: PAC-MAN/ACE/34000, ASTEROIDS/MAX/22000, TEMPEST/ZAP/18500, ASTEROIDS/ACE/12500. The relationship is logical, not an enforced foreign key.

```sql
SELECT G.TITLE,MAX(S.POINTS) AS HIGH FROM GAMES G JOIN SCORES S ON G.ID=S.GAMEID GROUP BY G.TITLE;
UPDATE SCORES SET POINTS=15000 WHERE ID=1;
SELECT * FROM SCORES INTO OUTFILE('SCORES.CSV',CSV);
```

When finished, `DROP TABLE SCORES;` and `DROP TABLE GAMES;` remove the example data permanently.

# Part II - SQL Language Reference

<a id="chapter-6"></a>

## 6. SQL Syntax and Conventions

Syntax diagrams use square brackets for optional items, `|` for alternatives and ellipses for repetition. Do not type these notation characters literally. Keywords and stored identifiers are normalized to uppercase; character data retains its case. Use single quotes for strings. Table names are limited to eight characters and stored column names to ten.

| Input | Maximum | Layout |
|---|---:|---|
| E: interactive | 117 characters | One logical line |
| .LOAD | 254 characters | May span physical lines |
| N: network | 254 characters | One protocol line |

The engine also limits statements to 62 tokens, 128 bytes of expression bytecode and eight expression stack slots. `--` starts a comment that runs to the end of the line, in scripts, at the prompt and over the network; scripts use semicolon terminators (see Chapter 21). Script and network input silently discard characters beyond the 254-character buffer limit; a truncated statement may still execute. Check statement length before submitting it. Longer examples in this manual are intended for scripts.

<a id="chapter-7"></a>

## 7. Data Types

| Type | Meaning | Bytes |
|---|---|---:|
| INT | Signed -32768 through 32767 | 2 |
| REAL | Atari six-byte BCD floating point | 6 |
| CHAR(n) | Length-prefixed character data | n+1 |
| NULL | Missing value, indicated by bitmap | Field storage still reserved |

INT AUTO generates the next identifier on NULL or omission. Explicit larger values raise the counter; DELETE and VACUUM do not reset it. Do not exceed 32767. CHAR values longer than the declared width are truncated. Empty strings and NULL are distinct. Test missing values with IS NULL or IS NOT NULL.

Row size = 1 status byte + ceil(columns/8) NULL bytes + sum of field sizes. A row must fit in 255 bytes, with at most 15 columns. Although the CHAR length representation allows 254, a single-column table has a theoretical physical maximum of 252 characters. The projected record used by SELECT has a two-byte row-number prefix instead of the one-byte stored status. Its width is 2 + ceil(projected columns/8) + sum of projected field sizes (including any hidden grouping fields). Keep projected records within 255 bytes; a 255-byte stored row would require 256 bytes for SELECT *. Select fewer or narrower columns instead. These extreme boundaries have not been independently emulator-tested.

Example: `CREATE TABLE FAMILY (ID INT AUTO, NAME CHAR(10), TVSHOW CHAR(13));` occupies 1+1+2+11+14 = 29 bytes per record.

<a id="chapter-8"></a>

## 8. Creating and Dropping Tables

```sql
CREATE TABLE [IF NOT EXISTS] table (column datatype [AUTO], ...);
DROP TABLE [IF EXISTS] table;
```

```sql
CREATE TABLE BOOKS (ID INT AUTO,TITLE CHAR(30),AUTHOR CHAR(20),PRICE REAL);
```

This creates BOOKS.SCH and BOOKS.DAT. IF NOT EXISTS does not alter an existing definition. DROP removes both files; IF EXISTS suppresses the missing-table error. Use `.SCHEMA BOOKS` to inspect the definition. ALTER TABLE is not supported: it gives UNKNOWN COMMAND. To change a table, create a replacement and copy the data (Chapter 27). ALTER, ADD and COLUMN are reserved words and cannot be used as names.

<a id="chapter-9"></a>

## 9. Inserting Data

```sql
INSERT INTO table [(column,...)] VALUES (value,...);
INSERT INTO table SELECT ...;
```

```sql
CREATE TABLE PLANETS (ID INT AUTO,NAME CHAR(10),DISTANCE REAL);
INSERT INTO PLANETS VALUES (NULL,'MERCURY',0.387);
INSERT INTO PLANETS VALUES (NULL,'VENUS',0.723);
INSERT INTO PLANETS VALUES (NULL,'EARTH',1.0);
INSERT INTO PLANETS (NAME,DISTANCE) VALUES ('MARS',1.524);
INSERT INTO PLANETS (NAME) VALUES ('JUPITER');
```

Omitted fields receive NULL or an AUTO value. VALUES accepts literals and the special LAST_ID forms, not arbitrary expressions. Use INSERT SELECT or UPDATE for calculated values. `LAST_ID()` reads the current NEXT_ID of the INSERT target; `LAST_ID(table)` reads the named table's counter. It is not a global last-insert ID.

```sql
CREATE TABLE SYSTEMS (ID INT AUTO,NAME CHAR(20));
CREATE TABLE MOONS (ID INT AUTO,SYSID INT,NAME CHAR(20));
INSERT INTO SYSTEMS VALUES (NULL,'JUPITER');
INSERT INTO MOONS VALUES (NULL,LAST_ID(SYSTEMS),'IO');
INSERT INTO MOONS VALUES (NULL,LAST_ID(SYSTEMS),'EUROPA');
```

INSERT appends physical records; deleted positions are not reused automatically.

<a id="chapter-10"></a>

## 10. Retrieving Data

```sql
SELECT [DISTINCT] columns [FROM table [join-clause]]
 [WHERE condition] [GROUP BY keys] [ORDER BY keys]
 [LIMIT count] [INTO OUTFILE('filename', TEXT | CSV)];
```

```sql
SELECT * FROM PLANETS;
SELECT NAME,DISTANCE FROM PLANETS;
SELECT NAME AS PLANET,DISTANCE AS AU FROM PLANETS;
SELECT NAME,DISTANCE*149.6 AS MILLIONKM FROM PLANETS;
SELECT NAME FROM PLANETS WHERE DISTANCE>=1 AND DISTANCE<2;
SELECT DISTINCT AUTHOR FROM BOOKS;
SELECT 3*15, UPPER('hi');
```

Without FROM, a SELECT returns one row computed from its expressions, which makes AntiqSQL usable as a calculator; `SELECT *` and column names still need FROM, and WHERE, aggregates, LIMIT and INTO OUTFILE work as usual (`SELECT COUNT(*)` is 1). `INSERT INTO t SELECT 5,'X'` and `CREATE TABLE t AS SELECT 0 AS N` also work without FROM. Aliases may omit AS. Qualified wildcards such as `B.*` are supported in the supplied single-table test. DISTINCT compares the complete projected row. SELECT writes projected records through a 1 KB buffer to temporary disk files, then displays or exports them.

### Interactive output

When the combined displayed column widths, including headings, total fewer than 40 characters, output is aligned with vertical bars between columns. Headings use inverse video. Wider results use compact space-separated output. The row count follows the results.

```sql
SELECT FNAME,LNAME,AGE FROM MEMBERS WHERE LNAME='SIMPSON';
```

![Figure 10-1. Narrow query with aligned columns and five matching surnames.](images/select-formatted.png)

*Figure 10-1. Narrow query with aligned columns and five matching surnames.*

![Figure 10-2. Wide SELECT * output and paging prompt.](images/select-wide.png)

*Figure 10-2. Wide SELECT * output and paging prompt.*
Network SELECT output uses CSV; INTO OUTFILE uses the requested TEXT or CSV format.

<a id="chapter-11"></a>

## 11. Expressions and Operators

| Category | Operators |
|---|---|
| Arithmetic | `+`, `-`, `*`, `/`, unary minus |
| Comparison | `=`, `<>`, `!=`, `<`, `>`, `<=`, `>=` |
| Boolean | AND, OR, NOT |
| Missing values | IS NULL, IS NOT NULL |
| Pattern | LIKE (`%` any sequence, `_` one character) |
| Concatenation | `\|\|` |

Integer division truncates toward zero; 7/2 is 3, 7.0/2 is 3.5. Integer addition and multiplication use low 16-bit results; avoid overflow. Division by zero yields NULL. Boolean operations use three-valued logic. Ordinary arithmetic and concatenation propagate NULL. Precedence from highest to lowest: unary minus, multiplication/division, addition/subtraction, concatenation, comparisons (including IS NULL and LIKE), NOT, AND, OR. Use parentheses to make precedence explicit. NOT LIKE is also recognized.

```sql
SELECT NAME FROM PLANETS WHERE NAME LIKE 'M%';
SELECT NAME || ': ' || COALESCE(DISTANCE,0) FROM PLANETS;
```

Expressions are compiled into bytecode. Divide complex statements into stages if the token, bytecode or stack limit is reached.

<a id="chapter-12"></a>

## 12. Scalar Functions

| Function | Meaning / example |
|---|---|
| LEN(s) | Actual length; LEN('Hello') = 5 |
| UPPER(s), LOWER(s) | Change case |
| SUBSTR(s,start[,length]) | One-based substring; SUBSTR('Hello',2,3) = ell |
| ABS(n) | Absolute value |
| ROUND(n[,places]) | Round, halves away from zero; INT remains INT |
| COALESCE(a[,b,...]) | First non-NULL argument; accepts 1–8 arguments |
| IF(cond,a,b) | a when cond is true, otherwise b; IF(QTY>10,'BIG','SMALL') |
| ASC(s) | First character code; ASC('Hello') = 72 |
| CHR(n) | Character code; CHR(65) = A; CHR(300) = NULL |
| RAND() | Random REAL between zero and one |
| TRIM(mode,c,s) | Remove leading (mode 1), trailing (2) or both (3) copies of character c; TRIM(3,' ','  Hi  ') = Hi |
| INSTR(s,f[,start]) | One-based position of f in s, searching from start; 0 if not found; INSTR('Hello','l') = 3 |

SUBSTR with omitted length returns the remainder; out-of-range start and zero length produce empty strings in TESTFN. RAND takes no arguments. NULL inputs generally propagate except COALESCE and IF.

TRIM's mode is a bit mask: 1 trims the left, 2 the right, 3 both; other bits are ignored, so mode 0 returns s unchanged. Only the first character of c is used, and an empty c trims nothing. The result has the same width as s. INSTR compares exactly (case matters). TRIM requires an INT mode and CHAR trim/source arguments. INSTR requires CHAR source/search arguments and an INT start when supplied. NULL or incompatible argument types return NULL. INSTR defaults to start 1; starts below 1 are treated as 1. An empty search matches at start if start is at most LEN(s)+1; otherwise the result is 0. A nonempty search beyond the last possible match returns 0. Use LEN for string length.

IF takes exactly three arguments. Nonzero INT or REAL conditions select `a`; zero, NULL and CHAR conditions select `b`. A selected NULL remains NULL. Both value arguments are evaluated before selection (no short-circuit). Use compatible branch types; INT/REAL branches infer REAL and CHAR branches reserve the wider width. Bare conditions are accepted in SELECT expressions; in WHERE use a comparison. Avoid a leading parenthesized arithmetic expression in the condition (use `IF(A+1>2,a,b)`). Conditions support comparisons, AND, OR, NOT, IS NULL and LIKE. IF inside an aggregate gives conditional totals:

```sql
SELECT PRODUCT,SUM(IF(YR=2025,AMOUNT,0)) AS Y25,SUM(IF(YR=2026,AMOUNT,0)) AS Y26 FROM SALES GROUP BY PRODUCT;
```

The following examples use the supplied FT test table (see TESTFN.SQL):

```sql
SELECT LEN(S),UPPER(S),LOWER(S) FROM FT;
SELECT ROUND(R),ROUND(R,2) FROM FT;
SELECT ID,ROUND(RAND()*6+0.5) AS DIE FROM FT;
SELECT ID FROM FT WHERE RAND()<0.5;
```

See the source test for boundary examples. LAST_ID is a special INSERT VALUES facility, described in Chapter 9.

<a id="chapter-13"></a>

## 13. Joining Tables

AntiqSQL supports two tables per join. INNER returns matching pairs; LEFT preserves unmatched first-table rows; RIGHT preserves unmatched second-table rows; CROSS produces every pair. Unmatched outer-join fields are NULL.

```sql
SELECT M.TITLE,C.FNAME FROM MOVIES M JOIN CAST C ON M.ID=C.MOVID;
SELECT M.TITLE,C.FNAME FROM MOVIES M LEFT JOIN CAST C ON M.ID=C.MOVID;
SELECT M.TITLE,C.FNAME FROM MOVIES M RIGHT JOIN CAST C ON M.ID=C.MOVID;
SELECT M.TITLE,C.FNAME FROM MOVIES M CROSS JOIN CAST C;
```

These examples use TESTJOIN-style tables. INNER is optional; CROSS needs no ON condition. Qualify ambiguous columns with table names or aliases. WHERE filters joined results, so a condition on the nullable side can remove unmatched rows.

```sql
SELECT M.TITLE FROM MOVIES M LEFT JOIN CAST C ON M.ID=C.MOVID WHERE C.MOVID IS NULL;
```

A cross join of 3 and 5 records produces 15 pairs. The primary and secondary buffers are 4096 and 2560 bytes. Larger tables are processed in batches; no indexes are used. For three tables, materialize the first join (Chapter 27).

***Speed tip:*** try to put the smaller table (in bytes) in the FROM clause and JOIN the larger table.  This makes slightly more efficient use of the in-memory buffers, and less I/O for larger data sets.

<a id="chapter-14"></a>

## 14. Aggregate Functions

| Function | Result |
|---|---|
| COUNT(*) | Number of records |
| COUNT(expr) | Number of non-NULL values |
| SUM(expr) | REAL total |
| AVG(expr) | REAL arithmetic mean |
| MIN(expr), MAX(expr) | Minimum/maximum, retaining argument type |

TESTAGG.SQL uses scores 48.5, 12, 64, NULL and 25.5. COUNT(*) = 5, COUNT(PTS) = 4, SUM = 150, AVG = 37.5, MIN = 12, MAX = 64. CHAR MIN/MAX are also supported.

```sql
SELECT COUNT(*),COUNT(PTS),SUM(PTS),AVG(PTS) FROM SCORES;
SELECT AVG(PTS*2) AS DBL FROM SCORES;
SELECT COUNT(*),SUM(PTS) FROM SCORES WHERE PTS>1000;
```

The last query returns 0 and NULL. Ordinary source columns alongside aggregates must be grouping keys; otherwise NOT A GROUP KEY is reported.

<a id="chapter-15"></a>

## 15. Grouping Data

![Two-phase grouping](images/grouping.png)

*Two-phase grouping.*

GROUP BY partitions rows by one or more keys. Without ORDER BY, groups appear in key order. Hidden grouping keys need not appear in the SELECT list.

```sql
SELECT STID,COUNT(*) AS N FROM TOONS GROUP BY STID;
SELECT STID,COUNT(YRS) AS N,AVG(YRS) AS A FROM TOONS GROUP BY STID;
SELECT COUNT(*) AS N FROM TOONS GROUP BY STID;
SELECT LNAME,VET,COUNT(*) FROM TOONS GROUP BY LNAME,VET;
SELECT STID,COUNT(*) AS N FROM TOONS GROUP BY STID ORDER BY N DESC;
```

In TESTGRP.SQL, studio 1 has three records with ages 22, 20 and 5; studio 2 has two records with ages 40 and NULL. Their non-NULL age counts are 3 and 1, averages approximately 15.67 and 40.

For an outer join use COUNT of a non-NULL matched field rather than COUNT(*) to obtain zero for unmatched groups. HAVING is unsupported; create a summary table then filter it with WHERE.

Grouping uses two phases: project keys and aggregate arguments, sort by keys, then accumulate each group sequentially into a second result file.

<a id="chapter-16"></a>

## 16. Sorting and Limiting Results

![External merge sorting](images/sorting.png)

*External merge sorting (conceptual): each new batch merges with the accumulated sorted result, not an independent run hierarchy.*

ORDER BY accepts projected names, aliases or one-based column positions, with ASC (default) or DESC. Multiple keys are supported. NULL sorts first ascending, last descending; CHAR comparison is case-sensitive.

```sql
SELECT AUTHOR,TITLE,RATING FROM BOOKS ORDER BY RATING DESC;
SELECT AUTHOR,TITLE FROM BOOKS ORDER BY AUTHOR,TITLE;
SELECT TITLE,RATING*2 AS DBL FROM BOOKS ORDER BY DBL DESC;
SELECT AUTHOR,TITLE,RATING FROM BOOKS ORDER BY 3;
SELECT TITLE,RATING FROM BOOKS ORDER BY RATING DESC LIMIT 3;
```

These examples use the TESTORD schema. ORDER BY RATING without projecting RATING produces COLUMN NOT FOUND. LIMIT 0 returns no records; a limit above the result count returns all available rows. DISTINCT removes duplicate projected rows before the final limit, treating NULLs as equal for duplicate elimination.

External sorting sorts each in-memory batch and merges it with the entire previously sorted result, writing to the alternate temporary file. The files exchange roles after each merge. This incremental approach can repeatedly read and rewrite earlier results; narrower projections reduce the number of batches and merge work. LIMIT does not guarantee that earlier scan or sorting work is avoided.

<a id="chapter-17"></a>

## 17. Updating Data

```sql
UPDATE table SET column=expression [, ...] [WHERE condition];
UPDATE table1 SET column=expression FROM table2 ON condition [WHERE condition];
```

```sql
UPDATE STOCK SET QTY=QTY+2 WHERE NAME='BANANA';
UPDATE STOCK SET NAME='KIWI',QTY=NULL WHERE NAME='CHERRY';
UPDATE STOCK SET PRICE=PRICE*2;
UPDATE ORD O SET STATUS='SHIPPED',TOTAL=O.QTY*P.PRICE FROM PROD P ON O.PRODID=P.PID WHERE P.INSTOCK=1;
```

The last example is based on TESTUPJ. Only target columns may be updated. Self-join updates are rejected (NO SELF-JOIN UPDATE). Without WHERE, ordinary UPDATE modifies all live rows. UPDATE rewrites records in place using DOS NOTE/POINT. Preview the selection with SELECT and back up data before large changes; there is no general transaction rollback.

<a id="chapter-18"></a>

## 18. Deleting Data

```sql
DELETE FROM STOCK WHERE QTY=0;
DELETE FROM STOCK;
```

Without WHERE all live records are deleted. DELETE marks the status byte zero; records remain physically present. `.SCHEMA` counts live and deleted records, whereas COUNT(*) counts live records. `.VACUUM STOCK` removes deleted records physically and updates the stored count, preserving the AUTO counter. DROP TABLE instead removes the definition and data files.

<a id="chapter-19"></a>

## 19. Creating Tables from Queries

```sql
CREATE TABLE COPY AS SELECT NAME,AGE FROM SRC;
CREATE TABLE DST (ID INT AUTO,WHO CHAR(6),AGE REAL);
INSERT INTO DST SELECT NULL,NAME FROM SRC WHERE AGE>20;
INSERT INTO DST SELECT 100,NAME,AGE FROM SRC WHERE NAME='BOB';
CREATE TABLE STATS AS SELECT COUNT(*) AS N,AVG(AGE) AS AVGAGE FROM SRC;
```

These examples follow TESTIS.SQL. INSERT SELECT maps projected values to destination columns in order; trailing fields receive NULL. NULL in AUTO generates an ID. CREATE TABLE AS SELECT derives names, types and widths, without inheriting AUTO. Use unique aliases, particularly for expressions and joined columns. Duplicate names cause DUPLICATE COLUMN. Incompatible types or excess values can produce TYPE MISMATCH or WRONG VALUE COUNT.

Derived tables are persistent on `.DRIVE`, not `.TEMP`; explicitly drop them when finished.

# Part III - Operating AntiqSQL

<a id="chapter-20"></a>

## 20. Shell Command Reference

| Command | Purpose |
|---|---|
| .DRIVE [device] | Show/set data device (default D1:) |
| .TEMP [device] | Show/set temporary device (default D1:) |
| .SCHEMA [table] | List tables or inspect schema |
| .LOAD file | Execute script |
| .IMPORT file table | Append CSV |
| .VACUUM table | Compact table |
| .PRINT text | Print message |
| .PAUSE | Wait for RETURN locally; no wait when a network client is connected |
| .EXPECTERR | Script only: the next SQL statement must fail; its error is shown and the script continues |
| .PAGE | Toggle screen paging |
| .NET | Toggle network mode |
| .BYE | Disconnect network client |
| .QUIT | Stop script, exit locally, or disconnect remote client |

Meta-commands occupy one line without a terminating semicolon. `.PRINT` accepts ordinary text, including semicolons. Attempting a nested `.LOAD` reports an error and terminates the active script.

![Figure 20-1. Schema inspection and a narrow query.](images/schema.png)

*Figure 20-1. Schema inspection and a narrow query.*

| Schema field | Meaning |
|---|---|
| VER | Schema format version |
| COLS | Column count |
| STRIDE | Physical row bytes |
| NULLB | NULL bitmap bytes |
| ROWS | Physical row count |
| NEXT_ID | Last AUTO value issued |
| # / NAME / TYPE | Column number, name and type |
| SZ / OFS | Stored field size and offset |

MEMBERS has six columns, 63-byte stride and 50 physical records. CHAR(20) occupies 21 bytes.

<a id="chapter-21"></a>

## 21. SQL Script Files

Scripts are plain text on `.DRIVE`, conventionally with an SQL extension and DOS 8.3 filename. SQL statements end with semicolons and can span lines; assembled statements are limited to 254 characters. LF, CR LF and ATASCII EOL ($9B) are accepted; CR is discarded, so CR-only files do not provide line boundaries. `--` starts a line comment. Meta-commands must begin with a period in the first character position and end at the physical line ending.

Inside a quoted literal ('...' or "..."), `;` and `--` are ordinary text, so `INSERT INTO T VALUES ('A;B--C');` works in a script. The script reader removes comments as it reads, so a comment, whether on its own line or after a statement, takes no room in the 254-character statement buffer. Semicolons in meta-command lines such as `.PRINT` are ordinary text; an unpaired quote in such a line keeps `--` from starting a comment for the rest of that line.

Characters beyond the 254-character accumulator limit are discarded rather than explicitly rejected. A truncated statement may execute. Always terminate SQL statements with a semicolon and meta-commands with a recognized line ending, including at the end of the file. Pending text at EOF is not executed.

```sql
.PRINT Initializing demonstration
DROP TABLE IF EXISTS ITEMS;
CREATE TABLE ITEMS (
 ID INT AUTO,
 NAME CHAR(20),
 PRICE REAL
);
INSERT INTO ITEMS VALUES (NULL,'ATARI 800XL',149.95);
.PRINT Initialization complete; ready to query.
SELECT * FROM ITEMS;
.PAUSE
```

Save as INIT.SQL and execute `.LOAD INIT.SQL`. Nested .LOAD is refused and stops the script. .QUIT inside a script stops the script rather than exiting to DOS. ESC during output can also stop a script. Tokenizer, parser or engine errors stop the script; earlier successful statements are not rolled back. After `.EXPECTERR`, the next SQL statement is expected to fail: its error is shown and the script continues. If it succeeds instead (or the script ends first), the script stops with EXPECTED ERROR. Errors from meta-commands are not covered. `.PAUSE` waits locally but is skipped when a network client is connected. Use isolated storage for destructive initialization scripts.

### Automatic startup script

Place `AUTORUN.SQL` on D1: to run initialization commands automatically when AntiqSQL starts. If the file cannot be opened, startup continues without executing it. The same script syntax and limits apply. For example, with a configured RAMdisk:

```text
.PRINT Initializing AntiqSQL
.TEMP D8:
```

The script may also request `.NET` if the FujiNet N: handler is installed. AUTORUN.SQL is interpreted by AntiqSQL; AUTORUN.SYS is loaded by DOS.

<a id="chapter-22"></a>

## 22. Importing Data

![CSV validation and import](images/import.png)

*CSV validation and import.*

Create the destination table first. CSV fields follow its column order. Lines may end in LF, CR LF or ATASCII EOL; blank lines are skipped. Lines longer than 255 characters are cut. Multiline fields are unsupported. A first line matching all column names in order, ignoring case, is skipped. Spaces around fields are dropped.

```sql
CREATE TABLE STOCK (ID INT AUTO,NAME CHAR(10),QTY INT,PRICE REAL);
```

Save as STOCK.CSV:

```csv
ID,NAME,QTY,PRICE
,APPLE,5,1.50
,"BIG, RED",-7,-3.25
,"SAY ""HI""",,200
10,,32767,
,"",-32768,0.5
```

Execute `.IMPORT STOCK.CSV STOCK`. Expected IDs: 1, 2, 3, 10, 11. Empty fields are NULL (or generated AUTO); quoted empty CHAR is an empty string. Embedded quotes are doubled. INT must be within signed range; REAL must parse completely; CHAR is truncated to width.

Import makes two passes: first it validates every line without writing, then it rereads the file and appends records. Keep the input file unchanged between passes. Invalid field counts or types report the line and, for type errors, the column; nothing is imported on validation failure. This is not a guarantee against write-phase disk failures. Successful import reports `n ROWS IMPORTED`.

<a id="chapter-23"></a>

## 23. Exporting Data

```sql
SELECT NAME,QTY,PRICE FROM STOCK INTO OUTFILE('STOCK.TXT',TEXT);
SELECT * FROM STOCK INTO OUTFILE('STOCK.CSV',CSV);
```

The filename is uppercased, no extension added, and written on `.DRIVE`. Both formats include headings and CR LF endings. TEXT pads columns to the widest entry, separates them by `|`, leaves the final column unpadded, and writes NULL as NULL. CSV quotes CHAR values, doubles embedded quotes and writes NULL as an empty field.

```sql
SELECT NAME,QTY,PRICE,QTY*PRICE AS VALUE
FROM STOCK WHERE QTY>0 ORDER BY VALUE DESC
INTO OUTFILE('VALUE.CSV',CSV);
```

CSV can be reimported into a compatible table, subject to line and field limits. It does not preserve declared widths, types, AUTO attributes, historical counters or deleted rows. Use physical backups for complete table state.

<a id="chapter-24"></a>

## 24. Database Storage and Maintenance

![Physical table files](images/storage.png)

*Physical table files.*

Every table has a .SCH schema and .DAT data file. The schema has a 12-byte header and 16 bytes per column (maximum 252 bytes). Data consists of fixed-length rows with status, NULL bitmap and fields. File size is physical record count times stride, excluding filesystem overhead.

| Temporary file | Purpose |
|---|---|
| SQLTEMP.TMP | Primary SELECT result / VACUUM copy |
| SQLTMP2.TMP | Sort merge partner |
| SQLTMP3.TMP | Grouped results |
| SQLTMP4.TMP | Grouped sort merge partner |

Temporary files are rewritten as needed and remain on `.TEMP` after operations. Both devices default to D1:. A 33-byte row table with 1000 records occupies 33000 bytes. If 400 are deleted, VACUUM reduces it to 19800 bytes, reclaiming 13200 bytes.

Back up both .SCH and .DAT together while not being modified. Restore both under their original names and verify `.SCHEMA` and COUNT(*). Do not mix schema and data from different backups. Back up before VACUUM, large updates and destructive scripts. See [FILEFORMAT.TXT](../FILEFORMAT.TXT) for the binary specification.

<a id="chapter-25"></a>

## 25. Networking with FujiNet

![Network architecture](images/network.png)

*Network architecture.*

Install the N: handler and enter `.NET` locally. AntiqSQL listens on TCP port 6502; one active client is permitted at a time.

![Figure 25-1. Server waiting for a client.](images/network-listen.png)

*Figure 25-1. Server waiting for a client.*

Connect using a TCP client, for example `nc 192.168.1.50 6502` (replace the address). Wait for the SQL> ready marker, send a command, then read until the next ready marker. SELECT output is CSV; status and error messages may also appear. TCP reads do not necessarily correspond to complete lines.

### Column type descriptors

A network SELECT that returns a table emits a column type descriptor immediately before its CSV headings. For example:

```text
*T1,2,3-10,1
ID,PRICE,NAME,QTY
1,19.95,"JOYSTICK",12
--- 1 rows returned ---
SQL>
```

The comma-separated entries after `*T` correspond to the displayed columns in order: `1` = INT, `2` = REAL, `3-n` = CHAR(n), where n is the declared or inferred character width, not the stored byte count or current value length. INT and REAL have no size suffix. The descriptor is emitted even for a successful empty result; calculated columns and aggregates use their projected types, and hidden grouping keys are excluded. The CSV headings, data and status lines are otherwise unchanged. The descriptor is not emitted on the local screen, into an explicit INTO OUTFILE, or for SELECT results materialized into a table. A script may return multiple result tables before the next ready marker.

CSV NULL is an unquoted empty field; an empty CHAR value is quoted (`""`). Clients that need to distinguish these must retain CSV quoting information. See [the network example](../AntiqSQL-Examples/README.md#9-the-atari-as-a-database-server) for a metadata-aware client.

Commands are terminated by LF or ATASCII EOL; CR is ignored, so CR LF works. Each command is one protocol line, at most 254 characters. Bytes beyond 254 are discarded until the line terminator; the truncated command may still execute. Validate length before sending. Output uses CR LF. `.BYE` disconnects the client and resumes listening. Remote `.QUIT` outside a script also disconnects; inside a script it stops only the script. Remote `.LOAD` executes a file on the Atari, and `.PAUSE` is bypassed while the client is connected; `.NET` toggles network mode off. ESC locally stops network mode while waiting or polling.

![Figure 25-2. Remote script command, disconnect and resumed listening.](images/network-session.png)

*Figure 25-2. Remote script command, disconnect and resumed listening.*

The listener uses `N:TCP://:6502/` and IOCB #7. The 128-byte receive buffer is not the command-length limit. The server is sequential and has no authentication or encrypted transport; use only on a trusted isolated network.

Example synchronous Python client (illustrative, not tested against a running server):

```python
import socket
with socket.create_connection(('192.168.1.50',6502), timeout=120) as s:
    with s.makefile('rb') as reader:
        def response():
            for line in reader:
                if line.rstrip(b'\r\n') == b'SQL>':
                    return
                print(line.decode('ascii',errors='replace').rstrip())
            raise ConnectionError('Disconnected')
        response()
        command = b'SELECT ID,NAME FROM FAMILY;'
        assert len(command) <= 254
        s.sendall(command + b'\r\n')
        response()
        s.sendall(b'.BYE\r\n')
```

This raw-response example prints the descriptor without interpreting it. It is not a complete database driver or ATASCII decoder; the companion examples client supports typed results.

<a id="chapter-26"></a>

## 26. Performance Considerations

All queries scan source records; there are no indexes. Narrow stored rows improve storage and join batch capacity. Narrow projections and selective WHERE clauses reduce intermediate results, not necessarily source scanning. Use INT where its range suffices. A 15-byte row uses 15000 bytes per 1000 records; a 105-byte row uses 105000 bytes.

Join buffers are 4096 and 2560 bytes; approximate whole-row capacity is floor(buffer/stride). A 32-byte row permits 128 and 80 records respectively. Cross joins multiply row counts: 100 by 100 yields 10000 pairs, not a guarantee of supported maximum result size.

Use a RAMdisk for temporary storage if available, but check capacity. A 10000-row result with 20-byte projected stride needs roughly 200000 bytes; sorting may require another comparable file. Each new sorted batch is merged with all previously sorted records, so wide projections and many batches increase cumulative disk I/O. LIMIT is applied to the completed result and does not generally avoid this work. VACUUM heavily deleted tables. Materialize frequently reused results, remembering they are snapshots. Compare performance under identical emulator speed and storage settings.

<a id="chapter-27"></a>

## 27. Working Around SQL Limitations

![Staged three-table join](images/materialize.png)

*Staged three-table join.*

AntiqSQL does not implement subqueries, HAVING, three-table joins, indexes, ALTER TABLE or persistent views. Use intermediate tables for staged operations.

### Three-table join (script)
```sql
DROP TABLE IF EXISTS WORK;
CREATE TABLE WORK AS SELECT O.ID AS ORDERID,O.PRODID,C.NAME AS CUSTOMER
FROM ORDERS O JOIN CUSTOMRS C ON O.CUSTID=C.ID;
SELECT W.ORDERID,W.CUSTOMER,P.NAME AS PRODUCT
FROM WORK W JOIN PRODUCTS P ON W.PRODID=P.ID;
DROP TABLE WORK;
```

### Scalar subquery replacement
```sql
CREATE TABLE AVGAGE AS SELECT AVG(AGE) AS MEAN FROM MEMBERS;
SELECT M.FNAME,M.AGE FROM MEMBERS M CROSS JOIN AVGAGE A WHERE M.AGE>A.MEAN;
DROP TABLE AVGAGE;
```

### HAVING replacement
```sql
CREATE TABLE FAMSIZE AS SELECT FAMID,COUNT(*) AS N FROM MEMBERS GROUP BY FAMID;
SELECT * FROM FAMSIZE WHERE N>4;
DROP TABLE FAMSIZE;
```

### NOT EXISTS replacement
```sql
SELECT F.NAME FROM FAMILY F LEFT JOIN MEMBERS M ON F.ID=M.FAMID WHERE M.FAMID IS NULL;
```

### Pivot tables

Use conditional aggregation to turn known categories into columns:

```sql
SELECT PRODUCT,SUM(IF(YR=2025,AMOUNT,0)) AS Y25,SUM(IF(YR=2026,AMOUNT,0)) AS Y26 FROM SALES GROUP BY PRODUCT;
```

For unknown categories, first select DISTINCT category values and construct the query in a client. See [the pivot tutorial](../AntiqSQL-Examples/README.md#10-pivot-tables-and-conditional-aggregation).

### Schema change
```sql
CREATE TABLE NEWITEMS (ID INT AUTO,NAME CHAR(20),PRICE REAL,QTY INT);
INSERT INTO NEWITEMS SELECT ID,NAME,PRICE FROM ITEMS;
UPDATE NEWITEMS SET QTY=0;
```

Verify before dropping the original. Historical AUTO values may not be preserved. For view-like behavior, create a refresh script that drops and recreates a derived table. For an IN subquery, use a join against distinct materialized keys to avoid multiplying rows.

# Part IV - Examples and Demonstrations

<a id="chapter-28"></a>

## 28. The Television Family Database

Run `.LOAD CREATFAM.SQL` to create FAMILY and MEMBERS (existing tables of those names are dropped). FAMILY contains ID INT AUTO, NAME CHAR(20), TVSHOW CHAR(20). MEMBERS contains FAMID INT, FNAME CHAR(20), LNAME CHAR(20), ADULT CHAR(1), RELATION CHAR(8), AGE REAL. FAMILY.ID relates to MEMBERS.FAMID; this is not an enforced foreign key.

The supplied script creates 11 families and 50 members. The Teletubbies entry has no members. Two families share the name SMITH. The Simpsons family has six members, but only five have surname SIMPSON; SANTOS has surname L. HALPER.

```sql
SELECT COUNT(*) FROM FAMILY;
SELECT COUNT(*) FROM MEMBERS;
SELECT ID,NAME,TVSHOW FROM FAMILY WHERE NAME='SMITH';
SELECT FNAME,RELATION,AGE FROM MEMBERS WHERE FAMID=1;
SELECT FNAME,LNAME,AGE FROM MEMBERS WHERE LNAME='SIMPSON';
SELECT F.TVSHOW,M.FNAME,M.AGE FROM FAMILY F JOIN MEMBERS M ON F.ID=M.FAMID;
SELECT FNAME,RELATION FROM MEMBERS WHERE LNAME IS NULL;
SELECT FNAME,AGE FROM MEMBERS ORDER BY AGE DESC LIMIT 5;
SELECT F.TVSHOW,COUNT(M.FAMID) AS N FROM FAMILY F LEFT JOIN MEMBERS M ON F.ID=M.FAMID GROUP BY F.TVSHOW;
SELECT FAMID,AVG(AGE) AS AVGAGE FROM MEMBERS GROUP BY FAMID;
SELECT FNAME || ' ' || COALESCE(LNAME,'') AS FULLNAME FROM MEMBERS;
SELECT F.TVSHOW FROM FAMILY F LEFT JOIN MEMBERS M ON F.ID=M.FAMID WHERE M.FAMID IS NULL;
```

Expected counts are 11 and 50; the inner join returns 50 records; the final query returns TELETUBBIES. The six Simpsons ages sum to 99.4, averaging about 16.57. For a formatted report, use a script:

```sql
SELECT F.TVSHOW,M.FNAME,M.LNAME,M.AGE
FROM FAMILY F JOIN MEMBERS M ON F.ID=M.FAMID
ORDER BY F.TVSHOW,M.AGE DESC INTO OUTFILE('FAMILY.CSV',CSV);
```

Drop MEMBERS and FAMILY only when the demonstration data is no longer needed.

<a id="chapter-29"></a>

## 29. Creating and Dealing a Deck of Cards

![Dealing without replacement](images/deal.png)

*Dealing without replacement.*

Run `.LOAD CARDDEMO.SQL`. The script creates four suits and thirteen ranks, cross joins them into 52 cards, assigns random values, sorts and limits the result to five cards. A LEFT JOIN excludes the first hand from the second deal. Native Atari character codes are used for suits: hearts 0, clubs 16, diamonds 96, spades 123.

![Figure 29-1. Actual Atari output showing two non-overlapping random hands.](images/card-demo.png)

*Figure 29-1. Actual Atari output showing two non-overlapping random hands.*

The following is the supplied demonstration script, intended for .LOAD (one statement exceeds 117 characters). It drops its working tables, so do not run it against important tables with the same names.

```sql
-- Creates a deck of cards, and draws two random hands
-- Demos several SQL functions
DROP TABLE IF EXISTS SUIT;
CREATE TABLE suit (id INT AUTO, name CHAR(8), sym CHAR(1));
INSERT INTO suit VALUES (NULL, 'Hearts', 'H');  -- values can't be expressions
UPDATE suit SET sym = CHR(0) WHERE id = 1;
INSERT INTO suit SELECT NULL, 'Clubs',    CHR(16)  FROM suit WHERE id = 1;
INSERT INTO suit SELECT NULL, 'Diamonds', CHR(96)  FROM suit WHERE id = 1;
INSERT INTO suit SELECT NULL, 'Spades',   CHR(123) FROM suit WHERE id = 1;

DROP TABLE IF EXISTS RANK;
CREATE TABLE RANK (id INT AUTO, name CHAR(8), rank CHAR(2));
INSERT INTO RANK VALUES (NULL, 'Two',   '2');
INSERT INTO RANK VALUES (NULL, 'Three', '3');
INSERT INTO RANK VALUES (NULL, 'Four',  '4');
INSERT INTO RANK VALUES (NULL, 'Five',  '5');
INSERT INTO RANK VALUES (NULL, 'Six',   '6');
INSERT INTO RANK VALUES (NULL, 'Seven', '7');
INSERT INTO RANK VALUES (NULL, 'Eight', '8');
INSERT INTO RANK VALUES (NULL, 'Nine',  '9');
INSERT INTO RANK VALUES (NULL, 'Ten',   '10');
INSERT INTO RANK VALUES (NULL, 'Jack',  'J');
INSERT INTO RANK VALUES (NULL, 'Queen', 'Q');
INSERT INTO RANK VALUES (NULL, 'King',  'K');
INSERT INTO RANK VALUES (NULL, 'Ace',   'A');

DROP TABLE IF EXISTS DECK;
CREATE TABLE DECK AS SELECT  r.rank || s.sym AS card, r.name || ' of ' || s.name AS description FROM rank r CROSS JOIN suit s;

.PRINT A Random 5-card hand
DROP TABLE IF EXISTS hand1;
CREATE TABLE hand1 AS 
   SELECT card, description, RAND() AS r 
   FROM DECK 
   ORDER BY r 
   LIMIT 5;

DROP TABLE IF EXISTS hand2;
CREATE TABLE hand2 AS
   SELECT d.card, d.description, RAND() AS r
   FROM DECK d
   LEFT JOIN hand1 h ON d.card = h.card
   WHERE h.card IS NULL
   ORDER BY r
   LIMIT 5;

.PRINT === PLAYER 1 ===
SELECT card, description FROM hand1;
.PRINT === PLAYER 2 ===
SELECT card, description FROM hand2;

DROP TABLE HAND1;
DROP TABLE HAND2;
DROP TABLE DECK;
DROP TABLE SUIT;
DROP TABLE RANK;
```

The DESCRIPTION heading may be shortened when materialized because stored column names are limited to ten characters. The actual cards vary between runs.

<a id="chapter-30"></a>

## 30. The AntiqSQL Test Suite

The repository includes 25 TEST*.SQL scripts, HELP.SQL, CREATFAM.SQL and CARDDEMO.SQL. Tests can be run interactively and include expected results in comments. `Tools/Regression.pl` runs the deterministic subset over TCP and compares its output with the hand-verified `Tools/golden_tests.txt` reference; TESTFN, CARDDEMO and CREATFAM are excluded from automated comparison. Run on isolated storage because many scripts drop and recreate tables. The release ATR contains only a subset of the tests: atrfs writes single-density disks, so TESTWIDE.SQL, TESTWMAX.SQL and TESTIF.SQL are omitted to fit. All remain in the repository regression suite.

| Script | Coverage |
|---|---|
| `TESTAGG.SQL` | Aggregates without GROUP BY (self-contained, Atari Arcade High Scores) |
| `TESTCROS.SQL` | CROSS JOIN tests |
| `TESTDEL.SQL` | DELETE tests on a scratch table. |
| `TESTDIST.SQL` | SELECT DISTINCT tests (scratch tables DT, DT2). |
| `TESTEXPR.SQL` | Expressions in the SELECT list |
| `TESTEXTR.SQL` | External Merge Sort stress test |
| `TESTFN.SQL` | Function tests (scratch table FT). |
| `TESTIF.SQL` | Conditional expressions, aggregation and materialization. |
| `TESTGRP.SQL` | GROUP BY tests |
| `TESTIMP.SQL` | .IMPORT tests on scratch tables IMP / IMP2 |
| `TESTIS.SQL` | CREATE TABLE AS SELECT and INSERT SELECT |
| `TESTJOIN.SQL` | INNER / LEFT JOIN tests |
| `TESTLEFT.SQL` | LEFT JOIN tests |
| `TESTLIM.SQL` | LIMIT tests (scratch tables LT, LT2). |
| `TESTORD.SQL` | ORDER BY tests |
| `TESTRGHT.SQL` | RIGHT JOIN tests |
| `TESTRWHR.SQL` | REAL in WHERE |
| `TESTSCR.SQL` | Meta-commands inside a .LOAD script |
| `TESTSEL.SQL` | Tests various SELECT statements |
| `TESTSTR.SQL` | TRIM and INSTR, boundary cases, WHERE, UPDATE and combined functions |
| `TESTUPD.SQL` | UPDATE tests (single table) on a scratch table |
| `TESTUPJ.SQL` | UPDATE ... FROM ... ON tests on scratch tables ORD / PROD. |
| `TESTVAC.SQL` | .VACUUM test on a scratch table |
| `TESTWIDE.SQL` | Wide tables, column names and character fields |
| `TESTWMAX.SQL` | Exact table and projected row-width boundaries |

TESTIMP uses the supplied CSV fixtures (IMPOK, IMPATA, IMPFEW, IMPMANY, IMPTYPE, IMPRANGE). It also exports XIMPOUT.CSV and imports IMPOUT.CSV; make those names agree before running the round trip. The original scripts are unchanged. The author marks tests as verified; this manual was not independently tested in Altirra.

<a id="appendix-a"></a>

## Appendix A — System Limits

| Resource | Limit |
|---|---|
| Interactive logical line | 117 characters |
| Script/network statement | 254 characters; excess discarded |
| Tokens / bytecode / stack | 62 / 128 bytes / 8 slots |
| Tables per join | 2 |
| Stored columns / stride | 15 / 255 bytes |
| Projected stride | Keep within 255 bytes, including row-number prefix and NULL bitmap |
| COALESCE arguments | 1–8 |
| Table / stored column name | 8 / 10 characters |
| INT | -32768..32767 |
| Physical row counter | 16 bits (not a verified safe maximum) |
| Projection / join buffers | 1024 / 4096 and 2560 bytes |
| CSV input line | 255 characters |
| Network | One client, TCP 6502 |
| Default devices | D1: for both |

No indexes, nested queries, HAVING, full outer join, ALTER TABLE, views, transactions, triggers or foreign-key enforcement. See Chapters 7 and 27.

<a id="appendix-b"></a>

## Appendix B — SQL Quick Reference

The following reference is adapted from HELP.SQL for AntiqSQL v1.0. It includes the interactive and script/network input limits and network commands. It is documentation, not a replacement for the distributed HELP.SQL file.

```text
.PRINT =======================================
.PRINT     ANTIQSQL v1.0 - QUICK REFERENCE
.PRINT =======================================
.PRINT
.PRINT SHELL META-COMMANDS (No ';'):
.PRINT  .SCHEMA [tbl]  List tables or cols
.PRINT  .LOAD file     Run SQL script file
.PRINT  .IMPORT f tbl  Append CSV to tbl
.PRINT  .VACUUM tbl    Reclaim deleted rows
.PRINT  .DRIVE [dev]   Data drive (D1:/H1:)
.PRINT  .TEMP [dev]    Sort drive (D8: RAM)
.PRINT  .PAGE          Toggle screen paging
.PRINT  .PRINT text    Print text line
.PRINT  .PAUSE         Wait locally only
.PRINT  .EXPECTERR     Next stmt must fail
.PRINT  .NET           Toggle network mode
.PRINT  .BYE           Disconnect client
.PRINT  .QUIT          Stop script / to DOS
.PRINT
.PAUSE
.PRINT DATA TYPES & LIMITS:
.PRINT  INT       16-bit (-32768..32767)
.PRINT  INT AUTO  Auto-increment key
.PRINT  REAL      Atari 6-byte BCD float
.PRINT  CHAR(n)   String up to n; row limit
.PRINT  Limits:   15 cols/tbl, 255B/row,
.PRINT            117 chars at SQL>
.PRINT            254 chars script/network
.PRINT            62 tokens per statement
.PRINT
.PRINT TABLE DEFINITION (DDL):
.PRINT  CREATE TABLE [IF NOT EXISTS] t (
.PRINT    id INT AUTO, name CHAR(12),
.PRINT    score REAL);
.PRINT  CREATE TABLE t AS SELECT ...;
.PRINT  DROP TABLE [IF EXISTS] t;
.PRINT
.PAUSE
.PRINT DATA MANIPULATION (DML):
.PRINT  INSERT INTO t VALUES (NULL,'A',1.5);
.PRINT  INSERT INTO t (name) VALUES ('B');
.PRINT  INSERT INTO t SELECT ...;
.PRINT    (LAST_ID() or LAST_ID(tbl) in
.PRINT     VALUES gets last AUTO key)
.PRINT  UPDATE t SET x=x+1 WHERE id=1;
.PRINT  UPDATE t1 SET a=t2.b FROM t2 ON k=k;
.PRINT  DELETE FROM t WHERE id=1;
.PRINT
.PAUSE
.PRINT QUERIES (SELECT):
.PRINT  SELECT [DISTINCT] cols|* FROM t1
.PRINT   [INNER|LEFT|RIGHT|CROSS JOIN t2
.PRINT    ON t1.k = t2.k]
.PRINT   [WHERE cond] [GROUP BY col]
.PRINT   [ORDER BY col [ASC|DESC]] [LIMIT n]
.PRINT   [INTO OUTFILE('f', TEXT|CSV)];
.PRINT
.PRINT  Note: ORDER BY keys must be in
.PRINT  SELECT list (name, alias, or #).
.PRINT  Press ESC anytime to stop output.
.PRINT
.PAUSE
.PRINT OPERATORS & FUNCTIONS:
.PRINT  Math/Cmp: + - * / = <> != < > <= >=
.PRINT  Logic:    AND OR NOT IS [NOT] NULL
.PRINT  Text:     LIKE (% _ wildcards), ||
.PRINT  Aggs:     COUNT(*) COUNT SUM AVG
.PRINT            MIN MAX
.PRINT  COALESCE  1-8 arguments
.PRINT  Scalar:   COALESCE LEN UPPER
.PRINT            LOWER SUBSTR ABS ROUND
.PRINT            CHR ASC RAND()
.PRINT            IF(cond,a,b)
.PRINT            TRIM(mode,c,s)
.PRINT            INSTR(s,f[,start])
.PRINT
.PRINT =======================================
.PRINT  End of Help - Type SQL or .QUIT
.PRINT =======================================
```

<a id="appendix-c"></a>

## Appendix C — Troubleshooting

| Symptom | Action |
|---|---|
| Startup fails | Disable BASIC; verify DOS and executable |
| DOS FILE LIMIT warning | POKE 1801,6 with BASIC, write DOS files, reboot |
| Input too long | Use aliases or split the operation; .LOAD and network allow 254 characters but discard excess |
| Script stops unexpectedly | Check errors, nested .LOAD, delimiters and statement length |
| Last script command missing | End SQL with a semicolon and meta-commands with LF or ATASCII EOL |
| Wide query fails | Reduce projected field widths or select fewer columns |
| TABLE NOT FOUND | Check .DRIVE and both table files |
| TABLE EXISTS | Use IF NOT EXISTS or deliberately drop old table |
| COLUMN NOT FOUND | Check schema, qualification and projected ORDER BY keys |
| NOT A GROUP KEY | Group ordinary selected columns |
| DUPLICATE COLUMN | Give unique aliases to materialized columns |
| Unexpected numeric results | Check INT range and integer division |
| CSV import fails | Check line, field count, type and quoting |
| Disk full / slow queries | Check .TEMP, reduce projection, consider RAMdisk |
| Deleted rows occupy space | .VACUUM table |
| Network cannot connect | Check N: handler, address, port 6502 and active client |
| Network response stalls | Send LF and read until complete SQL> marker |

Back up important data before attempting repairs.

<a id="appendix-d"></a>

## Appendix D — Glossary

| Term | Meaning |
|---|---|
| Aggregate | Summary over multiple rows |
| Alias | Alternative table or column name |
| ANTIC | Atari graphics processor |
| ATASCII | Atari character encoding |
| AUTO | Automatically generated INT identifier |
| BCD | Binary-coded decimal |
| Bytecode | Compact compiled expression instructions |
| Cardinality | Number of rows |
| CIO / SIO | Central / Serial Input Output |
| CSV | Comma-separated values |
| DDL / DML | Data definition / manipulation language |
| External sort | Sorting using secondary storage |
| FujiNet | Retrocomputer network/peripheral interface |
| IOCB | Input/output control block |
| Join | Combination of rows from tables |
| Materialization | Storing a query result as a table |
| NULL bitmap | Bits indicating missing fields |
| Projection | Selected or calculated result columns |
| Schema | Table definition |
| Stride | Fixed record size |
| Tokenizer / parser | Lexical and syntactic SQL processing |
| VACUUM | Physical removal of deleted rows |

## Documentation basis

Reference materials: [project README](../../README.md), [Technical Reference](../AntiqSQL-TechRef/README.md), assembler listing, [MEMMAP.TXT](../MEMMAP.TXT), [FILEFORMAT.TXT](../FILEFORMAT.TXT), SQL scripts and release screenshots. Examples are illustrative unless explicitly identified as supplied scripts or captured output. No independent emulator execution was performed.
