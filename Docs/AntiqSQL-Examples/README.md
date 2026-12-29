# AntiqSQL v1.0 — Examples and Applications

*Practical SQL tutorials for the Atari 8-bit computer*

Companion to [User's Manual](../AntiqSQL-Manual/README.md), [SQL Quick Reference](../QuickReference/README.md) and [Technical Reference](../AntiqSQL-TechRef/README.md).

## Before you begin

Use a fresh writable demonstration disk or isolated emulator directory. Both storage devices default to D1:. Copy the files from `examples/` to the selected data device; the directory is a distribution convenience, not an Atari DOS path. Configure DOS for at least six open files. Enter `.LOAD GAMES.SQL` to start the first example. Press RETURN when paging requests it. SQL examples are shown with semicolons; at the interactive prompt enter one logical line of at most 117 characters. Longer examples belong in scripts (254-character statement limit). Meta-commands use no semicolon. New setup scripts deliberately use CREATE without DROP or IF NOT EXISTS: if a table already exists, stop and choose fresh storage rather than appending duplicate data. Original family and card scripts are destructive to their named demonstration tables. Exports can replace existing files. No rollback is provided.

Expected results describe values, not exact Atari display spacing. The new scripts are statically checked against documented syntax and independently calculated expected values, not executed in AntiqSQL except where explicitly noted. The original demonstrations are supplied unchanged. The Python client is a sample, not a full database driver.

## Contents

| Level | Examples |
|---|---|
| Beginner | 1. Video game collection; 2. Arcade high scores |
| Intermediate | 3. Inventory management; 4. Television family database; 5. Weather data analysis; 6. Mathematical tables |
| Advanced | 7. Working with multiple related tables; 8. Creating and dealing playing cards; 9. The Atari as a database server; 10. Pivot tables and conditional aggregation |

## 1. Video game collection

*Beginner | [Download script](examples/GAMES.SQL)*

Build a catalog with one row per game. Ratings are illustrative, not historical facts. The AUTO identifier remains stable when a title is edited.

### Set up the data

```sql

CREATE TABLE EXGAMES (ID INT AUTO,TITLE CHAR(20),PUB CHAR(15),YR INT,RATING INT);
INSERT INTO EXGAMES VALUES (NULL,'STAR RAIDERS','ATARI',1979,9);
INSERT INTO EXGAMES VALUES (NULL,'PAC-MAN','ATARI',1982,7);
INSERT INTO EXGAMES VALUES (NULL,'JOUST','ATARI',1983,8);
INSERT INTO EXGAMES VALUES (NULL,'PITFALL','ACTIVISION',1982,9);
INSERT INTO EXGAMES VALUES (NULL,'RIVER RAID','ACTIVISION',1982,NULL);

```

### List the catalog

```sql

SELECT TITLE,YR FROM EXGAMES ORDER BY YR,TITLE;

```

Five rows: STAR RAIDERS, PAC-MAN, PITFALL, RIVER RAID, JOUST. The second sort key breaks ties.

### Find favorites

```sql

SELECT TITLE,RATING FROM EXGAMES WHERE RATING>=8 ORDER BY TITLE;

```

JOUST (8), PITFALL (9), STAR RAIDERS (9). NULL ratings do not qualify.

### Find a publisher

```sql

SELECT TITLE FROM EXGAMES WHERE PUB LIKE 'ACT%' ORDER BY TITLE;

```

PITFALL and RIVER RAID.

### Edit a rating

```sql

UPDATE EXGAMES SET RATING=8 WHERE TITLE='RIVER RAID';
SELECT COUNT(*) AS N FROM EXGAMES WHERE RATING IS NULL;

```

N = 0. UPDATE changes the matching record without changing its identifier.

### Try it yourself

Add a game using NULL for ID. List titles from 1982 and sort by rating descending. Delete a test entry, then compare `.SCHEMA EXGAMES` with COUNT(*).

---

## 2. Arcade high scores

*Beginner | [Download script](examples/HISCORE.SQL)*

Keep scores in a single table to practice grouping before introducing joins. Scores use INT and remain below 32768; use REAL for larger scores.

### Set up the data

```sql

CREATE TABLE EXSCORE (GAME CHAR(12),PLAYER CHAR(10),SCORE INT);
INSERT INTO EXSCORE VALUES ('JOUST','ANA',12000);
INSERT INTO EXSCORE VALUES ('JOUST','BOB',15000);
INSERT INTO EXSCORE VALUES ('JOUST','ANA',18000);
INSERT INTO EXSCORE VALUES ('PAC-MAN','BOB',9000);
INSERT INTO EXSCORE VALUES ('PAC-MAN','ANA',11000);

```

### Leaderboard

```sql

SELECT GAME,PLAYER,SCORE FROM EXSCORE ORDER BY SCORE DESC LIMIT 3;

```

JOUST ANA 18000; JOUST BOB 15000; JOUST ANA 12000.

### Best score by game

```sql

SELECT GAME,MAX(SCORE) AS BEST FROM EXSCORE GROUP BY GAME;

```

JOUST 18000; PAC-MAN 11000. MAX identifies the score, not automatically the player who achieved it.

### Personal bests

```sql

SELECT PLAYER,GAME,MAX(SCORE) AS BEST FROM EXSCORE GROUP BY PLAYER,GAME;

```

ANA/JOUST 18000, ANA/PAC-MAN 11000, BOB/JOUST 15000, BOB/PAC-MAN 9000.

### Try it yourself

Add another score and calculate AVG(SCORE) by game. Compare the number of attempts with the number of distinct players using a separate DISTINCT query.

---

## 3. Inventory management

*Intermediate | [Download script](examples/STOCK.SQL)*

Store quantity, acquisition cost and selling price separately. All monetary calculations here are illustrative; REAL uses Atari decimal floating point.

### Set up the data

```sql

CREATE TABLE EXSTOCK (ID INT AUTO,NAME CHAR(20),QTY INT,COST REAL,PRICE REAL);
INSERT INTO EXSTOCK VALUES (NULL,'JOYSTICK',12,8.50,19.95);
INSERT INTO EXSTOCK VALUES (NULL,'PADDLES',4,6.25,14.95);
INSERT INTO EXSTOCK VALUES (NULL,'DISK DRIVE',2,45.00,99.95);
INSERT INTO EXSTOCK VALUES (NULL,'POWER SUPPLY',0,12.00,24.95);
INSERT INTO EXSTOCK VALUES (NULL,'CARTRIDGE',25,3.50,9.95);

```

### Reorder report

```sql

SELECT NAME,QTY FROM EXSTOCK WHERE QTY<5 ORDER BY QTY;

```

POWER SUPPLY 0, DISK DRIVE 2, PADDLES 4.

### Value each product

```sql

SELECT NAME,QTY*COST AS VALUE FROM EXSTOCK ORDER BY VALUE DESC;

```

JOYSTICK 102, DISK DRIVE 90, CARTRIDGE 87.5, PADDLES 25, POWER SUPPLY 0.

### Financial summary

```sql

SELECT SUM(QTY*COST) AS COST,SUM(QTY*PRICE) AS RETAIL FROM EXSTOCK;
SELECT SUM(QTY) AS UNITS FROM EXSTOCK;

```

Cost 304.50, potential retail 747.85, difference 443.35, 43 units. These are pre-update totals; displayed decimal formatting may vary.

### Record movements

```sql

UPDATE EXSTOCK SET QTY=QTY-2 WHERE NAME='JOYSTICK' AND QTY>=2;
UPDATE EXSTOCK SET QTY=QTY+10 WHERE NAME='POWER SUPPLY';
SELECT NAME,QTY FROM EXSTOCK ORDER BY NAME;

```

JOYSTICK now 10; POWER SUPPLY now 10. The other quantities remain unchanged.

### Export a report

```sql

SELECT NAME,QTY,COST,PRICE FROM EXSTOCK INTO OUTFILE('EXSTOCK.CSV',CSV);

```

Creates EXSTOCK.CSV on the data device with headings and the updated inventory. Use scratch storage; an existing output file may be replaced.

### Try it yourself

Calculate QTY*(PRICE-COST) per product. Export only items below the reorder threshold.

---

## 4. Television family database

*Intermediate | [Download script](examples/FAMQUERY.SQL)*

First run `.LOAD CREATFAM.SQL` on a disposable disk. The supplied original creates FAMILY and MEMBERS, linking MEMBERS.FAMID to FAMILY.ID. It contains 11 family rows and 50 member rows, including a family without members. [Original setup](examples/CREATFAM.SQL).

### Set up the data

Run the original setup script first, then run FAMQUERY.SQL.

### Find the Simpsons

```sql

SELECT FNAME,LNAME,AGE FROM MEMBERS WHERE LNAME='SIMPSON';

```

Five rows: HOMER 39, MARGE 36.5, BART 10, LISA 8.2, MAGGIE 1.2. Filtering by surname is different from filtering by family ID.

### Count all members

```sql

SELECT COUNT(*) AS N FROM MEMBERS;

```

50.

### Join family and member

```sql

SELECT F.NAME,M.FNAME FROM FAMILY F JOIN MEMBERS M ON F.ID=M.FAMID;

```

50 matching pairs. The family name comes from FAMILY; the first name comes from MEMBERS.

### Include empty families

```sql

SELECT F.NAME,COUNT(M.FAMID) AS N FROM FAMILY F LEFT JOIN MEMBERS M ON F.ID=M.FAMID GROUP BY F.NAME;

```

11 groups, including NO FAMILY with count 0. COUNT(*) would count the unmatched placeholder row.

### Handle missing names

```sql

SELECT FNAME,COALESCE(LNAME,'UNKNOWN') AS SURNAME FROM MEMBERS WHERE LNAME IS NULL;

```

Every returned member has a missing surname; the output substitutes UNKNOWN without changing stored data.

### Try it yourself

Compare COUNT(*) and COUNT(M.FAMID) for the empty family. Compute average age by FAMID; remember that the fictional data includes pets and unusual ages.

---

## 5. Weather data analysis

*Intermediate | [Download script](examples/WEATHER.SQL)*

Copy [WEATHER.CSV](examples/WEATHER.CSV) to the data device before running. This synthetic fixture contains six daily observations, temperatures in Celsius and rainfall in millimeters. The final temperature is missing, not zero.

### Set up the data

```sql

CREATE TABLE EXWEATH (MON CHAR(3),DAY INT,TEMP REAL,RAIN REAL);
.IMPORT WEATHER.CSV EXWEATH

```

### Monthly summary

```sql

SELECT MON,AVG(TEMP) AS MEAN,SUM(RAIN) AS RAINMM FROM EXWEATH GROUP BY MON ORDER BY MON;

```

FEB: mean 11, rainfall 4; JAN: mean 6, rainfall 4. Alphabetical month ordering is not calendar ordering.

### Temperature extremes

```sql

SELECT MIN(TEMP) AS LOW,MAX(TEMP) AS HIGH FROM EXWEATH;

```

LOW 4, HIGH 12.

### Check completeness

```sql

SELECT COUNT(*) AS DAYS,COUNT(TEMP) AS READINGS FROM EXWEATH;

```

6 days, 5 temperature readings.

### Export summary

```sql

SELECT MON,AVG(TEMP) AS MEAN FROM EXWEATH GROUP BY MON INTO OUTFILE('EXMONTH.CSV',CSV);

```

Writes two monthly averages to EXMONTH.CSV.

### Try it yourself

Add a numeric month field in a new table for chronological ordering. Try importing a malformed copy into a disposable table and verify that validation rejects it before insertion.

---

## 6. Mathematical tables

*Intermediate | [Download script](examples/MATHDEMO.SQL)*

Use two small number tables to generate a Cartesian product without loops in the SQL script. Separate source tables avoid relying on self-join behavior.

### Set up the data

```sql

CREATE TABLE EXNUMA (N INT);
CREATE TABLE EXNUMB (N INT);
INSERT INTO EXNUMA VALUES (1);
INSERT INTO EXNUMA VALUES (2);
INSERT INTO EXNUMA VALUES (3);
INSERT INTO EXNUMA VALUES (4);
INSERT INTO EXNUMA VALUES (5);
INSERT INTO EXNUMB VALUES (1);
INSERT INTO EXNUMB VALUES (2);
INSERT INTO EXNUMB VALUES (3);
INSERT INTO EXNUMB VALUES (4);
INSERT INTO EXNUMB VALUES (5);

```

### Generate products

```sql

SELECT A.N AS X,B.N AS Y,A.N*B.N AS PRODUCT FROM EXNUMA A CROSS JOIN EXNUMB B ORDER BY X,Y;

```

25 rows, beginning (1,1,1), (1,2,2) and ending (5,5,25). The result is a list, not a pivoted matrix.

### Count combinations

```sql

SELECT COUNT(*) AS N FROM EXNUMA A CROSS JOIN EXNUMB B;

```

25 combinations.

### Sum all products

```sql

SELECT SUM(A.N*B.N) AS TOTAL FROM EXNUMA A CROSS JOIN EXNUMB B;

```

225, since (1+2+3+4+5) squared is 225.

### Try it yourself

Filter to A.N=B.N to generate squares. Add 6 to both tables to model two six-sided dice; group the sums using an intermediate table.

---

### Clean and search imported strings

TRIM and INSTR are useful when imported text contains padding or delimiters. The following independent example uses a scratch table (choose unused storage):

```sql
CREATE TABLE EXSTR (S CHAR(24));
INSERT INTO EXSTR VALUES ('  SMITH:JOHN:42  ');
SELECT TRIM(3,' ',S) AS CLEAN FROM EXSTR;
SELECT INSTR(S,':') AS FIRST,INSTR(S,':',INSTR(S,':')+1) AS SECOND FROM EXSTR;
SELECT SUBSTR(S,INSTR(S,':')+1,4) AS NAME FROM EXSTR;
DROP TABLE EXSTR;
```

Expected values: `SMITH:JOHN:42`, positions 8 and 13 (relative to the original padded string), and `JOHN`. TRIM mode 3 removes both leading and trailing spaces. INSTR returns zero if no match exists; check that result before using it as a substring boundary in general-purpose queries. See `TESTSTR.SQL` in the repository's Tests directory for more cases.

---

## 7. Working with multiple related tables

*Advanced | [Download script](examples/MULTJOIN.SQL)*

Model customers, products and purchases. AntiqSQL supports two source tables per query, so materialize a narrow intermediate table to join the third. IDs are explicit for reproducibility.

### Set up the data

```sql

CREATE TABLE EXCUST (ID INT,NAME CHAR(12));
CREATE TABLE EXPROD (ID INT,NAME CHAR(12),PRICE REAL);
CREATE TABLE EXBUY (CID INT,PID INT,QTY INT);
INSERT INTO EXCUST VALUES (1,'ANA');
INSERT INTO EXCUST VALUES (2,'BOB');
INSERT INTO EXPROD VALUES (1,'JOYSTICK',20.0);
INSERT INTO EXPROD VALUES (2,'CABLE',5.0);
INSERT INTO EXBUY VALUES (1,1,2);
INSERT INTO EXBUY VALUES (1,2,3);
INSERT INTO EXBUY VALUES (2,2,4);

```

### Materialize purchase details

```sql

CREATE TABLE EXDETAIL AS SELECT B.CID,P.NAME AS ITEM,B.QTY*P.PRICE AS TOTAL FROM EXBUY B JOIN EXPROD P ON B.PID=P.ID;

```

Three rows: customer 1 JOYSTICK 40, customer 1 CABLE 15, customer 2 CABLE 20. The statement is intended for a script if it exceeds the interactive limit.

### Join the customer table

```sql

SELECT C.NAME,D.ITEM,D.TOTAL FROM EXCUST C JOIN EXDETAIL D ON C.ID=D.CID ORDER BY C.NAME,D.ITEM;

```

ANA CABLE 15, ANA JOYSTICK 40, BOB CABLE 20.

### Summarize spending

```sql

SELECT C.NAME,SUM(D.TOTAL) AS SPENT FROM EXCUST C JOIN EXDETAIL D ON C.ID=D.CID GROUP BY C.NAME;

```

ANA 55, BOB 20.

### Try it yourself

Add a customer with no purchases and use LEFT JOIN. Rebuild EXDETAIL after changing prices: it is a persistent snapshot, not a view.

---

## 8. Creating and dealing playing cards

*Advanced | [Original CARDDEMO.SQL](examples/CARDDEMO.SQL)*

Run `.LOAD CARDDEMO.SQL` on a disposable disk. The original script is preserved byte-for-byte and drops/recreates SUIT, RANK, DECK, HAND1 and HAND2, then removes them at the end. Do not use it where those names contain valuable data.

### Construct the deck

Four suit rows and thirteen rank rows produce 52 cards through CROSS JOIN. CHR constructs the native Atari suit glyphs (0, 16, 96 and 123). INSERT VALUES accepts literals, so the original uses UPDATE and INSERT SELECT for calculated glyphs.

```sql
CREATE TABLE DECK AS SELECT r.rank || s.sym AS card,
 r.name || ' of ' || s.name AS description FROM rank r CROSS JOIN suit s;
```

This excerpt is for script use. The materialized description heading is limited to ten characters.

### Deal two hands

```sql
CREATE TABLE hand1 AS SELECT card,description,RAND() AS r FROM DECK ORDER BY r LIMIT 5;
CREATE TABLE hand2 AS SELECT d.card,d.description,RAND() AS r
 FROM DECK d LEFT JOIN hand1 h ON d.card=h.card
 WHERE h.card IS NULL ORDER BY r LIMIT 5;
```

The first sort assigns random keys and retains five cards. The second query excludes cards in HAND1 before sorting the remaining 47 candidates. Both hands contain five cards and share none. Exact cards vary; this is a demonstration, not a claim of cryptographic or statistically verified randomness.

### Try it yourself

Work on a copy of the original script and insert these checks before its final DROP statements:

```sql
SELECT COUNT(*) AS N FROM DECK;
SELECT COUNT(*) AS N FROM HAND1;
SELECT COUNT(*) AS N FROM HAND2;
SELECT COUNT(*) AS N FROM HAND1 A JOIN HAND2 B ON A.CARD=B.CARD;
```

Expected counts: 52, 5, 5, 0. To inspect the intermediate tables interactively, remove the final cleanup commands from your copy only.


---

## 9. The Atari as a database server

*Advanced | [Python client](../../Clients/client.py)*

Install the FujiNet N: handler, start AntiqSQL and load GAMES.SQL locally on scratch storage. At the Atari prompt enter `.NET`. The server listens on TCP port 6502 and supports one active client. Use a trusted isolated network: there is no authentication or encryption.

On a modern computer with Python 3, run from the repository root:

```sh
python Clients/client.py 192.168.1.50 "SELECT TITLE,YR FROM EXGAMES ORDER BY YR,TITLE;"
```

Replace the address with the Atari address. The client waits for a complete SQL> line, sends one LF-terminated command and reads lines until the next ready marker. By default it prints raw response lines, including the *T descriptor, CSV and status messages, then sends .BYE. It does not assume that one socket read equals one line.

The expected result is the five catalog titles from Example 1. Output uses CSV rather than Atari screen alignment. For interactive use omit the SQL argument; type one command per prompt and enter .BYE to leave. The client accepts ASCII commands up to 254 bytes and uses a configurable socket timeout. In raw mode it does not parse arbitrary response lines as CSV because errors and status messages share the stream. A literal output line identical to the ready marker is inherently ambiguous in this protocol.

### Typed results

```sh
python Clients/client.py 192.168.1.50 --typed "SELECT TITLE,YR FROM EXGAMES ORDER BY YR,TITLE;"
```

The wire response begins with `*T3-20,1`, followed by `TITLE,YR`, five CSV rows, the row-count status and `SQL>`. The client uses the descriptor to construct column tuples `(name, type_code, width)` and typed rows. INT becomes Python int, REAL becomes Decimal, CHAR remains a string, and unquoted empty fields become None. Quoted empty strings remain empty strings. The width is None for numeric columns.

For example, the first row becomes `('STAR RAIDERS', 1979)` and the column metadata is `[('TITLE', 3, 20), ('YR', 1, None)]`. Multiple tables returned by a script are collected separately. Typed mode is intended for ordinary table responses with the standard row-count footer; raw mode is preferable for arbitrary script output or unusual ATASCII data. The client is not a complete ATASCII decoder and buffers typed rows in memory.

### Try it yourself

Run `SELECT COUNT(*) AS N FROM EXGAMES;` remotely (expected 5). Disconnect and reconnect. Try an invalid column name and then a valid query to observe statement-level recovery. A remote .LOAD executes a file on the Atari, not on the Python computer. Local ESC stops the listener while polling. Do not send a second command until the first response completes.



---

## 10. Pivot tables and conditional aggregation

*Advanced | [Download script](examples/PIVOT.SQL)*

A pivot turns category values into result columns. AntiqSQL has no native PIVOT or CASE WHEN syntax. Use IF inside aggregate functions for a direct pivot. Alternatively, materialize comparisons as integer flags (1 for true, 0 for false), then aggregate those flags or multiply them by numeric values. Arithmetic directly following a parenthesized comparison is not supported by the parser.

Run `.LOAD PIVOT.SQL` on scratch storage. The script creates PIVTEST, PIVFLAGS, PIVCHAR and PIVSTAT; these names must be unused. It leaves the tables available for inspection.

### Numeric categories

Create six sales records:

```sql
CREATE TABLE PIVTEST (PRODUCT CHAR(10),YR INT,AMOUNT INT);
INSERT INTO PIVTEST VALUES ('JOYSTICK',2025,100);
INSERT INTO PIVTEST VALUES ('JOYSTICK',2026,150);
INSERT INTO PIVTEST VALUES ('PADDLES',2025,75);
INSERT INTO PIVTEST VALUES ('PADDLES',2026,90);
INSERT INTO PIVTEST VALUES ('CARTRIDGE',2025,200);
INSERT INTO PIVTEST VALUES ('CARTRIDGE',2026,250);
```

The preferred approach is a single query using IF:

```sql
SELECT PRODUCT,SUM(IF(YR=2025,AMOUNT,0)) AS Y2025,SUM(IF(YR=2026,AMOUNT,0)) AS Y2026 FROM PIVTEST GROUP BY PRODUCT;
```

Alternatively, materialize the year flags, then aggregate by product:

```sql
CREATE TABLE PIVFLAGS AS SELECT PRODUCT,AMOUNT,(YR=2025) AS F25,(YR=2026) AS F26 FROM PIVTEST;
SELECT * FROM PIVFLAGS;
SELECT PRODUCT,SUM(F25*AMOUNT) AS Y2025,SUM(F26*AMOUNT) AS Y2026 FROM PIVFLAGS GROUP BY PRODUCT;
```

| PRODUCT | Y2025 | Y2026 |
|---|---:|---:|
| CARTRIDGE | 200 | 250 |
| JOYSTICK | 100 | 150 |
| PADDLES | 75 | 90 |

### Character categories

Create six orders with three possible statuses:

```sql
CREATE TABLE PIVCHAR (CUST CHAR(10),STATUS CHAR(10),AMOUNT REAL);
INSERT INTO PIVCHAR VALUES ('SMITH','OPEN',100.50);
INSERT INTO PIVCHAR VALUES ('SMITH','SHIPPED',200.25);
INSERT INTO PIVCHAR VALUES ('SMITH','OPEN',50.00);
INSERT INTO PIVCHAR VALUES ('JONES','SHIPPED',75.00);
INSERT INTO PIVCHAR VALUES ('JONES','CANCELLED',90.00);
INSERT INTO PIVCHAR VALUES ('BROWN','OPEN',125.00);
```

Use IF directly to count orders, total their values and calculate the percentage shipped. The first two queries require a script or network connection.

```sql
SELECT CUST,SUM(IF(STATUS='OPEN',1,0)) AS OPEN,SUM(IF(STATUS='SHIPPED',1,0)) AS SHIPPED,SUM(IF(STATUS='CANCELLED',1,0)) AS CANCELLED FROM PIVCHAR GROUP BY CUST;
SELECT CUST,SUM(IF(STATUS='OPEN',AMOUNT,0)) AS OPEN,SUM(IF(STATUS='SHIPPED',AMOUNT,0)) AS SHIPPED,SUM(IF(STATUS='CANCELLED',AMOUNT,0)) AS CANCELLED FROM PIVCHAR GROUP BY CUST;
SELECT CUST,COUNT(*) AS ORDERS,AVG(IF(STATUS='SHIPPED',100,0)) AS PCTSHIP FROM PIVCHAR GROUP BY CUST;
```

The results match the three reports below.

Alternatively, materialize the status flags. This statement exceeds the 117-character interactive limit; use a script or network connection.

```sql
CREATE TABLE PIVSTAT AS SELECT CUST,AMOUNT,(STATUS='OPEN') AS FO,(STATUS='SHIPPED') AS FS,(STATUS='CANCELLED') AS FC FROM PIVCHAR;
SELECT * FROM PIVSTAT;
```

Count orders by status:

```sql
SELECT CUST,SUM(FO) AS OPEN,SUM(FS) AS SHIPPED,SUM(FC) AS CANCELLED FROM PIVSTAT GROUP BY CUST;
```

| CUST | OPEN | SHIPPED | CANCELLED |
|---|---:|---:|---:|
| BROWN | 1 | 0 | 0 |
| JONES | 0 | 1 | 1 |
| SMITH | 2 | 1 | 0 |

Calculate order values by status:

```sql
SELECT CUST,SUM(FO*AMOUNT) AS OPEN,SUM(FS*AMOUNT) AS SHIPPED,SUM(FC*AMOUNT) AS CANCELLED FROM PIVSTAT GROUP BY CUST;
```

| CUST | OPEN | SHIPPED | CANCELLED |
|---|---:|---:|---:|
| BROWN | 125.00 | 0 | 0 |
| JONES | 0 | 75.00 | 90.00 |
| SMITH | 150.50 | 200.25 | 0 |

Calculate the percentage shipped:

```sql
SELECT CUST,COUNT(*) AS ORDERS,AVG(FS*100) AS PCTSHIP FROM PIVSTAT GROUP BY CUST;
```

| CUST | ORDERS | PCTSHIP |
|---|---:|---:|
| BROWN | 1 | 0 |
| JONES | 2 | 50 |
| SMITH | 3 | 33.333333 (approx.) |

### Restrictions and cleanup

Categories must be specified explicitly; a client can discover them with SELECT DISTINCT and generate SQL. IF treats NULL conditions as false; use NULL instead of zero in the false branch when calculating an average of matching values only. The flag table is a persistent snapshot; rebuild it after changing source data. NULL comparisons produce NULL flags, and SUM and AVG ignore NULL inputs. If missing categories should count as false, normalize the flags in a separate projection using COALESCE. Decide separately whether missing amounts should be treated as zero. Normal token, column and record-width limits apply.

When finished, remove only the demonstration tables created for this example:

```sql
DROP TABLE PIVFLAGS;
DROP TABLE PIVTEST;
DROP TABLE PIVSTAT;
DROP TABLE PIVCHAR;
```

The flag-based queries and the IF conditional aggregate primitives have been verified against a running AntiqSQL instance. The combined IF pivot demonstration is supplied for further testing.
