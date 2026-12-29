; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; ENGUTIL.ASM - engine utility routines (file I/O, name handling, type helpers).
; Included by ENGINE.ASM (which is included by ANTIQSQL.ASM).
;
; Callers: ENGCREATE.ASM (most routines), ENGINSERT.ASM (EF_OPEN/CLOS/PUTN,
;          EFNAME, TOUPPER via EI_NAMEEQ, THISCOLSIZ, COLTYP, TOKNUM),
;          ENGWHERE.ASM/ENGSELECT.ASM (EF_OPEN/CLOS/PUTN/GETN, EFNAME),
;          EERR in ENGINE.ASM (EF_CLOS).
; IOCB: all file I/O here uses IOCB #1, the engine's table channel.
; Buffers touched: FNAME filename string, COLBUF column record,
;                  INBUF source text for name/number extraction.
; ZP used: RST ($88), RLN ($89), PTOFF ($81), MSGP ($83/$84), ECIDX ($EB),
;           EROW ($E8), ENULL ($E9) [scratch in TOKNUM].
; =============================================================================

; COLIDX  Find column ECIDX's entry in the parser's column list (PL_COLS).
; CREATE TABLE uses it to read each column definition (name, type, size).
; Input:  ECIDX = column number.  Output: X = offset of its PL_COLS entry.
COLIDX:
    LDA ECIDX
    ASL
    CLC
    ADC ECIDX
    TAX
    RTS

; CR_CPNAME  CREATE TABLE: copy a column name from the input line into the
; column record (COLBUF), uppercased.  Names longer than 10 characters are cut.
; COLBUF must already be filled with spaces.
; Input:  A = the name's token.
CR_CPNAME:
    TAX
    LDA TOKBUF+2,X     ; where the name starts in INBUF
    STA RST
    LDA TOKBUF+3,X     ; its length
    STA RLN
    LDX #0
CR_CP1:
    CPX #10            ; the NAME field is 10 bytes
    BCS CR_CPX         ; full: the rest of the name is cut
    LDA RLN
    BEQ CR_CPX         ; end of the name
    LDY RST
    DEY                ; token positions are 1-based
    LDA INBUF,Y
    JSR TOUPPER
    STA COLBUF,X
    INX
    INC RST
    DEC RLN
    JMP CR_CP1
CR_CPX:
    RTS

; EFNAME  Build a table's file name in FNAME, ready for CIO: the .DRIVE
; device, the table name uppercased, the extension and EOL ("H1:FAMILY.SCH").
; Input:  A = table name token; Y/X = extension string lo/hi (SCHEXT, DATEXT)
; Used by nearly every engine routine that opens or deletes a table file.
EFNAME:
    STA PTOFF
    STY MSGP
    STX MSGP+1
    JSR DEV_DRV        ; device prefix, e.g. "H1:"
    LDX PTOFF
    LDA TOKBUF+2,X     ; where the name starts in INBUF
    STA RST
    LDA TOKBUF+3,X     ; its length
    STA RLN
    LDX #3             ; after the device prefix
EFN1:
    LDA RLN
    BEQ EFN2           ; name copied: add the extension
    LDY RST
    DEY                ; token positions are 1-based
    LDA INBUF,Y
    JSR TOUPPER        ; DOS file names are uppercase
    STA FNAME,X
    INX
    INC RST
    DEC RLN
    JMP EFN1
EFN2:
    LDY #0
EFN3:
    LDA (MSGP),Y
    BEQ EFN4           ; end of the extension
    STA FNAME,X
    INX
    INY
    JMP EFN3
EFN4:
    LDA #$9B           ; CIO file names end with EOL
    STA FNAME,X
    RTS

SCHEXT:
    dta c'.SCH',0      ; extensions for EFNAME
DATEXT:
    dta c'.DAT',0

; EF_OPEN  Open the file named in FNAME on IOCB #1.
; Input:  A = mode: 4 read, 8 write (new file), 9 append, 12 update in place
; Output: N=1 on error.  CIO trashes $CB-$D1 (see MEMMAP.TXT).
EF_OPEN:
    LDX #CIOB1          ; falls into CIO_OPEN

; CIO_OPEN  Open the file named in FNAME on the IOCB at X (CIOB1..CIOB6).
; Input:  A = mode (AUX1); AUX2 = 0.  Output: N=1 on error.
; The per-channel OPEN routines (EF_OPEN, LF_OPEN, LS_OPEN, EJ_OPEN4,
; OB_OPEN5) and OF_OPEN just load X and come here.
CIO_OPEN:
    STA ICAX1,X
    LDA #0
    STA ICAX2,X
    LDA #<FNAME
    STA ICBAL,X
    LDA #>FNAME
    STA ICBAH,X
    LDA #C_OPEN
    BNE CIO_CMD         ; always (C_OPEN = 3)

; EF_CLOS  Close IOCB #1.  Safe when it isn't open (EERR relies on that).
EF_CLOS:
    LDX #CIOB1          ; falls into CIO_CLOS

; CIO_CLOS  Close the IOCB at X.  Harmless when it isn't open.
CIO_CLOS:
    LDA #C_CLOSE
CIO_CMD:
    STA ICCOM,X
    JMP CIOV

; EF_PUTN  Write X bytes (1-255) from A(lo)/Y(hi) to IOCB #1.  N=1 on error.
EF_PUTN:
    STA IC1BAL
    STY IC1BAH
    TXA
    STA IC1BLL
    LDA #0
    STA IC1BLH
    LDA #C_PUTCH
    STA IC1COM
    LDX #CIOB1
    JMP CIOV

; EF_DEL  Delete the file named in FNAME.  IOCB #1 must be closed.
; C=1 if it failed (e.g. the file doesn't exist).
EF_DEL:
    LDA #<FNAME
    STA IC1BAL
    LDA #>FNAME
    STA IC1BAH
    LDA #0
    STA IC1BLL
    STA IC1BLH
    STA IC1AX1
    STA IC1AX2
    LDA #C_DELETE
    STA IC1COM
    LDX #CIOB1
    JSR CIOV
    BMI EF_DEL_ERR
    CLC
    RTS
EF_DEL_ERR:
    SEC
    RTS

; J_GOT  After a JOIN / UPDATE..FROM batch read (EJ_READ): turn the byte count
; into the batch end pointer, or report end of file.
; Input:  X = IOCB offset just read, Y = 0 for the T1 batch (J_PE, PRIBUF,
;         flag $BC) or 2 for the T2 batch (J_SE, SECBUF, flag $BE);
;         J_LENL/J_LENH = the byte count that was requested.
; Output: C=1 = rows to process: J_PE/J_SE (by Y) = buffer + count.
;         C=0 = end of file.
; DOS 2 on D: drives: a table built by single INSERTs has one row per sector
; (DOS 2 append starts a new sector).  When a big GET CHARS reaches end of
; file part way, its count is right, but the NEXT read hands back the last
; sector again, a copy of the last row (H: returns 0).  So a short read
; (fewer bytes than requested) marks its batch as the last one, and the next
; read is ignored and reported as end of file.  The callers reset the flags
; to 0 before a join (EJ_RUN) / UPDATE..FROM (UPJ_GO).
JG_EOF = $BC            ; T1 flag; the T2 flag is $BE
J_GOT:
    LDA JG_EOF,Y
    BNE JG_END          ; the previous read was short: past end of file
    LDA ICBLL,X
    ORA ICBLH,X
    BEQ JG_END          ; nothing read: end of file
    LDA ICBLL,X
    STA J_PE,Y
    CMP J_LENL          ; fewer bytes than requested?
    LDA ICBLH,X
    SBC J_LENH
    BCS JG_FULL
    LDA #1
    STA JG_EOF,Y        ; short read: this is the last batch
JG_FULL:
    LDA ICBLH,X
    CLC
    ADC JG_PG,Y         ; + the buffer's start page
    STA J_PE+1,Y
    SEC
    RTS
JG_END:
    LDA #0
    STA JG_EOF,Y        ; ready for the next file / reopen
    CLC
    RTS
JG_PG:   dta >PRIBUF,0,>SECBUF

; TOUPPER  Uppercase a letter in A ('a'-'z'); anything else is unchanged.
TOUPPER:
    CMP #'a'
    BCC ETU1
    CMP #'z'+1
    BCS ETU1
    SEC
    SBC #32            ; lowercase -> uppercase
ETU1:
    RTS

; COLTYP  CREATE TABLE: turn a column's type keyword in A (K_INT, K_REAL,
; K_CHAR) into the type byte stored in the .SCH file: 1 INT, 2 REAL, 3 CHAR.
COLTYP:
    CMP #K_INT
    BNE ECT1
    LDA #1             ; INT
    RTS
ECT1:
    CMP #K_REAL
    BNE ECT2
    LDA #2             ; REAL
    RTS
ECT2:
    LDA #3             ; CHAR
    RTS

; THISCOLSIZ_K  Bytes an INT (2) or REAL (6) column takes, from its type
; keyword in A.  For CHAR it returns 1; THISCOLSIZ works out the real size.
THISCOLSIZ_K:
    CMP #K_INT
    BNE ETK1
    LDA #2             ; INT: 2 bytes
    RTS
ETK1:
    CMP #K_REAL
    BNE ETK2
    LDA #6             ; REAL: 6 bytes (Atari BCD float)
    RTS
ETK2:
    LDA #1             ; CHAR: THISCOLSIZ supplies the real size
    RTS

; THISCOLSIZ  CREATE TABLE: bytes column ECIDX takes in each row: INT 2,
; REAL 6, CHAR(n) n+1 (length byte + n characters).  A size past 255 comes
; back as 255, which CREATE's row-size check rejects.
THISCOLSIZ:
    JSR COLIDX
    LDA PL_COLS,X      ; the column's type keyword
    CMP #K_CHAR
    BNE ETSZ1          ; INT or REAL: fixed size
    LDA PL_COLS+2,X    ; the n in CHAR(n)
    JSR TOKNUM
    CLC
    ADC #1             ; + the length byte
    BCC ETSZ0
    LDA #255           ; too big: CREATE reports it
ETSZ0:
    RTS
ETSZ1:
    JMP THISCOLSIZ_K

; TOKNUM  The value (0-255) of a number token, e.g. the 10 in CHAR(10) or the
; 2 in ORDER BY 2.
; Input:  A = the token.  Output: A = its value.
TOKNUM:
    TAX
    LDA TOKBUF+2,X     ; where the digits start in INBUF
    STA RST
    LDA TOKBUF+3,X     ; how many digits
    STA RLN
    LDA #0
    STA EROW           ; the value so far
ETN1:
    LDA RLN
    BEQ ETN2           ; all digits done
    LDA EROW           ; value * 10 ...
    ASL
    STA ENULL
    ASL
    ASL
    CLC
    ADC ENULL
    LDY RST
    DEY                ; token positions are 1-based
    CLC
    ADC INBUF,Y        ; ... + this digit
    SEC
    SBC #'0'
    STA EROW
    INC RST
    DEC RLN
    JMP ETN1
ETN2:
    LDA EROW
    RTS
