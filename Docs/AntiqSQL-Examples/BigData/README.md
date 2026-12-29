# Large data example

To try running AntiqSQL against a *large* data set (10k rows).

The sample program will compute the nearest 20 large cities to the given city (in this case Detroit, US).

The database is from [Geonames](https://download.geonames.org/export/dump/).

A smaller version of the data "CITY1K" runs exactly the same way, but not quite as I/O hungry.

**NOTE 1** The 10k row data itself will require about 440k of disk space just to hold the table.  Sorting, joining, etc.. could use up to 3x that space.
**NOTE 2** Without indexes, do not expect operations to be fast.  A full table scan can take a couple minutes or more.

## Steps
- Create the table

```
	CREATE TABLE BIGCITY (ID INT AUTO, CITY CHAR(21), COUNTRY CHAR(3), POP_K INT, LAT REAL, LON REAL);
```

- Import the data.

```
.IMPORT CITY10K.CSV BIGCITY
```

- Run the `LATLON.SQL` SQL script which will find the 20 largest cities near Detroit, use

```
.LOAD LATLON.SQL
```

On my Altirra system using local SSD storage this takes about 3 minutes to run.  ("Warp Speed" reduces this to ~7 seconds).  The results:

```
┌────────────────────┬───────┬─────┬─────┐
│CITY                │COUNTRY│POP_K│MILES│
├────────────────────┼───────┼─────┼─────┤
│DETROIT             │US     │  646│ 0.00│
│WINDSOR             │CA     │  230│ 6.61│
│DEARBORN            │US     │   95│ 8.49│
│WARREN              │US     │  134│11.74│
│SOUTHFIELD          │US     │   73│13.70│
│LIVONIA             │US     │   95│16.13│
```

### Script notes

**AI Notice** The basic script was mine, but AI worked out a better distance formula and suggested a cheap method for square root computation.
