-- Exact width edges (scratch tables WM, WX, WA, WB, WL, WP, WQ).
-- Limits: 15 columns; a table row at most 254 bytes (status byte + null
-- bytes + data); a result row at most 255 (row number + null bytes + data).
-- .LOAD stops at the first error, so statements that should fail are only
-- printed ([not run]); type them at SQL> to check the message.  The script
-- ends with test 12 (may fail) and then one deliberate ROW TOO WIDE.

.PRINT TESTWMAX: exact width edges
DROP TABLE IF EXISTS WM;
DROP TABLE IF EXISTS WX;
DROP TABLE IF EXISTS W16;
DROP TABLE IF EXISTS W17;
DROP TABLE IF EXISTS WL;
DROP TABLE IF EXISTS WA;
DROP TABLE IF EXISTS WB;
DROP TABLE IF EXISTS WP;
DROP TABLE IF EXISTS WQ;

.PRINT 1. Widest row, CHAR(251) = 254 bytes: accepted, no message
CREATE TABLE WM (C CHAR(251));
.PRINT 2. One byte more: each gives ROW TOO WIDE
.PRINT [not run] CREATE TABLE WX (C CHAR(252));
.PRINT [not run] CREATE TABLE WX (C CHAR(253));
.PRINT [not run] CREATE TABLE WX (ID INT, C CHAR(250));
.PRINT [not run] CREATE TABLE WX (C CHAR(255));
.PRINT 3. CHAR(256) wraps to CHAR(0) (known, accepted): schema shows it
CREATE TABLE WX (C CHAR(256));
.SCHEMA WX
DROP TABLE IF EXISTS WX;
.PAUSE

.PRINT 4. Fill all 251 characters (the second doubling is cut):
.PRINT    1 updated twice, then 251 ABCDE XYZ
INSERT INTO WM VALUES ('ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ0');
UPDATE WM SET C = C || C;
UPDATE WM SET C = C || C;
SELECT LEN(C), SUBSTR(C, 1, 5), SUBSTR(C, 249, 3) FROM WM;
.PRINT 5. A string can''t pass 255 characters: 255
SELECT LEN(C || C) FROM WM;
.PAUSE

.PRINT 6. The 254-byte row (255-byte result rows): 251 chars, twice
SELECT C FROM WM;
SELECT * FROM WM;
.PAUSE

.PRINT 7. Result rows past 255 bytes: each gives ROW TOO WIDE
.PRINT [not run] SELECT C, LEN(C) FROM WM;
.PRINT [not run] SELECT C || 'X' FROM WM;

.PRINT 8. 15 columns: 1 15, 15 columns in the schema
CREATE TABLE WA (A1 INT, A2 INT, A3 INT, A4 INT, A5 INT, A6 INT, A7 INT, A8 INT, A9 INT, A10 INT, A11 INT, A12 INT, A13 INT, A14 INT, A15 INT);
INSERT INTO WA VALUES (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15);
SELECT A1, A15 FROM WA;
.SCHEMA WA
.PAUSE

.PRINT 9. 16 and 17 columns: each gives TOO MANY ITEMS
.PRINT [not run] CREATE TABLE W16 (A1 INT, ... A16 INT);
.PRINT [not run] CREATE TABLE W17 (A1 INT, ... A17 INT);
.PRINT 10. Neither table exists afterwards: TABLE NOT FOUND
.PRINT [not run] SELECT * FROM W16;

.PRINT 11. Name over 10 characters is cut: ABCDEFGHIJ 7, twice
CREATE TABLE WL (ABCDEFGHIJKL INT);
INSERT INTO WL VALUES (7);
SELECT * FROM WL;
SELECT ABCDEFGHIJ FROM WL;
.PAUSE

.PRINT 13. CREATE AS SELECT of 15 + 2 = 17 columns: TOO MANY COLUMNS
CREATE TABLE WB (B1 INT, B2 INT);
INSERT INTO WB VALUES (1, 2);
.PRINT [not run] CREATE TABLE WX AS SELECT * FROM WA a CROSS JOIN WB b;
.PRINT 14. SELECT * of that join is fine: 1 row of 17 columns
SELECT * FROM WA a CROSS JOIN WB b;
.PAUSE

.PRINT 15. JOIN rows up to 254 bytes: CHAR(125) twice = 254: X X twice
CREATE TABLE WP (C CHAR(125));
CREATE TABLE WQ (C CHAR(126));
INSERT INTO WP VALUES ('X');
INSERT INTO WQ VALUES ('X');
SELECT a.C, b.C FROM WP a JOIN WP b ON a.C = b.C;
SELECT * FROM WP a JOIN WP b ON a.C = b.C;
.PRINT 16. CHAR(125) + CHAR(126) = 255: ROW TOO WIDE
.PRINT [not run] SELECT * FROM WP a JOIN WQ b ON a.C = b.C;
.PRINT 17. Two 254-byte rows: ROW TOO WIDE
.PRINT [not run] SELECT * FROM WM a JOIN WM b ON a.C = b.C;
.PAUSE

DROP TABLE WM;
DROP TABLE WA;
DROP TABLE WB;
DROP TABLE WP;
DROP TABLE WQ;

.PRINT 12. The full long name: either 7 or COLUMN NOT FOUND (note which)
SELECT ABCDEFGHIJKL FROM WL;
DROP TABLE WL;
.PRINT Last: CHAR(252) must stop the script with ROW TOO WIDE
CREATE TABLE WX (C CHAR(252));
.PRINT [should not appear] TESTWMAX done
