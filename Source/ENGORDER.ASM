; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; ENGORDER.ASM - ORDER BY sort and merge.
;
;   Syntax: ORDER BY key [ASC|DESC] {, key [ASC|DESC]}   (up to OB_MAX=4 keys)
;   key = projected column: name, T.name, expression alias, or 1-based position.
;   NULLs sort before all values (after all values for DESC).
;
; Callers:
;   PARSE.ASM:      OB_PARSE (from PSELECT after ORDER keyword accepted)
;   ENGSELECT.ASM:  OB_SETUP (from EI_SELECT after projection is built)
;                   OB_SORTF (after the scan, once the result file is closed)
;   ENGGROUP.ASM:   OB_SETUP (GROUP BY swaps keys in/out around it);
;                   OB_SORTF (GB_PASS: the phase-1 sort by the GROUP BY keys)
;
; Sort algorithm -- dump, then batch sort and merge (OB_SORTF):
;   - During the scan ES_FLUSH_PROJ writes PROJBUF unsorted to relative file 0
;     (SQLTEMP.TMP; SQLTMP3.TMP for GROUP BY phase 2).
;   - After the scan the dump is read back on IOCB #1 in batches of up to 255
;     rows into SORTBUF ($A000-$BAFF), and each batch is Shell-sorted with
;     OB_CMP (ties keep scan order).
;   - The first batch is written to relative file 1; each later batch is merged
;     with the sorted file so far (IOCB #5 reads it, IOCB #3 writes the other
;     file; file rows win ties, so the sort is stable).  OB_CUR alternates
;     between relative files 1 and 3 and names the result at the end.
;   Relative file n is OB_FNAME index (n + OB_BASE) mod 4.
;   With LIMIT n (and no DISTINCT), every pass stops after n rows (OB_ROOM):
;   rows past the first n can never be shown, so ORDER BY ... LIMIT n keeps
;   each merge small.
;
; Buffers:
;   OBPL  $9D00   row pointer low bytes  (up to 256 pointers)
;   OBPH  $9E00   row pointer high bytes
;   MRGBUF $9F00  one row from the previous file during merge
;   SORTBUF $A000-$BAFF  batch area (PRIBUF, JKEY, SECBUF: idle after the scan)
; IOCBs:
;   #1  reads the unsorted dump (OB_SORTF)
;   #3  writes the output temp file (via LS_PUTN from ENGSELECT.ASM)
;   #5  reads the previous sorted file during merge (OB_OPEN5/OB_CLOS5)
; =============================================================================

OB_MAX = 4              ; maximum ORDER BY keys
OBPL   = $9D00          ; sort: row pointer lo bytes, one per row (up to 256 rows)
OBPH   = $9E00          ; sort: row pointer hi bytes (parallel to OBPL)
MRGBUF = $9F00          ; merge: holds one row read from the previous sorted file
CIOB5  = $50            ; IOCB #5 offset

; Zero-page pointer pairs for OB_CMP (free in engine phase, outside FP ZP)
OB_PA  = $B2            ; /$B3 pointer to row A (the row being tested during sort)
OB_PB  = $B4            ; /$B5 pointer to row B (the key row or the MRGBUF row)

; -----------------------------------------------------------------------------
; OB_PARSE  Parse the ORDER BY clause.
;   Called from PARSE.ASM PSELECT after the ORDER keyword has been consumed.
;   Fills OB_TOK[0..OB_N) and OB_DIR[0..OB_N) for each key.  Errors abort
;   via PERRM.
;
;   Inputs:  PT (current token), OB_N (should be 0 from PARSE init)
;   Outputs: OB_N, OB_TOK[0..OB_N), OB_DIR[0..OB_N)
; -----------------------------------------------------------------------------
OB_PARSE:
    LDA #K_BY
    JSR EXPKW           ; require the BY keyword
OBP_ITEM:
    LDX OB_N
    CPX #OB_MAX
    BCC OBP_ROOM
    LDA #M_MANY         ; too many keys: "TOO MANY COLUMNS" parse error
    JMP PERRM
OBP_ROOM:
    LDX PT
    LDA TOKBUF,X
    CMP #T_NUM
    BNE OBP_COL
    JSR EXPNUM          ; positional: "ORDER BY 2" -> token for the number literal
    JMP OBP_GOT
OBP_COL:
    JSR EXPCOL          ; named: returns A = first token of name ['.' name]
OBP_GOT:
    LDX OB_N
    STA OB_TOK,X        ; save token offset for this key
    LDA #0
    STA OB_DIR,X        ; default direction: ASC (0)
    LDA #K_DESC
    JSR ACCKW           ; accept DESC keyword if present
    BCC OBP_ASC         ; not DESC: check for explicit ASC
    LDX OB_N
    LDA #1
    STA OB_DIR,X        ; DESC = 1
    BNE OBP_NEXT
OBP_ASC:
    LDA #K_ASC
    JSR ACCKW           ; accept ASC keyword if present (optional; direction stays 0)
OBP_NEXT:
    INC OB_N
    LDA #','
    JSR ACCSYM          ; ',' -> another key
    BCS OBP_ITEM
    RTS

; -----------------------------------------------------------------------------
; OB_SETUP  Hook called from EI_SELECT after COLBUF and ES_PSTRIDE are built.
;   Resolves each ORDER BY key to its projected column's null bit, row offset
;   and type.  Also handles GROUP BY: when present, the ORDER BY keys are
;   resolved now but the phase-1 sort uses the GROUP BY keys instead.
;
;   Inputs:  OB_N, OB_TOK[], COLBUF, ES_PSTRIDE, ES_RCOL, EI_SCH
;   Outputs: OB_CUR=0, OB_NFL=0, OB_BASE=0; OB_KB[], OB_KO[], OB_KT[]
;   Then calls IS_SETUP (ENGINSEL.ASM) which may also check constraints.
;   Errors abort via EERR.
; -----------------------------------------------------------------------------
OB_SETUP:
    LDA #0
    STA OB_CUR          ; start with SQLTEMP.TMP (index 0) as the current result file
    STA OB_NFL          ; flush count = 0
    STA OB_BASE         ; base 0: use SQLTEMP/SQLTMP2; GROUP BY phase 2 sets base=2
    LDA GB_N
    BEQ OBS_PLAIN       ; no GROUP BY: resolve ORDER BY keys directly
    ; GROUP BY present: resolve and park the ORDER BY keys first (OB_RESOLVE),
    ; then swap in the GROUP BY keys so phase 1 sorts by them (GB_SWAP/GB_LOADKEYS).
    JSR OB_RESOLVE      ; resolve ORDER BY keys -> OB_KB/KO/KT; validates names
    JSR GB_SWAP         ; save ORDER BY keys; install GROUP BY keys as the sort keys
    JSR GB_LOADKEYS     ; fill OB_KB/KO/KT from the GROUP BY key list
OBS_PLAIN:
    JSR OB_RESOLVE      ; resolve the active sort keys (GROUP BY or ORDER BY)
    JSR AG_CHECK        ; verify plain select columns are GROUP BY keys (ENGGROUP.ASM)
    JSR DS_SETUP        ; DISTINCT state (ENGDIST.ASM)
    JMP IS_SETUP        ; INSERT/CREATE..SELECT validation (ENGINSEL.ASM); returns via RTS

; OB_RESOLVE  Resolve OB_TOK[0..OB_N) to projected column descriptors.
;   Fills OB_KB[k] (projected column index / null bit), OB_KT[k] (type),
;   OB_KO[k] (byte offset in projected row) for each ORDER BY key k.
;   Three lookup strategies in order: alias/expression header, then real column.
;   Errors abort via EERR (column not found, or position out of range).
OB_RESOLVE:
    LDA OB_N
    BNE OBS_GO
    RTS                 ; no ORDER BY keys: nothing to resolve
OBS_GO:
    ; Determine the projected column count (OB_NCOL):
    ; SELECT * uses the schema count; a named column list uses ES_RCOL.
    LDA PL_NCOL
    BEQ OBS_STAR
    LDA ES_RCOL         ; named SELECT: includes expression and aggregate virtual cols
    JMP OBS_NC
OBS_STAR:
    LDA EI_SCH+3        ; SELECT *: all schema columns
OBS_NC:
    STA OB_NCOL
    LDA #0
    STA OB_K            ; key index 0..OB_N-1
OBS_KEY:
    LDX OB_K
    CPX OB_N
    BCC OBS_ONE
    RTS                 ; all keys resolved
OBS_ONE:
    LDA OB_TOK,X        ; token offset for key k
    TAX
    LDA TOKBUF,X        ; token type
    CMP #T_NUM
    BNE OBS_NAME
    ; --- Positional key: "ORDER BY 2" ---
    ; TOKNUM trashes EROW/ENULL ($E8/$E9), so save and restore them.
    LDA EROW
    PHA
    LDA ENULL
    PHA
    TXA
    JSR TOKNUM          ; positional value 1-N -> A
    TAX
    PLA
    STA ENULL
    PLA
    STA EROW
    DEX                 ; position is 1-based: convert to 0-based index
    CPX OB_NCOL
    BCC OBS_NUMOK
    JMP OBS_BAD         ; position 0 or beyond the last column
OBS_NUMOK:
    TXA
    JMP OBS_FOUND

OBS_NAME:
    ; --- Named key: try alias/expression header first (bare name only) ---
    LDA PL_NCOL
    BEQ OBS_SCH         ; SELECT *: no aliases; skip to schema search
    LDA TOKBUF+4,X      ; token type after the name
    CMP #T_SYM
    BNE OBS_ALIAS
    LDA TOKBUF+5,X      ; SUB byte of that symbol
    CMP #'.'
    BEQ OBS_SCH         ; qualified name (T.col): skip alias search, use schema
OBS_ALIAS:
    ; Scan projected columns for a virtual column whose header matches this name.
    LDA TOKBUF+2,X      ; START of the key token
    STA OB_RST
    LDA TOKBUF+3,X      ; LEN
    STA RLN             ; EI_NAMEEQ reads RLN and OB_RST/RST
    LDA #0
    STA OB_J            ; projected column iterator
OBS_AL1:
    LDA OB_J
    CMP OB_NCOL
    BCS OBS_SCH         ; exhausted projected cols: fall through to schema search
    JSR OB_COLREC       ; EVEC -> schema record for projected column OB_J
    LDY #13
    LDA (EVEC),Y
    BPL OBS_AL2         ; not a virtual column (bit 7 of flag byte [13] = expression/aggregate)
    LDA OB_RST
    STA RST             ; EI_NAMEEQ reads RST (1-based start) and RLN
    JSR EI_NAMEEQ       ; compare key name with this column's header text
    BNE OBS_AL2         ; no match
    LDA OB_J
    JMP OBS_FOUND       ; alias/header match found
OBS_AL2:
    INC OB_J
    JMP OBS_AL1

OBS_SCH:
    ; --- Named key: schema (real) column ---
    LDX OB_K
    LDA OB_TOK,X
    TAX
    JSR EI_FINDTOK      ; look up the name in the schema; A = merged column index or $FF
    CMP #$FF
    BEQ OBS_BAD         ; column not in schema
    LDX PL_NCOL
    BEQ OBS_FOUND       ; SELECT *: projected index = schema index directly
    ; Named SELECT: find which position in COLBUF holds this schema index
    STA OB_T            ; save the schema index
    LDX #0
OBS_SC1:
    CPX OB_NCOL
    BCS OBS_BAD         ; schema column is not in the projected list
    LDA COLBUF,X
    CMP OB_T
    BEQ OBS_SC2         ; found it at projected column X
    INX
    JMP OBS_SC1
OBS_SC2:
    TXA

OBS_FOUND:
    ; A = 0-based projected column index; record it and fetch type + row offset.
    LDX OB_K
    STA OB_KB,X         ; OB_KB doubles as the null-bit column index in OB_CMP
    STA OB_J            ; OB_J is used by OB_COLREC and OB_COLOFF
    JSR OB_COLREC       ; EVEC -> schema record for this projected column
    LDY #10
    LDA (EVEC),Y        ; schema type: 1=INT 2=REAL 3=CHAR
    LDX OB_K
    STA OB_KT,X
    JSR OB_COLOFF       ; A = byte offset of this column in a projected row
    LDX OB_K
    STA OB_KO,X
    INC OB_K
    JMP OBS_KEY

OBS_BAD:
    LDA #EM_BADCOL
    JMP EERR

; OB_COLREC  Set EVEC to the schema record for projected column OB_J.
;   For SELECT *: projected index = schema index (uses EI_SETSCHP directly).
;   For named SELECT: looks up COLBUF[OB_J] to get the schema index.
OB_COLREC:
    LDA OB_J
    LDX PL_NCOL
    BEQ OBCR_GO         ; SELECT *: OB_J is already the schema index
    TAX
    LDA COLBUF,X        ; COLBUF[OB_J] = schema index for this projected column
OBCR_GO:
    JMP EI_SETSCHP      ; EVEC -> EI_SCH record for schema index A

; OB_COLOFF  Compute the byte offset of projected column OB_J within a projected row.
;   Projected row layout: [row# lo][row# hi][null bitmap NB bytes][data columns...].
;   For SELECT *: offset = schema OFFSET field + 1 (schema includes status byte;
;     projected row replaces the status byte with a 2-byte row number, so net +1).
;   For named SELECT: offset = 2 + NB + sum of sizes of projected columns 0..OB_J-1.
;     NB = ceil(ES_RCOL / 8) = (ES_RCOL + 7) >> 3.
;   Returns A = byte offset.  Restores OB_J.
OB_COLOFF:
    LDA PL_NCOL
    BNE OBCO_N
    ; SELECT *: projected row is the source row minus status byte plus 2-byte row#.
    ; The schema OFFSET for each column already accounts for status (offset 0).
    LDA OB_J
    JSR EI_SETSCHP      ; EVEC -> schema record for this column
    LDY #12
    LDA (EVEC),Y        ; schema OFFSET (0=status, so first data col is at 1+NB)
    CLC
    ADC #1              ; projected row: row# occupies 2 bytes, status removed -> net +1
    RTS
OBCO_N:
    ; Named SELECT: compute offset as 2 (row#) + NB + sum of preceding column sizes.
    LDA ES_RCOL         ; total projected columns (real + virtual)
    CLC
    ADC #7              ; ceil(ES_RCOL / 8): (ES_RCOL + 7) >> 3
    LSR
    LSR
    LSR
    CLC
    ADC #2              ; add 2 for the row-number prefix bytes
    STA OB_T            ; OB_T = current accumulator (starts at 2 + NB)
    LDA OB_J
    STA OB_I            ; save target column index
    LDA #0
    STA OB_J            ; iterate from 0 to OB_I-1
OBCO_LP:
    LDA OB_J
    CMP OB_I
    BCS OBCO_D          ; reached OB_I: accumulator is the answer
    JSR OB_COLREC       ; EVEC -> schema record for projected column OB_J
    LDY #11
    LDA (EVEC),Y        ; [11] = size in bytes
    CLC
    ADC OB_T
    STA OB_T            ; accumulate size
    INC OB_J
    JMP OBCO_LP
OBCO_D:
    LDA OB_I
    STA OB_J            ; restore OB_J to its original value
    LDA OB_T            ; return accumulated offset
    RTS

; -----------------------------------------------------------------------------
; OB_SORTF  Sort the result file after the scan (ORDER BY, DISTINCT, and the
;   GROUP BY phase-1 sort).  During the scan ES_FLUSH_PROJ only dumps PROJBUF,
;   unsorted, into relative file 0; the caller has closed it (IOCB #3).
;   Does nothing (C=0) unless OB_N or DS_ACT is set.
;
;   The dump is read back on IOCB #1, one row at a time, into SORTBUF
;   ($A000-$BAFF: PRIBUF, JKEY and SECBUF, all idle once the scan is over),
;   up to 255 rows a batch (OBPL/OBPH).  Each batch is Shell-sorted, then
;   written (first batch) or merged with the sorted file so far (OB_SORTB).
;   The sorted file ping-pongs between relative files 1 and 3; OB_CUR names
;   the result on return.  Merge I/O still grows with the square of the number
;   of batches, but a batch is now 6.75KB instead of PROJBUF's 1KB.
;
;   Returns C=0 on success, C=1 on a CIO error (caller goes to ES_ERR_LCLOSE).
; -----------------------------------------------------------------------------
SORTBUF = PRIBUF        ; batch area, ends below SPOOL
SORTEND = SECBUF+SECSZ

OB_SORTF:
    LDA OB_N
    ORA DS_ACT
    BNE OBSF_GO
    CLC
    RTS                 ; nothing to sort: the dump is the result (OB_CUR = 0)
OBSF_ERR:
    SEC                 ; CIO error
    RTS
OBSF_GO:
    ; LIMIT n: no pass needs to keep more than n rows (top-n).  Not with
    ; DISTINCT (duplicates are dropped after the sort) or for the GROUP BY
    ; phase-1 sort (OB_BASE = 0 with GB_N set), which must keep every row.
    LDA LM_L
    STA OB_CAPL
    LDA LM_H
    STA OB_CAPH
    LDA DS_ACT
    BNE OBSF_NC
    LDA GB_N
    BEQ OBSF_C
    LDA OB_BASE
    BNE OBSF_C          ; GROUP BY phase 2: the grouped rows may be capped
OBSF_NC:
    LDA #$FF
    STA OB_CAPL         ; no cap
    STA OB_CAPH
OBSF_C:
    LDA #0
    STA OB_NFL          ; batches done
    STA OB_UEOF
    JSR OB_FNAME        ; A = 0: the unsorted dump
    LDA #4
    JSR EF_OPEN         ; read it on IOCB #1
    BMI OBSF_ERR
    LDA #1
    STA OB_CUR          ; the first sorted batch goes to relative file 1
    JSR OB_FNAME
    LDA #8
    JSR LS_OPEN         ; write it on IOCB #3
    BMI OBSF_ERR
OBSF_B:
    ; --- read the next batch of rows into SORTBUF, building OBPL/OBPH ---
    LDA #0
    STA OB_NR
    LDA #<SORTBUF
    STA OB_OFFL         ; OB_OFFL/H = address of the next row
    LDA #>SORTBUF
    STA OB_OFFH
OBSF_R:
    LDA OB_NR
    CMP #255
    BCS OBSF_S          ; OBPL/OBPH full
    LDA OB_OFFL
    CLC
    ADC ES_PSTRIDE
    LDA OB_OFFH
    ADC #0
    CMP #>SORTEND
    BCS OBSF_S          ; the next row would not fit
    LDA OB_OFFL
    LDY OB_OFFH
    LDX ES_PSTRIDE
    JSR EF_GETN         ; one row from the dump
    LDA IC1BLL
    CMP ES_PSTRIDE
    BCC OBSF_E          ; short read: end of the dump
    LDX OB_NR
    LDA OB_OFFL
    STA OBPL,X
    LDA OB_OFFH
    STA OBPH,X
    JSR DS_NROW         ; DISTINCT: normalize row X
    INC OB_NR
    LDA OB_OFFL
    CLC
    ADC ES_PSTRIDE
    STA OB_OFFL
    BCC OBSF_R
    INC OB_OFFH
    JMP OBSF_R
OBSF_E:
    INC OB_UEOF
OBSF_S:
    LDA OB_NR
    BEQ OBSF_END        ; no rows left
    JSR OB_SORTB        ; sort, then write or merge
    BCS OBSF_X          ; CIO error: return C=1
    LDA OB_UEOF
    BEQ OBSF_B          ; more of the dump to read
OBSF_END:
    JSR EF_CLOS         ; the dump
    JSR LS_CLOS         ; the sorted result (OB_CUR)
    CLC
OBSF_X:
    RTS

; OB_SORTB  Sort the OB_NR rows of the current batch (OBPL/OBPH) and add them
;   to the sorted output: the first batch (OB_NFL = 0) is written to IOCB #3;
;   later batches are merged with the sorted file so far into the other file
;   (relative 1 <-> 3).  Returns C=0, or C=1 on a CIO error.
OB_SORTB:
    ; --- Shell sort of the row-pointer arrays OBPL/OBPH ---
    ; Gapped insertion sort with gaps OBS_GT (121, 40, 13, 4, 1); a gap not
    ; below OB_NR does nothing.  Rows that compare equal keep their PROJBUF
    ; order (lower address = earlier row), so the result is what a stable sort
    ; gives: ties stay in scan order, as the merge (file row wins) expects.
    LDX #0
OBS_G:
    STX OB_GI           ; gap index
    LDA OBS_GT,X
    STA OB_G
    STA OB_I            ; i starts at the gap
OBS_I:
    LDA OB_I
    CMP OB_NR
    BCS OBS_GN          ; this gap is done
    TAX
    LDA OBPL,X          ; key = row i
    STA OB_KEYL
    LDA OBPH,X
    STA OB_KEYH
    STX OB_J            ; j = i
OBS_J:
    LDA OB_J
    CMP OB_G
    BCC OBS_PUT         ; j < gap: the key goes at j
    SBC OB_G            ; (carry set) j - gap
    TAX
    LDA OBPL,X          ; OB_PA = row j-gap, OB_PB = key
    STA OB_PA
    LDA OBPH,X
    STA OB_PA+1
    LDA OB_KEYL
    STA OB_PB
    LDA OB_KEYH
    STA OB_PB+1
    JSR DS_CMP          ; OB_CMP (+ raw bytes for DISTINCT)
    BMI OBS_PUT         ; row j-gap sorts first: the key goes at j
    BNE OBS_SH          ; row j-gap sorts after the key: shift it up
    LDA OB_PA+1         ; equal: the earlier row (lower address) stays first
    CMP OB_PB+1
    BCC OBS_PUT
    BNE OBS_SH
    LDA OB_PA
    CMP OB_PB
    BCC OBS_PUT
OBS_SH:
    LDY OB_J            ; row j = row j-gap; j = j - gap
    LDA OB_J
    SEC
    SBC OB_G
    TAX
    LDA OBPL,X
    STA OBPL,Y
    LDA OBPH,X
    STA OBPH,Y
    STX OB_J
    JMP OBS_J
OBS_PUT:
    LDX OB_J
    LDA OB_KEYL
    STA OBPL,X
    LDA OB_KEYH
    STA OBPH,X
    INC OB_I
    JMP OBS_I
OBS_GN:
    LDX OB_GI
    INX
    CPX #5
    BCS OBF_OUT         ; gap 1 done: sorted
    JMP OBS_G           ; next (smaller) gap

OBF_OUT:
    LDA #0
    STA OB_WL           ; rows written by this pass (OB_ROOM)
    STA OB_WH
    LDA OB_NFL
    BNE OBF_MERGE
    ; --- Phase 1: write sorted batch straight to the current output file ---
    STA OB_I            ; (A = 0) pointer index 0..OB_NR-1
OBF_W1:
    LDA OB_I
    CMP OB_NR
    BCS OBF_WD          ; all rows written
    JSR OB_ROOM
    BCC OBF_W2
OBF_WD:
    JMP OBF_DONE        ; all rows written, or the LIMIT reached
OBF_W2:
    LDX OB_I
    JSR OB_PUTB
    BPL OBF_W3
    JMP OBF_ERR
OBF_W3:
    INC OB_I
    JMP OBF_W1

OBF_MERGE:
    ; --- Phase 2: merge sorted file (IOCB #5) with sorted batch -> other file (IOCB #3) ---
    JSR LS_CLOS         ; close the current output file (all previous rows are there)
    ; Open the current result file for reading on IOCB #5
    LDA OB_CUR          ; 0=SQLTEMP.TMP, 1=SQLTMP2.TMP
    JSR OB_FNAME
    JSR OB_OPEN5
    BMI OBF_ERR
    ; Open the other file for writing on IOCB #3
    LDA OB_CUR
    EOR #2              ; the other file (relative 1 <-> 3)
    JSR OB_FNAME
    LDA #8              ; mode 8: create/write
    JSR LS_OPEN
    BMI OBF_ERR
    JSR OB_RDF          ; pre-load first row from the file into MRGBUF
    LDA #0
    STA OB_I            ; batch pointer index
OBM_LP:
    JSR OB_ROOM
    BCS OBM_END         ; LIMIT rows written: the rest can never be shown
    LDA OB_I
    CMP OB_NR
    BCS OBM_DRAIN       ; batch exhausted: drain remaining file rows
    LDA OB_FEOF
    BNE OBM_B           ; file exhausted: write remaining batch rows
    ; Both have rows: compare batch row OB_I (OB_PA) with file row MRGBUF (OB_PB).
    ; File row wins ties to maintain sort stability across flushes.
    LDX OB_I
    LDA OBPL,X
    STA OB_PA           ; OB_PA -> batch row
    LDA OBPH,X
    STA OB_PA+1
    LDA #<MRGBUF
    STA OB_PB           ; OB_PB -> file row in MRGBUF
    LDA #>MRGBUF
    STA OB_PB+1
    JSR DS_CMP          ; $FF (N=1) = batch row sorts first; file wins ties
    BMI OBM_B           ; batch row < file row: write the batch row first
OBM_F:
    ; Write the file row (MRGBUF) and read the next one
    LDA #<MRGBUF
    LDY #>MRGBUF
    LDX ES_PSTRIDE
    JSR LS_PUTN         ; write ES_PSTRIDE bytes from MRGBUF to IOCB #3
    BMI OBF_ERR
    JSR OB_RDF          ; advance to the next file row (or set OB_FEOF)
    JMP OBM_LP
OBM_B:
    LDX OB_I            ; write the batch row
    JSR OB_PUTB
    BMI OBF_ERR
    INC OB_I
    JMP OBM_LP
OBM_DRAIN:
    LDA OB_FEOF
    BEQ OBM_F           ; file still has rows: drain them
OBM_END:
    JSR OB_CLOS5        ; all file rows written; close IOCB #5
    LDA OB_CUR
    EOR #2
    STA OB_CUR          ; the new (other) file is now the result; IOCB #3 still open

OBF_DONE:
    INC OB_NFL          ; one more flush completed
    LDA #0
    STA ES_PBUSED_L     ; PROJBUF is now empty
    STA ES_PBUSED_H
    CLC
    RTS
OBF_ERR:
    JSR OB_CLOS5        ; best-effort close
    SEC
    RTS

; OB_ROOM  Count one more output row for this pass.  C=1 (and no count) when
;   the pass has already written OB_CAP rows: the LIMIT top-n cutoff.
OB_ROOM:
    LDA OB_WL
    CMP OB_CAPL
    LDA OB_WH
    SBC OB_CAPH
    BCS OBRM_X          ; written >= cap
    INC OB_WL
    BNE OBRM_X          ; (carry still clear)
    INC OB_WH
OBRM_X:
    RTS

; OB_PUTB  Write the batch row pointed to by OBPL[X]/OBPH[X] to IOCB #3.
;   Input: X = batch index; uses ES_PSTRIDE as the byte count.
;   Returns: N=0 on success (CIO status positive), N=1 on error.
OB_PUTB:
    LDA OBPL,X          ; lo byte of the row's absolute address in PROJBUF
    LDY OBPH,X          ; hi byte
    LDX ES_PSTRIDE      ; number of bytes in a projected row
    JMP LS_PUTN         ; write to IOCB #3 (ENGSELECT.ASM helper)

; OB_RDF  Read the next row from the previous sorted file (IOCB #5) into MRGBUF.
;   Sets OB_FEOF=1 if fewer than ES_PSTRIDE bytes were transferred (EOF or error).
;   On success, OB_FEOF=0 and MRGBUF holds the row.
;   Uses J_LENL/J_LENH as scratch for EJ_READ.
OB_RDF:
    LDA ES_PSTRIDE
    STA J_LENL          ; request exactly one projected row
    LDA #0
    STA J_LENH
    LDX #CIOB5
    LDA #<MRGBUF
    LDY #>MRGBUF
    JSR EJ_READ         ; reads up to J_LENL bytes into MRGBUF; actual count in ICBLL/H
    LDX #CIOB5
    LDA ICBLH,X
    BNE OBR_OK          ; hi byte nonzero: full row
    LDA ICBLL,X         ; bytes transferred
    CMP ES_PSTRIDE
    BCS OBR_OK
    LDA #1
    STA OB_FEOF         ; short read: at EOF (or file error)
    RTS
OBR_OK:
    LDA #0
    STA OB_FEOF
    RTS

; -----------------------------------------------------------------------------
; OB_CMP  Compare two projected rows on all ORDER BY keys.
;   Inputs:  OB_PA/OB_PB = pointers to the two projected rows to compare.
;   Returns: A = $FF and N=1  if row A sorts before B (A < B)
;            A = 0  and Z=1  if all keys are equal
;            A = 1  and N=0,Z=0 if row B sorts before A (A > B)
;   The caller reads N or Z (never both) depending on which outcome it needs.
;   Preserves OB_PA/OB_PB.
; -----------------------------------------------------------------------------
OB_CMP:
    LDA #0
    STA OB_KC           ; key index 0..OB_N-1
OBC_KEY:
    LDX OB_KC
    CPX OB_N
    BCC OBC_ONE
    LDA #0              ; all keys equal
    RTS
OBC_ONE:
    ; --- NULL check for this key ---
    ; Projected row layout: [row# lo][row# hi][null bitmap...][data...]
    ; Null bitmap starts at row offset 2; bit layout same as in source rows.
    ; OB_KB[k] = 0-based projected column index for this key; bit = OB_KB[k] AND 7,
    ; byte = OB_KB[k]/8 + 2.
    LDA OB_KB,X         ; projected column index for key k
    LSR
    LSR
    LSR                 ; /8: byte index within null bitmap
    CLC
    ADC #2              ; +2: skip the 2-byte row-number prefix
    TAY                 ; offset of null-bitmap byte for this key
    LDA OB_KB,X
    AND #7              ; bit position within that byte
    TAX
    LDA BITMASK,X       ; single-bit mask
    STA OB_T
    LDA (OB_PA),Y
    AND OB_T
    STA OB_NA           ; nonzero if column is NULL in row A
    LDA (OB_PB),Y
    AND OB_T            ; nonzero if column is NULL in row B
    BEQ OBC_BNN         ; B not null: check A
    LDA OB_NA
    BEQ OBC_BNUL        ; A not null, B null: B sorts last -> A first
    JMP OBC_NEXT        ; both null: this key is equal, try the next key
OBC_BNUL:
    LDA #1              ; A not null, B null: B sorts last (NULLs sort first by default)
    JMP OBC_DIR         ; apply direction (DESC reverses this)
OBC_BNN:
    LDA OB_NA
    BEQ OBC_VAL         ; A also not null: compare values
    LDA #$FF            ; A null, B not null: A sorts first (NULLs sort first)
    JMP OBC_DIR

OBC_VAL:
    ; --- Value comparison ---
    LDX OB_KC
    LDY OB_KO,X         ; Y = byte offset of this column in the projected row
    LDA OB_KT,X         ; schema type: 1=INT 2=REAL 3=CHAR
    CMP #3
    BEQ OBC_CHR
    CMP #1
    BEQ OBC_INT

    ; --- REAL comparison (6 bytes, Atari BCD float) ---
    ; Atari float: sign in bit 7 of byte 0 (1=negative).  To sort as unsigned bytes:
    ; positive/zero -> set bit 7 of byte 0 (makes it $40 -> $C0 for a typical value);
    ; negative -> invert ALL 6 bytes (larger magnitude gets a smaller byte sequence).
    ; After the transform all values compare correctly with unsigned byte comparison.
    LDX #0
OBC_R1:
    LDA (OB_PA),Y       ; copy 6 bytes from row A -> OB_KA
    STA OB_KA,X
    LDA (OB_PB),Y       ; copy 6 bytes from row B -> OB_KBB
    STA OB_KBB,X
    INY
    INX
    CPX #6
    BNE OBC_R1
    LDX #OB_KA-OB_KA   ; transform OB_KA (row A)
    JSR OB_RFIX
    LDX #OB_KBB-OB_KA  ; transform OB_KBB (row B; offset 6 from OB_KA)
    JSR OB_RFIX
    LDA #6
    JMP OBC_BYTES       ; compare 6 transformed bytes

OBC_INT:
    ; --- INT comparison (2 bytes, little-endian signed) ---
    ; To compare signed integers with unsigned byte compare: flip the sign bit
    ; in the high byte.  Then compare hi first, then lo.
    INY                 ; hi byte (lo byte is at OB_KO; hi is +1)
    LDA (OB_PA),Y
    EOR #$80            ; flip sign bit: makes -32768 -> 0, 0 -> $80, +32767 -> $FF...
    STA OB_KA           ; OB_KA[0] = adjusted hi byte of A
    LDA (OB_PB),Y
    EOR #$80
    STA OB_KBB          ; OB_KBB[0] = adjusted hi byte of B
    DEY                 ; lo byte
    LDA (OB_PA),Y
    STA OB_KA+1         ; OB_KA[1] = lo byte of A
    LDA (OB_PB),Y
    STA OB_KBB+1
    LDA #2              ; compare 2 bytes (hi then lo)
OBC_BYTES:
    ; Unsigned byte-by-byte comparison of OB_KA vs OB_KBB (OB_T = count)
    STA OB_T
    LDX #0
OBC_B1:
    LDA OB_KA,X
    CMP OB_KBB,X
    BNE OBC_DIFF        ; bytes differ
    INX
    CPX OB_T
    BNE OBC_B1
    BEQ OBC_NEXT        ; all bytes equal for this key

OBC_CHR:
    ; --- CHAR comparison: [len_A][chars_A] vs [len_B][chars_B] ---
    ; Compare the first min(len_A, len_B) characters; if equal, the shorter string is first.
    LDA (OB_PA),Y       ; length of A's string
    STA OB_NA
    LDA (OB_PB),Y       ; length of B's string
    STA OB_NB
    CMP OB_NA
    BCC OBC_C0
    LDA OB_NA           ; min(len_A, len_B)
OBC_C0:
    STA OB_T            ; character count to compare
    LDX #0
OBC_C1:
    CPX OB_T
    BCS OBC_CLEN        ; all shared characters equal: compare lengths
    INY
    LDA (OB_PA),Y       ; character from A
    CMP (OB_PB),Y       ; character from B
    BNE OBC_DIFF
    INX
    JMP OBC_C1
OBC_CLEN:
    LDA OB_NA
    CMP OB_NB           ; shorter string sorts first; if equal, strings are equal
    BNE OBC_DIFF        ; shorter string sorts first

OBC_NEXT:
    INC OB_KC           ; this key is equal: check the next key
    JMP OBC_KEY

OBC_DIFF:
    LDA #1              ; B sorts first
    BCS OBC_DIR         ; A >= B: B first
    LDA #$FF            ; A sorts first
OBC_DIR:
    LDX OB_KC
    LDY OB_DIR,X        ; 0=ASC, 1=DESC
    BEQ OBC_RET         ; ASC: return as computed
    EOR #$FE            ; DESC: reverse A<B and A>B
OBC_RET:
    ORA #0              ; fix N and Z after LDY
    RTS

; -----------------------------------------------------------------------------
; OB_RFIX  Transform a 6-byte Atari BCD float in-place so it sorts correctly
;          with unsigned byte comparison (most-significant byte first).
;   Input:  X = offset into OB_KA[] where the 6-byte value starts (0 or 6).
;   Output: OB_KA+X .. OB_KA+X+5 replaced with the unsigned-sortable form.
;
;   Atari float format: byte 0 = $00 for zero, $40..7F for positive
;   (bit 7 clear), $C0..$FF for negative (bit 7 set).  Sign-magnitude, not
;   two's complement, so a simple unsigned compare would put negatives after
;   positives, and among negatives a larger magnitude would sort higher.
;
;   Transform:
;     positive/zero: set bit 7 of byte 0 ($40 -> $C0, $7F -> $FF, $00 -> $80).
;       All positive/zero values now have byte 0 >= $80, while all negative
;       values (after inversion below) have byte 0 < $80.  Within positives,
;       larger exponents give larger byte 0, mantissa bytes follow naturally.
;     negative: invert all 6 bytes (EOR #$FF each).
;       A negative value with a larger magnitude has a larger exponent in byte 0
;       (before inversion).  After inversion the larger magnitude has a smaller
;       byte 0, so it sorts earlier -- correct since it is "more negative."
; -----------------------------------------------------------------------------
OB_RFIX:
    LDA OB_KA,X
    BMI OBRF_NEG            ; negative
    ORA #$80                ; positive/zero: set bit 7 so it sorts above all negatives
    STA OB_KA,X
    RTS
OBRF_NEG:
    LDY #6                  ; invert all 6 bytes: larger magnitude -> smaller bytes
OBRF_LP:
    LDA OB_KA,X
    EOR #$FF
    STA OB_KA,X
    INX
    DEY
    BNE OBRF_LP
    RTS

; -----------------------------------------------------------------------------
; File helpers — set up FNAME for the ORDER BY temp files, and open/close
; IOCB #5 (the merge-read channel used by OB_RDF during a merge).
; -----------------------------------------------------------------------------

; OB_FNAME  Build the temp-file name in FNAME.
;   Input:  A = file index relative to OB_BASE (0 for the current result file,
;               1 for the merge partner).  OB_BASE = 0 for ORDER BY only,
;               OB_BASE = 2 for GROUP BY phase 2 (uses SQLTMP3/4 instead).
;   Output: FNAME = "H1:SQLTEMP.TMP\9B" when A+OB_BASE=0,
;           FNAME = "H1:SQLTMPn.TMP\9B" when A+OB_BASE=1/2/3 (n='2'/'3'/'4').
;           DEV_TMP may replace "H1:" with the configured .TEMP device prefix.
;   Called by: OB_SORTF / OB_SORTB, ES_FNAME_TEMP, GB_PASS, VACUUM, .QUIT.
OB_FNAME:
    CLC
    ADC OB_BASE
    AND #3                  ; A = absolute file index (0..3)
    TAY                     ; Y=0 -> SQLTEMP.TMP, Y>0 -> SQLTMPn.TMP
    LDX #0
OBFN_LP:
    LDA TEMPDAT,X           ; copy "H1:SQLTEMP.TMP\9B" from static string
    STA FNAME,X
    INX
    CMP #$9B                ; $9B = Atari EOL (end-of-string sentinel)
    BNE OBFN_LP
    JSR DEV_TMP             ; patch device prefix (default H1:); preserves Y
    TYA
    BEQ OBFN_RTS            ; index 0: SQLTEMP.TMP, done
    CLC
    ADC #'1'                ; Y=1 -> '2', Y=2 -> '3', Y=3 -> '4'
    STA FNAME+9             ; digit at FNAME[9] (last name byte)
    LDA #'M'               ; patch FNAME[7..8]: "EM" (in SQLTEMP) -> "MP" (in SQLTMPn)
    STA FNAME+7
    LDA #'P'
    STA FNAME+8
OBFN_RTS:
    RTS

; OB_OPEN5  Open the file named in FNAME for reading on IOCB #5.
;   IOCB #5 is the ORDER BY merge-read channel; it reads the previously
;   sorted file one row at a time during a merge (OB_SORTB).
;   Input:  FNAME = filename to open (set by OB_FNAME).
;   Output: CIOV result; N=1 on error.
OB_OPEN5:
    LDX #CIOB5
    LDA #4                  ; mode 4 = read
    JMP CIO_OPEN

; OB_CLOS5  Close IOCB #5 (harmless if not open).
;   Called by OB_SORTB after a merge is complete, and by EERR cleanup.
OB_CLOS5:
    LDX #CIOB5
    JMP CIO_CLOS

; --- data ---
; Key descriptors (arrays of 4, one entry per ORDER BY key; set by OB_RESOLVE):
OB_N:    dta 0          ; number of ORDER BY keys (0 = no ORDER BY); cleared by OB_PARSE
OB_TOK:  dta 0,0,0,0    ; token index of the key name/number (OB_PARSE input)
OB_DIR:  dta 0,0,0,0    ; sort direction: 0=ASC, 1=DESC
OB_KB:   dta 0,0,0,0    ; projected column index for null-bitmap lookup (0-based)
OB_KO:   dta 0,0,0,0    ; byte offset of this key's value within a projected row
OB_KT:   dta 0,0,0,0    ; schema type of the key: 1=INT, 2=REAL, 3=CHAR

; State variables (set by OB_SETUP / OB_SORTF):
OB_CUR:  dta 0          ; relative file holding the result: 0 = the unsorted
                         ;   dump, 1 or 3 = sorted (OB_SORTF ping-pong).
                         ; OB_FNAME index = (OB_CUR + OB_BASE) mod 4:
                         ;   0 SQLTEMP, 1 SQLTMP2, 2 SQLTMP3, 3 SQLTMP4
OB_BASE: dta 0          ; 0 for a plain SELECT and GROUP BY phase 1,
                         ;   2 for GROUP BY phase 2 (dump in SQLTMP3)
OB_NFL:  dta 0          ; batches written so far by OB_SORTF;
                         ;   0 = first batch (write only), 1+ = merge

; Per-batch scratch (overwritten for each OB_SORTB batch):
OB_NCOL: dta 0          ; projected column count (copy of ES_RCOL at flush time)
OB_K:    dta 0          ; OB_RESOLVE: key index 0..OB_N-1
OB_KC:   dta 0          ; OB_CMP key index (which key we're currently comparing)
OB_J:    dta 0          ; Shell sort: inner shift loop index (j)
OB_I:    dta 0          ; Shell sort: outer loop row index (i)
OB_T:    dta 0          ; byte count scratch (OB_CMP), min-length scratch (CHAR cmp)
OB_RST:  dta 0          ; alias search: start position of key token in INBUF (copy of TOKBUF+2)
OB_NR:   dta 0          ; number of rows in the current PROJBUF batch (<= 256)
OB_OFFL: dta 0          ; 16-bit byte offset within PROJBUF for the current row (lo)
OB_OFFH: dta 0          ; ... (hi)
OB_KEYL: dta 0          ; Shell sort: saved lo byte of the row pointer being placed
OB_KEYH: dta 0          ; Shell sort: saved hi byte
OB_G:    dta 0          ; Shell sort: current gap
OB_GI:   dta 0          ; Shell sort: index into OBS_GT
OBS_GT:  dta 121,40,13,4,1  ; Shell sort gaps (Knuth 3h+1), largest first
OB_UEOF: dta 0          ; nonzero when OB_SORTF has read the whole dump
OB_WL:   dta 0          ; rows written by the current pass (lo)
OB_WH:   dta 0          ;   (hi)
OB_CAPL: dta 0          ; most rows a pass keeps: LIMIT n, or $FFFF (lo)
OB_CAPH: dta 0          ;   (hi)
OB_FEOF: dta 0          ; nonzero when the merge-source file (IOCB #5) is exhausted

; OB_CMP scratch (overwritten each comparison):
OB_NA:   dta 0          ; null flag / string length for row A
OB_NB:   dta 0          ; string length for row B (CHAR comparison)
OB_KA:   dta 0,0,0,0,0,0   ; key value from row A (up to 6 bytes for REAL)
OB_KBB:  dta 0,0,0,0,0,0   ; key value from row B (up to 6 bytes for REAL)
