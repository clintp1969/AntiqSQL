; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; META.ASM - Shell meta-commands, all starting with '.'.
; Included by ANTIQSQL.ASM after ENGINE.ASM.
;
; Entry points (all reachable from DOMETA in this file or from DLM_* in ENGSCR):
;   DOMETA       dispatch '.command arg' (called from ANTIQSQL.ASM TK3A path)
;   DOSCHEMA     .SCHEMA [table]  -- display schema or list all tables
;   DOLOAD       .LOAD filename   -- read and execute a SQL script file
;   OUTDEC16     16-bit decimal output helper (used by DOSCHEMA, ENGINE)
;   EF_GETN      read N bytes from IOCB #1 (engine file I/O)
;   LF_OPEN/CLOS/GETC/GETN  IOCB #2 wrappers (for DOLOAD script reading)
;   LS_OPEN/CLOS/PUTN/GETN  IOCB #3 wrappers (for SELECT result file)
;
; DOLOAD reads SQL statements terminated by ';' (statements may span multiple
; lines; newlines become spaces within a statement).  Lines starting with '.'
; are meta-commands processed by ENGSCR.ASM without tokenizing.
; Accepts $9B (Atari EOL), $0A (Unix LF), or $0D$0A (CR LF) as line endings.
; =============================================================================

; --- persistent schema buffers (255 bytes each) ---
; 255 bytes covers 12-byte header + 15 columns * 16 bytes = 252 bytes (max schema).
; SCH1 is the same address as EI_SCH in ENGINE.ASM.
SCH1   = EI_SCH         ; schema buffer 1 (255 bytes), ENGINE.ASM
SCH2   = EI_SCH2        ; schema buffer 2 (255 bytes), ENGINE.ASM
SCHBSZ = 255            ; max bytes to read per schema read

; CIO GET CHARS (C_PUTCH is in ANTIQSQL.ASM)
C_GETC = 7

; --- IOCB #2 for script reading in DOLOAD (keeps IOCB #1 free for ENGINE) ---
CIOB2  = $20            ; LDX #CIOB2 selects IOCB #2 for CIOV
IC2COM = $362           ; IOCB #2 command
IC2BAL = $364           ; IOCB #2 buffer address low
IC2BAH = $365
IC2BLL = $368           ; IOCB #2 buffer length low
IC2BLH = $369

; --- IOCB #3 for SELECT SQLTEMP.TMP (IOCB #2 stays open for DOLOAD .LOAD) ---
CIOB3  = $30            ; LDX #CIOB3 selects IOCB #3 for CIOV
IC3COM = $372
IC3BAL = $374
IC3BAH = $375
IC3BLL = $378
IC3BLH = $379

; Reused ZP slots (all free when meta-commands run, parse phase is complete):
;   RST=$88, RLN=$89, MSGP=$83/$84, EVEC=$EC/$ED, ECIDX=$EB

; =============================================================================
; DOMETA  Entry when first token is T_SYM '.'.
; Dispatches to DOSCHEMA, DOLOAD or .QUIT based on tok1 (command name).
; Anything else goes to DLM_IACT (ENGSCR.ASM) for .PRINT/.PAUSE etc.
;
; Token layout in TOKBUF (4 bytes each):
;   tok0 offset  0: T_SYM '.' start len
;   tok1 offset  4: command name (T_ID expected)
;   tok2 offset  8: argument (table name or filename, if any)
; =============================================================================
DOMETA:
    LDA TOKBUF+4        ; tok1 TYPE: must be T_ID for a valid meta-command name
    CMP #T_ID
    BNE DM_UNK

    ; --- try SCHEMA ---
    LDA TOKBUF+6        ; tok1 START
    STA RST
    LDA TOKBUF+7        ; tok1 LEN
    STA RLN
    LDA #<SCHCMD
    STA MSGP
    LDA #>SCHCMD
    STA MSGP+1
    JSR DM_MCMD
    BEQ DM_GOSCHEMA

    ; --- try LOAD ---
    LDA TOKBUF+6
    STA RST
    LDA TOKBUF+7
    STA RLN
    LDA #<LOADCMD
    STA MSGP
    LDA #>LOADCMD
    STA MSGP+1
    JSR DM_MCMD
    BEQ DM_GOLOAD

    ; --- try QUIT ---
    LDA TOKBUF+6
    STA RST
    LDA TOKBUF+7
    STA RLN
    LDA #<QUITCMD
    STA MSGP
    LDA #>QUITCMD
    STA MSGP+1
    JSR DM_MCMD
    BEQ DM_GOQUIT


DM_UNK:
    JMP DLM_IACT        ; .PRINT/.PAUSE handled here; else "UNKNOWN META-COMMAND"

DM_GOSCHEMA:
    JMP DOSCHEMA
DM_GOLOAD:
    JMP DOLOAD
DM_GOQUIT:
    LDA NT_CON          ; network client active: .QUIT = .BYE, stay in network mode
    BEQ DM_Q0           ; no client: proceed with normal quit
    LDA #0
    STA DLM_SCR         ; NT_BYE resumes at PROMPT via DLM_CONT
    JMP NT_BYE
DM_Q0:
    ; delete SQLTEMP.TMP and SQLTMP2-4.TMP on the .TEMP device (errors ignored)
    LDA #0
    STA OB_BASE         ; OB_FNAME index 0..3 = SQLTEMP, SQLTMP2, 3, 4
    LDA #3
    STA CI
DM_QDEL:
    LDA CI
    JSR OB_FNAME        ; FNAME = .TEMP device + temp file name
    JSR EF_DEL
    DEC CI
    BPL DM_QDEL
	JSR EXIT_NOATTRACT
    JMP (DOSVEC)        ; exit to DOS

; =============================================================================
; DM_MCMD  Compare the token text at INBUF[RST-1..RST+RLN-2] (uppercased)
; against the zero-terminated reference string at MSGP.
; Returns: Z=1 exact match, Z=0 no match.
; =============================================================================
DM_MCMD:
    LDY #0
DM_MC1:
    LDA (MSGP),Y        ; next char of reference string (zero-terminated)
    BEQ DM_MC_END       ; NUL = end of reference; check whether input is also done
    LDA RLN
    BEQ DM_MC_NO        ; input shorter than reference: no match
    LDX RST
    DEX                 ; RST is 1-based; convert to 0-based index
    LDA INBUF,X
    JSR TOUPPER         ; uppercase the input char for case-insensitive compare
    CMP (MSGP),Y        ; reference is already uppercase (see SCHCMD etc.)
    BNE DM_MC_NO
    INC RST             ; advance input pointer
    DEC RLN             ; one fewer input char remaining
    INY
    JMP DM_MC1
DM_MC_END:
    LDA RLN             ; Z=1 if both exhausted = match
    RTS
DM_MC_NO:
    LDA #$FF            ; ensure Z=0: no match
    RTS

; --- command-name constants ---
SCHCMD:  dta c'SCHEMA',0
LOADCMD: dta c'LOAD',0
QUITCMD: dta c'QUIT',0

; --- shared message strings ---
METAUNK_MSG:  dta c'UNKNOWN META-COMMAND',0
METAARG_MSG:  dta c'MISSING ARGUMENT',0
METANF_MSG:   dta c'FILE NOT FOUND',0
METABAD_MSG:  dta c'NOT A VALID SCHEMA FILE',0

; =============================================================================
; DOSCHEMA  Read NAME.SCH into SCH1 and display its contents.
; Input: tok2 (TOKBUF offset 8) = table name token; if absent, lists all tables.
; Builds "device:NAME.SCH" in FNAME via EFNAME, opens IOCB #1 for read (mode 4).
; Displays: version, column count, stride, null-bitmap bytes, row count, next_id,
; then a header line and one line per column.
; =============================================================================
SCHMSG:   dta c'TABLE: ',0
STATMSG:  dta c'  COLS: ',0
STRDMSG:  dta c'  STRIDE: ',0
ROWMSG:   dta c'  ROWS: ',0
COLHDR:   dta c'  #  NAME        TYPE    SZ  OFS',0
OFSMSG:   dta c'  ',0
TINT:     dta c'INT ',0
TINTID:   dta c'INT*',0
TREAL:    dta c'REAL',0
TCHAR:    dta c'CHAR',0
VERMSG:   dta c'  VER:',0
NULLBMSG: dta c'  NULLB:',0
NEXTIDMSG: dta c'  NEXT_ID:',0

DOSCHEMA:
    LDA TOKBUF+8        ; tok2 TYPE: T_END if no argument was given
    CMP #T_END
    BEQ DS_NOARG
    CMP #T_ERR
    BEQ DS_NOARG        ; treat tokenizer error on arg as "no argument"

    LDA #8              ; tok2 is at TOKBUF offset 8
    LDY #<SCHEXT        ; ".SCH" extension
    LDX #>SCHEXT
    JSR EFNAME

    LDA #4              ; mode 4: read
    JSR EF_OPEN
    BPL DS_READ
    JSR CIO_SCAN        ; save the CIO status before closing
    JSR EF_CLOS
    JSR CIO_NF          ; print "FILE NOT FOUND" or "CIO ERROR nnn"
    JMP PROMPT

DS_NOARG:
    JMP DS_LIST         ; no argument: list all tables on .DRIVE device

DS_READ:
    LDA #<SCH1
    LDY #>SCH1
    LDX #<SCHBSZ        ; 255 bytes = max schema size
    JSR EF_GETN
    JSR EF_CLOS

    ; validate magic bytes SCH1[0]='S', SCH1[1]='Q'
    LDA SCH1+0
    CMP #'S'
    BEQ DS_SQOK
    JMP DS_BAD          ; not a valid .SCH file
DS_SQOK:
    LDA SCH1+1
    CMP #'Q'
    BEQ DS_QQOK
    JMP DS_BAD
DS_QQOK:

    ; "SCHEMA: TABLENAME"
    LDA #<SCHMSG
    LDY #>SCHMSG
    JSR OUTS
    LDA TOKBUF+10       ; tok2 START
    STA RST
    LDA TOKBUF+11       ; tok2 LEN
    STA RLN
    JSR DS_OUTSUP
    JSR FLUSH

    ; Line 1: "  VER:n  COLS:n  STRIDE:n"
    LDA #<VERMSG
    LDY #>VERMSG
    JSR OUTS
    LDA SCH1+2          ; version
    JSR OUTDEC
    LDA #<STATMSG
    LDY #>STATMSG
    JSR OUTS
    LDA SCH1+3          ; ncol
    JSR OUTDEC
    LDA #<STRDMSG
    LDY #>STRDMSG
    JSR OUTS
    LDA SCH1+5          ; stride
    JSR OUTDEC
    JSR FLUSH
    ; Line 2: "  NULLB:n  ROWS:nnnnn"
    LDA #<NULLBMSG
    LDY #>NULLBMSG
    JSR OUTS
    LDA SCH1+4          ; null bitmap bytes per row
    JSR OUTDEC
    LDA #<ROWMSG
    LDY #>ROWMSG
    JSR OUTS
    LDA SCH1+6          ; row count lo
    STA EI_LO
    LDA SCH1+7          ; row count hi
    STA EI_HI
    JSR OUTDEC16
    JSR FLUSH
    ; Line 3: "  NEXT_ID:n"
    LDA #<NEXTIDMSG
    LDY #>NEXTIDMSG
    JSR OUTS
    LDA SCH1+8          ; next_id lo
    STA EI_LO
    LDA SCH1+9          ; next_id hi
    STA EI_HI
    JSR OUTDEC16
    JSR FLUSH

    ; column header
    LDA #<COLHDR
    LDY #>COLHDR
    JSR OUTSF

    ; EVEC = first 16-byte column record (SCH1+12: after 12-byte header)
    LDA #<(SCH1+12)
    STA EVEC
    LDA #>(SCH1+12)
    STA EVEC+1
    LDA #0
    STA ECIDX           ; column index 0..ncol-1

DS_COL:
    LDA ECIDX
    CMP SCH1+3          ; SCH1+3 = ncol; loop while ECIDX < ncol
    BCC DS_BODY
    JMP PROMPT          ; all columns listed
DS_BODY:
    LDA #' '
    JSR OUTC
    JSR OUTC            ; two leading spaces
    LDA ECIDX
    CLC
    ADC #1              ; display column number 1-based
    JSR OUTDEC
    LDA #' '
    JSR OUTC
    JSR OUTC

    ; name: bytes 0-9 (space-padded, print all 10)
    LDY #0
DS_NM:
    LDA (EVEC),Y
    JSR OUTC
    INY
    CPY #10
    BCC DS_NM
    LDA #' '
    JSR OUTC

    ; column type: byte 10 of the column record (1=INT, 2=REAL, 3=CHAR)
    LDY #10
    LDA (EVEC),Y
    CMP #1
    BEQ DS_INT
    CMP #2
    BEQ DS_REAL
DS_CHAR:                ; anything else (3 or unrecognised): display as CHAR
    LDA #<TCHAR
    LDY #>TCHAR
    JSR OUTS
    JMP DS_SZ
DS_INT:
    LDY #13             ; byte 13 = FLAGS; bit 0 = AUTO
    LDA (EVEC),Y
    BEQ DS_INT_PLAIN    ; FLAGS = 0: plain INT
    LDA #<TINTID        ; FLAGS nonzero (bit 0 = 1): INT with AUTO-increment
    LDY #>TINTID
    JSR OUTS
    JMP DS_SZ
DS_INT_PLAIN:
    LDA #<TINT
    LDY #>TINT
    JSR OUTS
    JMP DS_SZ
DS_REAL:
    LDA #<TREAL
    LDY #>TREAL
    JSR OUTS
DS_SZ:
    ; size: byte 11 of column record (stored byte width: INT=2, REAL=6, CHAR(n)=n+1)
    LDA #' '
    JSR OUTC
    JSR OUTC
    LDY #11
    LDA (EVEC),Y
    JSR OUTDEC
    ; offset: byte 12 of column record (byte offset within the row data)
    LDA #<OFSMSG
    LDY #>OFSMSG
    JSR OUTS
    LDY #12
    LDA (EVEC),Y
    JSR OUTDEC
    JSR FLUSH

    ; advance EVEC by 16 to the next column record
    LDA EVEC
    CLC
    ADC #16
    STA EVEC
    LDA EVEC+1
    ADC #0
    STA EVEC+1
    INC ECIDX
    JMP DS_COL

DS_BAD:
    LDA #<METABAD_MSG
    LDY #>METABAD_MSG
    JSR OUTSF
    JMP PROMPT

; =============================================================================
; DS_LIST  .SCHEMA with no argument: list all *.SCH files on .DRIVE as table names.
; Uses CIO mode 6 (directory listing) on IOCB #1; GET RECORD reads one entry per call.
; =============================================================================
DS_LIST:
    LDX #0              ; copy SCHPAT ("H1:*.SCH",$9B) into FNAME
DS_LCP:
    LDA SCHPAT,X
    STA FNAME,X
    CMP #$9B            ; $9B = Atari EOL: end of filename
    BEQ DS_LCP_END
    INX
    CPX #15             ; FNAME is 16 bytes; leave room for $9B
    BCC DS_LCP
DS_LCP_END:
    JSR DEV_DRV         ; patch "H1:" to the current .DRIVE device
    LDA #<TABLSMSG
    LDY #>TABLSMSG
    JSR OUTSF
    LDA #6              ; mode 6: directory listing
    JSR EF_OPEN
    BMI DS_LIST_ERR
DS_LIST_LOOP:
    LDA #<INBUF
    STA IC1BAL
    LDA #>INBUF
    STA IC1BAH
    LDA #80             ; max bytes per directory entry
    STA IC1BLL
    LDA #0
    STA IC1BLH
    LDA #C_GETREC       ; GET RECORD: one directory entry
    STA IC1COM
    LDX #CIOB1
    JSR CIOV
    BMI DS_LIST_EOF     ; EOF or error
    LDA IC1BLL          ; bytes read
    BEQ DS_LIST_LOOP    ; 0 bytes = empty entry: skip it
    STA RLN
    LDA #1
    STA RST
    JSR OUTSRC
    JSR FLUSH
    JMP DS_LIST_LOOP
DS_LIST_EOF:
    JSR EF_CLOS
    JMP PROMPT
DS_LIST_ERR:
    JSR CIO_SCAN        ; status before the close
    JSR EF_CLOS
    JSR CIO_NF          ; FILE NOT FOUND, or CIO ERROR nnn
    JMP PROMPT

TABLSMSG: dta c'TABLES:',0
SCHPAT:   dta c'H1:*.SCH',$9B

; DS_OUTSUP  Print RLN chars from INBUF[RST-1..] uppercased.
; Used by DOSCHEMA to print the table name from the token text.
DS_OUTSUP:
    LDX RLN
    BEQ DS_OUTSUPX
    LDY RST
    DEY
DS_OUTS1:
    LDA INBUF,Y
    JSR TOUPPER
    JSR OUTC
    INY
    DEX
    BNE DS_OUTS1
DS_OUTSUPX:
    RTS

; =============================================================================
; OUTDEC16  Print the 16-bit value in EI_LO/EI_HI as decimal (0-65535).
; Algorithm: for each power of 10 (10000, 1000, 100, 10, 1), count how many
; times it fits by repeated 16-bit subtraction.  Leading zeros are suppressed.
; Divisors are the 16-bit lo/hi pairs in I2R_PWL/I2R_PWH (ENGREAL.ASM).
;
; Inputs: EI_LO/EI_HI = 16-bit value (destroyed by the routine).
; =============================================================================
OUTDEC16:
    LDA #0
    STA DFLG            ; DFLG = 0: no non-zero digit printed yet
    LDX #0              ; X = divisor index (0=10000, 1=1000, 2=100, 3=10, 4=ones)
OD16LP:
    CPX #4
    BEQ OD16ONES        ; index 4: remainder in EI_LO is the ones digit
    LDA #0
    TAY                 ; Y = quotient (digit count) for this power of 10
OD16SUB:
    ; 16-bit subtraction: EI_LO/EI_HI -= I2R_PWL/PWH[X]
    LDA EI_LO
    SEC
    SBC I2R_PWL,X
    STA EI_LO
    LDA EI_HI
    SBC I2R_PWH,X
    BCC OD16RESTORE     ; borrow: one too many subtractions
    STA EI_HI
    INY                 ; one more fits
    JMP OD16SUB
OD16RESTORE:
    ; EI_LO was stored but EI_HI was not on the failed pass: restore EI_LO only.
    LDA EI_LO
    CLC
    ADC I2R_PWL,X
    STA EI_LO
    TYA                 ; digit count for this position
    ORA DFLG
    BEQ OD16SKIP        ; leading zero: suppress it
    TYA
    ORA #'0'            ; to ASCII digit
    JSR OUTC
    LDA #$FF
    STA DFLG            ; suppress leading zeros from here on
OD16SKIP:
    INX
    JMP OD16LP
OD16ONES:
    LDA EI_LO           ; ones digit is the remaining value (always printed)
    ORA #'0'
    JMP OUTC

; =============================================================================
; DOLOAD  Open a SQL script file and execute each statement.
;
; Statements end with ';'.  They may span multiple lines: newlines ($9B, $0A)
; become spaces within a statement.  $0D (CR) is stripped.  "--" comments are
; stripped to end-of-line.  Lines whose first non-space char is '.' are
; meta-commands passed to DLM_RUN (ENGSCR.ASM) without tokenizing.
; An error stops the script unless .EXPECTERR came before the statement (DL_XE);
; then the script continues, and a success (or EOF) stops it with EXPECTED ERROR.
;
; Uses IOCB #2 for reading the script, keeping IOCB #1 free for ENGINE's
; .SCH/.DAT file I/O while the script is open.
; ECIDX ($EB) is reused here as a 1-byte "previous char" register to detect
; the "--" comment start; it is safe because the engine is not running.
; DL_LEN stores the current statement length since SLEN ($D0) may be clobbered
; by CIOV during ENGINE execution.
;
; The filename may contain '.' (e.g. LOAD.SQL), so we build it from raw INBUF
; characters rather than using EFNAME (which uses token text with no dot).
; =============================================================================
DOLOAD:
    LDA TOKBUF+8        ; tok2 (filename) TYPE: must be present
    CMP #T_END
    BEQ DL_NOARG
    CMP #T_ERR
    BEQ DL_NOARG

    JSR DL_FNAME

    LDA #4              ; mode 4: read
    JSR LF_OPEN
    BPL DL_LOOP_INIT
    JSR CIO_SCAN        ; save CIO status before closing
    JSR LF_CLOS         ; close even on failed open
    JSR CIO_NF          ; print "FILE NOT FOUND" or "CIO ERROR nnn"
    JMP PROMPT

DL_NOARG:
    LDA #<METAARG_MSG
    LDY #>METAARG_MSG
    JSR OUTSF
    JMP PROMPT

DL_LOOP_INIT:
    LDA #0
    STA SLEN            ; statement accumulator starts empty
    STA ECIDX           ; ECIDX reused as "previous char" for '--' detection
    STA DL_Q            ; not inside a quoted string
    STA DL_XE           ; no .EXPECTERR pending

; --- read one byte from the script file ---
DL_BYTE:
    JSR LF_GETC
    BCC DL_GETC_OK
    JMP DL_EOF          ; EOF or error
DL_GETC_OK:
    LDX DL_Q
    BNE DL_NOTSEMI      ; inside quotes ';' is text
    CMP #';'
    BNE DL_NOTSEMI
    LDX SLEN
    BEQ DL_GOTS         ; empty statement
    LDX INBUF
    CPX #'.'
    BEQ DL_STORE        ; ';' inside a '.' meta-command line is plain text
DL_GOTS:
    JMP DL_GOTSTMT      ; ';' ends a SQL statement
DL_NOTSEMI:
    CMP #$9B            ; Atari EOL: end of line
    BEQ DL_NEWLINE
    CMP #$0A            ; Unix LF: also end of line
    BEQ DL_NEWLINE
    CMP #$0D            ; carriage return (CR LF line endings): strip and re-read
    BEQ DL_BYTE
    ; quotes: inside '...' or "..." a '-' or ';' is text, not a comment or end
    LDX DL_Q
    BNE DL_QT
    CMP #$27
    BEQ DL_QO
    CMP #$22
    BEQ DL_QO
    ; check for '--' line comment start
    CMP #'-'
    BNE DL_STORE
    LDA ECIDX           ; previous char
    CMP #'-'
    BNE DL_STORE_MINUS  ; only one '-': store it normally
    DEC SLEN            ; remove the first '-' already stored
    JMP DL_SKIP_EOL     ; discard rest of line
DL_STORE_MINUS:
    LDA #'-'
    BNE DL_STORE        ; always
DL_QO:
    STA DL_Q            ; opening quote: remember which kind
    BNE DL_STORE        ; always
DL_QT:
    CMP DL_Q
    BNE DL_STORE        ; text inside the quotes
    LDX #0
    STX DL_Q            ; the matching closing quote
DL_STORE:
    STA ECIDX           ; remember current char (for '--' detection on next byte)
    LDX SLEN
    CPX #254            ; INBUF is 256 bytes; keep 2 spare for safety
    BCS DL_BYTE         ; buffer full: discard this char (line too long)
    STA INBUF,X
    INC SLEN
DL_NXB:
    JMP DL_BYTE
DL_SKIP_EOL:
    JSR LF_GETC
    BCC DL_SKIP_OK
    JMP DL_EOF          ; EOF in comment: end of script
DL_SKIP_OK:
    CMP #$9B
    BEQ DL_SKIP_DONE    ; end of comment
    CMP #$0A
    BNE DL_SKIP_EOL
DL_SKIP_DONE:
    LDA #0
    STA ECIDX           ; clear previous-char after a newline
    JMP DL_BYTE
DL_NEWLINE:
    LDA #0
    STA ECIDX           ; reset previous-char across a newline
    LDA SLEN
    BEQ DL_NXB          ; empty buffer: no space needed before first real char
    LDA INBUF
    CMP #'.'
    BEQ DL_GOTSTMT      ; a '.' meta-command line ends at the newline (not ';')
    LDA #' '            ; newline within a SQL statement -> space continuation
    LDX SLEN
    STA INBUF,X
    INC SLEN
    JMP DL_BYTE

; --- execute the accumulated statement in INBUF (SLEN bytes) ---
DL_GOTSTMT:
    LDA SLEN
    BEQ DL_NXB          ; empty statement

DL_PROCESS:
    LDA SLEN
    STA DL_LEN          ; save SLEN: CIOV inside ENGINE may clobber $D0 (= SLEN)
    LDA INBUF
    CMP #'.'
    BNE DL_SQL
    JMP DLM_RUN         ; first char is '.': dispatch as meta-command (ENGSCR.ASM)
DL_SQL:
    ; set up tokenizer pointers
    LDA #<INBUF
    STA SRC
    LDA #>INBUF
    STA SRC+1
    LDA #<TOKBUF
    STA OUT
    LDA #>TOKBUF
    STA OUT+1
    LDA #<KWTAB
    STA KWBASE
    LDA #>KWTAB
    STA KWBASE+1
    JSR TOKRUN
    LDA RETHI
    BEQ DL_RETHI_OK
    ; tokenizer error: print and stop
    JSR DL_ECHO
    LDA #<DLTOKERR_MSG
    LDY #>DLTOKERR_MSG
    JSR OUTSF
    JMP DL_FAIL
DL_RETHI_OK:
    LDA RETLO
    BEQ DL_NEXT         ; no tokens (blank after tokenizing)
    JSR PARSE
    BCC DL_PARSE_OK
    ; parse error: stop
    JSR DL_ECHO
    LDA #<DLSYNMSG
    LDY #>DLSYNMSG
    JSR OUTSF
    JMP DL_FAIL
DL_PARSE_OK:
    JSR ENGINE
    BCC DL_OK           ; success
    ; engine error
    PHA
    JSR DL_ECHO
    PLA
    TAX
    JSR ENG_EMSG        ; message (+ CIO status number), flushed
    JMP DL_FAIL

; Success: fine unless .EXPECTERR was pending, which makes it a test failure.
DL_OK:
    LDA DL_XE
    BEQ DL_NEXT
    JSR DL_ECHO
DL_UNMET:
    LDA #<DLXEMSG
    LDY #>DLXEMSG
    JSR OUTSF
    JMP DL_STOP

; Error (already reported): continue if .EXPECTERR was pending, else stop.
DL_FAIL:
    LDA DL_XE
    BEQ DL_STOP
    DEC DL_XE

DL_NEXT:
    LDA #0
    STA SLEN            ; reset accumulator for the next statement
    STA ECIDX           ; reset previous-char tracker
    STA DL_Q            ; an unclosed quote ends with its statement
    JMP DL_BYTE

DL_EOF:
    LDA DL_XE
    BNE DL_UNMET        ; .EXPECTERR with no statement after it
DL_STOP:
    JSR LF_CLOS
    JMP PROMPT

; DL_ECHO  Echo the failing statement (INBUF, DL_LEN chars) on its own line.
; Flushes any partial output first so the echo starts on a fresh line.
; Used by the tokenizer-error, parse-error, and engine-error paths in DOLOAD.
DL_ECHO:
    LDA OLEN
    BEQ DL_ECHO1
    JSR FLUSH
DL_ECHO1:
    LDA #1
    STA RST
    LDA DL_LEN
    STA RLN
    JSR OUTSRC
    JMP FLUSH

DL_LEN: dta 0
DL_Q:   dta 0           ; quote char while inside a quoted string, else 0
DL_XE:  dta 0           ; 1 = .EXPECTERR: the next SQL statement must fail
DLXEMSG: dta c'EXPECTED ERROR',0

; =============================================================================
; DL_FNAME  Build "device:FILENAME\9B" in FNAME from raw INBUF characters.
; The filename starts at INBUF[tok2.START-1] (tok2.START is in TOKBUF+10).
; Length = SLEN - tok2.START + 1 (the characters from tok2.START to end of line).
; This avoids EFNAME (which uses token text) because filenames may contain '.'
; Characters are uppercased; stops at FNAME+15 to leave room for $9B.
; DEV_DRV is called first to place the device prefix ("H1:" etc.) in FNAME[0..2].
; =============================================================================
DL_FNAME:
    JSR DEV_DRV         ; device prefix ("H1:", "D1:", etc.)
    LDA TOKBUF+10       ; tok2 START (1-based position in INBUF)
    STA RST
    LDA SLEN
    SEC
    SBC TOKBUF+10       ; SLEN - tok2.START = chars from tok2 to end of buffer
    CLC
    ADC #1              ; +1: include the first char of tok2 (1-based to length)
    STA RLN             ; RLN = filename length
    LDX #3              ; start writing at FNAME[3] (after the 3-char device prefix)
DL_FN1:
    LDA RLN
    BEQ DL_FN2          ; all chars written
    CPX #15             ; FNAME is 16 bytes: positions 0-14 + $9B at 15
    BCS DL_FN2          ; reached the safety limit
    LDY RST
    DEY                 ; RST is 1-based: convert to 0-based for INBUF indexing
    LDA INBUF,Y
    JSR TOUPPER
    STA FNAME,X
    INX
    INC RST
    DEC RLN
    JMP DL_FN1
DL_FN2:
    LDA #$9B            ; Atari EOL terminates the FNAME string
    STA FNAME,X
    RTS

; =============================================================================
; EF_GETN  Read X bytes from IOCB #1 into buffer at A(lo)/Y(hi).
; Returns CIO status in A; short reads return positive status.
; =============================================================================
EF_GETN:
    STA IC1BAL
    STY IC1BAH
    TXA
    STA IC1BLL
    LDA #0
    STA IC1BLH
    LDA #C_GETC
    STA IC1COM
    LDX #CIOB1
    JMP CIOV

; =============================================================================
; LF_OPEN / LF_CLOS / LF_GETC  IOCB #2 wrappers for DOLOAD script reading.
; Using IOCB #2 keeps IOCB #1 free so ENGINE can open .SCH/.DAT files while
; the script file is still open.
; LF_OPEN: A = CIO access mode (4=read); FNAME must be set before calling.
;          Returns CIO status in A.
; LF_CLOS: close IOCB #2.
; LF_GETC: read 1 byte into LDCHR. Returns C=0, A=byte on success; C=1 on EOF.
; =============================================================================
LF_OPEN:
    LDX #CIOB2          ; A = access mode (4=read)
    JMP CIO_OPEN

LF_CLOS:
    LDX #CIOB2
    JMP CIO_CLOS

LF_GETC:
    LDA #<LDCHR
    STA IC2BAL
    LDA #>LDCHR
    STA IC2BAH
    LDA #1
    STA IC2BLL
    LDA #0
    STA IC2BLH
    LDA #C_GETC
    STA IC2COM
    LDX #CIOB2
    JSR CIOV
    BMI LF_GETC_ERR     ; EOF or error
    LDA LDCHR
    CLC
    RTS
LF_GETC_ERR:
    SEC
    RTS

; =============================================================================
; LS_OPEN / LS_CLOS / LS_PUTN / LS_GETN  IOCB #3 wrappers for the SELECT
; result file (SQLTEMP.TMP and friends).  IOCB #3 is separate from IOCB #2
; (DOLOAD script) so both can be open simultaneously during ".LOAD ... SELECT".
; LS_OPEN: A = CIO access mode (8=write, 4=read, 9=append); uses FNAME.
; LS_PUTN: A(lo)/Y(hi) = buffer; X = byte count. Writes X bytes.
; LS_GETN: A(lo)/Y(hi) = buffer; X = byte count. Returns status in A.
; =============================================================================
LS_OPEN:
    LDX #CIOB3          ; A = access mode (4=read, 8=write, 9=append)
    JMP CIO_OPEN

LS_CLOS:
    LDX #CIOB3
    JMP CIO_CLOS

; LS_PUTN  Write X bytes at A(lo)/Y(hi) to IOCB #3.
; Uses C_PUTCH: no EOL appended; raw binary rows written as-is.
LS_PUTN:
    STA IC3BAL
    STY IC3BAH
    TXA
    STA IC3BLL
    LDA #0
    STA IC3BLH
    LDA #C_PUTCH
    STA IC3COM
    LDX #CIOB3
    JMP CIOV

; LS_GETN  Read X bytes from IOCB #3 into buffer at A(lo)/Y(hi).
; Returns CIO status in A.
LS_GETN:
    STA IC3BAL
    STY IC3BAH
    TXA
    STA IC3BLL
    LDA #0
    STA IC3BLH
    LDA #C_GETC
    STA IC3COM
    LDX #CIOB3
    JMP CIOV

; LDCHR: 1-byte buffer for LF_GETC single-byte reads.
; Must not be in a ZP location that CIOV might clobber.
LDCHR: dta 0

DLSYNMSG:  dta c'SYNTAX ERROR IN SCRIPT',0
DLTOKERR_MSG: dta c'TOKEN ERROR IN SCRIPT',0
