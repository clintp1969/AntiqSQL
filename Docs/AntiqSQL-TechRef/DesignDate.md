# Date

## Format?

Option A... days since epoch, 2 bytes, big endian

DATE: 2 bytes
byte 0: days high   byte 1: days low
- The value is days since 1980-01-01, so day 0 = 1980-01-01, which was a Tuesday.
- The range is 0 to 65535, or 1980-01-01 to 2159-06-06.
- DAYOFWEEK = (days + 2) mod 7, with Sunday = 0.
- date ± n is a 16-bit add or subtract. date − date is a 16-bit subtract that gives a signed int.

DATETIME: 4 bytes, as a DATE plus a time of day

byte 0-1: DATE (same as above)   byte 2-3: time, units of 2 seconds since midnight

- Time runs from 0 to 43199, and 16 bits is enough because it's in 2-second units.  (2 secs should be good enough for anyone (tm)).
- Big-endian concatenation compares correctly: the day decides first, then the time.
- DATE(dt) is just the first two bytes. A DATETIME can be compared with a DATE by comparing only two bytes, with no conversion.
- HOUR = t / 1800, MINUTE = (t mod 1800) / 30, SECOND = (t mod 30) * 2. 
   That's 16-bit divides by constants, with no 32-bit math.  Woo.

Sentinel: reserve $FFFF as NULL for a DATE. It sorts last, so it needs no special handling in compares. This costs the last 63 days of the range.

Option B ... packed dates

YYYYYYYM MMMDDDDD (7-bit year, 4-bit month, 5-bit day). It also compares correctly as big-endian, and YEAR/MONTH/DAY are only shifts. But date + 30 and date1 − date2 then need the full calendar routines. 

Must do: Make the epoch Candy's release year.  :)

## Code changes

1. Schema: a new type code in CREATE TABLE and the .SCH format, plus the column width, so the row stride and the .DAT layout follow.

2. Input: parse '2026-12-30' into a day count when a string is stored into a DATE column (INSERT, UPDATE, .IMPORT) or compared against one. This is the biggest piece.

3. Output: format a day count back to YYYY-MM-DD in SELECT output and in the .IMPORT/.EXPORT paths.

4. Expression engine: a type tag so that DATE ± int gives a DATE, DATE − DATE gives an int, and a string literal compared with a DATE column is coerced.

5. Comparison and sorting: the sort and join key compares must order dates correctly. If the day count is stored big-endian, or the compare is already integer-aware, this costs nothing. If it's little-endian bytes compared as strings, it breaks.

6. Calendar math: days-from-civil and civil-from-days, the two classic algorithms. 200 bytes? Everything else builds on them.

## Functions

DATE(y,m,d), YEAR(d), MONTH(d), DAY(d), date ± int, date − date

DAYOFWEEK(d) (just (days + k) % 7), TODAY()/NOW()

HOUR/MINUTE/SECOND, DATEADD(unit,n,d), LAST_DAY(d), FORMAT?

The YEAR/MONTH/DAY extraction falls out of the civil-from-days routine. DAYOFWEEK is nearly free once you have day counts.

## Bad news

- There is no clock. The Atari has no RTC, only the jiffy counter in RTCLOK. TODAY() would need a .SETDATE command, or the network client would supply the date on connect. Since you already have a Perl/.NET client, the second option is cheap and works well.

There's a rumor that FujiNet supplies a clock too.  I need to confirm with real hardware.  Altirra has a clock, but it gloms onto the system clock.

- Memory: <1k (parsing, formatting, calendar math, function table entries, schema handling)

- The 62-token limit <-- now that's a kick in the nads

