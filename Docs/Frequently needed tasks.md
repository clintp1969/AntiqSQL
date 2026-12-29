# Examples of frequently needed queries

## De-duplication

If you don't have an ID field that you're trying to preserve:

```
DROP TABLE IF EXISTS DEDUP;
CREATE TABLE DEDUP AS SELECT DISTINCT * FROM MYTABLE;
DROP TABLE MYTABLE;
CREATE TABLE MYTABLE AS SELECT * FROM DEDUP;
DROP TABLE DEDUP;
```

IF you have an ID field:

```
DROP TABLE IF EXISTS KEEPIDS;
CREATE TABLE KEEPIDS AS SELECT MIN(ID) AS KID FROM MYTABLE GROUP BY EMAIL;

DROP TABLE IF EXISTS DEDUP;
CREATE TABLE DEDUP AS SELECT M.* FROM MYTABLE M JOIN KEEPIDS K ON M.ID=K.KID;

DROP TABLE MYTABLE;
CREATE TABLE MYTABLE (ID INT AUTO, EMAIL CHAR(30), NAME CHAR(20));
INSERT INTO MYTABLE SELECT * FROM DEDUP;

DROP TABLE DEDUP;
DROP TABLE KEEPIDS;

```

## Pivot

Pivots are difficult with unknown data.  A client could handle the pivot by dynamically producting something like below.
It does require knowing what the pivot keys are (Q1, Q2, Q3, etc..).

```
-- PIVOTDEMO.SQL: Pivot rows (PRODUCT, QTR, AMT) into columns (Q1, Q2, Q3)
.PRINT Setting up raw sales data...
DROP TABLE IF EXISTS SALES;
DROP TABLE IF EXISTS QSUM;
DROP TABLE IF EXISTS PIVOTOUT;

CREATE TABLE SALES (PRODUCT CHAR(12), QTR CHAR(2), AMT REAL);
INSERT INTO SALES VALUES ('JOYSTICK',   'Q1', 120.0);
INSERT INTO SALES VALUES ('JOYSTICK',   'Q1',  80.0);
INSERT INTO SALES VALUES ('JOYSTICK',   'Q3', 150.0);
INSERT INTO SALES VALUES ('PADDLES',    'Q1',  45.0);
INSERT INTO SALES VALUES ('PADDLES',    'Q2',  90.0);
INSERT INTO SALES VALUES ('DISK DRIVE', 'Q2', 300.0);
INSERT INTO SALES VALUES ('DISK DRIVE', 'Q3', 200.0);

.PRINT Raw transactions:
SELECT PRODUCT, QTR, AMT FROM SALES ORDER BY PRODUCT, QTR;
.PAUSE

-- Step 1: Collapse multiple rows per (PRODUCT, QTR) into one summary row each
CREATE TABLE QSUM AS
SELECT PRODUCT, QTR, SUM(AMT) AS AMT
FROM SALES
GROUP BY PRODUCT, QTR;

-- Step 2: Pre-seed the pivoted target table with 0 for every bucket
CREATE TABLE PIVOTOUT (PRODUCT CHAR(12), Q1 REAL, Q2 REAL, Q3 REAL);
INSERT INTO PIVOTOUT SELECT DISTINCT PRODUCT, 0, 0, 0 FROM QSUM;

-- Step 3: Populate each quarter column via joined UPDATE
UPDATE PIVOTOUT P SET Q1 = Q.AMT FROM QSUM Q ON P.PRODUCT = Q.PRODUCT WHERE Q.QTR = 'Q1';
UPDATE PIVOTOUT P SET Q2 = Q.AMT FROM QSUM Q ON P.PRODUCT = Q.PRODUCT WHERE Q.QTR = 'Q2';
UPDATE PIVOTOUT P SET Q3 = Q.AMT FROM QSUM Q ON P.PRODUCT = Q.PRODUCT WHERE Q.QTR = 'Q3';

.PRINT Pivoted quarterly summary:
SELECT PRODUCT, Q1, Q2, Q3, Q1 + Q2 + Q3 AS TOTAL
FROM PIVOTOUT
ORDER BY PRODUCT;

-- Clean up scratch tables
DROP TABLE PIVOTOUT;
DROP TABLE QSUM;
DROP TABLE SALES;
```

Looks like this:

```
Raw transactions:
┌──────────┬───┬───┐
│PRODUCT   │QTR│AMT│
├──────────┼───┼───┤
│DISK DRIVE│Q2 │300│
│DISK DRIVE│Q3 │200│
│JOYSTICK  │Q1 │120│
│JOYSTICK  │Q1 │ 80│
│JOYSTICK  │Q3 │150│
│PADDLES   │Q1 │ 45│
│PADDLES   │Q2 │ 90│
└──────────┴───┴───┘
--- 7 rows returned ---
--- 6 rows inserted ---
--- 3 rows inserted ---
--- 2 rows updated ---
--- 2 rows updated ---
--- 2 rows updated ---
Pivoted quarterly summary:
┌──────────┬───┬───┬───┬─────┐
│PRODUCT   │Q1 │Q2 │Q3 │TOTAL│
├──────────┼───┼───┼───┼─────┤
│DISK DRIVE│  0│300│200│  500│
│JOYSTICK  │200│  0│150│  350│
│PADDLES   │ 45│ 90│  0│  135│
└──────────┴───┴───┴───┴─────┘
--- 3 rows returned ---
```