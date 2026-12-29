-- TRIM(mode, c, s) and INSTR(s, f [, start]).  Scratch tables ST, IT.
-- Results are wrapped in [ ] so leading and trailing spaces show.
-- .LOAD stops at the first error, so statements that should fail are only
-- printed ([not run]); type them at SQL> to check the message.

.PRINT TESTSTR: TRIM and INSTR
DROP TABLE IF EXISTS ST;
DROP TABLE IF EXISTS IT;
CREATE TABLE ST (ID INT, S CHAR(12), C CHAR(2));
INSERT INTO ST VALUES (1,'**HI*','*');
INSERT INTO ST VALUES (2,'  Hi  ',' ');
INSERT INTO ST VALUES (3,'XXX','X');
INSERT INTO ST VALUES (4,'','X');
INSERT INTO ST VALUES (5,NULL,'*');
INSERT INTO ST VALUES (6,'ABAB','');

.PRINT 1. TRIM left / right / both, by row:
.PRINT    1 [HI*] [**HI] [HI]
.PRINT    2 [Hi  ] [  Hi] [Hi]
.PRINT    3 [] [] []           (all trimmed)
.PRINT    4 [] [] []           (empty s)
.PRINT    5 NULL NULL NULL
.PRINT    6 [ABAB] [ABAB] [ABAB] (empty c trims nothing)
SELECT ID,'['||TRIM(1,C,S)||']' AS L,'['||TRIM(2,C,S)||']' AS R,'['||TRIM(3,C,S)||']' AS B FROM ST;
.PAUSE

.PRINT 2. Mode bits: 0 = unchanged, 5 = left only; only c's first char counts
.PRINT    [**A**] [A**] [A]
SELECT '['||TRIM(0,'*','**A**')||']' AS M0,'['||TRIM(5,'*','**A**')||']' AS M5,'['||TRIM(3,'*X','**A**')||']' AS MC FROM ST WHERE ID = 1;

.PRINT 3. TRIM in WHERE: 1, then 2
SELECT ID FROM ST WHERE TRIM(3,C,S) = 'HI';
SELECT ID FROM ST WHERE TRIM(3,' ',S) = 'Hi';

.PRINT 4. TRIM in UPDATE: [HI]
UPDATE ST SET S = TRIM(3,C,S) WHERE ID = 1;
SELECT '['||S||']' AS S FROM ST WHERE ID = 1;
.PAUSE

CREATE TABLE IT (ID INT, S CHAR(12), F CHAR(6));
INSERT INTO IT VALUES (1,'HELLO','L');
INSERT INTO IT VALUES (2,'HELLO','LO');
INSERT INTO IT VALUES (3,'HELLO','Z');
INSERT INTO IT VALUES (4,'HELLO','');
INSERT INTO IT VALUES (5,'HI','HELLO');
INSERT INTO IT VALUES (6,NULL,'A');
INSERT INTO IT VALUES (7,'hello','L');

.PRINT 5. INSTR(S,F), rows 1-7: 3 4 0 1 0 NULL 0
.PRINT    (not found, empty f = 1, f longer than s, NULL s, case-sensitive)
SELECT ID,INSTR(S,F) AS P FROM IT;

.PRINT 6. INSTR(S,F,4), rows 1-7: 4 4 0 4 0 NULL 0
SELECT ID,INSTR(S,F,4) AS P4 FROM IT;
.PAUSE

.PRINT 7. Start edge cases on HELLO: 3 3 0, then 6 0 0
.PRINT    (start 0 and -2 count as 1; L from 5: 0; empty f at 6 = LEN+1: 6;
.PRINT     empty f at 7: 0; start 300: 0)
SELECT INSTR('HELLO','L',0) AS A,INSTR('HELLO','L',-2) AS B,INSTR('HELLO','L',5) AS C FROM IT WHERE ID = 1;
SELECT INSTR('HELLO','',6) AS D,INSTR('HELLO','',7) AS E,INSTR('HELLO','O',300) AS G FROM IT WHERE ID = 1;

.PRINT 8. INSTR in WHERE: rows 1 2 3 4
SELECT ID FROM IT WHERE INSTR(S,'LL') > 0;

.PRINT 9. Combined: [LLO] 2 NULL
SELECT '['||SUBSTR(S,INSTR(S,'L'))||']' AS T,INSTR(TRIM(3,' ','  AB  '),'B') AS N,INSTR(ID,'1') AS X FROM IT WHERE ID = 1;
.PAUSE

.PRINT 10. Errors (syntax errors: wrong argument count; LENGTH is gone)
.PRINT [not run] SELECT TRIM(1,'X') FROM IT;
.PRINT [not run] SELECT INSTR('A') FROM IT;
.PRINT [not run] SELECT LENGTH(S) FROM IT;

DROP TABLE ST;
DROP TABLE IT;
.PRINT TESTSTR done
