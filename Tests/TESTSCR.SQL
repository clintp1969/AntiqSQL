-- Meta-commands inside a .LOAD script 
-- The '.' must be the first character.
-- Verified

DROP TABLE IF EXISTS PROBES;
CREATE TABLE PROBES (ID INT AUTO, NAME CHAR(10), YEAR INT, ACTIVE CHAR(1));

INSERT INTO PROBES VALUES (NULL, 'VOYAGER1', 1977, 'Y');
INSERT INTO PROBES VALUES (NULL, 'VOYAGER2', 1977, 'Y');
INSERT INTO PROBES VALUES (NULL, 'PIONEER10',1972, 'N');

.PRINT TESTSCR: meta-commands in a script
.PRINT 1. Expect a table list next (includes PROBES)
.SCHEMA
.PAUSE

.PRINT 2. Expect the PROBES schema next
.SCHEMA PROBES
.PAUSE

.PRINT 3. Expect 1 rows returned (count = 3)
SELECT COUNT(*) FROM PROBES;
.PRINT 4. Semicolons are plain text in a meta line; this is still one line
.PAUSE

.PRINT 5. A nested .LOAD must fail (NO NESTED .LOAD) and stop the script
.PRINT [not run] .LOAD TESTLEFT.SQL
.PRINT FAIL: this line should never print
.PAUSE

DROP TABLE PROBES;
.PRINT TESTSCR Done