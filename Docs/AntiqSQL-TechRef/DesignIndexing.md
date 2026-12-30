# Thoughts on indexing

I don't think AntiqSQL needs indexing, it shouldn't have to deal with that scale.  But if it did, here's my thoughts.

## Strategy for DOS 2.5

Essentially a two-level ISAM index.

I've considered how to do indexing with AntiqSQL.  Crucial to an index is being able to seek quickly to a fixed point in the index for things like binary searches.  Consider looking for a "BLUEBERRY" in the index below.  With a C-like fseek/ftell doing a binary search it would take only 3 reads to find BLUEBERRY in the index file, retrieve the offset into the table, and then read the table records.

But that's not possible here.  NOTE/POINT create non-stable pointers into the original file.  If the original data file is copied, the pointers are now worthless.  They also do not represent a distance into the file at all.  Just sector/offset.

Seaching just an index *would* be less costly than searching the database as a whole.  But since NOTE/POINT take 3 bytes, and the indexed field is represented in full, it's still expensive to read the whole thing.

On the other hand, if the index were broken into two (INDEX/Partial) the partial could represent the square root of the number of records, a partial key, and a pointer into the true index.  Reading the partial would only be the square root, and only would require two bytes to get a starting point within the true index.

For example, looking for "LEMON" means reading 6 records of 3+2 bytes each.  Once "19 MA" is reached that means that the previous record "15 HO" is the correct starting place.  Start reading the index at offset 15 and two records later "LEMON" is found.  Lemon corresponds to slot 14 in the actual table, now the actual record can be read.  Duplicate indexes still work.  If a match is found ("LE" for "LEMON") then still back up one record in the partial table.

```
            Table                         INDEX            Partial
NP                                     NP                  NP
 1 | APPLE        | RED    |  1.25      1 | APPLE           4 BA
 2 | BANANA       | YELLOW |  0.59     17 | APRICOT         7 CA
 3 | ORANGE       | ORANGE |  0.89     26 | AVOCADO        11 FI
 4 | GRAPE        | PURPLE |  2.49      2 | BANANA         15 HO
 5 | STRAWBERRY   | RED    |  3.99     19 | BLACKBERRY     19 MA
 6 | BLUEBERRY    | BLUE   |  4.29      6 | BLUEBERRY      23 PE
 7 | WATERMELON   | GREEN  |  5.99     20 | CANTALOUPE     27 RA
 8 | PINEAPPLE    | YELLOW |  3.49     12 | CHERRY         
 9 | MANGO        | ORANGE |  1.79     25 | COCONUT        
10 | PEACH        | PINK   |  1.49     29 | CRANBERRY      
11 | PEAR         | GREEN  |  1.39     24 | FIG            
12 | CHERRY       | RED    |  4.99      4 | GRAPE          
13 | KIWI         | BROWN  |  0.79     27 | GRAPEFRUIT     
14 | LEMON        | YELLOW |  0.69     30 | GUAVA          
15 | LIME         | GREEN  |  0.49     21 | HONEYDEW       
16 | PLUM         | PURPLE |  1.59     13 | KIWI           
17 | APRICOT      | ORANGE |  2.19     14 | LEMON          
18 | RASPBERRY    | RED    |  3.79     15 | LIME           
19 | BLACKBERRY   | BLACK  |  3.89      9 | MANGO          
20 | CANTALOUPE   | ORANGE |  2.99      3 | ORANGE         
21 | HONEYDEW     | GREEN  |  3.29     22 | PAPAYA         
22 | PAPAYA       | ORANGE |  2.79     10 | PEACH          
23 | POMEGRANATE  | RED    |  2.49     11 | PEAR           
24 | FIG          | PURPLE |  4.49      8 | PINEAPPLE      
25 | COCONUT      | BROWN  |  2.99     16 | PLUM           
26 | AVOCADO      | GREEN  |  1.50     23 | POMEGRANATE    
27 | GRAPEFRUIT   | PINK   |  1.19     18 | RASPBERRY      
28 | TANGERINE    | ORANGE |  0.99      5 | STRAWBERRY     
29 | CRANBERRY    | RED    |  3.49     28 | TANGERINE      
30 | GUAVA        | GREEN  |  2.29      7 | WATERMELON     
```

### UPDATE/INSERT

These become expensive.  UPDATE on an indexed field would cause the index record to be found and invalidated.  (The partial could remain intact.)  Both UPDATE and INSERT entries would have to be appended to the index and then any logic to read indexes would need to also read the appended records.  Once enough of those accumulate, the index (and partial) would have to be rebuilt.

	
### Is this needed?

Probably not, but worth considering.

## On the other hand ... BW-DOS (SpartaDOS)

Rows are fixed-width, so row N starts at header + N × stride. With BW-DOS's absolute NOTE/POINT (a 3-byte file offset), the engine can jump straight to any row, and an index only has to map a key to a row number.

To check before relying on this:
- Altirra's H: device. Tables currently live on H1:. Whether H: supports POINT, and whether it uses absolute offsets or DOS 2-style sector/byte values, decides whether this works locally for me.

## A plausible design

- The index is a .IDX file of fixed-size (key, rownum) entries sorted by key. A 16-bit row number fits the existing 65,535-row limit.

- Building it reuses the sort I already have. Scan the table, dump (key, rownum) pairs, and let OB_SORTF batch-sort and merge them. Most of CREATE INDEX already exists.

- Lookups are a binary search over the .IDX using POINT. A 10,000-row table takes about 14 probes, each reading one key, then one POINT into the .DAT for the row.

- Maintenance: keep a "stale" flag in the .SCH. INSERT, UPDATE, DELETE and VACUUM set it, queries ignore a stale index and do a full scan, and .REINDEX (or re-running CREATE INDEX) rebuilds it. VACUUM changes row numbers, so it would have to invalidate the index anyway.

## Savings

- WHERE key = x on 10k  .... Full scan  ... to ~15 seeks
- JOIN on t1.a = t2.a where t2 is indexed .... t2 rescanned for every 4kb of t1 ... to one indexed lookup per t1 row <-- woo!
- ORDER BY indexed_key .... dump/sort/merge  .... walk index and fetch row, but each row is a random read, so...

## Cost

- 24 bit note/point wrappers
- binary search
- planner... see index_col = value and choosing the index <-- a challenge!
- create index -- cheap
- stale flag -- cheap, and we already write the SCH for situations that would require re-indexing anyway.

### Is THIS needed?

Probably not, but worth considering even more than the DOS 2.5 plan.