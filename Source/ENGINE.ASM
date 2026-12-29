; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; ENGINE.ASM - SQL engine: execute a parsed plan against .SCH/.DAT files.
; Included by ANTIQSQL.ASM after PARSE.ASM.
;
; Entry:  JSR ENGINE -> carry clear = OK, carry set = error (A = EM_ code;
;         0 means CIO error, all other IOCB channels are closed by EERR).
; Dispatches on PL_CMD (the statement keyword stored by the parser):
;   CREATE -> ECREATE (ENGCREATE.ASM)
;   DROP   -> EDROP   (ENGCREATE.ASM)
;   INSERT -> EINSERT (ENGINSERT.ASM)
;   SELECT -> EI_SELECT (ENGSELECT.ASM, with ENGJOIN/ENGWHERE/ENGEXPR etc.)
;   DELETE -> EDELETE (ENGDEL.ASM)
;   UPDATE -> EUPDATE (ENGUPD.ASM)
;
; Error escape: any sub-routine calls JMP EERR (with A = EM_ code) to close
; all open file channels and return carry set to our caller in one step.
; EERR unwinds the 6502 stack using the SP saved in ESAVED at entry.
;
; This file also defines all shared ZP equates, buffer addresses, error codes,
; and includes the five sub-files (ENGCREATE .. ENGWHERE).  The other engine
; files (ENGJOIN, ENGREAL, ENGEXPR, ...) are included by ANTIQSQL.ASM after the
; shell data.
; =============================================================================

; --- engine zero page (parser ZP reused; parse is complete when we run) ---
; Parser and engine share ZP $E2-$ED because they never run concurrently.
; The engine aliases each parser name to a more descriptive engine name.
EVEC   = $EC           ; /$ED  dispatch vector (= PVEC, safe to reuse after parse)
EROW   = $E8           ; stride accumulator / scratch (= TMPA)
ENULL  = $E9           ; null bytes per row (= TMPB)
ECOFF  = $EA           ; current column data offset within row (= TMPC)
ECIDX  = $EB           ; column loop index (= JT)
ESAVED = $E4           ; saved SP for error escape (= DEPTH)

; --- CIO IOCB #1 for file I/O (IOCB #0 is the E: screen, opened by the OS) ---
; CIO (Central I/O) is called via CIOV ($E456) with X = channel * $10.
; IOCB base = $340; each channel is $10 bytes, so IOCB #1 = $350.
; Before calling CIOV: set IC1COM (command), IC1BAL/H (buffer), IC1BLL/H (len),
; IC1AX1/2 (aux: open mode and device type).  On return, N set = error.
CIOB1  = $10           ; LDX value to select IOCB #1 for CIOV
IC1COM = $352          ; (ICCOM $342 + $10)
IC1BAL = $354          ; (ICBAL $344 + $10)
IC1BAH = $355
IC1BLL = $358          ; (ICBLL $348 + $10)
IC1BLH = $359
IC1AX1 = $35A          ; (ICAX1 $34A + $10)
IC1AX2 = $35B
C_OPEN   = 3
C_CLOSE  = 12
C_DELETE = 33          ; XIO delete (Atari DOS 2.x / Altirra H: device)

; --- scratch after the PLAN block ---
; Offsets from LOBUF (ANTIQSQL.ASM).  PLAN layout ends at PLAN+217; the rest
; of that page up to FNAME is pad.
FNAME  = LOBUF+$3E0    ; CIO filename: "H1:NAME.EXT" + $9B, max 16 bytes
SCHBUF = LOBUF+$3F0    ; SCH file header scratch, 12 bytes
COLBUF   = LOBUF+$420  ; CREATE: one column record (16 bytes)
                       ; SELECT: projection map, up to 32 entries
ALIASTAB = LOBUF+$40C  ; alias->schema table: 4 entries × 4 bytes each
                       ; each entry: [alias_tok(1), name_tok(1), sch_lo(1), sch_hi(1)]
                       ; alias_tok=$FF means slot unused; name_tok used for bare-name match

; --- engine error codes (returned in A from ENGINE, displayed by ENG_EMSG) ---
; Each code maps to a message string in ENGWHERE.ASM's EMSGLO/EMSGHI tables.
; EM_CIO (0) is special: means a CIO call failed; ENG_EMSG also prints the
; CIO status byte (from CIO_SCAN which EERR runs before closing channels).
EM_NOCOL  = 1          ; CREATE TABLE: no columns defined
EM_STRIDE = 2          ; ROW TOO WIDE: table row over 254 bytes, result row over 255
EM_NOTBL  = 3          ; DROP TABLE: schema file not found
EM_VALCNT = 4          ; INSERT: value count doesn't match column count
EM_BADCOL = 5          ; INSERT: named column not found in schema
EM_JOIN   = 6          ; JOIN form not supported / bad ON clause
EM_GROUP  = 7          ; plain column beside an aggregate (not a GROUP BY key)
EM_SELFUP = 8          ; UPDATE t ... FROM t (self-join UPDATE not supported)
EM_TYPE   = 9          ; UPDATE / INSERT..SELECT: value type does not fit the column
EM_TBLX   = 10         ; CREATE TABLE .. AS SELECT: table already exists
EM_DUPCOL = 11         ; CREATE TABLE .. AS SELECT: two columns with one name
EM_MANYCOL = 12        ; CREATE TABLE .. AS SELECT: more than 15 columns
                       ; EM_CIO = 0: CIO failed

; --- INSERT buffers and zero-page scratch ---
; $CB-$D1 are tokenizer ZP (SRC, OUT, IDX, SLEN, OPOS); all free when ENGINE runs.
; Several INSERT routines alias the same byte to different names depending on
; which phase is active (they never run concurrently):
;   EI_SCHIDX/$CB: schema column search index (EI_FINDCOL scope)
;   EI_SRCP_L/$CB: EI_MUL10ADD 2-byte temp lo (EI_PUT_INT scope)
;   EI_SRST/$CC:   saved RST across EI_NAMEEQ (EI_FINDCOL scope)
;   EI_SRCP_H/$CC: EI_MUL10ADD 2-byte temp hi (EI_PUT_INT scope)
;   EI_SRLN/$CD:   saved RLN across EI_NAMEEQ (EI_FINDCOL scope)
;   EI_VTOK/$CD:   value token offset (EI_VLOOP scope)
EI_SCH    = LOBUF+$500  ; INSERT schema buffer (= META.ASM's SCH1)
EI_SCH2   = LOBUF+$700  ; second schema buffer for LASTID(tablename) (= META.ASM's SCH2)
ROWBUF    = LOBUF+$600  ; INSERT row buffer (between SCH1 and SCH2)
EI_SCHIDX = $CB         ; schema column search index (EI_FINDCOL scope)
EI_SRCP_L = $CB         ; EI_MUL10ADD 2-byte temp, low  (same byte, different scope)
EI_SRST   = $CC         ; saved RST across EI_NAMEEQ calls in EI_FINDCOL
EI_SRCP_H = $CC         ; EI_MUL10ADD 2-byte temp, high (same byte, different scope)
EI_SRLN   = $CD         ; saved RLN across EI_NAMEEQ calls in EI_FINDCOL
EI_VTOK   = $CD         ; value token offset  (EI_VLOOP scope; same byte, different scope)
EI_DST    = $CE         ; destination byte offset within ROWBUF
EI_LO     = $A0         ; 16-bit int parse low byte
EI_HI     = $A1         ; 16-bit int parse high byte
EI_SZ     = $9F         ; field size / copy count / name-compare scratch
; EI_STRIDE = EROW ($E8), EI_NCOL = ECOFF ($EA), EI_VIDX = ECIDX ($EB)

; SELECT-phase ZP ($93-$9D; outside both the CIOV-trashed $CB-$D1 and FP $D4-$FF)
ES_PBUSED_L = $93   ; projbuf fill count low
ES_PBUSED_H = $94   ; projbuf fill count high
ES_PSTRIDE  = $95   ; projected row stride
ES_SCIIDX   = $9B   ; column iterator
ES_PROJP    = $9C   ; /$9D  ZP ptr into PROJBUF
ES_RCOL     = $96   ; expanded column count after T.* expansion
ES_ROWNUM_L = $97   ; source .DAT row counter lo
ES_ROWNUM_H = $98   ; source .DAT row counter hi

; WHERE evaluator ZP (EW_EVAL called only during ES_SCAN)
EWPC   = $99        ; WHERE bytecode program counter
EWSP   = $9A        ; WHERE evaluation stack pointer

; Scalar-function scratch (ENGFUNC.ASM), in zero page for short code.  $80-$CA
; survives FP ROM calls, which ROUND and FN_TEXT make while these are live.
FN_PTOP = $BF       ; next free byte in SPOOL (EW_EVAL resets it per expression)
FN_I    = $C0       ; name-table scan index in FN_PARSE
FN_ID   = $C1       ; current function id
FN_N    = $C2       ; argument count
FN_B    = $C3       ; EWSTK slot index of the first argument (= result slot)
FN_BX   = $C4       ; FN_B * 8: byte offset of the first argument in EWSTK
FN_T    = $C5       ; scratch: char/byte count, SPOOL start position
FN_S    = $C6       ; scratch: type/size for inference, INSTR f length
FN_L    = $C7       ; scratch: string length, decimal count
FN_D    = $C8       ; scratch: FN_TEXT digit, TRIM mode, INSTR position
FN_VL   = $C9       ; FN_TEXT INT value lo; TRIM character
FN_VH   = $CA       ; FN_TEXT INT value hi; INSTR last position
FN_SX   = $90       ; saved X in FN_PUT
FN_SGN  = $91       ; sign byte of REAL ($00 positive, $80 negative) in ROUND
FN_LZ   = $92       ; nonzero after the first nonzero digit (FN_TEXT)
FN_V    = $85       ; /$86 dispatch vector for EW_DO_FN's JMP (FN_V)
EWT_NULL = 0        ; stack slot type: null
EWT_INT  = 1        ; stack slot type: 16-bit signed integer
EWT_CHAR = 2        ; stack slot type: CHAR string (LO/HI=ptr, slot+3=len)
EWT_REAL = 3        ; stack slot type: REAL (6-byte BCD at slot+1; ENGREAL.ASM)
EW_OPMAX = 22       ; opcodes W_COL(1)..W_NULL(20), W_FN(21); 0=W_END handled before dispatch
EWSTK  = LOBUF+$900 ; WHERE eval stack: 8 slots × 8 bytes

READBUF = LOBUF+$800 ; source row read buffer (page-aligned; 256 bytes, EWSTK follows)
PROJBUF = LOBUF+$A00 ; 1024-byte projection spool buffer

; --- Atari OS Floating-Point ROM ($D800-$DFFF, always present) ---
AFP    = $D800          ; ASCII->FR0: reads LBUFF starting at CIX; C=1 on overflow
FASC   = $D8E6          ; FR0->ASCII: writes printable string to LBUFF
LBUFF  = $0580          ; FP ROM line buffer: AFP reads from here, FASC writes here
FASCP  = $BA            ; /$BB copy of INBUFF after FASC (start of its string; a
                        ; negative number's '-' sits at LBUFF-1)
FR0    = $D4            ; FP register 0, 6 bytes ($D4-$D9); shared with RETLO/RETHI (safe during engine)
CIX    = $F2            ; FP ROM index into LBUFF (safe during engine)
FRE    = $DA           ; 6-byte FP scratch ($DA-$DF)
FR1    = $E0           ; 6-byte FP accumulator 1 ($E0-$E5)
FR2    = $E6           ; 6-byte FP scratch ($E6-$EB)
FLPTR       = $FC      ; 2-byte FP load/store pointer ($FC-$FD)


; =============================================================================
; ENGINE  Execute the parsed plan.  Called after a successful PARSE.
; Input:  PL_CMD = statement keyword id; full plan in PLAN.
; Output: carry clear = OK; carry set = error (A = EM_ code, 0 for CIO error).
; Saves the stack pointer in ESAVED so EERR can unwind from anywhere inside.
; =============================================================================
ENGINE:
    TSX
    STX ESAVED          ; save SP so EERR can unwind the stack from deep inside any sub-call
    LDA PL_CMD          ; statement id written by PARSE (K_SELECT..K_DROP = 1-7)
    CMP #K_CREATE
    BNE EN_NOTCREATE
    JSR ECREATE         ; CREATE TABLE -> write .SCH and empty .DAT (ENGCREATE.ASM)
    CLC
    RTS
EN_NOTCREATE:
    CMP #K_DROP
    BNE EN_NOTDROP
    JSR EDROP           ; DROP TABLE -> delete .SCH and .DAT (ENGCREATE.ASM)
    CLC
    RTS
EN_NOTDROP:
    CMP #K_INSERT
    BNE EN_NOTINSERT
    JSR EINSERT         ; INSERT INTO -> append one row to .DAT (ENGINSERT.ASM)
    CLC
    RTS
EN_NOTINSERT:
    CMP #K_SELECT
    BNE EN_NOTSEL
    JSR EI_SELECT       ; SELECT -> scan, project, sort, display (ENGSELECT.ASM + others)
    CLC
    RTS
EN_NOTSEL:
    CMP #K_DELETE
    BNE EN_NOTDEL
    JMP EDELETE         ; marks rows deleted in place (ENGDEL.ASM); returns carry clear
EN_NOTDEL:
    JMP EUPDATE         ; only UPDATE is left (PARSE rejects ALTER); carry clear

; EERR  Error escape: snapshot CIO status, close all engine IOCBs, restore the
;       6502 stack to ENGINE's entry frame, and return carry set to ENGINE's caller.
; Input:  A = EM_ error code (0 = CIO error; in that case CIO_SCAN finds which
;             channel failed and what the error code was).
; Output: carry set; A preserved for the caller to decode.
; Never returns to its own caller.
EERR:
    PHA                 ; save EM_ code across the close calls below
    JSR CIO_SCAN        ; scan IOCB #1-#6 status bytes before closing (preserves the error)
    JSR EF_CLOS         ; close IOCB #1 (engine's main file channel; harmless if already closed)
    JSR LS_CLOS         ; close IOCB #3 (result file; harmless if not open)
    JSR EJ_CLOS4        ; close IOCB #4 (JOIN second table; harmless if not open)
    JSR OB_CLOS5        ; close IOCB #5 (ORDER BY merge file; harmless if not open)
    JSR OF_CLOSE        ; close IOCB #6 (INTO OUTFILE; redirects output back to screen)
    PLA
    LDX ESAVED          ; stack pointer saved at ENGINE entry
    TXS                 ; abandon all nested call frames back to ENGINE entry
    SEC                 ; signal error to ENGINE's caller
    RTS

; =============================================================================
; Split sub-files (included in assembly order)
; =============================================================================
    icl 'ENGCREATE.ASM'
    icl 'ENGINSERT.ASM'
    icl 'ENGUTIL.ASM'
    icl 'ENGSELECT.ASM'
    icl 'ENGWHERE.ASM'
