; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; ANTIQSQL.ASM - AntiqSQL v1.0, a standalone SQL shell (no BASIC), Atari DOS executable
;
; Load from DOS 2.x: L (binary load) H1:ANTIQSQL.XEX - it runs automatically.
; Prompts "SQL>", then tokenizes, parses and runs each statement.  Lines that
; start with '.' are meta-commands (.SCHEMA, .LOAD, .QUIT to exit to DOS ...);
; "M 2800" from the DOS menu restarts the shell.
;
; Tokenizer: TOKCORE.ASM (token record format documented there).
; Parser:    PARSE.ASM (plan layout and grammar documented there).
; Zero page: shell $80-$92, engine $93-$A1, tokenizer $CB-$E1, parser $E2-$ED
; (all free without BASIC).  $D4-$FF is also the OS FP ROM's work area, so
; nothing that must survive FASC/AFP may live there.  Full map: MEMMAP.TXT.
; =============================================================================

    icl 'TOKEQU.ASM'

; --- default device for .DRIVE and .TEMP ---
; Plain build: H1: (Altirra H: device).  Distribution build for real hardware:
;   mads ANTIQSQL.ASM -o:..\ANTIQSQL.XEX -l:antiqsql.lst -d:RELEASE=1   -> D1:
; Build\buildrelease.bat makes the RELEASE build.  The banner shows which one this is.
    .ifndef RELEASE
DEFDRV = 'H'
    .else
DEFDRV = 'D'
    .endif

; --- OS ---
DOSVEC = $000A         ; DOS entry vector; JMP (DOSVEC) exits to DOS
CIOV   = $E456         ; CIO entry: LDX #channel_offset; STA ICCOM,X; JSR CIOV
ICCOM  = $0342         ; IOCB #0 command (E: screen editor, opened by the OS at boot)
ICBAL  = $0344         ; IOCB #0 buffer address low
ICBAH  = $0345         ;   buffer address high
ICBLL  = $0348         ; IOCB #0 buffer length low (bytes read/written on return)
ICBLH  = $0349         ;   buffer length high (usually 0 for reads up to 255 bytes)
ICAX1  = $034A         ; IOCB #0 AUX1 (open mode); index with X for other IOCBs
ICAX2  = $034B         ; IOCB #0 AUX2
C_GETREC = 5           ; CIO command: get record (reads until EOL $9B)
C_PUTREC = 9           ; CIO command: put record (appends EOL automatically)
C_PUTCH  = 11          ; CIO command: put characters (no EOL appended; we include it)
EOL    = $9B           ; Atari ATASCII end-of-line; terminates CIO GET RECORD

; --- shell zero page ($80-$93: 100% safe from OS, CIO, and FP ROM) ---
;        $80           ; (free)
PTOFF  = $81           ; EFNAME scratch: token offset (ENGUTIL.ASM)
;        $82           ; (free)
MSGP   = $83           ; /$84  string pointer for OUTS
;        $85-$86       ; FN_V (ENGINE.ASM)
RSB    = $87           ; tokenizer error code for SHERR
RST    = $88           ; start (1-based): SHERR error position; also OUTSRC's input
RLN    = $89           ; length - OUTSRC's input
OLEN   = $8A           ; chars in OBUF (outside FP ZP: survives FASC/AFP)
DVAL   = $8B           ; OUTDEC scratch
DDIV   = $8C
DFLG   = $8D
OUTY   = $8E           ; OUTC saves Y here (outside FP ZP: survives FASC/AFP)
CI     = $8F           ; .QUIT: temp-file delete loop counter (META.ASM)
;        $90-$92       ; FN_SX, FN_SGN, FN_LZ (ENGINE.ASM)

; --- shell keyword ids ---
; K_IDENTITY = 44 and K_LASTID = 45 are defined in PARSE.ASM with the type keywords
; Shell commands are '.' meta-commands, not keywords

; --- buffers (not saved in the file) ---
; The low buffer block (INBUF .. PROJBUF, 3.5KB) is laid out as offsets from
; LOBUF, which must be page-aligned: code uses #>INBUF, #>READBUF etc. as
; pointer high bytes.  The other low buffers are in ENGINE, ENGGROUP, META.
LOBUF  = OBPL-$E00     ; 3.5KB block directly below the ORDER BY buffers ($8F00)
INBUF  = LOBUF+$000    ; input line, 256 bytes
TOKBUF = LOBUF+$100    ; token records, 256 bytes
OBUF   = LOBUF+$200    ; output line, 256 bytes
PLAN   = LOBUF+$300    ; parse plan, 217 bytes (layout in PARSE.ASM)

; Attract mode
ATRACT = $4D            ; OS: attract-mode timer (0 = restart the countdown)
SETVBV  = $E45C         ; OS vector-set routine (A=6 immediate / 7 deferred, X=MSB, Y=LSB)
SYSVBV  = $E45F         ; OS stage-1 VBI processing (VVBLKI's normal value)
VVBLKI  = $0222         ; immediate VBI vector

    opt h+             ; Atari DOS executable (load headers)
    ORG $2800

; -----------------------------------------------------------------------------
; Main loop
; Run from DOS with the binary load ("L H1:ANTIQSQL.XEX").  After loading, DOS
; executes at the run address (START).  Typing "M 2800" in DOS restarts it.
; -----------------------------------------------------------------------------
LMARGN = $52            ; OS left margin; 0 = column 0 (use full 40-col width)

; =============================================================================
; START  Program entry point.  Initialises output state, prints banner, falls
; through to PROMPT.  Never returns; exits via JMP (DOSVEC) or machine reset.
; =============================================================================
START:
    LDA #0
    STA LMARGN          ; left margin 0 = full-width output (default is 2)
    STA OLEN            ; output buffer starts empty
    STA NT_ON           ; not in network mode (NETSRV.ASM)
    STA NT_CON
	JSR INIT_NOATTRACT	; turn off attract mode
    LDA #<BANNER
    LDY #>BANNER
    JSR OUTSF           ; print the banner line
    JSR DB_CHK          ; warn if DOS allows too few open files (DB_CHK, ENGSCR.ASM)
    JSR AX_RUN          ; run AUTORUN.SQL if present (ENGSCR.ASM); returns only if absent

; =============================================================================
; PROMPT  Top of the interactive REPL.  Prints "SQL>", reads a line, tokenizes
; it, and dispatches: meta-commands go to DOMETA, SQL goes through PARSE then
; ENGINE.  Errors print a message and loop back here.
;
; DL_INMETA flag: when a .LOAD script's meta-command (e.g. .SCHEMA) calls into
; DOMETA which ends with "JMP PROMPT", PROMPT checks this flag and redirects to
; DLM_BACK (ENGSCR.ASM) to resume the script rather than the interactive loop.
; =============================================================================
PROMPT:
    LDA DL_INMETA       ; nonzero = a script meta-command is completing
    BEQ PR_MAIN
    JMP DLM_BACK        ; resume the script (ENGSCR.ASM)
PR_MAIN:
    STA PG_CNT          ; reset page-line counter
    LDA NT_ON           ; network mode (.NET, NETSRV.ASM)?
    BEQ PR_LOCAL
    JSR NT_LINE         ; the next line comes from the network client
    JMP PR_GOT
PR_LOCAL:
    JSR FLUSH           ; blank line before each new prompt
    LDA #<PRMSG
    LDY #>PRMSG
    JSR OUTS
    LDA #C_PUTCH        ; print "SQL>" WITHOUT EOL so cursor stays on the line
    JSR CIOOUT

    ; Read a line from E: (screen editor) into INBUF
    LDX #0
    LDA #C_GETREC       ; GET RECORD reads until EOL $9B
    STA ICCOM
    LDA #<INBUF
    STA ICBAL
    LDA #>INBUF
    STA ICBAH
    LDA #255            ; max chars to read (INBUF is 256 bytes)
    STA ICBLL
    STX ICBLH           ; high byte = 0
    JSR CIOV
    BMI PROMPT          ; negative status = BREAK key or CIO error; re-prompt
    LDX ICBLL           ; bytes read (including EOL)
    DEX                 ; exclude the trailing EOL
    STX SLEN
PR_GOT:
    JSR DLM_PRECHK      ; .PRINT/.PAUSE/.VACUUM on raw text (before tokenizing)

    ; Tokenize INBUF into TOKBUF
    LDA #<INBUF
    STA SRC             ; tokenizer source: the input line
    LDA #>INBUF
    STA SRC+1
    LDA #<TOKBUF
    STA OUT             ; tokenizer output: 4-byte records into TOKBUF
    LDA #>TOKBUF
    STA OUT+1
    LDA #<KWTAB
    STA KWBASE          ; keyword list at KWTAB (shell data, below)
    LDA #>KWTAB
    STA KWBASE+1
    JSR TOKRUN
    LDA RETHI
    BEQ TOKOK           ; success
    ; tokenizer error: TOKRUN leaves the code in RETLO and the 0-based
    ; position in TSTART (the same values its T_ERR record holds)
    LDA RETLO
    STA RSB
    LDX TSTART
    INX                 ; 1-based, as PUT4 stores it
    STX RST
    JMP SHERR

TOKOK:
    LDA RETLO
    BEQ PROMPT          ; zero tokens (blank line): just re-prompt

    LDA TOKBUF          ; first token type: is it T_SYM?
    CMP #T_SYM
    BNE TK3A
    LDA TOKBUF+1        ; SUB byte of T_SYM: is it '.'?
    CMP #'.'
    BNE TK3A
    JMP DOMETA          ; meta-command (DOMETA is in META.ASM)
TK3A:
TK4:
    JSR PARSE           ; parse TOKBUF; fills PLAN; C=1 on syntax error
    BCS TK5
    JSR ENGINE          ; execute the plan; C=1 on engine error (A = EM_ code)
    BCS TKENG
    JMP PROMPT
TK5:
    JMP SHPERR          ; syntax error: format and print the parse error
TKENG:
    TAX                 ; EM_ code (ENG_EMSG takes it in X)
    JSR ENG_EMSG        ; print engine error message (ENGSCR.ASM); flushes output
    JMP PROMPT

; =============================================================================
; SHERR  Print a tokenizer error: "ERROR n: message AT pos", echo the input
; line, and show a '^' under the error position.  Then re-prompts.
; Inputs: RSB = error code (1-3), RST = 1-based position in INBUF.
; =============================================================================
SHERR:
    LDA #<ERRMSG
    LDY #>ERRMSG
    JSR OUTS
    LDA RSB
    JSR OUTDEC
    LDA #':'
    JSR OUTC
    LDA #' '
    JSR OUTC
    LDX RSB
    LDA ERRLO-1,X
    LDY ERRHI-1,X
    JSR OUTS
    LDA #<ATMSG
    LDY #>ATMSG
    JSR OUTS
    LDA RST
    JSR OUTDEC
    JSR FLUSH
    LDA RST
    JSR SHOWPOS
    JMP PROMPT

; =============================================================================
; SHPERR  Print a parser error: "SYNTAX ERROR: detail", echo the input line,
; and show a '^' under the first char of the offending token.  Re-prompts.
; Inputs: ETYPE = error type (ET_KW / ET_MSG / other), EVAL = keyword id or
; message number, EPOS = token offset in TOKBUF of the bad token.
; =============================================================================
SHPERR:
    LDA #<SYNMSG
    LDY #>SYNMSG
    JSR OUTS
    LDA ETYPE
    CMP #ET_MSG
    BEQ SP3
    LDA #<EXPMSG        ; "EXPECTED " + keyword or symbol
    LDY #>EXPMSG
    JSR OUTS
    LDA EVAL            ; EVAL = keyword id (ET_KW) or the expected char (other)
    LDX ETYPE
    CPX #ET_KW
    BNE SP2
    JSR PRKW            ; ET_KW: print the keyword name by id
    JMP SP4
SP2:
    JSR OUTC            ; ET_SYM or similar: print the single expected char
    JMP SP4
SP3:
    LDX EVAL            ; ET_MSG: EVAL is a 1-based message index into PMSGLO/PMSGHI
    LDA PMSGLO-1,X      ; -1 because EVAL is 1-based
    LDY PMSGHI-1,X
    JSR OUTS
SP4:
    JSR FLUSH
    LDX EPOS
    LDA TOKBUF+2,X
    JSR SHOWPOS
    JMP PROMPT

; =============================================================================
; SHOWPOS  Echo the input line (INBUF, SLEN chars) on one line, then print
; a second line with a '^' pointing at 1-based column A.
; =============================================================================
SHOWPOS:
    PHA                 ; column position
    LDA #1
    STA RST             ; OUTSRC: start at column 1
    LDA SLEN
    STA RLN             ; OUTSRC: print SLEN chars
    JSR OUTSRC          ; echo the input line
    JSR FLUSH
    PLA
    TAX
SPOS1:
    DEX
    BEQ SPOS2           ; reached the target column: print the caret
    LDA #' '
    JSR OUTC
    JMP SPOS1           ; JMP is range-safe (BNE would reach SPOS2 too early for X=0)
SPOS2:
    LDA #'^'
    JSR OUTC
    JMP FLUSH

; =============================================================================
; PRKW  Print the keyword name for keyword id A (1-based).
; Scans KWTAB: id=1 is the first entry, id=2 is the second, etc.
; The scan advances MSGP byte-by-byte past each space-terminated entry.
; Stops printing at the entry-terminating ' ' or the list-terminating '.'.
; =============================================================================
PRKW:
    TAX                     ; X = keyword id (countdown to 1)
    LDA #<KWTAB
    STA MSGP
    LDA #>KWTAB
    STA MSGP+1              ; MSGP = start of keyword list
    DEX
    BEQ PK3                 ; id=1: MSGP already points at the first keyword
PK1:
    LDY #0                  ; advance MSGP past one "KEYWORD " entry (to the next)
PK2:
    LDA (MSGP),Y            ; read a byte of the current entry
    INC MSGP                ; advance MSGP
    BNE PK2a
    INC MSGP+1
PK2a:
    CMP #' '                ; found the space terminator of this entry?
    BNE PK2                 ; no: keep scanning to the space
    DEX
    BNE PK1                 ; more entries to skip: keep going
PK3:
    LDY #0                  ; MSGP now points at the target keyword
PK4:
    LDA (MSGP),Y
    CMP #' '
    BEQ PKX                 ; space: end of this keyword's text
    CMP #'.'
    BEQ PKX                 ; '.': end of the entire keyword list (should not reach here)
    JSR OUTC
    INY
    BNE PK4
PKX:
    RTS

; =============================================================================
; Output helpers.
; Text is collected in OBUF (256 bytes) and written in a single CIO
; PUT CHARS call by FLUSH.  OUTC appends one character; OUTS appends a
; zero-terminated string; OUTSRC appends a range of INBUF; OUTDEC appends a
; decimal number.  FLUSH sends OBUF to the screen (or to OUTFILE if active)
; and resets OLEN to 0.
; =============================================================================

; =============================================================================
; OUTC  Append character A to OBUF.  Silently drops it if the buffer is full
; (OLEN >= 254; two bytes reserved for the EOL and a possible CRLF).
; Preserves X and Y (saves/restores Y via OUTY).
; =============================================================================
OUTC:
    STY OUTY            ; safe from FP ROM
    LDY OLEN
    CPY #254            ; 254: leave 2 bytes for EOL + possible CRLF
    BCS OC1             ; buffer full: drop this char
    STA OBUF,Y
    INC OLEN
OC1:
    LDY OUTY
    RTS

; =============================================================================
; OUTS  Append the zero-terminated string pointed to by A(lo)/Y(hi).
; Advances MSGP through the string; stops at the NUL terminator ($00).
; =============================================================================
OUTS:
    STA MSGP
    STY MSGP+1
    LDY #0
OUTS1:
    LDA (MSGP),Y
    BEQ OUTS2
    JSR OUTC
    INY
    BNE OUTS1
OUTS2:
    RTS

; OUTSF  OUTS, then FLUSH: print the string at A(lo)/Y(hi) as a whole line.
OUTSF:
    JSR OUTS
    JMP FLUSH

; =============================================================================
; OUTSRC  Append RLN characters from INBUF starting at 1-based position RST.
; (RST-1 is the 0-based index into INBUF.)  If RLN = 0, does nothing.
; =============================================================================
OUTSRC:
    LDX RLN
    BEQ OSX             ; nothing to print
    LDY RST
    DEY                 ; RST is 1-based; convert to 0-based index
OS1:
    LDA INBUF,Y
    JSR OUTC
    INY
    DEX
    BNE OS1
OSX:
    RTS

; =============================================================================
; OUTDEC  Append value A (0-255) as 1-3 decimal digits, no leading zeros.
; Uses scratch bytes DVAL (the remaining value), DDIV (current divisor),
; DFLG (nonzero once a non-zero digit has been printed; suppresses leading 0s).
; Processes hundreds, tens, ones in order.
; =============================================================================
OUTDEC:
    STA DVAL
    LDA #0
    STA DFLG            ; no non-zero digit printed yet
    LDA #100
    JSR DIGIT           ; extract and print the hundreds digit
    LDA #10
    JSR DIGIT           ; extract and print the tens digit
    LDA DVAL            ; ones digit
    ORA #'0'            ; convert 0-9 to '0'-'9'
    JMP OUTC            ; always shown even if zero
; -----------------------------------------------------------------------------
; DIGIT  Extract the digit DVAL / A (A = divisor 100 or 10).
; Counts how many times DDIV fits in DVAL by repeated subtraction.
; If the count is 0 and DFLG = 0, it is a leading zero: skip it.
; Otherwise prints the digit and sets DFLG to suppress further leading zeros.
; -----------------------------------------------------------------------------
DIGIT:                  ; A = divisor; extract DVAL / A, update DVAL to the remainder
    STA DDIV
    LDX #0
    LDA DVAL
DG1:
    CMP DDIV
    BCC DG2             ; quotient done
    SBC DDIV
    INX
    BNE DG1
DG2:
    STA DVAL            ; remainder
    TXA
    ORA DFLG            ; zero result = leading zero
    BEQ DG3             ; skip leading zero
    TXA
    ORA #'0'            ; convert digit to ASCII
    JSR OUTC
    LDA #$FF
    STA DFLG            ; suppress leading zeros
DG3:
    RTS

; =============================================================================
; FLUSH  Append EOL ($9B) to OBUF and write the whole line to the screen (or
; to the OUTFILE if SELECT ... INTO OUTFILE is active).
; Resets OLEN to 0 after the write.
; We use C_PUTCH and include our own $9B rather than C_PUTREC, to avoid a
; double EOL (PUT RECORD would append another $9B after ours).
; =============================================================================
FLUSH:
    LDA OF_ACT          ; OF_ACT nonzero = INTO OUTFILE is open: redirect output
    BEQ FL_SCR
    JMP OF_FLUSH        ; OF_FLUSH (ENGOUTF.ASM) writes to the file and resets OLEN
FL_SCR:
    LDA #EOL            ; $9B end-of-line marker
    LDY OLEN
    STA OBUF,Y
    INC OLEN
    LDA #C_PUTCH        ; PUT CHARS (we supply $9B ourselves; PUT RECORD would double it)
    JSR CIOOUT          ; write the line to the screen
    JMP PG_LINE         ; ESC check and .PAGE line counting (ENGPAD.ASM)
; =============================================================================
; CIOOUT  Write OBUF (OLEN bytes) to IOCB #0 (E: screen editor) using command A.
; Resets OLEN to 0.  Called by FLUSH (screen output) and by PR_MAIN (prints the
; "SQL>" prompt without a newline -- no pagination for that call).
; =============================================================================
CIOOUT:
    LDX #0              ; IOCB #0 (screen editor E:)
    STA ICCOM           ; CIO command
    LDA #<OBUF
    STA ICBAL
    LDA #>OBUF
    STA ICBAH           ; buffer address
    LDA OLEN
    STA ICBLL
    STX ICBLH           ; high byte = 0
    JSR CIOV
    LDA #0
    STA OLEN            ; reset output buffer to empty
    RTS
	
; =============================================================================
; Attract mode off.  An immediate VBI (stage 1, every frame, also in Altirra's
; warp mode) zeroes ATRACT, then chains to whatever VVBLKI held before.
;   INIT_NOATTRACT  (START) save VVBLKI in VBI_OLD, point it at VBI_NOATTRACT.
;                   Already installed (restarted with M 2800, no .QUIT): leave
;                   VBI_OLD alone, or the VBI would chain to itself forever.
;   EXIT_NOATTRACT  (.QUIT) put the saved vector back before DOS loads over us;
;                   the OS clocks and SIO timers depend on the chain.
; RESET restores the OS vectors by itself.
; =============================================================================
INIT_NOATTRACT:
    LDA VVBLKI
    CMP #<VBI_NOATTRACT
    BNE INA_SAVE
    LDA VVBLKI+1
    CMP #>VBI_NOATTRACT
    BEQ INA_X           ; already ours
INA_SAVE:
    LDA VVBLKI
    STA VBI_OLD
    LDA VVBLKI+1
    STA VBI_OLD+1
    LDA #6              ; 6 = immediate VBI (VVBLKI)
    LDX #>VBI_NOATTRACT
    LDY #<VBI_NOATTRACT
    JMP SETVBV          ; sets VVBLKI with interrupts masked
INA_X:
    RTS

EXIT_NOATTRACT:
    LDA #6              ; immediate VBI: restore the saved vector
    LDX VBI_OLD+1
    LDY VBI_OLD
    JMP SETVBV

VBI_NOATTRACT:
    LDA #0
    STA ATRACT          ; restart the attract countdown every frame
    JMP (VBI_OLD)       ; on to the previous immediate VBI (normally SYSVBV)

VBI_OLD: dta a(SYSVBV)  ; VVBLKI before INIT_NOATTRACT
    .if (VBI_OLD & $FF) = $FF
    .error "VBI_OLD must not straddle a page: 6502 JMP (ind) bug"
    .endif

; -----------------------------------------------------------------------------
; Tokenizer and parser
; -----------------------------------------------------------------------------
    icl 'TOKCORE.ASM'
    icl 'PARSE.ASM'
    icl 'ENGINE.ASM'
    icl 'META.ASM'
    icl 'NETSRV.ASM'

; -----------------------------------------------------------------------------
; Shell data: keywords, banner, messages
; -----------------------------------------------------------------------------

; Keyword list for the shell tokenizer.  Each keyword is UPPERCASE, followed
; by one space; the whole list ends with '.'.  Keyword ids are 1-based positions
; in this list (K_SELECT=1, K_INSERT=2, ... as defined in PARSE.ASM).
; Shell commands (.QUIT etc.) are '.' meta-commands, not keywords.
; No size limit on KWTAB -- PRKW uses a 16-bit ZP pointer to scan it.
KWTAB:
    dta c'SELECT INSERT UPDATE DELETE CREATE ALTER DROP TABLE FROM WHERE '
    dta c'INTO VALUES SET AND OR NOT NULL LIKE IS AS ORDER GROUP BY '
    dta c'ASC DESC DISTINCT ADD COLUMN COUNT SUM AVG MIN MAX '
    dta c'INT CHAR JOIN INNER LEFT RIGHT CROSS ON OUTER REAL '
    dta c'AUTO LAST_ID '
    dta '.'             ; KWFIND terminator
KWTEND:

WN20: dta c'NULL',0     ; always assembled: OF_NULL (ENGOUTF.ASM) prints NULL values with it

; Banner: clear screen ($7D), title with the build's default device, then a
; second line ($9B = EOL inside the string) with the build stamp.  builddev.bat /
; buildrelease.bat write BUILDID.ASM (one "dta c'BUILD yyyy-mm-dd hh:mm DEV'"
; line, REL for release) and pass -d:STAMP=1; a plain MADS run has no stamp.
BANNER:   dta $7D,c'AntiqSQL v1.0 (',DEFDRV,c'1:)',$9B
    .ifdef STAMP
    icl 'BUILDID.ASM'
    .else
    dta c'BUILD: MANUAL (NO STAMP)'
    .endif
    dta 0
PRMSG:    dta c'SQL>',0
ERRMSG:   dta c'ERROR ',0
ATMSG:    dta c' AT ',0
SYNMSG:   dta c'SYNTAX ERROR: ',0
EXPMSG:   dta c'EXPECTED ',0
ERR1:     dta c'BAD CHAR',0
ERR2:     dta c'OPEN STRING',0
ERR3:     dta c'TOO MANY TOKENS',0
ERRLO:
    dta <ERR1,<ERR2,<ERR3
ERRHI:
    dta >ERR1,>ERR2,>ERR3

; Engine error message pointer tables, indexed by EM_ code (0-12).
; EM_CIO=0 is at index 0 (ENG_EMSG in ENGSCR.ASM handles the CIO status separately).
; 8 = EM_SELFUP (UPDATE..FROM self-join not allowed).
ENGMSGLO:
    dta <ENGMSG3,<ENGMSG1,<ENGMSG2,<ENGMSG4,<ENGMSG5,<ENGMSG6,<ENGMSG7,<ENGMSG8,<ENGMSG9,<ENGMSG10
    dta <ENGMSG11,<ENGMSG12,<ENGMSG13
ENGMSGHI:
    dta >ENGMSG3,>ENGMSG1,>ENGMSG2,>ENGMSG4,>ENGMSG5,>ENGMSG6,>ENGMSG7,>ENGMSG8,>ENGMSG9,>ENGMSG10
    dta >ENGMSG11,>ENGMSG12,>ENGMSG13

; =============================================================================
; The rest of the engine.  Everything from $2800 to the end is one load segment;
; it must end below the buffers (LOBUF, then OBPL .. SPOOL up to $BBFF).
; Check antiqsql.lst for the current top address.
; =============================================================================
    icl 'ENGJOIN.ASM'
    icl 'ENGREAL.ASM'
    icl 'ENGEXPR.ASM'
    icl 'ENGORDER.ASM'
    icl 'ENGOUTF.ASM'
    icl 'ENGGROUP.ASM'
    icl 'ENGDEL.ASM'
    icl 'ENGSCR.ASM'
    icl 'ENGUPD.ASM'
    icl 'ENGVAC.ASM'
    icl 'ENGINSEL.ASM'
    icl 'ENGFUNC.ASM'
    icl 'ENGIMP.ASM'
    icl 'ENGPAD.ASM'
    icl 'ENGDIST.ASM'
    .if * > LOBUF
    .error "code runs into the buffers at LOBUF"
    .endif

    run START   ; after the code segment; DOS jumps here on load
