-- RAND() tests (scratch table RT).  The output differs on every run, so
-- Tools\Regression.pl skips this file; check it by eye.

.PRINT TESTRAND: RAND()
DROP TABLE IF EXISTS RT;
CREATE TABLE RT (ID INT AUTO);
INSERT INTO RT VALUES (NULL);
INSERT INTO RT VALUES (NULL);
INSERT INTO RT VALUES (NULL);

.PRINT RAND: a different value 0-1 on every row (run twice: new values)
SELECT ID, RAND() AS R1, RAND() * 100 AS R100 FROM RT;
.PRINT Dice: whole numbers 1-6
SELECT ID, ROUND(RAND() * 6 + 0.5) AS DIE FROM RT;
.PRINT RAND in WHERE: about half the rows each run (0 to 3 rows)
SELECT ID FROM RT WHERE RAND() < 0.5;

DROP TABLE RT;
.PRINT TESTRAND done
