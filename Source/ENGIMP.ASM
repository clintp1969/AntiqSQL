; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; ENGIMP.ASM - .IMPORT file table : append the rows of a CSV file to an
; existing table.  Reached from DLM_GO / DLM_PRECHK
; (ENGSCR.ASM), so it works at the prompt and inside .LOAD scripts.
;
; Both files are on the .DRIVE device.  The CSV is read on IOCB #5 in 255-byte
; blocks; lines end with ATASCII EOL ($9B), LF or CR LF (CR is dropped).
; Blank lines are skipped.  If line 1 is exactly the column names (as INTO
; OUTFILE ... CSV writes them) it is skipped as a header.
;
; Fields: separated by ','; "..." quotes a field ("" inside = one ").  Spaces
; around an unquoted field are dropped.  Per column:
;   empty field        NULL (an AUTO column gets the next id, like INSERT)
;   "" (quoted empty)  empty string in a CHAR column, NULL otherwise
;   INT   [+|-]digits, -32768..32767 (quotes allowed)  else TYPE MISMATCH
;   REAL  anything AFP reads completely, e.g. -3.5 or 1E5  else TYPE MISMATCH
;   CHAR  the text, cut to the column width (like INSERT)
; An explicit AUTO value raises NEXT_ID (like INSERT).
;
; Two passes: pass 0 checks every line and writes nothing; the first bad line
; stops it with "LINE n: NOT ENOUGH COLUMNS" / "TOO MANY COLUMNS" /
; "TYPE MISMATCH IN col" and NOTHING IMPORTED.  Pass 1 reads the file again and
; appends (T.DAT mode 9), then the .SCH row count / NEXT_ID are written back.
; Caveat: a CIO error part way through pass 1 leaves rows in T.DAT that the
; .SCH does not count.
;
; Buffers (PRIBUF is idle outside a join): block, line, field, 256 bytes each.
; The row is built in ROWBUF, the schema is in SCH1.
;
; Entry point: IMPORT (called from ENGSCR.ASM via DLID_I / DLPC_IMP).
; Key routines:
;   IM_WORD    - parse next blank-separated word from the command line (INBUF)
;   IM_CSVNAME - build FNAME for the CSV file from INBUF (uppercased, .DRIVE device)
;   IM_GETC    - buffered byte reader from IOCB #5 (255-byte blocks into IM_BLK)
;   IM_RDLN    - assemble one line from IM_GETC into IM_LINE; handle EOL variants
;   IM_FIELD   - extract next CSV field from IM_LINE into IM_FLD; handle quoting
;   IM_ISHDR   - decide whether line 1 is a header row to skip
;   IM_PARSE   - parse one data line into ROWBUF (the main per-row routine)
;   IM_PUTCOL  - parse a single field and store it into ROWBUF for column IM_C
;   IMC_INT    - parse an INT field (manual digit loop, range check)
;   IMC_REAL   - parse a REAL field (via AFP)
;   IMC_CHAR   - copy a CHAR field (truncate to column width)
;
; ZP used: EI_LO/EI_HI ($A0/$A1) for OUTDEC16, SRC/OUT ($CB-$CE) for EFNAME,
;          CIX/INBUFF/FR0 (FP ZP, only during AFP in IMC_REAL).
; IOCBs: #5 for the CSV file (OB_OPEN5/OB_CLOS5 from ENGORDER.ASM);
;         #1 for the table's .SCH and .DAT (EF_OPEN/GETN/PUTN/CLOS).
; Calls: VC_FNAME/VC_WSCH/VC_MSG/VC_CIO2 (ENGVAC.ASM), EJ_READ (ENGJOIN.ASM),
;        IS_RAISE (ENGINSEL.ASM) for NEXT_ID, EI_MUL10ADD (ENGINSERT.ASM),
;        OB_OPEN5/OB_CLOS5 (ENGORDER.ASM), CIO_SCAN/CIO_NF (ENGSCR.ASM).
; =============================================================================

IM_BLK  = PRIBUF            ; 256-byte block buffer for IOCB #5 reads
IM_LINE = PRIBUF+$100       ; current input line (up to 255 chars)
IM_FLD  = PRIBUF+$200       ; current field extracted from the line

; -----------------------------------------------------------------------------
; IMPORT  .IMPORT file.csv table entry point.  Called from ENGSCR.ASM
; (DLID_I / DLPC_IMP) with the rest of the command line in INBUF.
; Input:  INBUF command line, DLM_WE = first arg offset, DL_LEN = length
; Output: T.DAT appended, .SCH rewritten, "--- n rows imported ---"
; -----------------------------------------------------------------------------
IMPORT:
    ; --- parse the two arguments from the raw command line (INBUF) ---
    LDX DLM_WE          ; first arg starts here
    JSR IM_WORD         ; CSV filename
    BCS IM_NOARG
    CPY #13             ; filename <= 12 chars (DOS limit)
    BCS IM_NOARG
    STA IM_FS
    STY IM_FL
    JSR IM_WORD         ; table name
    BCS IM_NOARG
    CPY #9              ; table name <= 8 chars (DOS limit)
    BCS IM_NOARG
    STA VC_NS           ; VC_NS/VC_NL: table name for VC_FNAME
    STY VC_NL

    ; --- load the target table's schema into SCH1 ---
    LDA #<SCHEXT
    LDY #>SCHEXT
    JSR VC_FNAME        ; FNAME = .DRIVE device + table name + ".SCH"
    LDA #4              ; read mode
    JSR EF_OPEN
    BPL IM_S1
    JSR CIO_SCAN        ; save CIO status before closing
    JSR EF_CLOS
IM_NF:
    JSR CIO_NF
    JMP DLM_CONT
IM_NOARG:
    LDA #<METAARG_MSG
    LDY #>METAARG_MSG
    JMP VC_MSG
IM_S1:
    LDA #<SCH1
    LDY #>SCH1
    LDX #<SCHBSZ        ; read up to 255 bytes
    JSR EF_GETN
    JSR EF_CLOS
    LDA SCH1            ; validate "SQ" magic
    CMP #'S'
    BNE IM_BADS
    LDA SCH1+1
    CMP #'Q'
    BEQ IM_S2
IM_BADS:
    LDA #<METABAD_MSG
    LDY #>METABAD_MSG
    JMP VC_MSG

IM_S2:
    ; save NEXT_ID so both passes start from the same value
    LDA SCH1+8          ; SCH1+8/9 = NEXT_ID lo/hi
    STA IM_SIDL
    LDA SCH1+9
    STA IM_SIDH
    LDA #0
    STA IM_PASS         ; 0 = check only, 1 = write

IM_PASSGO:
    JSR IM_CSVNAME      ; FNAME = .DRIVE device + CSV name (uppercased)
    JSR OB_OPEN5        ; open CSV on IOCB #5
    BPL IM_O1
    JSR CIO_SCAN
    JSR OB_CLOS5
    JMP IM_NF
IM_O1:
    LDA IM_PASS
    BEQ IM_O2           ; pass 0: no .DAT needed
    ; pass 1: open T.DAT for append
    LDA #<DATEXT
    LDY #>DATEXT
    JSR VC_FNAME
    LDA #9              ; append mode
    JSR EF_OPEN
    BPL IM_O2
    JMP IM_CIO
IM_O2:
    ; reset counters for this pass
    LDA #0
    STA IM_LNL
    STA IM_LNH
    STA IM_NL
    STA IM_NH
    STA IM_BP
    STA IM_BN
    STA IM_EOF
    LDA IM_SIDL         ; restore NEXT_ID to the saved value
    STA SCH1+8
    LDA IM_SIDH
    STA SCH1+9
IM_LP:
    JSR IM_RDLN
    BCS IM_PEND         ; end of file
    INC IM_LNL          ; line number (1-based)
    BNE IM_L1
    INC IM_LNH
IM_L1:
    LDA IM_LL
    BEQ IM_LP           ; blank line: skip
    ; check for a header on line 1 only
    LDA IM_LNH
    BNE IM_ROW          ; line > 255: not line 1
    LDA IM_LNL
    CMP #1
    BNE IM_ROW
    JSR IM_ISHDR
    BCS IM_LP           ; header line: skip
IM_ROW:
    JSR IM_PARSE
    BCS IM_LERR         ; bad line: error and stop
    LDA IM_PASS
    BEQ IM_CNT          ; pass 0: don't write yet
    ; pass 1: write ROWBUF to T.DAT
    LDA #<ROWBUF
    LDY #>ROWBUF
    LDX SCH1+5          ; SCH1+5 = row stride
    JSR EF_PUTN
    BMI IM_CIO
IM_CNT:
    INC IM_NL
    BNE IM_LP
    INC IM_NH
    JMP IM_LP

IM_PEND:
    JSR OB_CLOS5
    LDA IM_PASS
    BNE IM_FIN          ; pass 1 done
    INC IM_PASS         ; pass 0 done cleanly: run pass 1
    JMP IM_PASSGO
IM_FIN:
    JSR EF_CLOS
    ; update row count: SCH1+6/7 += rows imported
    CLC
    LDA SCH1+6
    ADC IM_NL
    STA SCH1+6          ; SCH1+6/7 = row count
    LDA SCH1+7
    ADC IM_NH
    STA SCH1+7
    JSR VC_WSCH         ; write SCH1 back (NEXT_ID already in SCH1+8/9)
    BMI IM_CIO
    LDA IM_NL
    STA EI_LO
    LDA IM_NH
    STA EI_HI
    JSR ST_NUM
    LDA #<IM_MDONE
    LDY #>IM_MDONE
    JSR OUTS
    JSR ST_END
    JMP DLM_CONT

IM_CIO:
    JSR CIO_SCAN        ; save CIO status before closing
    JSR OB_CLOS5
    JMP VC_CIO2

; IM_LERR  Print "LINE n: message [col_name]" then "NOTHING IMPORTED".
; Called from IM_ROW when IM_PARSE returns C=1.  A/Y = message pointer.
IM_LERR:
    STA IM_ML
    STY IM_MH
    JSR OB_CLOS5
    LDA #<IM_MLINE
    LDY #>IM_MLINE
    JSR OUTS
    LDA IM_LNL
    STA EI_LO
    LDA IM_LNH
    STA EI_HI
    JSR OUTDEC16
    LDA #':'
    JSR OUTC
    LDA #' '
    JSR OUTC
    LDA IM_ML
    LDY IM_MH
    JSR OUTS
    LDA IM_TERR
    BEQ IM_LE2          ; no column name to append
    ; append column name from SCH1+IM_CR, stopping at the first space (trailing padding)
    LDX IM_CR           ; SCH1 offset of this column's record
    LDY #10             ; column names are 10 bytes wide (space-padded)
IM_LE1:
    LDA SCH1,X
    CMP #' '
    BEQ IM_LE2          ; trailing space: end of name
    JSR OUTC
    INX
    DEY
    BNE IM_LE1
IM_LE2:
    JSR FLUSH
    LDA #<IM_MNONE
    LDY #>IM_MNONE
    JMP VC_MSG

; IM_WORD  Skip leading spaces and return the next word from INBUF[X].
; Input:  X = current position in INBUF; DL_LEN = line length
; Output: C=0: A = start, Y = length, X = one past end
;         C=1: no word found (rest of line is spaces or empty)
IM_WORD:
    CPX DL_LEN
    BCS IMW_NONE        ; at or past end of line
    LDA INBUF,X
    CMP #' '
    BNE IMW_S           ; non-space: start of word
    INX
    BNE IM_WORD
IMW_S:
    STX IM_T            ; start of word
IMW_E:
    CPX DL_LEN
    BCS IMW_D           ; end of line
    LDA INBUF,X
    CMP #' '
    BEQ IMW_D           ; space: end of word
    INX
    BNE IMW_E
IMW_D:
    TXA
    SEC
    SBC IM_T            ; length = end - start
    TAY
    LDA IM_T
    CLC
    RTS
IMW_NONE:
    SEC
    RTS

; IM_CSVNAME  Build FNAME for the CSV file: .DRIVE device prefix + name + $9B.
; The name is taken from INBUF[IM_FS..IM_FS+IM_FL-1] and uppercased.
; Input:  IM_FS = INBUF start, IM_FL = length
; Output: FNAME filled and $9B-terminated
IM_CSVNAME:
    JSR DEV_DRV         ; FNAME[0..2] = .DRIVE device (e.g. "H1:")
    LDA IM_FL
    STA IM_T
    LDX IM_FS
    LDY #3              ; FNAME[3] = first char after device prefix
IMC_LP:
    LDA INBUF,X
    JSR TOUPPER
    STA FNAME,Y
    INX
    INY
    DEC IM_T
    BNE IMC_LP
    LDA #$9B            ; CIO EOL terminator
    STA FNAME,Y
    RTS

; IM_GETC  Return the next byte from the CSV file in A, C=1 at EOF.
; Reads IOCB #5 in 255-byte blocks (via EJ_READ) into IM_BLK.
; IM_BP/IM_BN track position and valid bytes in the current block.
; Preserves Y.
IM_GETC:
    LDX IM_BP
    CPX IM_BN           ; bytes remain in block?
    BCC IMG_OK
    LDA IM_EOF
    BNE IMG_END         ; past the last block
    ; current block exhausted: read the next one
    LDA #255
    STA J_LENL          ; request 255-byte block
    LDA #0
    STA J_LENH
    LDX #CIOB5
    LDA #<IM_BLK
    LDY #>IM_BLK
    JSR EJ_READ
    LDX #CIOB5
    LDA ICBLL,X         ; bytes actually read
    STA IM_BN
    CMP #255
    BEQ IMG_R           ; full block: may be more data
    INC IM_EOF          ; short block: last one
IMG_R:
    LDX #0
    STX IM_BP
    CPX IM_BN
    BEQ IMG_END         ; 0 bytes: EOF
IMG_OK:
    LDA IM_BLK,X
    INC IM_BP
    CLC
    RTS
IMG_END:
    SEC
    RTS

; IM_RDLN  Read the next line from the CSV file into IM_LINE[0..IM_LL-1].
; $9B or $0A ends the line; $0D is dropped (Windows CR LF).  Lines longer
; than 255 chars are truncated.  An unterminated last line is accepted.
; Output: C=0: line in IM_LINE, length in IM_LL; C=1: no more data
IM_RDLN:
    LDA #0
    STA IM_LL
IMR_LP:
    JSR IM_GETC
    BCS IMR_EOF         ; end of file
    CMP #$9B            ; ATASCII EOL
    BEQ IMR_END
    CMP #$0A            ; Unix LF
    BEQ IMR_END
    CMP #$0D            ; CR: drop (Windows CR LF)
    BEQ IMR_LP
    LDX IM_LL
    CPX #255
    BCS IMR_LP          ; line full: drop
    STA IM_LINE,X
    INC IM_LL
    JMP IMR_LP
IMR_EOF:
    LDA IM_LL
    BEQ IMR_NONE        ; EOF with no pending data
IMR_END:
    CLC
    RTS
IMR_NONE:
    SEC
    RTS

; IM_FIELD  Extract the next CSV field from IM_LINE into IM_FLD / IM_FLN.
; Starts at IM_LINE[IM_P]; advances IM_P past the consumed field.
; Sets IM_Q = 1 if quoted, IM_MORE = 1 if a ',' followed.
; Leading spaces skipped for unquoted fields; trailing spaces trimmed.
; Quoted: "" inside quotes = one '"'; scan past closing '"' to consume any ','.
; Output: IM_FLD[0..IM_FLN-1], IM_Q, IM_MORE; IM_P advanced
IM_FIELD:
    LDA #0
    STA IM_FLN
    STA IM_Q
    STA IM_MORE
    LDX IM_P
IMF_SK:
    CPX IM_LL           ; past end of line?
    BCS IMF_DONE        ; empty field
    LDA IM_LINE,X
    CMP #' '
    BNE IMF_1           ; non-space: start of field
    INX
    BNE IMF_SK
IMF_1:
    CMP #'"'
    BNE IMF_PLAIN
    ; --- quoted field ---
    INC IM_Q
    INX                 ; skip opening '"'
IMF_QL:
    CPX IM_LL
    BCS IMF_DONE        ; no closing '"' before end of line: accept as-is
    LDA IM_LINE,X
    INX
    CMP #'"'
    BNE IMF_QPUT        ; regular char: store it
    ; '"' found: check whether it is doubled
    CPX IM_LL
    BCS IMF_DONE        ; '"' at end of line: closing quote
    LDA IM_LINE,X
    CMP #'"'
    BNE IMF_QEND        ; single '"': closing quote
    INX                 ; '""': one literal '"'
IMF_QPUT:
    JSR IMF_PUT
    JMP IMF_QL
IMF_QEND:
    ; scan past closing '"' to reach the separating ','
    CPX IM_LL
    BCS IMF_DONE
    LDA IM_LINE,X
    INX
    CMP #','
    BNE IMF_QEND
    INC IM_MORE         ; ',' found: another field follows
    BNE IMF_DONE
    ; --- unquoted field ---
IMF_PLAIN:
    CPX IM_LL
    BCS IMF_TRIM        ; end of line: trim and done
    LDA IM_LINE,X
    INX
    CMP #','
    BEQ IMF_COM         ; separator
    JSR IMF_PUT
    JMP IMF_PLAIN
IMF_COM:
    INC IM_MORE         ; another field follows
IMF_TRIM:
    ; trim trailing spaces
    LDY IM_FLN
    BEQ IMF_DONE
    LDA IM_FLD-1,Y      ; last char (1-based Y: IM_FLD[IM_FLN-1])
    CMP #' '
    BNE IMF_DONE
    DEC IM_FLN
    JMP IMF_TRIM
IMF_DONE:
    STX IM_P
    RTS

; IMF_PUT  Append byte A to IM_FLD.  No overflow check: IM_FLD is 256 bytes.
IMF_PUT:
    LDY IM_FLN
    STA IM_FLD,Y
    INC IM_FLN
    RTS

; IM_ISHDR  C=1 if the current line is exactly the column-name header.
; Matches the header written by INTO OUTFILE ... CSV.  Case-insensitive.
; Exactly ncol fields, each matching the corresponding SCH1 column name.
; Input:  IM_LINE/IM_LL from IM_RDLN; SCH1 loaded
; Output: C=1 = header (skip), C=0 = data row
IM_ISHDR:
    JSR IM_START
IMH_LP:
    JSR IM_FIELD
    LDA IM_FLN
    BEQ IMH_NO          ; empty field: not a column name
    CMP #11             ; column names are at most 10 chars
    BCS IMH_NO
    LDY #0
    LDX IM_CR           ; SCH1 offset of this column's name
IMH_CMP:
    LDA IM_FLD,Y
    JSR TOUPPER
    CMP SCH1,X          ; compare with schema name (already uppercase)
    BNE IMH_NO
    INX
    INY
    CPY IM_FLN
    BNE IMH_CMP
    ; field chars exhausted: schema name must end here too
    CPY #10
    BEQ IMH_NX          ; 10-char field covers the whole name slot
    LDA SCH1,X          ; schema name must have a space (padding) here
    CMP #' '
    BNE IMH_NO          ; schema name longer than field: mismatch
IMH_NX:
    JSR IM_NEXTC
    BCS IMH_LAST        ; last column
    LDA IM_MORE
    BNE IMH_LP          ; another field: continue
    ; more schema columns but no more fields: not a header
IMH_NO:
    CLC
    RTS
IMH_LAST:
    LDA IM_MORE
    BNE IMH_NO          ; more fields than schema columns
    SEC                 ; exactly ncol fields matched: header
    RTS

; IM_START  Reset to column 0, start of line.  Clears IM_P, IM_C, IM_TERR;
; sets IM_CR = 12 (first column record is at SCH1+12, after the 12-byte header).
IM_START:
    LDA #0
    STA IM_P
    STA IM_C
    STA IM_TERR
    LDA #12             ; SCH1+12 = first column record
    STA IM_CR
    RTS

; IM_NEXTC  Advance IM_C and IM_CR to the next column record.
; Returns C=1 when IM_C reaches SCH1+3 (ncol), meaning the last column is done.
IM_NEXTC:
    INC IM_C
    LDA IM_CR
    CLC
    ADC #16             ; each column record is 16 bytes
    STA IM_CR
    LDA IM_C
    CMP SCH1+3          ; SCH1+3 = ncol
    RTS

; IM_PARSE  Parse one CSV line (IM_LINE / IM_LL) into ROWBUF.
; Zeros ROWBUF[0..stride-1], sets status 1 (live), then calls IM_FIELD and
; IM_PUTCOL for each column.  Returns C=0 on success; C=1 with A/Y = error
; message on NOT ENOUGH COLUMNS, TOO MANY COLUMNS, or TYPE MISMATCH IN col.
IM_PARSE:
    ; zero ROWBUF (clears null bitmap and CHAR padding)
    LDA #0
    TAX
IMP_Z:
    STA ROWBUF,X
    INX
    CPX SCH1+5          ; SCH1+5 = stride
    BNE IMP_Z
    LDA #1
    STA ROWBUF          ; status 1 = live row
    JSR IM_START
IMP_COL:
    JSR IM_FIELD
    JSR IM_PUTCOL
    BCS IMP_TYPE
    JSR IM_NEXTC
    BCS IMP_LAST        ; last column done
    LDA IM_MORE
    BNE IMP_COL         ; another field: continue
    ; more columns but no more fields
    LDA #<IM_MFEW
    LDY #>IM_MFEW
    SEC
    RTS
IMP_LAST:
    ; all columns done: check for extra fields
    LDA IM_MORE
    BNE IMP_MANY
    CLC
    RTS
IMP_MANY:
    LDA #<IM_MMANY
    LDY #>IM_MMANY
    SEC
    RTS
IMP_TYPE:
    INC IM_TERR         ; column name appended to the error message
    LDA #<IM_MTYPE
    LDY #>IM_MTYPE
    SEC
    RTS

; IM_PUTCOL  Store field IM_FLD[0..IM_FLN-1] into ROWBUF for column IM_C.
; Reads column metadata from SCH1+IM_CR: type (+10), size (+11), offset (+12),
; flags (+13).  Empty unquoted field or INT/REAL "" = NULL (or AUTO id).
; Quoted-empty "" in a CHAR column = empty string.  C=1 on type mismatch.
; AFP uses ZP $D4-$FF (FR0, CIX, INBUFF); those ZP locations are dead after the call.
; Input:  IM_FLD/IM_FLN/IM_Q from IM_FIELD; IM_CR = SCH1 record offset
; Output: ROWBUF updated; SCH1+8/9 (NEXT_ID) may be incremented; C=0 or C=1
IM_PUTCOL:
    LDX IM_CR
    LDA SCH1+10,X       ; column type: 1=INT, 2=REAL, 3=CHAR
    STA IM_TY
    LDA SCH1+11,X       ; stored size in bytes
    STA IM_SZ
    LDA SCH1+12,X       ; data offset within the row
    STA IM_OFF
    LDA SCH1+13,X       ; flags byte
    STA IM_FLG
    LDA IM_FLN
    BNE IMC_VAL         ; field has content
    ; empty field
    LDA IM_Q
    BEQ IMC_EMPTY       ; unquoted empty: NULL
    LDA IM_TY
    CMP #3
    BEQ IMC_VAL         ; quoted-empty CHAR: empty string
    ; quoted-empty INT or REAL: fall through to NULL
IMC_EMPTY:
    ; NULL; check for AUTO column
    LDA IM_FLG
    AND #1              ; bit 0 = AUTO
    BEQ IMC_NULL
    ; AUTO column: assign next id
    INC SCH1+8          ; NEXT_ID lo (SCH1+8/9)
    BNE IMC_A1
    INC SCH1+9
IMC_A1:
    LDX IM_OFF
    LDA SCH1+8          ; new NEXT_ID lo
    STA ROWBUF,X
    LDA SCH1+9          ; hi byte
    STA ROWBUF+1,X
    CLC
    RTS
IMC_NULL:
    ; set null bit: bit (IM_C mod 8) of ROWBUF[1 + IM_C/8]
    LDA IM_C
    LSR
    LSR
    LSR                 ; /8 = null-bitmap byte index
    TAX
    LDA IM_C
    AND #7              ; bit position within that byte
    TAY
    LDA BITMASK,Y       ; mask for bit IM_C mod 8
    ORA ROWBUF+1,X
    STA ROWBUF+1,X
    CLC
    RTS
IMC_VAL:
    LDA IM_TY
    CMP #1
    BEQ IMC_INT
    CMP #2
    BNE IMC_CHAR
    JMP IMC_REAL
    ; --- CHAR ---
IMC_CHAR:
    ; store length byte then min(field_len, col_width) characters
    LDA IM_SZ
    SEC
    SBC #1              ; max chars = IM_SZ - 1 (IM_SZ includes the length byte)
    CMP IM_FLN
    BCC IMC_C1          ; truncate if needed
    LDA IM_FLN
IMC_C1:
    LDX IM_OFF
    STA ROWBUF,X        ; length byte
    STA IM_T
    LDY #0
IMC_CL:
    CPY IM_T
    BCS IMC_CD
    LDA IM_FLD,Y
    STA ROWBUF+1,X      ; character (after length byte)
    INX
    INY
    BNE IMC_CL
IMC_CD:
    CLC
    RTS

    ; --- INT field parser ---
    ; Accepts [+|-]digits, -32768..32767.  Uses EI_MUL10ADD for accumulation.
    ; Range guard: if EI_HI > $0C (hi byte of 3276), or EI_HI = $0C and
    ; EI_LO >= $CD ($0C$CD = 3277), the next *10+digit would exceed 32767.
IMC_INT:
    LDA #0
    STA EI_LO
    STA EI_HI
    STA IM_NEG
    STA IM_ND
    TAY
    LDA IM_FLD
    CMP #'-'
    BNE IMI_PL
    INC IM_NEG          ; negative
    INY
    BNE IMI_LP
IMI_PL:
    CMP #'+'
    BNE IMI_LP
    INY
IMI_LP:
    CPY IM_FLN
    BCS IMI_END
    LDA IM_FLD,Y
    SEC
    SBC #'0'            ; ASCII digit -> 0-9
    CMP #10
    BCS IMI_BAD         ; non-digit: type mismatch
    STA IM_T
    ; range guard: reject if accumulator >= 3277 (next *10 would overflow)
    LDA EI_HI
    CMP #$0C            ; hi byte of 3276
    BCC IMI_OK
    BNE IMI_BAD         ; hi > $0C: overflow
    LDA EI_LO
    CMP #$CD            ; $0C$CC = 3276; $0C$CD = 3277 would overflow
    BCS IMI_BAD
IMI_OK:
    LDA IM_T
    JSR EI_MUL10ADD
    INY
    INC IM_ND
    BNE IMI_LP
IMI_END:
    LDA IM_ND
    BEQ IMI_BAD         ; no digits at all
    ; -32768 special case: magnitude $8000 is valid only if IM_NEG=1
    LDA EI_HI
    BPL IMI_SIGN        ; hi bit clear: magnitude fits in 15 bits
    LDA IM_NEG
    BEQ IMI_BAD         ; +32768 overflows
    LDA EI_LO
    BNE IMI_BAD         ; not exactly $8000
    LDA EI_HI
    CMP #$80
    BNE IMI_BAD
    ; magnitude is $8000 = 32768, IM_NEG=1: negating gives $8000 = -32768 (correct)
IMI_SIGN:
    LDA IM_NEG
    BEQ IMI_ST
    ; negate
    SEC
    LDA #0
    SBC EI_LO
    STA EI_LO
    LDA #0
    SBC EI_HI
    STA EI_HI
IMI_ST:
    LDX IM_OFF
    LDA EI_LO
    STA ROWBUF,X        ; INT lo byte
    LDA EI_HI
    STA ROWBUF+1,X      ; INT hi byte
    LDA IM_FLG
    AND #1              ; bit 0 = AUTO
    BEQ IMI_GOOD
    ; explicit value in AUTO column: raise NEXT_ID
    LDA EI_LO
    STA IS_VL
    LDA EI_HI
    STA IS_VH
    JSR IS_RAISE        ; IS_RAISE uses EI_SCH+8/9; SCH1 = EI_SCH
IMI_GOOD:
    CLC
    RTS
IMI_BAD:
    SEC
    RTS

    ; --- REAL field parser ---
    ; Copy field to LBUFF, append $9B (AFP's string terminator), call AFP.
    ; AFP reads from INBUFF ($F3/$F4) starting at CIX ($F2) and leaves the
    ; 6-byte BCD result in FR0 ($D4-$D9).  AFP owns all of ZP $D4-$FF.
    ; Check CIX = IM_FLN to reject trailing garbage ("3.14x" = type mismatch).
    ; LBUFF is 128 bytes; fields >= 100 chars are rejected to stay safe.
IMC_REAL:
    LDA IM_FLN
    CMP #100            ; guard: LBUFF is 128 bytes
    BCS IMI_BAD
    LDY #0
IMR_CP:
    LDA IM_FLD,Y
    STA LBUFF,Y
    INY
    CPY IM_FLN
    BNE IMR_CP
    LDA #$9B
    STA LBUFF,Y         ; AFP stops at $9B
    LDA #<LBUFF
    STA INBUFF          ; INBUFF ($F3/$F4): AFP reads from here
    LDA #>LBUFF
    STA INBUFF+1
    LDA #0
    STA CIX             ; CIX ($F2): index AFP starts at
    JSR AFP
    BCS IMI_BAD
    LDA CIX             ; chars AFP consumed
    CMP IM_FLN          ; must equal field length (no trailing garbage)
    BNE IMI_BAD
    LDX IM_OFF
    LDY #0
IMR_ST:
    LDA FR0,Y           ; copy 6-byte BCD result from FR0 to ROWBUF
    STA ROWBUF,X
    INX
    INY
    CPY #6
    BNE IMR_ST
    CLC
    RTS

; --- message strings ---
IMPCMD:   dta c'IMPORT',0        ; matched in ENGSCR.ASM dispatch
IM_MLINE: dta c'LINE ',0
IM_MFEW:  dta c'NOT ENOUGH COLUMNS',0
IM_MMANY: dta c'TOO MANY COLUMNS',0
IM_MTYPE: dta c'TYPE MISMATCH IN ',0  ; column name follows when IM_TERR=1
IM_MNONE: dta c'NOTHING IMPORTED',0
IM_MDONE: dta c' rows imported',0

; --- state variables ---
IM_FS:    dta 0         ; INBUF offset of CSV filename
IM_FL:    dta 0         ; CSV filename length
IM_PASS:  dta 0         ; 0 = check only, 1 = write
IM_SIDL:  dta 0         ; NEXT_ID lo saved before pass 0
IM_SIDH:  dta 0         ; NEXT_ID hi
IM_LNL:   dta 0         ; current line number lo (1-based)
IM_LNH:   dta 0         ; current line number hi
IM_NL:    dta 0         ; rows imported lo
IM_NH:    dta 0         ; rows imported hi
IM_BP:    dta 0         ; position within IM_BLK
IM_BN:    dta 0         ; valid bytes in IM_BLK
IM_EOF:   dta 0         ; set when the last block is read
IM_LL:    dta 0         ; current line length
IM_P:     dta 0         ; parse position within IM_LINE
IM_FLN:   dta 0         ; field length
IM_Q:     dta 0         ; 1 if the field was quoted
IM_MORE:  dta 0         ; 1 if ',' follows (another field on this line)
IM_C:     dta 0         ; column index (0-based)
IM_CR:    dta 0         ; SCH1 offset of current column's record (12 + 16*IM_C)
IM_TY:    dta 0         ; column type: 1=INT, 2=REAL, 3=CHAR
IM_SZ:    dta 0         ; column stored size in bytes
IM_OFF:   dta 0         ; column data offset within the row
IM_FLG:   dta 0         ; column flags (bit 0 = AUTO)
IM_NEG:   dta 0         ; 1 if INT field has a leading '-'
IM_ND:    dta 0         ; digit count in INT parser
IM_TERR:  dta 0         ; 1 = type mismatch (column name appended to error)
IM_ML:    dta 0         ; error message pointer lo (IM_LERR)
IM_MH:    dta 0         ; error message pointer hi
IM_T:     dta 0         ; scratch byte
