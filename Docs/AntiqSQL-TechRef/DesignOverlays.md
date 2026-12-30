# Overlays

My biggest regret, memory being sat on by code not currently running.

A lot of the code runs rarely and on its own: CREATE TABLE, .IMPORT/.EXPORT, VACUUM, .SCHEMA, the help, INSERT…SELECT.  Move those into overlay files loaded from disk into a shared region (or into extended banks on a 130XE). 

That could free several kilobytes for the core engine. 

## Cost
Complexity: a loader, keeping overlay code self-contained, and a short pause the first time each command is used. 

It also needs a careful design for what stays resident.

## Plan of attack

1. Build: assemble each overlay in the same MADS run as the main program, with its own ORG at the overlay address. Every resident routine (OUTSF, CIO_OPEN, the error paths) is then a normal label the overlay can call. 

A small Python step (like the free-space check) splits each overlay into its own headerless file, such as ASQLOV1.OVL?  Or do I have the loader skip headers?

2. Load: open the file, read the bytes into the overlay region with a GET-chars call (the same mechanism as EF_GETN), close it, and jump to the entry point. About 40–60 bytes for the loader.

3. Cache: keep a "currently loaded overlay" byte. Running .IMPORT twice in a row loads it once.

4. Entry: start each overlay with a small jump table so the resident code calls fixed addresses (OVL+0, OVL+3, …).

## Needs

- Free IOCB 
- Version matching so we don't get mismatched code
- Device management.  Where do the overlays live?  (.DRIVE?)
- Missing overlays die gracefully

## Where?

SECBUF, $B100–$BAFF (2,560 bytes)

Only joins, sorting (SORTBUF runs through it), INSERT…SELECT (IS_ROW is at $B100) and UPDATE…FROM write there. Each of those would also clear the "overlay currently loaded" byte, so the next overlay command reloads from disk. That's about 4 one-line additions.

Two overlays:

- Maintenance  (easy)
  - .IMPORT and .VACUUM  
  - 1,900 bytes
  - Must go together: IMPORT calls six VC_ helpers inside ENGVAC. Both are reached only through the command table in ENGSCR.
- DDL		(easy)
  - CREATE/DROP TABLE (ENGCREATE) + .SCHEMA (META DOSCHEMA to DS_OUTSUP)
  - 900 bytes
  - Only ENGINE calls ECREATE/EDROP. OUTDEC16 sits just after .SCHEMA and stays resident, since six other files use it.
- INSERT..SELECT  (tricky)
  - split into 2 stages
  - 900 bytes
  - The SELECT half must stay resident, but the copy-into-target half (IS_BUILD and the loop around it) only runs after the SELECT has finished. A resident stub could run the SELECT, then load the copy phase into PRIBUF, which is free at that point because IS_ROW lives in SECBUF.
  