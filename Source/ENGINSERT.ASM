; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; ENGINSERT.ASM - INSERT INTO table [cols] VALUES (vals).
; Included by ENGINE.ASM.
;
; Two forms:
;   Implied order (PL_NCOL=0): value i goes to schema column i.
;   Named columns (PL_NCOL>0): each value goes to the named column; omitted
;   columns are NULL (AUTO: next id).  EI_NAMED rewrites this form into the
;   implied one first.
;
; The row is assembled in ROWBUF: zeroed first, status byte set to 1
; (live), then each column's value is written at its schema offset.  NULL
; columns have their null-bitmap bit set; the data bytes stay zero.  The
; finished row is appended to T.DAT (CIO mode 9) and the schema row count
; at EI_SCH+6/+7 is incremented before T.SCH is rewritten.
;
; Also holds EI_FINDCOL / EI_FINDTOK (column-name lookup, shared with SELECT
; and UPDATE), EI_SETSCHP (schema column pointer), EI_NAMEEQ (name compare),
; EI_PUTVAL / EI_PUT_CHAR / EI_PUT_INT / EI_PUT_REAL (value converters), and
; EI_MUL10ADD (decimal digit accumulator for EI_PUT_INT).
; =============================================================================
EINSERT:
    ; --- 1. Read schema ---
    LDA PL_TABLE
    LDY #<SCHEXT
    LDX #>SCHEXT
    JSR EFNAME             ; build "Hd:TABLE.SCH\9B" in FNAME
    LDA #4                 ; read mode
    JSR EF_OPEN
    BPL EI_SCH_RD
    JMP EI_CIO             ; table not found
EI_SCH_RD:
    LDA #<EI_SCH
    LDY #>EI_SCH
    LDX #255               ; whole schema fits in 255 bytes
    JSR EF_GETN
    JSR EF_CLOS

    LDA EI_SCH+0           ; verify "SQ" magic
    CMP #'S'
    BEQ EI_SQ1
    JMP EI_CIO             ; not a schema file
EI_SQ1:
    LDA EI_SCH+1
    CMP #'Q'
    BEQ EI_SQ2
    JMP EI_CIO
EI_SQ2:
    JSR EI_NAMED           ; a column list becomes positional values (omitted = NULL)
    LDA EI_SCH+3           ; ncol
    STA ECOFF              ; column count
    LDA EI_SCH+5           ; row size
    STA EROW

    ; --- 2. Validate value count ---
    LDA PL_NVAL            ; value count must equal schema ncol
    CMP ECOFF
    BEQ EI_BUILD
    JMP EI_MISMATCH

    ; --- 3. Build row in ROWBUF ---
    ; Zero the whole row (NULL columns and pad bytes stay zero), then set
    ; status byte to 1 (live), then fill each column's value.
EI_BUILD:
    LDA #0
    LDX EROW               ; stride bytes to zero
EI_CLR:
    DEX
    STA ROWBUF,X
    BNE EI_CLR
    LDA #1
    STA ROWBUF             ; status byte 1 = live row

    LDA #0
    STA ECIDX              ; value index (0..PL_NVAL-1)

EI_VLOOP:
    LDA ECIDX
    CMP PL_NVAL
    BCC EI_VLOOP_GO
    JMP EI_VDONE
EI_VLOOP_GO:
    ; Schema column = value index (EI_NAMED made a column list positional).
    LDA ECIDX
    STA EI_HI              ; j saved before EI_SETSCHP trashes A
    JSR EI_SETSCHP         ; EVEC -> schema column record for ECIDX
    LDX ECIDX
    LDA PL_VALS,X          ; token offset for this value
    STA EI_VTOK

    ; LASTID([table]) pseudo-function: use the last AUTO id
    LDX EI_VTOK
    LDA TOKBUF,X           ; token type
    CMP #T_KW
    BNE EI_NOT_LASTID
    LDA TOKBUF+1,X         ; keyword id
    CMP #K_LASTID
    BNE EI_NOT_LASTID
    JSR EI_DO_LASTID       ; writes NEXT_ID to ROWBUF at column's offset
    INC ECIDX
    JMP EI_VLOOP
EI_NOT_LASTID:
    ; AUTO column receiving NULL: auto-increment.
    LDY #13
    LDA (EVEC),Y           ; column flags (bit 0 = AUTO)
    BEQ EI_NOID            ; not AUTO: store value normally
    LDX EI_VTOK
    LDA TOKBUF,X           ; token type
    CMP #T_KW
    BNE EI_NOID
    LDA TOKBUF+1,X         ; keyword id
    CMP #K_NULL
    BNE EI_NOID
    ; NULL into AUTO column: assign next id
    LDY #12
    LDA (EVEC),Y           ; column's data offset
    STA EI_DST
    INC EI_SCH+8           ; advance NEXT_ID lo (schema +8/+9)
    BNE EI_AID_OK
    INC EI_SCH+9
EI_AID_OK:
    LDY EI_DST
    LDA EI_SCH+8           ; new NEXT_ID lo
    STA ROWBUF,Y
    INY
    LDA EI_SCH+9           ; new NEXT_ID hi
    STA ROWBUF,Y
    INC ECIDX
    JMP EI_VLOOP
EI_NOID:
    ; Explicit NULL on a non-AUTO column: set the null-bitmap bit.
    ; Column data bytes stay zero (from EI_CLR).
    LDX EI_VTOK
    LDA TOKBUF,X           ; token type
    CMP #T_KW
    BNE EI_NULL_NO
    LDA TOKBUF+1,X         ; keyword id
    CMP #K_NULL
    BNE EI_NULL_NO
    ; set bit j in the null bitmap at ROWBUF[1 + j>>3]
    LDA EI_HI              ; j = schema column index
    LSR
    LSR
    LSR                    ; j >> 3 = null-bitmap byte index
    TAX
    LDA EI_HI
    AND #7                 ; bit position within that byte
    TAY
    LDA BITMASK,Y          ; BITMASK[0..7] = 1,2,4,8,16,32,64,128
    ORA ROWBUF+1,X
    STA ROWBUF+1,X
    INC ECIDX
    JMP EI_VLOOP
EI_NULL_NO:
    JSR EI_PUTVAL          ; convert and store value using EVEC[10..12] type/size/offset
    INC ECIDX
    JMP EI_VLOOP

EI_VDONE:
    ; --- 4. Append row to T.DAT ---
    LDA PL_TABLE
    LDY #<DATEXT
    LDX #>DATEXT
    JSR EFNAME
    LDA #9                 ; append mode (creates the file if absent)
    JSR EF_OPEN
    BMI EI_CIO

    JSR IS_AUTOFIX         ; if any explicit value went into an AUTO column, raise NEXT_ID
    LDA #<ROWBUF
    LDY #>ROWBUF
    ; Reload stride from EI_SCH+5: CIO during EF_OPEN can trash EROW ($E8).
    LDX EI_SCH+5           ; row size
    JSR EF_PUTN            ; write the assembled row
    BMI EI_CIO2
    JSR EF_CLOS

    ; --- 5. Rewrite T.SCH with updated row count ---
    ; Row count is 16-bit little-endian at EI_SCH+6/+7.
    INC EI_SCH+6
    BNE EI_CNT_OK
    INC EI_SCH+7
EI_CNT_OK:
    LDA PL_TABLE
    LDY #<SCHEXT
    LDX #>SCHEXT
    JSR EFNAME
    LDA #8                 ; write mode (truncate and rewrite)
    JSR EF_OPEN
    BMI EI_CIO

    ; Schema size = 12-byte header + ncol * 16 bytes per column record.
    ; Reload ncol from EI_SCH+3: CIO during EF_OPEN can trash ECOFF ($EA).
    LDA EI_SCH+3           ; ncol
    ASL
    ASL
    ASL
    ASL                    ; ncol * 16
    CLC
    ADC #12                ; + 12-byte header
    TAX                    ; X = total bytes (max 15 cols: 15*16+12 = 252)
    LDA #<EI_SCH
    LDY #>EI_SCH
    JSR EF_PUTN            ; write updated schema (row count and NEXT_ID reflected)
    BMI EI_CIO2
    JMP EF_CLOS

EI_CIO2:                   ; (EERR closes IOCB #1 after saving the CIO status)
EI_CIO:
    LDA #0                 ; EM_CIO = 0 (CIO error)
    JMP EERR
EI_MISMATCH:
    LDA #EM_VALCNT         ; wrong number of values
    JMP EERR
EI_BADCOL_ERR:
    LDA #EM_BADCOL         ; named column not in schema
    JMP EERR

; EI_NAMED  INSERT with a column list: turn it into a full positional value
; list, so an omitted column gets NULL and an omitted AUTO column its next id,
; exactly as INSERT ... VALUES (NULL, ...).  The NULL is a keyword token
; written in the record after the token list's end record.  Does nothing
; without a column list.
; Errors (no return): WRONG VALUE COUNT, COLUMN NOT FOUND.
EI_NAMED:
    LDA PL_NCOL
    BEQ ENM_RTS         ; no column list
    CMP PL_NVAL
    BNE EI_MISMATCH
    LDX #0
ENM_END:
    LDA TOKBUF,X        ; token type: T_END (0) is the end record
    BEQ ENM_NUL
    INX
    INX
    INX
    INX
    BNE ENM_END
ENM_NUL:
    INX                 ; the 4-byte record after it
    INX
    INX
    INX
    LDA #T_KW
    STA TOKBUF,X
    LDA #K_NULL
    STA TOKBUF+1,X
    TXA
    LDX #MAXVAL-1
ENM_CLR:
    STA ENM_V,X         ; every column starts as NULL
    DEX
    BPL ENM_CLR
    LDA #0
    STA ECIDX
ENM_LP:
    JSR EI_FINDCOL      ; schema column for list entry ECIDX
    CMP #$FF
    BEQ EI_BADCOL_ERR
    TAY
    LDX ECIDX
    LDA PL_VALS,X
    STA ENM_V,Y         ; its value goes to that column's position
    INC ECIDX
    LDA ECIDX
    CMP PL_NCOL
    BCC ENM_LP
    LDX EI_SCH+3        ; from now on: ncol values in schema order
    STX PL_NVAL
ENM_CP:
    LDA ENM_V-1,X
    STA PL_VALS-1,X
    DEX
    BNE ENM_CP
    STX PL_NCOL         ; 0 = no column list
ENM_RTS:
    RTS
ENM_V:  dta 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0     ; MAXVAL value tokens by schema column

; =============================================================================
; EI_DO_LASTID  Handle LASTID([tablename]) value in an INSERT.
; LASTID with no argument returns NEXT_ID of the INSERT target table.
; LASTID(othertable) reads that table's .SCH header and returns its NEXT_ID.
; Writes the 2-byte INT result to ROWBUF at EVEC+12 (column data offset).
;
; Input:  EI_VTOK = token offset of the K_LASTID token;
;         EVEC -> schema column record for the destination column.
;         Token layout at EI_VTOK: [KW K_LASTID][SYM '('][ID name][SYM ')']
;         (each token is 4 bytes; +4 = following token, +8 = two beyond)
; Output: ROWBUF at column offset = NEXT_ID lo then hi
; =============================================================================
EI_DO_LASTID:
    LDX EI_VTOK
    LDA TOKBUF+4,X         ; type of the token following LASTID
    CMP #T_SYM
    BNE EI_LID_SELF        ; no '(': use the INSERT table's own NEXT_ID
    LDA TOKBUF+5,X         ; symbol byte
    CMP #'('
    BNE EI_LID_SELF
    ; tablename is two tokens past K_LASTID (at EI_VTOK+8)
    LDA EI_VTOK
    CLC
    ADC #8                 ; skip past K_LASTID and '('
    LDY #<SCHEXT
    LDX #>SCHEXT
    JSR EFNAME             ; build FNAME for the named table
    LDA #4                 ; read mode
    JSR EF_OPEN
    BMI EI_LID_SELF        ; open failed: fall back to INSERT table
    LDA #<EI_SCH2
    LDY #>EI_SCH2
    LDX #12                ; just the 12-byte header; NEXT_ID is at +8/+9
    JSR EF_GETN
    JSR EF_CLOS
    LDA EI_SCH2+8          ; other table's NEXT_ID lo
    STA EI_LO
    LDA EI_SCH2+9          ; other table's NEXT_ID hi
    STA EI_HI
    JMP EI_LID_STORE
EI_LID_SELF:
    LDA EI_SCH+8           ; INSERT table's NEXT_ID lo (may have been raised by AUTO)
    STA EI_LO
    LDA EI_SCH+9
    STA EI_HI
EI_LID_STORE:
    LDY #12
    LDA (EVEC),Y           ; column data offset within ROWBUF
    TAY
    LDA EI_LO
    STA ROWBUF,Y           ; NEXT_ID lo
    INY
    LDA EI_HI
    STA ROWBUF,Y           ; NEXT_ID hi
    RTS

; =============================================================================
; EI_SETSCHP  Set EVEC ($EC/$ED) to point to schema column record A in EI_SCH.
; Column records start at EI_SCH+12 (after the 12-byte header); each is 16 bytes.
; EVEC = EI_SCH+12 + A*16.
; Input:  A = column index (0-based; up to 30 for a joined schema)
; Output: EVEC -> the 16-byte column record
; 16-bit arithmetic (4 ASL/ROL pairs) is needed because a JOIN merges schemas
; and can have up to 30 columns, so A*16 can exceed 255.
; =============================================================================
EI_SETSCHP:
    STA EVEC
    LDA #0
    STA EVEC+1
    ASL EVEC
    ROL EVEC+1
    ASL EVEC
    ROL EVEC+1
    ASL EVEC
    ROL EVEC+1
    ASL EVEC
    ROL EVEC+1             ; EVEC = index * 16
    LDA EVEC
    CLC
    ADC #<(EI_SCH+12)
    STA EVEC
    LDA EVEC+1
    ADC #>(EI_SCH+12)
    STA EVEC+1
    RTS

; =============================================================================
; EI_FINDCOL  Find the schema column matching PL_COLS[ECIDX*3+1], the name
; token of the ECIDX-th named column in the INSERT column list.
; Input:  ECIDX = INSERT value loop index (0-based)
; Output: A = schema column index (0-based); EVEC -> that column's record;
;         A = $FF if not found
; RST/RLN are saved before the loop because EI_NAMEEQ advances RST; they are
; restored before each call.
; =============================================================================
EI_FINDCOL:
    LDA ECIDX              ; value index
    ASL
    CLC
    ADC ECIDX              ; ECIDX * 3 = PL_COLS byte offset for this entry
    TAX
    LDA PL_COLS+1,X        ; PL_COLS[ECIDX*3+1] = token offset of the column name
    TAX
; EI_FINDTOK  Shared entry: search for the schema column matching TOKBUF name token at X.
; Handles "table.name" qualifiers: EJ_COLRANGE resolves the qualifier to a search range
; [EJ_CLO..EJ_CHI) so joins work correctly.  For single-table statements the range
; covers all columns.
EI_FINDTOK:
    JSR EJ_COLRANGE        ; X may advance past "qualifier."; sets EJ_CLO/EJ_CHI
    BCS EI_FC_NOTFOUND     ; unknown qualifier: not found
    LDA TOKBUF+2,X         ; field-name token: start in INBUF (1-based)
    STA RST
    STA EI_SRST            ; saved so EI_NAMEEQ's advance of RST can be undone each pass
    LDA TOKBUF+3,X         ; field-name token length
    STA RLN
    STA EI_SRLN
    LDA EJ_CLO
    STA EI_SCHIDX          ; schema search starts at EJ_CLO
EI_FC1:
    LDA EI_SCHIDX
    CMP EJ_CHI             ; past the column range for this table?
    BCS EI_FC_NOTFOUND
    LDA EI_SCHIDX
    JSR EI_SETSCHP         ; EVEC -> schema column record EI_SCHIDX
    LDA EI_SRST            ; restore RST/RLN before each EI_NAMEEQ call
    STA RST
    LDA EI_SRLN
    STA RLN
    JSR EI_NAMEEQ          ; Z=1 if names match
    BEQ EI_FC_FOUND
    INC EI_SCHIDX
    JMP EI_FC1
EI_FC_FOUND:
    LDA EI_SCHIDX          ; EVEC already points to this column
    RTS
EI_FC_NOTFOUND:
    LDA #$FF               ; not found
    RTS

; =============================================================================
; EI_NAMEEQ  Compare uppercased token text against the 10-byte space-padded
; schema column name at EVEC+0..+9.  Token text shorter than 10 chars is
; treated as right-padded with spaces, matching the schema's storage format.
; Input:  RST = 1-based start of token text in INBUF; RLN = token length;
;         EVEC -> schema column record (name in bytes [0..9])
; Output: Z=1 (A=0) equal; Z=0 (A=$FF) not equal
; RST is advanced as token chars are consumed; callers that compare the same
; token against multiple columns must save and restore RST/RLN before each call.
; =============================================================================
EI_NAMEEQ:
    LDA RLN
    STA EI_SZ              ; token chars remaining
    LDY #0
EI_NE1:
    CPY #10                ; schema name field is 10 bytes
    BCS EI_NE_MATCH        ; matched all 10 without a mismatch: equal
    LDA EI_SZ
    BEQ EI_NE_SPC          ; token exhausted: pad with spaces
    LDX RST
    DEX
    LDA INBUF,X            ; next token char
    JSR TOUPPER            ; case-insensitive
    DEC EI_SZ
    INC RST
    JMP EI_NE_GOT
EI_NE_SPC:
    LDA #' '               ; space-pad to match schema's right-padded name
EI_NE_GOT:
    STA ENULL              ; hold token char while (EVEC),Y fetches schema char
    LDA (EVEC),Y
    CMP ENULL
    BNE EI_NE_NO           ; mismatch
    INY
    JMP EI_NE1
EI_NE_NO:
    LDA #$FF               ; not equal
    RTS
EI_NE_MATCH:
    LDA #0                 ; equal
    RTS

; =============================================================================
; EI_PUTVAL  Convert the value token at EI_VTOK and store it in ROWBUF.
; Reads column metadata from EVEC (set by EI_FINDCOL or EI_SETSCHP).
; Dispatches on column type to EI_PUT_CHAR / EI_PUT_INT / EI_PUT_REAL.
; Input:  EI_VTOK = token offset; EVEC -> schema column record
; Output: ROWBUF at column's data offset filled with the converted value
; =============================================================================
EI_PUTVAL:
    LDY #12
    LDA (EVEC),Y           ; column data offset within ROWBUF
    STA EI_DST
    LDY #11
    LDA (EVEC),Y           ; column size (INT=2, REAL=6, CHAR=n+1)
    STA EI_SZ
    LDY #10
    LDA (EVEC),Y           ; column type: 1=INT, 2=REAL, 3=CHAR
    CMP #1
    BEQ EI_PUT_INT
    CMP #2
    BNE EI_PUT_CHAR        ; not REAL: CHAR
    JMP EI_PUT_REAL

; =============================================================================
; EI_PUT_CHAR  Write CHAR value as [len][chars...][$00 pad] into ROWBUF.
; Storage: n+1 bytes — a 1-byte length prefix followed by n data bytes.
; Strings shorter than n are zero-padded on the right; longer ones are
; truncated to n chars.
; Example: "HELLO" into CHAR(10) -> 05 48 45 4C 4C 4F 00 00 00 00 00
; Input:  EI_DST = field offset in ROWBUF; EI_SZ = n+1 (column size);
;         EI_VTOK = string token (START/LEN in TOKBUF; text in INBUF, quotes stripped)
; Output: ROWBUF[EI_DST..EI_DST+n] = [len][chars...][0 pad]
; =============================================================================
EI_PUT_CHAR:
    DEC EI_SZ              ; EI_SZ = n (max chars, not counting the length byte)
    LDX EI_VTOK
    LDA TOKBUF+2,X         ; START: 1-based position of string content in INBUF (quotes stripped)
    STA RST
    LDA TOKBUF+3,X         ; LEN: character count (without quotes)
    CMP EI_SZ              ; truncate to column width if too long
    BCC EI_PC0             ; string fits: use actual length
    LDA EI_SZ              ; truncate to field width
EI_PC0:
    STA RLN                ; bytes to copy
    LDX EI_DST
    STA ROWBUF,X           ; write length prefix
    INC EI_DST
    LDA EI_SZ
    SEC
    SBC RLN                ; pad count = n - copy count
    STA EI_SZ

    LDA RST
    SEC
    SBC #1                 ; 1-based START -> 0-based INBUF index
    TAY
    LDX EI_DST
    LDA RLN
    BEQ EI_PC_PAD          ; zero-length string: skip to padding
EI_PC1:
    LDA INBUF,Y
    STA ROWBUF,X
    INX
    INY
    DEC RLN
    BNE EI_PC1
    STX EI_DST             ; save updated destination for the pad loop

EI_PC_PAD:
    ; Write EI_SZ zero bytes (may be zero if string filled the field).
    LDA EI_SZ
    BEQ EI_PC_DONE
    LDA #0
    LDX EI_DST
EI_PC2:
    STA ROWBUF,X
    INX
    DEC EI_SZ
    BNE EI_PC2
EI_PC_DONE:
    RTS

; =============================================================================
; EI_PUT_INT  Parse a decimal token and store as 2-byte signed little-endian INT.
; Handles an optional leading '-'.  The tokenizer emits '-' + digits as one
; T_NUM token.
; Input:  EI_VTOK = number token offset; EI_DST = field offset in ROWBUF
; Output: ROWBUF[EI_DST..EI_DST+1] = 16-bit signed integer, little-endian
; EI_SZ is repurposed as the negative flag (0=positive, 1=negative); INT size
; is a fixed 2 bytes so the normal column-size meaning is not needed here.
; =============================================================================
EI_PUT_INT:
    LDA #0
    STA EI_LO
    STA EI_HI
    STA EI_SZ          ; negative flag: 0=positive
    LDX EI_VTOK
    LDA TOKBUF+2,X     ; START (1-based)
    STA RST
    LDA TOKBUF+3,X     ; LEN
    STA RLN
    LDA RST
    SEC
    SBC #1             ; 1-based START -> 0-based INBUF index
    TAY
    LDA INBUF,Y
    CMP #'-'
    BNE EI_PI1         ; positive
    INC EI_SZ          ; negative flag
    INY
    DEC RLN
EI_PI1:
    LDA RLN
    BEQ EI_PI_DONE     ; all digits consumed
    LDA INBUF,Y
    SEC
    SBC #'0'           ; ASCII digit -> 0-9
    JSR EI_MUL10ADD    ; accumulate
    INY
    DEC RLN
    JMP EI_PI1
EI_PI_DONE:
    LDA EI_SZ
    BEQ EI_PI_STORE    ; positive: store as-is
    ; Two's complement negation of EI_HI:EI_LO.
    SEC
    LDA #0
    SBC EI_LO
    STA EI_LO
    LDA #0
    SBC EI_HI
    STA EI_HI
EI_PI_STORE:
    LDX EI_DST
    LDA EI_LO
    STA ROWBUF,X       ; lo byte
    INX
    LDA EI_HI
    STA ROWBUF,X       ; hi byte
    RTS

; =============================================================================
; EI_PUT_REAL  Convert ASCII number token to Atari 6-byte BCD float; store in ROWBUF.
; Uses AFP ($D800, OS FP ROM): copies token text to LBUFF ($0580), sets INBUFF
; ($F3/$F4) -> LBUFF and CIX ($F2) = 0, then calls AFP.  Result in FR0 ($D4-$D9).
; AFP owns ZP $D4-$FF; no shell state lives there while the engine runs (MEMMAP.TXT).
; On AFP overflow (C=1) the column bytes stay zero (ROWBUF is pre-zeroed by EI_CLR).
; Input:  EI_VTOK = number token offset; EI_DST = field offset in ROWBUF
; Output: ROWBUF[EI_DST..EI_DST+5] = 6-byte Atari BCD float (FR0 format)
; =============================================================================
EI_PUT_REAL:
    LDX EI_VTOK
    LDA TOKBUF+3,X         ; token character count
    BEQ EPR_DONE           ; zero-length: leave ROWBUF zeroed (AFP would fail)
    STA EI_SZ              ; char count for the copy loop
    LDA TOKBUF+2,X         ; START (1-based)
    SEC
    SBC #1                 ; 0-based INBUF index
    TAY
    LDX #0
EPR_COPY:
    LDA INBUF,Y
    STA LBUFF,X            ; copy token chars to LBUFF for AFP
    INY
    INX
    DEC EI_SZ
    BNE EPR_COPY
    LDA #' '
    STA LBUFF,X            ; AFP stops at any non-numeric char
    LDA #<LBUFF
    STA $F3                ; INBUFF ($F3/$F4) -> LBUFF
    LDA #>LBUFF
    STA $F4
    LDA #0
    STA CIX                ; AFP starts at LBUFF[0]
    JSR AFP                ; ASCII -> Atari BCD float in FR0; C=1 on error
    BCS EPR_DONE           ; overflow or parse error: leave ROWBUF zeroed
    LDX EI_DST             ; column's data offset in ROWBUF
    LDY #0
EPR_FR0:
    LDA FR0,Y              ; copy 6 bytes of FR0 ($D4-$D9) to ROWBUF
    STA ROWBUF,X
    INX
    INY
    CPY #6
    BNE EPR_FR0
EPR_DONE:
    RTS

; =============================================================================
; EI_MUL10ADD  EI_HI:EI_LO = EI_HI:EI_LO * 10 + A   (A = one decimal digit 0-9)
; Uses the x*10 = x*8 + x*2 identity.
; Input:  EI_HI:EI_LO = running total; A = next digit 0-9
; Output: EI_HI:EI_LO updated
; Used by EI_PUT_INT.
; =============================================================================
EI_MUL10ADD:
    PHA                    ; save digit across the shifts
    ASL EI_LO
    ROL EI_HI              ; *2
    LDA EI_LO
    STA EI_SRCP_L          ; *2 result saved
    LDA EI_HI
    STA EI_SRCP_H
    ASL EI_LO
    ROL EI_HI              ; *4
    ASL EI_LO
    ROL EI_HI              ; *8
    ; *2 + *8 = *10
    LDA EI_LO
    CLC
    ADC EI_SRCP_L
    STA EI_LO
    LDA EI_HI
    ADC EI_SRCP_H
    STA EI_HI              ; EI_HI:EI_LO = *10
    PLA
    CLC
    ADC EI_LO
    STA EI_LO
    BCC EI_MA1
    INC EI_HI
EI_MA1:
    RTS

