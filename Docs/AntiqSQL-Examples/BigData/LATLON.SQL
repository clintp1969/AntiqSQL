.PRINT Change the city (DETROIT, MI) in the script for a different run.
.PRINT AI Notice: helped with distance formula and suggesting N-R

DROP TABLE IF EXISTS FINAL;
DROP TABLE IF EXISTS CENTER;
DROP TABLE IF EXISTS NEARBY;

-- Find the city and note a bounded box around it
CREATE TABLE CENTER 
 AS SELECT ID, LAT*-1 LATR, LON*-1 LONR, LAT+3 LTH, LAT-3 LTL, 
 LON+3 LNH, LON-3 LNL, 4761.0 - 1.19 * LAT * LAT LONSC 
 FROM BIGCITY 
 WHERE CITY = 'DETROIT' AND COUNTRY = 'US' 
 LIMIT 1;
 
-- Now find cities that exist in the bounding box, latitude first
CREATE TABLE NEARBY 
 AS SELECT B.ID BID, B.LAT, B.LON, C.LATR, C.LONR, C.LNL, C.LNH, C.LONSC 
 FROM BIGCITY B 
 CROSS JOIN CENTER C 
 WHERE B.LAT >= C.LTL AND B.LAT <= C.LTH;
-- Remove longitudes that don't fit
DELETE FROM NEARBY WHERE LON < LNL OR LON > LNH;

-- Do some math (AI helped here) to get an annotated list 
--   of those cities and their distance to the target
CREATE TABLE FINAL 
 AS SELECT BID, 
 0 + 4761.0 * (LAT + LATR) * (LAT + LATR) + LONSC * (LON + LONR) * (LON + LONR) DIST, 100.0 M 
 FROM NEARBY 
 ORDER BY DIST 
 LIMIT 20;

-- "M" is a first guess at the distance in miles, which needs to be SQRT(DIST)
-- Since we have no SQRT function, use Archimedes method to compute it.
UPDATE FINAL SET M = 0.5 * (M + DIST / M) WHERE DIST > 0;
UPDATE FINAL SET M = 0.5 * (M + DIST / M) WHERE DIST > 0;
UPDATE FINAL SET M = 0.5 * (M + DIST / M) WHERE DIST > 0;
UPDATE FINAL SET M = 0.5 * (M + DIST / M) WHERE DIST > 0;
UPDATE FINAL SET M = 0.0 WHERE DIST = 0;

-- Now Display
SELECT CITY, COUNTRY, POP_K, ROUND(M,2) as MILES 
 FROM BIGCITY B 
 JOIN FINAL F ON B.ID = F.BID 
 ORDER BY MILES;
 
-- Cleanup
DROP TABLE FINAL;
DROP TABLE CENTER;
DROP TABLE NEARBY;


