# AntiqSQL v1.0 — Technical Reference Manual

Architecture, implementation and engineering reference.

December 2026

## Contents

- [1. System Architecture](#1-system-architecture)

- [2. Design Constraints and Engineering Trade-offs](#2-design-constraints-and-engineering-trade-offs)

- [3. Source Code Organization](#3-source-code-organization)

- [4. Tokenizer and Keyword Recognition](#4-tokenizer-and-keyword-recognition)

- [5. Parser and Execution Plan](#5-parser-and-execution-plan)

- [6. Expression Bytecode Instruction Set](#6-expression-bytecode-instruction-set)

- [7. Expression Virtual Machine](#7-expression-virtual-machine)

- [8. Physical Database File Formats](#8-physical-database-file-formats)

- [9. Record Management and NULL Representation](#9-record-management-and-null-representation)

- [10. Query Execution and Projection](#10-query-execution-and-projection)

- [11. Batched Join Algorithms](#11-batched-join-algorithms)

- [12. External Sorting](#12-external-sorting)

- [13. Aggregation and Two-Phase Grouping](#13-aggregation-and-two-phase-grouping)

- [14. Atari Floating-Point Integration](#14-atari-floating-point-integration)

- [15. Memory Management and Buffer Reuse](#15-memory-management-and-buffer-reuse)

- [16. CIO and DOS Integration](#16-cio-and-dos-integration)

- [17. SQL Script Processor](#17-sql-script-processor)

- [18. FujiNet Networking Implementation](#18-fujinet-networking-implementation)

- [19. Error Handling and Recovery](#19-error-handling-and-recovery)

- [20. Building, Testing and Extending AntiqSQL](#20-building-testing-and-extending-antiqsql)

- [Appendix A — Complete memory map](#appendix-a--complete-memory-map)

- [Appendix B — Zero-page allocation](#appendix-b--zero-page-allocation)

- [Appendix C — Persistent and intermediate file formats](#appendix-c--persistent-and-intermediate-file-formats)

- [Appendix D — CIO allocation and operating-system interfaces](#appendix-d--cio-allocation-and-operating-system-interfaces)

- [Appendix E — Implementation limits and resource budgets](#appendix-e--implementation-limits-and-resource-budgets)

## 1. System Architecture

AntiqSQL is a 6502 assembly-language relational database engine for Atari 8-bit computers with 64 KB RAM and BASIC disabled. It uses DOS files, CIO, the native floating-point ROM and optionally FujiNet. Execution is synchronous and non-reentrant; one SQL statement and one network client are serviced at a time.

![Processing pipeline](images/pipeline.svg)

The E: editor accepts a single logical line of at most 117 characters. Scripts and network input assemble up to 254 bytes. All paths use INBUF, TOKRUN, PARSE and ENGINE; meta-commands follow a separate dispatcher. Tokens reference the original text; the plan references tokens and contains postfix expression bytecode. The original input must survive execution. Persistent storage and temporary storage are separately configurable, both defaulting to D1:.

## 2. Design Constraints and Engineering Trade-offs

The application occupies $2800–$BBFF (37,888 bytes, or 37 KiB), with a further 32 unused bytes at $BC00–$BC1F before the display allocation. Fixed allocation avoids heap management and fragmentation. Disk-backed projections permit results larger than RAM. Two-table joins bound traversal state; larger joins and subqueries require materialized intermediate tables. No persistent indexes are implemented: DOS NOTE/POINT positions are not portable absolute offsets. Fixed-length records simplify field access and in-place updates at the cost of padding. Native BCD arithmetic avoids a separate floating-point library.

| Segment | Start | Exclusive limit | Capacity |
|---|---|---|---:|
| Code and read-only data | $2800 | $8F00 | 26368 |
| Low working buffers (LOBUF) | $8F00 | $9D00 | 3584 |
| Upper working buffers | $9D00 | $BC00 | 7936 |
| Unused display margin | $BC00 | $BC20 | 32 |

| Load segment | Occupied range | Bytes used | Bytes free |
|---|---|---:|---:|
| Code and read-only data | `$2800–$8EDC` | 26333 | 35 |

The listing establishes the exclusive endpoint `$8E99`; the occupied span is 26265 bytes, excluding XEX framing and run vector. All code and read-only data form one load segment, and its free space is one block below the buffers. The low buffer block starts at LOBUF, defined as OBPL−$E00, so it always sits directly under the upper working area; every low buffer is an offset from LOBUF.

Assembly guards protect the code boundaries. Runtime buffer lifetimes remain a separate responsibility. Non-local error returns restore the hardware stack pointer, avoiding repeated error propagation.

## 3. Source Code Organization

MADS includes all modules into one executable. START at $2800 is the DOS run address. TOKRUN, PARSE and ENGINE are the principal processing entry points. PARSE accepts statement IDs 1–7 except ALTER (6), which is a reserved keyword whose dispatch slot gives UNKNOWN COMMAND; ENGINE therefore sees only the six supported statements. Routine contracts use registers, flags and shared memory rather than a universal calling convention.

| Module | Responsibility |
|---|---|
| `ANTIQSQL.ASM` | Shell and output |
| `TOKEQU.ASM` | Tokenizer equates |
| `TOKCORE.ASM` | Lexical analysis |
| `PARSE.ASM` | Grammar and plan |
| `ENGINE.ASM` | Engine dispatch |
| `ENGCREATE.ASM` | DDL |
| `ENGINSERT.ASM` | INSERT VALUES |
| `ENGUTIL.ASM` | File utilities |
| `ENGSELECT.ASM` | SELECT and projection |
| `ENGWHERE.ASM` | Expression VM |
| `META.ASM` | Meta-commands |
| `NETSRV.ASM` | TCP server |
| `BUILDID.ASM` | Build identification |
| `ENGJOIN.ASM` | Joins |
| `ENGREAL.ASM` | REAL arithmetic |
| `ENGEXPR.ASM` | Expression inference |
| `ENGORDER.ASM` | Sorting |
| `ENGOUTF.ASM` | Output files |
| `ENGGROUP.ASM` | Aggregation |
| `ENGDEL.ASM` | DELETE |
| `ENGSCR.ASM` | Scripts and environment |
| `ENGUPD.ASM` | UPDATE |
| `ENGVAC.ASM` | VACUUM |
| `ENGINSEL.ASM` | Materialization |
| `ENGFUNC.ASM` | Scalar functions |
| `ENGIMP.ASM` | CSV import |
| `ENGPAD.ASM` | Column padding |
| `ENGDIST.ASM` | DISTINCT |

## 4. Tokenizer and Keyword Recognition

TOKRUN takes SRC, SLEN, OUT and KWBASE. Each token occupies four bytes: TYPE, SUB, START (one-based source position), LEN. Strings reference their contents without delimiters. Keywords are recognized case-insensitively using KWTAB; IDs are one-based positions. Numeric conversion is deferred. Single-character operators use character codes; multi-character comparisons use synthetic codes. MAXOUT=248 permits 62 substantive tokens plus a terminator. RETLO returns count or error; RETHI is zero on success and $FF on failure.

![Token representation](images/tokens.svg)

Example: `SELECT NAME FROM FAMILY WHERE ID=5;` produces nine substantive tokens. ID is at token offset $14 and 5 at $1C. The source text is retained rather than copied.

## 5. Parser and Execution Plan

PARSE uses recursive descent and a fixed 217-byte plan (PLAN, in the low buffer block). PT advances in four-byte token increments. CMDLO/CMDHI dispatch statement parsers via an indirect JMP trampoline. Optional semicolon is accepted; remaining tokens must be END. PERR records ETYPE, EVAL and EPOS, restores PSP and returns carry set. Parenthesis depth is limited to eight through guarded routines.

![Execution plan](images/plan.svg)

The plan holds a nine-byte header, four table references, sixteen three-byte column entries, sixteen value references and 128 bytes of expression code. Supplementary state for sorting, grouping, LIMIT and materialization is external to PLAN. The four-table representational capacity does not imply support for more than two source tables.

## 6. Expression Bytecode Instruction Set

Expressions compile directly to postfix notation. `A+B*2` becomes pushes of A, B and 2, then MUL, ADD, END. W_COL, W_NUM and W_STR carry a token offset. W_FN carries a function ID and argument count. Other instructions are single-byte opcodes. All expressions share PL_CODE's 128-byte budget. SELECT expression streams have a two-byte heading descriptor before the executable code. Aggregate arguments use the VM but aggregate accumulation is a separate operation.

For `ID=5` in the Chapter 4 example the stream is `01 14 02 1C 04 00`. Bytecode is transient and depends on INBUF and TOKBUF; it is not a prepared-statement format.

## 7. Expression Virtual Machine

EW_EVAL initializes EWPC, EWSP and FN_PTOP. EWSTK holds eight eight-byte slots: type, six payload bytes and spare byte. Runtime tags are NULL=0, INT=1, CHAR=2, REAL=3; stored schema tags interchange CHAR and REAL. CHAR values use pointer and length. Numeric values are copied into slots. Opcode dispatch uses parallel address tables; W_END returns. Binary operations consume two operands and produce one. Boolean operators use three-valued logic and do not short-circuit. EW_PRED rejects NULL and false. Integer arithmetic is 16-bit; division truncates toward zero and division by zero yields NULL. Mixed numeric operands promote INT to REAL.

![VM stack](images/stack.svg)

SPOOL at $BB00 is a 256-byte expression-scoped arena. Its contents must be consumed before the next EW_EVAL. EX_INFER determines result type and width before scanning; EX_SETUP creates virtual schema descriptors, and EX_PROJ evaluates and copies results. Virtual flags $80 and $C0 identify expressions and aggregates. Offset 12 references the bytecode heading descriptor rather than a physical source field. The eight-slot capacity is not a guarantee that every push is guarded.

### Conditional scalar function

`FN_IF = 10` uses the ordinary `W_FN` encoding with three arguments. `FN_ARG1` routes the first argument through OREXPR; subsequent arguments use EXPR. The parser inherits SX_BARE from the enclosing expression context. A leading parenthesis is parsed as a condition group, not as the left operand of a subsequent comparison. `EXF_IF` copies the first branch type and width over the condition entry and delegates inference to EXF_COAL. `FN_DOIF` treats NULL, CHAR and numeric zero as false; for numeric conditions it tests the first two payload bytes. It selects the branch slot at offset 8 or 16 and delegates copying to FCO_GOT. Both branches have already been evaluated. Compatible numeric branches are promoted for projection as needed; CHAR width follows the wider branch.

### String search and trimming

`FN_TRIM = 11` takes three arguments; `FN_INSTR = 12` takes two or three. `FN_CATID = 13` is the internal concatenation function. `FN_DOTRIM` validates INT/CHAR/CHAR slots and adjusts the source pointer and length in place, without allocating SPOOL space. `EXF_TRIM` infers the third argument's storage width. `FN_DOINSTR` validates CHAR/CHAR and optional INT, scans candidate offsets using $CB/$CC and EI_LO/EI_HI, and returns a one-based INT position or zero. Empty searches match through LEN(s)+1; nonpositive starts are normalized to 1. EXI_FN infers a two-byte INT result. Both functions reuse the scalar-function zero-page workspace described in Appendix B.

## 8. Physical Database File Formats

Each table consists of NAME.SCH and NAME.DAT. Schema headers are 12 bytes followed by 16-byte descriptors, up to 15 columns and 252 bytes total. Data files contain fixed-stride records without a file header. Multi-byte integers are little-endian. Stored type codes are INT=1, REAL=2, CHAR=3. CHAR(n) stores a length byte followed by n bytes; embedded zero bytes are valid. REAL uses six-byte Atari BCD.

![Record format](images/record.svg)

The physical stride is `1 + ceil(N/8) + sum(field widths)` and must fit in one byte. The worked FAMILY example in Appendix C has stride 29 and a 60-byte schema. Persistent and virtual descriptors must not be confused.

## 9. Record Management and NULL Representation

Status 1 denotes a live record; 0 denotes a logically deleted record. For zero-based column c, the NULL bit is at byte `1 + floor(c/8)`, mask `1 << (c mod 8)`. A set bit denotes NULL independently of payload. INSERT builds ROWBUF and appends in CIO mode 9. AUTO assigns NEXT_ID+1 for NULL; a larger explicit value advances the counter. LAST_ID refers to a table counter. ROWCOUNT counts physical records, including deleted ones.

UPDATE and DELETE use mode 12 and NOTE/POINT to revisit records. DELETE clears status; VACUUM copies live records to temporary storage and rebuilds the data file, resetting ROWCOUNT but preserving NEXT_ID. There is no transaction journal. Interruptions may leave schema and data inconsistent.

## 10. Query Execution and Projection

EI_SELECT prepares schema and projection metadata, opens source and temporary files, scans or joins records, finalizes aggregation, flushes and reopens the result for consumption. COLBUF maps output positions to schema indexes. SELECT * copies the source record excluding status, replacing it with a two-byte diagnostic row number. Explicit projections remap NULL bits and evaluate virtual columns. Projected stride is `2 + ceil(M/8) + sum(widths)`; it has its own one-byte limit.

PROJBUF holds 1024 bytes. The ordinary scan flushes before an append whose resulting size is >=1024, so a 32-byte stride gives 31 records per batch. ES_FLUSH_PROJ dispatches to direct writing or sorting. IS_RUN consumes results for materialization; ES_DISP consumes them for output. LIMIT generally restricts consumption, not scanning or sorting. DISTINCT normalizes NULL payload and CHAR padding, sorts by visible values and suppresses adjacent duplicates; diagnostic row numbers are excluded. Grouped DISTINCT is deferred until final results.

Interactive output measures headings and displayed values; when their combined widths are less than 40, columns are separated by vertical bars. Wide results use compact formatting. Network results use a `*T` descriptor followed by CSV headings and rows; explicit file output supports TEXT and CSV.

## 11. Batched Join Algorithms

EJ_PRESWAP normalizes RIGHT JOIN to LEFT JOIN by exchanging source roles. EJ_SETUP merges schemas and adjusts field offsets for a combined NULL bitmap. EJ_BUILD constructs a combined record in READBUF, permitting the ordinary VM to operate on joined data. PRIBUF is 4096 bytes, SECBUF 2560 bytes and JKEY 256 bytes.

![Block nested-loop join](images/join.svg)

```text
for each primary batch:
    open secondary file
    for each secondary batch:
        for each live primary record:
            prepare key
            for each live secondary record:
                if matching (or CROSS JOIN):
                    mark primary matched
                    build combined record
                    apply WHERE; project or aggregate
    close secondary file
    for LEFT JOIN emit unmatched primary records
```

Temporary status 2 marks a matched primary record in RAM; it is never persisted. Match tracking precedes WHERE filtering. J_NULL2 constructs NULL-extended secondary fields. Batch capacity is floor(buffer bytes/stride). At stride 29, primary and secondary capacities are 141 and 88. For 1000 rows in each table, eight primary batches require approximately 8000 secondary record reads rather than 1,000,000 record-at-a-time reads; comparison complexity remains quadratic. UPDATE FROM reuses join infrastructure and stores NOTE positions in the sorting pages.

## 12. External Sorting

OB_SETUP resolves up to four sort keys. During the scan, result rows are written unsorted to the result file. After the scan, OB_SORTF reads them back in batches of up to 255 rows into $A000–$BAFF (PRIBUF, JKEY and SECBUF, idle by then). OBPL and OBPH contain parallel low/high pointer arrays; a Shell sort reorders pointers rather than moving records, and equal keys keep scan order. NULL sorts first ascending, last descending. Each sorted batch is merged with the complete previously sorted file, using MRGBUF for one previous-file record; equal keys favor the previous file, so the sort is stable. The same routine sorts GROUP BY phase 1 by the grouping keys. With LIMIT n and no DISTINCT, each merge stops after n rows, so ORDER BY … LIMIT n stays cheap on large results.

![Incremental merge](images/sort.svg)

The files alternate between SQLTEMP.TMP and SQLTMP2.TMP; GROUP BY phase 2 uses SQLTMP3.TMP and SQLTMP4.TMP. This is incremental merging, not balanced merging of independent runs. For K equal batches of B records, total writes are B*K*(K+1)/2 and previous-file reads B*K*(K-1)/2. For 1000 records at projected stride 32, the ordinary flush capacity is 31 and approximately 33 flushes are required. These are analytical estimates, not benchmarks.

## 13. Aggregation and Two-Phase Grouping

AG_FOLD accumulates directly for aggregate queries without GROUP BY. AG_VAL holds sixteen six-byte numeric accumulators; AG_CL/AG_CH hold counts, AG_NN tracks non-NULL values, AG_POFF references the 192-byte character pool, AG_REC maps slots to descriptors. SUM and AVG use REAL totals; COUNT uses a 16-bit count. MIN/MAX retain typed extrema. Empty input yields COUNT zero and NULL for other aggregates.

![Grouping phases](images/group.svg)

Phase 1 projects group keys and aggregate arguments, appending hidden grouping keys when needed, and sorts by group keys. GB_PASS reads the sorted file and retains one representative in GRPFIRST at $B000. Equal keys accumulate into one active accumulator set. GB_EMIT writes one record per group; the second file pair supports final ORDER BY. DISTINCT is disabled during phase 1 and enabled for final results if requested. Grouping memory is independent of group cardinality, but temporary storage scales with qualifying records.

## 14. Atari Floating-Point Integration

REAL uses six bytes: sign bit and biased base-100 exponent, then five packed BCD pairs. Examples: 3.14 = `40 03 14 00 00 00`; -32768 = `C2 03 27 68 00 00`. AFP ($D800) converts text; FASC ($D8E6) formats; FADD ($DA66), FSUB ($DA60), FMUL ($DADB), FDIV ($DB28) operate on FR0 and FR1. EW_I2R constructs BCD directly from integers; EW_PROMOTE handles mixed operands. EW_REAL_CMP compares normalized sign and magnitude bytes; negation changes sign except for zero.

![FP preservation](images/fp.svg)

EW_FPCALL saves ESAVED ($E4) and $E8–$ED in FPSV, calls the ROM through an indirect JMP trampoline, and restores state without changing carry. The ROM owns $D4–$FF; preserving all bytes would overwrite FR0. The wrapper preserves only live engine state. LBUFF at $0580 supports conversion text.

## 15. Memory Management and Buffer Reuse

Fixed addresses and execution-phase lifetimes replace general allocation. EI_SCH can expand through ROWBUF and EI_SCH2 after their previous contents are no longer needed: 12 + 46*16 = 748 bytes, ending at EI_SCH+$2EB ($96EB). JKEY, GRPFIRST and IS_SCH share $B000; SECBUF and IS_ROW share $B100. Sorting can occur while both join batches are live, so those buffers cannot be reused during a flush. CSV import uses $A000/$A100/$A200 for block, line and field. UPDATE FROM uses $9D00–$9FFF for NOTE positions. CIO calls may overwrite scratch state; reload authoritative values when necessary.

![Memory regions](images/memory.svg)

Appendices A and B provide the memory map. Reducing PRIBUF can make code space available but increases secondary scans: at stride 29, 4 KB holds 141 records, 3 KB holds 105. For 1000 primary records this changes eight scans to ten.

## 16. CIO and DOS Integration

CIOV is $E456. Eight IOCBs of 16 bytes begin at $0340; X selects channel offset 16*n. OPEN=3, GET RECORD=5, GET CHARS=7, PUT RECORD=9, PUT CHARS=11, CLOSE=12, delete=33, POINT=37, NOTE=38. Access modes: read 4, directory 6, write 8, append 9, update 12. Binary database records use character-block operations, not text record operations. EF_OPEN and EF_CLOS tail-call CIOV. J_GOT handles short final batches using separate EOF flags at $BC and $BE, preventing repeated final-sector processing. NOTE/POINT use opaque three-byte positions in ICAX3–5.

DOS 2.5 should be configured for at least six simultaneous files. DB_CHK checks address 1801 ($0709) when a D: device is selected. Appendix D lists channel ownership and IOCB fields.

## 17. SQL Script Processor

DOLOAD opens IOCB #2 and assembles statements into INBUF. LF and ATASCII EOL establish line boundaries; CR is discarded. SQL statements terminate with semicolons; physical newlines become spaces. Meta-commands terminate at line boundaries. The assembler tracks quotes: outside '...' or "..." it drops -- comments to the end of the line and ends a statement at a semicolon; inside quotes both are text. The tokenizer also treats -- outside a string as the end of the input, which gives comments at the prompt and over the network. Input beyond 254 bytes is discarded. Terminate SQL with semicolons and meta-commands with line endings; an unfinished statement at EOF is not executed.

DL_PROCESS invokes TOKRUN, PARSE and ENGINE. SQL errors echo the failing statement, close the script and return to the shell; earlier writes remain. .EXPECTERR sets DL_XE: the next error goes through DL_FAIL to DL_NEXT and the script continues, while a success (DL_OK) or EOF prints EXPECTED ERROR and stops the script. DL_LOOP_INIT clears DL_XE. DLM_SCR selects continuation. DLM_CALLMETA saves the stack pointer and sets DL_INMETA; PROMPT redirects through DLM_BACK to resume the script. Nested .LOAD terminates the active script. .QUIT inside a script closes the script; .PAUSE is bypassed when a network client is connected. AX_RUN optionally opens AUTORUN.SQL on the data device at startup. AUTORUN.SYS is a separate DOS binary startup mechanism.

## 18. FujiNet Networking Implementation

NETSRV uses IOCB #7 to open `N:TCP://:6502/` in mode 12. NT_ON and NT_CON represent local, listening and connected states. Only one active connection is supported. CIO handles listener control, accept, transmit and flush; direct SIO handles fresh status and reception to avoid blocking CIO reads. XIO 15 flushes, 65 accepts and 99 closes the client while preserving the listener.

![Network paths](images/network.svg)

SIOV=$E459, DCB=$0300, device $71, unit 1. Commands S and R retrieve status and data. DVSTAT at $02EA contains available byte count, connection status and error information. NT_RX at $0480 holds up to 128 bytes. NT_GETB consumes buffered bytes, polls status, reads min(available,128), and detects disconnection. NT_LINE assembles up to 254 bytes, ignores CR and terminates on LF or ATASCII EOL. It echoes locally and restores SLEN after CIO.

The protocol emits a complete SQL> ready line, consumes a command and returns output followed by another ready line. Network output uses CSV and CR LF; explicit XIO flushing establishes response boundaries. OF_DFLT restores network routing after explicit file output. .BYE and remote .QUIT disconnect only the client; .NET or local ESC during polling shuts down the listener. SQL errors do not ordinarily close IOCB #7. No authentication, encryption or concurrent execution is implemented.

### Column type descriptor generation

`ES_PRINT_HDR` calls `NT_THDR` before emitting headings. `NT_THDR` returns immediately unless `OF_CH = $70` (IOCB #7). It emits `*T`, iterates `ES_SCIIDX` from zero to `DISP_NCOLS-1`, separates entries with commas, and tail-calls FLUSH. `ES_COLEV` resolves EVEC directly from the display index for SELECT *, or via COLBUF for an explicit projection. Both descriptor and heading generation use this helper.

The type digit is the schema descriptor byte at offset 10 (INT=1, REAL=2, CHAR=3), not the expression VM type tag. For CHAR, offset 11 contains the stored size; subtracting one yields the width emitted after a hyphen. Numeric types omit the suffix. `DISP_NCOLS` uses GB_VIS for explicit projections, excluding hidden grouping keys. Virtual schema descriptors supply inferred types and widths for expressions and aggregates.

Header generation precedes the row loop, so a successful empty result emits metadata and headings. IS_RUN bypasses the display path for materialization; explicit OUTFILE sets the output channel to #6, suppressing the descriptor. The protocol remains line-oriented with CR LF, CSV values, status lines and SQL> ready markers.

## 19. Error Handling and Recovery

Tokenizer errors use RETLO/RETHI and T_ERR. Parser errors use ETYPE/EVAL/EPOS and restore PSP. ENGINE saves ESAVED; EERR preserves the error identifier, captures CIO status, closes channels 1,4,5,6, restores the stack and returns carry set. SELECT-specific paths own channel 3. Scripts own channel 2; networking owns channel 7. EERR requires an active ENGINE frame.

```asm
EERR:
    PHA
    JSR CIO_SCAN
    JSR EF_CLOS
    JSR EJ_CLOS4
    JSR OB_CLOS5
    JSR OF_CLOSE
    PLA
    LDX ESAVED
    TXS
    SEC
    RTS
```

CIO_SCAN examines channels 1–6, retaining EOF 136 provisionally but preferring the first other negative status. CIO_NF distinguishes file-not-found (170 or no captured status) from other device errors. Expression errors may yield NULL rather than abort. CSV import validates all input before insertion, but I/O failure during insertion is not transactional. Recovery of shell control does not imply rollback. External checks should verify schema signature, version, descriptor bounds, record status, CHAR lengths and DAT length = ROWCOUNT*STRIDE.

## 20. Building, Testing and Extending AntiqSQL

MADS 2.1.9 assembles the included modules into ANTIQSQL.XEX. Example release command:

```bat
mads ANTIQSQL.ASM -o:..\ANTIQSQL.XEX -l:antiqsql.lst -d:RELEASE=1
```

STAMP enables generated BUILDID.ASM. Release defaults are D1: for both devices. Use Altirra 65XE/130XE, BASIC disabled, DOS 2.5, and test both H: and D: devices. The assembler listing maps labels to addresses; use breakpoints at TOKRUN, PARSE, ENGINE, EERR, EW_EVAL, EJ_RUN, OB_FLUSH, GB_PASS and NT_GETB. Inspect each intermediate representation to locate the first incorrect state.

Adding a keyword requires preserving keyword ID agreement and range-based dispatch. Adding a scalar function requires recognition, argument tables, runtime dispatch, stack behavior and EXI_FN type/width inference. A new primary opcode additionally requires every bytecode walker to understand its encoding. Aggregates must support both direct and grouped accumulation. Persistent format changes require coordinated readers/writers and a version decision. Maintain calling contracts, carry conventions, buffer lifetimes and CIO ownership.

Successful tests on physical Atari hardware have also been reported by community testers; see the [project README](../../README.md#development--testing).

### Regression suite

| Scripts | Coverage |
|---|---|
| TESTSEL, TESTEXPR, TESTRWHR, TESTFN, TESTIF, TESTSTR | Projection and expressions |
| TESTJOIN, TESTLEFT, TESTRGHT, TESTCROS | Joins |
| TESTAGG, TESTGRP | Aggregation |
| TESTORD, TESTEXTR, TESTDIST, TESTLIM | Sorting and result consumption |
| TESTUPD, TESTUPJ, TESTDEL, TESTVAC, TESTIS | Modification and materialization |
| TESTSCR, TESTIMP | Scripts and interchange |
| TESTWIDE, TESTWMAX | Table and result width boundaries |
| CREATFAM, CARDDEMO | Integration demonstrations |

Test input, token, bytecode, stack, stride, bitmap and buffer boundaries using disposable tables. Test combined JOIN/GROUP/ORDER/LIMIT queries. CARDDEMO should produce 52 deck records and two disjoint five-card hands. Tests are functional scripts, not measured code coverage. `Tools/Regression.pl` runs the deterministic subset over TCP and compares the output with the hand-verified `Tools/golden_tests.txt` reference. TESTFN, CARDDEMO and CREATFAM are excluded from that automated comparison.

## Appendix A — Complete memory map

```text
LOW BUFFERS $8F00-$9CFF  (LOBUF = OBPL-$E00; every address is LOBUF+offset)
------------------------------------------------------------------------
The block is page-aligned and keeps this internal layout wherever LOBUF is:
code uses #>INBUF, #>READBUF etc. as pointer high bytes, and EI_SCH may run
on into ROWBUF / EI_SCH2.
$8F00-$8FFF INBUF     input line / one .LOAD statement (raw text)
$9000-$90FF TOKBUF    token records, 4 bytes each [type, sub, start, len]
$9100-$91FF OBUF      output line (OUTC/FLUSH); OUTC keeps 2 bytes for EOL/CRLF
$9200-$92D8 PLAN      parse plan (layout in PARSE.ASM):
            PL_CMD, PL_FLAGS, (2 unused bytes), PL_NCOL, PL_NVAL, PL_CLEN,
            PL_WHERE, PL_NTAB, PL_TABS (4x4), PL_COLS (16x3), PL_VALS (16),
            PL_CODE (128 bytes of bytecode, shared by select expressions,
            aggregates, WHERE, ON, UPDATE SET)
$92D9-$92DF pad
$92E0-$92EF FNAME     "D1:NAME.EXT"+$9B
$92F0-$92FB SCHBUF    CREATE header scratch
$92FC-$930B (free)
$930C-$931B ALIASTAB  (built by SELECT, unused by JOIN)
$931C-$931F (free)
$9320-$933F COLBUF    projection map COLBUF[j] = column record index (32);
                      CREATE: one column record
$9340-$939F AG_VAL    aggregate accumulators, 6 bytes x 16 slots
$93A0-$93AF AG_CL     aggregate counts lo
$93B0-$93BF AG_CH     aggregate counts hi
$93C0-$93CF AG_NN     "value seen" flags
$93D0-$93DF AG_POFF   CHAR MIN/MAX offset in AG_CPOOL
$93E0-$93EF AG_REC    slot -> virtual column index
$93F0-$93FF (free)
$9400-$95FF EI_SCH    the schema the statement works on (SCH1 for .SCHEMA).
                      SELECT appends virtual column records (expressions,
                      aggregates) after the real ones; with a JOIN the merged
                      T1+T2 schema (<= 30 cols) comes first.  Worst case
                      12 + 46*16 bytes, ending $96EB.  Runs into ROWBUF and
                      SCH2 on purpose: neither is needed by then.
$9500-$95FF ROWBUF    INSERT row; UPDATE new row
$9600-$96FF EI_SCH2   JOIN / UPDATE..FROM: second table's schema while merging
$9700-$97FF READBUF   current source row (scan); combined row (JOIN);
                      result row (display, GROUP BY phase 2, INSERT..SELECT)
$9800-$983F EWSTK     expression stack, 8 slots x 8 bytes:
                      [type][6 value bytes][spare]; type 0 NULL, 1 INT
                      (+1/+2), 2 CHAR (+1/+2 pointer, +3 length), 3 REAL (+1..+6)
$9840-$98FF AG_CPOOL  CHAR MIN/MAX values, [len][chars] (192 bytes)
$9900-$9CFF PROJBUF   result rows before they go to the result file (1KB)


HIGH BUFFERS $9D00-$BC1F  (directly above the low buffers)
---------------------------------------------------------
$9D00-$9DFF OBPL      ORDER BY: sort row pointers lo  | UPDATE..FROM: T1 row
$9E00-$9EFF OBPH      ORDER BY: sort row pointers hi  | positions (NOTE bytes,
$9F00-$9FFF MRGBUF    ORDER BY: merge row             | 255 rows)
                      DISTINCT: the previous output row
$A000-$AFFF PRIBUF    JOIN / UPDATE..FROM: T1 batch (4KB, whole rows)
                      .IMPORT: CSV block $A000, line $A100, field $A200
$B000-$B0FF JKEY      JOIN: current T1 key
            GRPFIRST  GROUP BY phase 2: first row of the current group
            IS_SCH    INSERT/CREATE ... SELECT: target schema
$B100-$BAFF SECBUF    JOIN: T2 batch (2.5KB)
            IS_ROW    INSERT/CREATE ... SELECT: target row being built
$BB00-$BBFF SPOOL     strings built by UPPER/LOWER/CHR/|| (emptied per
                      expression evaluation)
$BC00-$BC1F (free, 32 bytes)
$BC20-      GR.0 display list and screen (OS)

The $B000 / $B100 areas are time-shared: the join uses them during the scan;
GROUP BY phase 2 and INSERT/CREATE ... SELECT use them only after the scan.
```

Code segment: $2800–$8EFF (one load segment; allocated boundary). Occupied endpoints and free capacity are listed in Chapter 2. An immediate VBI (VBI_NOATTRACT, via VVBLKI) zeroes ATRACT ($004D) every frame; .QUIT restores the previous VVBLKI before exiting to DOS. Display begins at $BC20 in the documented configuration.

## Appendix B — Zero-page allocation

Unallocated application zero-page bytes are $80, $82, $9E and $BD. Shell output uses $83–$84, $8A–$8E; $87–$89 hold the tokenizer error code and source span. ENGFUNC scratch uses $85–$86, $90–$92 and $BF–$CA. Other shell scratch is routine-dependent.

```text
Engine SELECT / WHERE (ENGINE.ASM) -- $93-$9D
$93/$94   ES_PBUSED  PROJBUF fill count
$95       ES_PSTRIDE projected row stride
$96       ES_RCOL    projected column count (incl. hidden GROUP BY keys)
$97/$98   ES_ROWNUM  source row counter
$99       EWPC       expression bytecode PC
$9A       EWSP       expression stack pointer (slots)
$9B       ES_SCIIDX  display column iterator
$9C/$9D   ES_PROJP   pointer into PROJBUF
$9E       (free)

Engine shared -- $9F-$A1
$9F       EI_SZ      field size / offset scratch
$A0/$A1   EI_LO EI_HI  16-bit scratch, ptr_b in string compare

JOIN (ENGJOIN.ASM) -- $A2-$B1
$A2/$A3   J_PP       current T1 row in PRIBUF (UPDATE..FROM too)
$A4/$A5   J_SP       current T2 row in SECBUF; schema-merge source pointer
$A6/$A7   J_PE       end of the T1 batch
$A8/$A9   J_SE       end of the T2 batch
$AA-$AD   J_T0-J_T3  scratch
$AE-$B1   J_Q0-J_Q3  EJ_TOKEQ scratch

ORDER BY (ENGORDER.ASM) -- $B2-$B5
$B2/$B3   OB_PA      row A for OB_CMP
$B4/$B5   OB_PB      row B for OB_CMP

INSERT/CREATE ... SELECT (ENGINSEL.ASM) -- $B6-$B9
$B6/$B7   IS_P       target column record
$B8/$B9   IS_Q       second record (duplicate-name check)

$BA/$BB   FASCP      start of the FASC string (copy of INBUFF; ENGSELECT, ENGFUNC)

$BC       JG_EOF     J_GOT short-read flag, T1 batch (ENGUTIL.ASM)
$BE       JG_EOF+2   same for the T2 batch
$BD       (free)

Scalar functions (ENGFUNC.ASM; equates in ENGINE.ASM) -- $BF-$CA, $90-$92, $85/$86
$BF FN_PTOP, $C0 FN_I, $C1 FN_ID, $C2 FN_N, $C3 FN_B, $C4 FN_BX, $C5 FN_T,
$C6 FN_S, $C7 FN_L, $C8 FN_D, $C9 FN_VL, $CA FN_VH, $90 FN_SX, $91 FN_SGN,
$92 FN_LZ, $85/$86 FN_V (EW_DO_FN dispatch vector)

Tokenizer + scratch -- $CB-$D1
$CB/$CC   SRC        tokenizer source pointer; INSERT EI_SCHIDX/EI_SRST;
                     EI_FINDTOK; WHERE-operator / function local pointer
$CD/$CE   OUT        tokenizer output pointer; INSERT EI_SRLN/EI_VTOK, EI_DST
$CF       IDX        tokenizer scan position
$D0       SLEN       tokenizer source length (line length)
$D1       OPOS       tokenizer write offset; LIKE star_vp
$D2-$D5              WHERE operator scratch (MUL/DIV/LIKE), nothing live across

Tokenizer -- $D4-$E1 (overlaps FP ZP; live only during TOKRUN)
$D4/$D5 RETLO/RETHI, $D6/$D7 KP, $D8/$D9 WP, $DA COUNT, $DB TSUB,
$DC TSTART, $DD TLEN, $DE KWID, $DF QCH, $E0/$E1 KWBASE

Parser / engine -- $E2-$ED (INSIDE FP ZP)
$E2 PT, $E3 PSP, $E4 DEPTH/ESAVED (engine saved SP), $E5 ETYPE, $E6 EVAL,
$E7 EPOS, $E8 TMPA/EROW, $E9 TMPB/ENULL, $EA TMPC/ECOFF, $EB JT/ECIDX,
$EC/$ED PVEC/EVEC (schema record pointer)
EW_FPCALL saves/restores $E4 and $E8-$ED around every FP ROM call.

FP ROM work area -- $D4-$FF
FR0 $D4-$D9, FRE $DA-$DF, FR1 $E0-$E5, FR2 $E6-$EB, FRX $EC, EEXP $ED,
NSIGN $EE, ESIGN $EF, FCHRFLG $F0, DIGRT $F1, CIX $F2, INBUFF $F3/$F4,
ZTEMP1 $F5/$F6, ZTEMP4 $F7/$F8, ZTEMP3 $F9/$FA, RADFLG $FB, FLPTR $FC/$FD,
FPTR2 $FE/$FF.
```

Table entry: name token, alias token, join kind, ON offset. Column entry: kind, name token, extra. Value entries reference literal tokens or UPDATE bytecode. $FF denotes absent optional references.

## Appendix C — Persistent and intermediate file formats

```text
NAME.SCH - Schema File
-----------------------
12-byte header + one 16-byte record per column.  At most 15 columns
(12 + 15*16 = 252 bytes, inside the 255-byte schema read).

HEADER (12 bytes):
  Offset  Size  Field          Description
  0       1     MAGIC0         'S'
  1       1     MAGIC1         'Q'
  2       1     VERSION        1
  3       1     NCOL           number of columns (1-15)
  4       1     NULL_BYTES     null bitmap bytes per row = ceil(NCOL/8)
  5       1     STRIDE         row size: 1 (status) + NULL_BYTES + sum of sizes
                               (at most 255)
  6       2     ROWCOUNT       rows in NAME.DAT, little-endian, live AND
                               deleted.  INSERT / INSERT..SELECT add to it,
                               DELETE leaves it, .VACUUM resets it to the
                               number of live rows.
  8       2     NEXT_ID        last AUTO value issued, little-endian (starts
                               0).  A NULL into an AUTO column stores
                               NEXT_ID+1 and keeps it; an explicit value is
                               stored as given and NEXT_ID is raised to it if
                               larger.  .VACUUM does not change it.
  10      2     RESERVED       0

COLUMN RECORD (16 bytes each):
  Offset  Size  Field          Description
  0       10    NAME           uppercase, space-padded
  10      1     TYPE           1 = INT, 2 = REAL, 3 = CHAR
  11      1     SIZE           stored bytes: INT 2, REAL 6, CHAR(n) n+1
  12      1     OFFSET         byte offset of the column FROM THE START OF THE
                               ROW (the status byte is offset 0, so the first
                               column is at 1 + NULL_BYTES)
  13      1     FLAGS          bit 0 = AUTO (INT only)
  14      2     RESERVED       0
In memory SELECT also builds virtual records after the real ones (flag byte
$80 = expression, $C0 = aggregate, [14]/[15] = aggregate slot / kind); those
are never written to disk.  CREATE TABLE ... AS SELECT writes plain records
(flags 0) built from them.


NAME.DAT - Data File
--------------------
Fixed-length rows of STRIDE bytes, no header.  INSERT appends (CIO mode 9);
DELETE and UPDATE rewrite rows in place (mode 12 + NOTE/POINT); .VACUUM
rewrites the whole file.

ROW (STRIDE bytes):
  Offset        Size         Field     Description
  0             1            STATUS    1 = live, 0 = deleted (by DELETE;
                                       removed by .VACUUM)
  1             NULL_BYTES   NULLMAP   bit (c AND 7) of byte 1 + c/8 set =
                                       column c is NULL (its data bytes are 0)
  1+NULL_BYTES  ...          DATA      columns at their OFFSETs

Column data:
  INT  : 2 bytes, signed little-endian
  REAL : 6 bytes, Atari BCD float (FR0 format, written by AFP, shown by FASC)
  CHAR : n+1 bytes: [len][chars][$00 padding to n]; len 0..n, longer values
         are cut.  "HELLO" in CHAR(10) = 05 48 45 4C 4C 4F 00 00 00 00 00.
         Nothing scans for terminators; len is the length.


SELECT RESULT FILES (SQLTEMP.TMP and friends)
---------------------------------------------
Every SELECT writes its result rows to a temp file, then reads them back to
display them (or, for INSERT/CREATE ... SELECT, to append them to the target).
Files are rewritten each time and left on disk.
  SQLTEMP.TMP  result; with ORDER BY / DISTINCT / GROUP BY, the unsorted rows
  SQLTMP2.TMP  ORDER BY: sorted batches are merged ping-pong between SQLTMP2
  SQLTMP4.TMP  and SQLTMP4; the result is whichever holds the last merge
  SQLTMP3.TMP  GROUP BY: one row per group (phase 2), unsorted; its ORDER BY
               sort ping-pongs between SQLTMP4 and SQLTMP2
.VACUUM also uses SQLTEMP.TMP for its copy.

RESULT ROW (DISP_STRIDE bytes):
  Offset      Size      Field
  0           2         ROW_NUM   source row number (diagnostic only; nothing
                                  reads it back - DELETE/UPDATE use NOTE/POINT)
  2           NB        NULLMAP   bit j = result column j is NULL
  2+NB        ...       DATA      the columns, packed in order

SELECT *:     NB = the table's NULL_BYTES; the row is the source row without
              its status byte (column offsets = schema OFFSET + 1).
Column list:  NB = ceil(ES_RCOL / 8); each column's bytes follow the previous
              one's (sizes from its record: INT 2, REAL 6, CHAR width+1).
              Expressions and aggregates use the type/width worked out for them.
GROUP BY:     GROUP BY keys that are not selected are appended as hidden
              columns after the visible ones (never displayed).  In the
              phase-1 file an aggregate column holds the aggregate's ARGUMENT
              for that row; the phase-2 file holds the final values.


INTO OUTFILE FILES
------------------
SELECT ... INTO OUTFILE('name', TEXT|CSV) writes D1:NAME (name uppercased,
as given - no extension added).  One header line of column names, then one
line per row, lines ending CR LF.
  TEXT  columns padded to the widest entry (header included) and separated
        by |, last column unpadded; NULL written as NULL; values as the
        screen shows them
  CSV   fields separated by ','; CHAR values in double quotes with embedded
        quotes doubled; NULL is an empty field


CSV FILES FOR .IMPORT
---------------------
.IMPORT file table appends the rows of a CSV file (on the .DRIVE device) to an
existing table.
  Lines     end with ATASCII EOL ($9B), LF, or CR LF.  Blank lines are skipped.
            Lines longer than 255 characters are cut.
  Header    line 1 is skipped if its fields are exactly the column names
            (any case), as INTO OUTFILE ... CSV writes them.
  Fields    one per column, in order, separated by ','.  "..." quotes a field
            ("" inside a quoted field = one ").  Spaces around a field are
            dropped.  A field cannot span lines.
  Values    empty field -> NULL (an AUTO column gets the next id);
            "" -> empty string in a CHAR column, NULL in INT / REAL;
            INT [+|-]digits in -32768..32767; REAL anything the FP ROM reads
            completely (-3.5, 1E5); CHAR the text, cut to the column width.
            An explicit AUTO value raises NEXT_ID.
  Checking  every line is checked before anything is written.  The first bad
            line stops the import with LINE n: NOT ENOUGH COLUMNS,
            TOO MANY COLUMNS or TYPE MISMATCH IN col, and NOTHING IMPORTED.
  Result    n ROWS IMPORTED; the .SCH row count and NEXT_ID are updated.
So a table exported with INTO OUTFILE('x', CSV) imports back unchanged.

WORKED EXAMPLE
--------------
CREATE TABLE FAMILY (ID INT AUTO, NAME CHAR(10), TVSHOW CHAR(13));

FAMILY.SCH header:   'S','Q',1,3,1,29, 0,0, 0,0, 0,0
  STRIDE = 1 (status) + 1 (null byte) + 2 (ID) + 11 (NAME) + 14 (TVSHOW) = 29
Column records:
  "ID        " type 1 size 2  offset 2  flags 1 (AUTO)
  "NAME      " type 3 size 11 offset 4  flags 0
  "TVSHOW    " type 3 size 14 offset 15 flags 0

INSERT INTO FAMILY VALUES (NULL, 'SIMPSONS', 'THE SIMPSONS');
  NEXT_ID 0 -> 1, ROWCOUNT 0 -> 1.  FAMILY.DAT row:
  byte 0      $01                         live
  byte 1      $00                         no NULLs
  bytes 2-3   $01 $00                     ID = 1
  bytes 4-14  $08 "SIMPSONS" $00 $00      NAME
  bytes 15-28 $0C "THE SIMPSONS" $00      TVSHOW

DELETE FROM FAMILY WHERE ID = 1;   byte 0 becomes $00 (ROWCOUNT stays 1)
.VACUUM FAMILY                     the row is dropped, ROWCOUNT = 0, NEXT_ID 1
```

## Appendix D — CIO allocation and operating-system interfaces

```text
CIO CHANNELS
------------
#0 $0340  E: screen editor (OS, always open)
#1 $0350  engine file I/O: .SCH read/write, .DAT read / append (mode 9) /
          update (mode 12 for DELETE, UPDATE), .SCHEMA directory, DROP's
          delete; GROUP BY phase 2 reads the phase-1 file here
#2 $0360  .LOAD script (open for the whole script)
#3 $0370  SELECT result file: written during the scan, read for display;
          VACUUM's copy; INSERT/CREATE ... SELECT reads the result here
#4 $0380  JOIN / UPDATE..FROM: second table's .DAT, reopened per T1 batch
#5 $0390  ORDER BY merge: reads the previous sorted file; .IMPORT reads the CSV
#6 $03A0  INTO OUTFILE text file
#7 $03B0  .NET: FujiNet N: TCP listener / client (NETSRV.ASM); OF_FLUSH writes
          to it while a client is connected (OF_CH); EERR never closes it
EERR saves the CIO status, then closes #1, #3, #4, #5 and #6.
```

IOCB offsets 0–15: ICHID, ICDNO, ICCOM, ICSTA, ICBAL, ICBAH, ICPTL, ICPTH, ICBLL, ICBLH, ICAX1–ICAX6. CIOV=$E456; SIOV=$E459; DCB=$0300; DVSTAT=$02EA; HATABS=$031A; CH=$02FC.

## Appendix E — Implementation limits and resource budgets

| Resource | Capacity |
|---|---|
| Interactive input | 117 characters, one logical line |
| Script/network input | 254 bytes |
| Tokens | 62 |
| Bytecode | 128 bytes |
| VM stack | 8 x 8 bytes |
| Parenthesis depth | 8 |
| Stored columns | 15 |
| Table name | 8 characters |
| Column name | 10 characters |
| Record stride | 255 bytes |
| Schema | 252 bytes |
| INT | -32768 to 32767 |
| Join sources | 2 |
| ORDER BY keys | 4 |
| Projection buffer | 1024 bytes |
| Primary / secondary batch | 4096 / 2560 bytes |
| String pool | 256 bytes |
| Aggregate CHAR pool | 192 bytes |
| TCP clients | 1 |
| TCP port | 6502 |
| Receive buffer | 128 bytes |

### Engine error identifiers

| Symbol | Hex value |
|---|---|
| `EM_NOCOL` | `$0001` |
| `EM_STRIDE` | `$0002` |
| `EM_NOTBL` | `$0003` |
| `EM_VALCNT` | `$0004` |
| `EM_BADCOL` | `$0005` |
| `EM_JOIN` | `$0006` |
| `EM_GROUP` | `$0007` |
| `EM_SELFUP` | `$0008` |
| `EM_TYPE` | `$0009` |
| `EM_TBLX` | `$000A` |
| `EM_DUPCOL` | `$000B` |
| `EM_MANYCOL` | `$000C` |

Physical capacities are not guarantees that all boundary combinations are supported.
