# AntiqSQL
An 8-bit Atari based SQL Engine

![Sample Run](Docs/images/sampselect.gif)

"Antiq" for Antique/ANTIC.  :) 

## What is it?
It's a SQL Engine and Server written for the 8-bit Atari line.  It should work on any system that has 64kb of memory (800XL, 130XE, etc..). 

AntiqSQL contains a full SQL language parser, execution engine, network services, and batch processor. 

## What can it do?
`SELECT`, `JOIN` (right, left, cross), `INSERT`, `DELETE`, `GROUP`, `ORDER`, `UPDATE`, full expression evaluation, lots of functions, exporting/importing data, and a lot of other things that you'd expect in a database.

In `.NET` mode, SELECT results include a column type descriptor before the CSV headers (for example, `*T1,2,3-10,1` for INT, REAL, CHAR(10), and INT), making it easier to write SQL clients.

## Documentation

- [User's Manual](Docs/AntiqSQL-Manual/)
- [Technical Reference](Docs/AntiqSQL-TechRef/)
- [SQL Quick Reference](Docs/QuickReference/)
- [Examples and Applications](Docs/AntiqSQL-Examples/)
- [File Format Reference](Docs/FILEFORMAT.TXT)
- [Memory Map](Docs/MEMMAP.TXT)

## What are the limitations?

### Limits because of memory
AntiqSQL takes 37kb of memory.  With DOS, the OS, and N: drivers this effectively uses all of the 64k memory.  Of that 37k about 11k are buffers.  I could recover space by making them smaller but I'd rather not for performance.

`JOIN` is limited to two tables.  This is because implementing a 2-table `JOIN` only requires 2 buffers, but implementing a (n>2) table `JOIN` requires managing a stack of buffers possibly swapped in and out of memory -- a bit much to ask when usable memory is about 40k.  

Sub-`SELECTS`/subqueries are not supported.  Same reason as 3-table join.

If you need a 3-table join or a subquery do the first join, export the results to a temp table, then do the third join against that.  

`HAVING` is not supported, it wasn't worth the code.  Just output to a temporary table and then `SELECT` against that.

### OS/DOS Limits
`INT` is limited to 32767 so `AUTO` rows keys will stop there.

There are no indexes.  *Everything is a full table scan.*  Could they have been implemented?  Yes, but it would have required a custom DOS.  `NOTE`/`POINT` semantics aren't flexible enough -- a real C-like `ftell()`/`fseek()` with absolute offset are needed in order to implement even a modest b-tree search or a hash.  Could it have been kludged together?  Yes, but they would be very, very costly and unreliable as hell.  

The alternative is to limit use to SpartaDOS which does report real file offsets.  SpartaDOS has been clunky for me (slow, seems to interact poorly with the PC-FujiNet).   I'll save this for a future version.

### General
15 columns per table, table names 8 characters, table headers 10 characters, and a few others.  See the manual for a rundown.

## What isn't a limitation?
There's no limit on the number of rows in a table.  However, some displays will wrap or go negative at 32767 rows (e.g. `COUNT(*)`), others will wrap at 65535 (e.g. `n rows returned`).  Mostly harmless, I don't plan on fixing any of that.

The projection table can overflow to disk so cross-join to your heart's content.  Table sorting overflows as well using TMP files on disk.  (The external ping-pong insertion sort was fun to write.)

You can set use the `.TEMP` meta command to set the location where temporary files will be placed.

`CHAR` columns can contain up to 254 bytes of any characters you want.

## Why?
Because I've been writing, using, and debugging big and small database engines since the 1980s and have a lot of experience with them.  When I picked up Altirra and started monkeying with it, my early Atari experiences all came back and I wanted to do something.

### Does it have any practical uses?
I can't imagine that it does!  It's for amusement purposes only.  It's slow, severely limited in data types and ranges, and isn't compliant with any modern SQL standards. 

### What would I have done differently if I did it again?
I would have put the tokenizer, parser, expression compiler (and maybe a few other things) into a neat 16k boundary so they could be swapped out into the 130XE's upper 64K to leave more space for buffering.  Once the engine is running, they're no longer needed and could be swapped out.  (Of course that would leave true 64k machines unable to run it.)

## Disclaimers

### Development & Testing
- I don't have real Atari hardware to test on, everything coded in emulation.  Tried with:
	- Altirra emulation using 130XE/65XE mode
	- DOS 2.5 running against H: and D: drives (ATR files)
	- Limited testing under SpartaDOS 3.2g and BW-DOS seems ok
- A couple of Redditors were kind enough to try this on real hardware
	- Thank you [Scoth42](Docs/images/AntiqSQLAtari130XE_Scoth42_small.png) and [John_from_ne_il](Docs/images/AntiqSQLAtari130XE_John_from_ne_il_small.jpeg).
	- It worked!

*Your mileage may vary*

### Installation notes

- Run with BASIC disabled
- Message: `DOS FILE LIMIT < 6` (the limit is at location 1801)
	- Atari DOS2.5 (and others) only allow 3 files to be open at once.
	- To patch:
		- Reboot with BASIC
		- `POKE 1801,6`
		- Exit to DOS
		- Select "Write DOS Files"
		- Reboot
- The Autorun.sys file included in the distribution is FujiNet's NDEV.COM file to set up the CIO drivers.  You can remove it if you don't want it or combine it with AntiqSQL.XEX to have both load and run on startup.  (Windows `COPY /B NDEV.COM + ANTIQSQL.XEX AUTORUN.SYS`)
- If you exit to DOS (`.QUIT`) you can start AntiqSQL again by loading address $2800.

### Tools used
- Notepad++
- Altirra
- FujiNet bridge
- MADS assember tools
- Atrfs to make ATR images
- *Lots* of Perl and Python scripts, with windows batch files everywhere.
- All of the classic docs.  Most of which I've owned in the past, but relied on digital copies
	- *De Re Atari*
	- *Mapping the Atari*
	- *Inside Atari DOS*
 	- *Programming the 6502*  
	- ... and others
- ChatGPT for docs (see AI Notice)

### AI Notice
AI was used for non-critical portions of this project.  Namely:
- Any / all documentation
	- Memory map maintenance
		- It was nice to be able to just ask an AI to "rebuild the map" or "if I take a page of memory here, what has to move?".  
	- Manual and Technical Reference
	- Example Document (but not the examples themselves)
	- Header blocks at the top of ASM files and over major functions
		- I wrote them, AI simply made it look consistent.
- The JDBC client driver for third party tools
- Occasional Google AI answers for questions (because the AI is injected everywhere now).

### License
This work is covered by the Apache NON-AI License, Version 2.0

#### Why that license?
Apache seems reasonable.  Also Anthropic stole all of my books for training and as an author I got almost nothing in return.  

