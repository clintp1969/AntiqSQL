; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; ENGDEL.ASM - DELETE FROM table [WHERE cond].
; Also the in-place row helpers shared with UPDATE (ENGUPD.ASM).
;
; Rows are only marked deleted (status byte 0), in place; .VACUUM compacts
; the file later.  The .SCH row count includes deleted rows, so it doesn't
; change.
;
; T.DAT is opened in update mode on IOCB #1.  For each row: remember where it
; starts (NOTE), read it; if it is live and passes WHERE, go back to its start
; (POINT), write a single 0 status byte, then read the rest of the row to
; land on the next one.  POINT only ever uses positions NOTE returned, so
; DOS 2.5's sector/byte positions work the same as H:'s.
; Prints "--- n rows deleted ---".
; =============================================================================

C_POINT = 37            ; XIO 37: go to a position saved by NOTE
C_NOTE  = 38            ; XIO 38: get the current file position
IC1AX3  = $035C         ; IOCB #1 AUX3-5: the 3-byte position NOTE returns
                        ; and POINT goes to

; -----------------------------------------------------------------------------
; EDELETE  DELETE FROM table [WHERE cond].  Called by ENGINE.
; -----------------------------------------------------------------------------
EDELETE:
    JSR ED_LOADSCH
    JSR ED_OPENU
ED_ROW:
    JSR ED_NOTE                  ; remember where this row starts
    BMI ED_ERR
    JSR ED_GETROW
    BCS ED_EOF
    LDA READBUF
    CMP #1
    BNE ED_ROW                   ; already deleted: skip it
    JSR ED_MATCH
    BCC ED_ROW                   ; WHERE says no
    JSR ED_POINT                 ; back to the row's status byte
    BMI ED_ERR
    LDA #0
    STA READBUF                  ; status 0 = deleted
    LDA #<READBUF
    LDY #>READBUF
    LDX #1                       ; 1 byte:
    JSR EF_PUTN                  ; overwrite just the status byte
    BMI ED_ERR
    JSR ED_INC
    LDX EI_SCH+5                 ; row size (schema byte 5), less the status
    DEX                          ; byte just written: the rest of the row ...
    BEQ ED_ROW
    LDA #<(READBUF+1)
    LDY #>(READBUF+1)
    JSR EF_GETN                  ; ... is read past, to reach the next row
    JMP ED_ROW
ED_EOF:
    LDA #<ED_MSG
    LDY #>ED_MSG
    JMP ED_FINISH

ED_ERR:
    JMP ES_ERR_LCLOSE   ; CIO ERROR (EERR closes IOCB #1)

; -----------------------------------------------------------------------------
; Shared helpers (DELETE / UPDATE)
; -----------------------------------------------------------------------------

; ED_LOADSCH  Read the table's .SCH into EI_SCH and set up what the row loop
; and WHERE need: ECOFF = column count, ENULL = null-bitmap bytes per row,
; EROW = row size.  Zeroes the rows-changed counter.
; TABLE NOT FOUND (no return) if the file is missing or isn't a schema.
ED_LOADSCH:
    LDA PL_TABS
    LDY #<SCHEXT
    LDX #>SCHEXT
    JSR EFNAME
    LDA #4                       ; read mode
    JSR EF_OPEN
    BPL EDL_OK
EDL_NOTBL:
    JMP ES_ERR_NOTBL
EDL_OK:
    LDA #<EI_SCH
    LDY #>EI_SCH
    LDX #<SCHBSZ                 ; the whole schema (up to 255 bytes)
    JSR EF_GETN
    JSR EF_CLOS
    LDA EI_SCH                   ; a schema starts with "SQ"
    CMP #'S'
    BNE EDL_NOTBL
    LDA EI_SCH+1
    CMP #'Q'
    BNE EDL_NOTBL
    LDA EI_SCH+3                 ; column count
    STA ECOFF
    LDA EI_SCH+4                 ; null-bitmap bytes per row
    STA ENULL
    LDA EI_SCH+5                 ; row size
    STA EROW
    LDA #0
    STA ED_NL
    STA ED_NH
    RTS

; ED_OPENU  Open the table's .DAT in update mode (read and write on one
; channel, so NOTE / POINT / GET / PUT all work).  CIO ERROR on failure.
ED_OPENU:
    LDA PL_TABS
    LDY #<DATEXT
    LDX #>DATEXT
    JSR EFNAME
    LDA #12                      ; update mode
    JSR EF_OPEN
    BMI ED_ERR
    RTS

; ED_NOTE  Remember the current file position in ED_POS.  N=1 on error.
ED_NOTE:
    LDA #C_NOTE
    STA IC1COM
    LDX #CIOB1
    JSR CIOV
    BMI EDN_RTS
    LDA IC1AX3
    STA ED_POS
    LDA IC1AX3+1
    STA ED_POS+1
    LDA IC1AX3+2
    STA ED_POS+2
    LDA #0                       ; N=0: success
EDN_RTS:
    RTS

; ED_POINT  Go back to the position saved by ED_NOTE, so the next PUT
; rewrites that row.  N=1 on error.
ED_POINT:
    LDA ED_POS
    STA IC1AX3
    LDA ED_POS+1
    STA IC1AX3+1
    LDA ED_POS+2
    STA IC1AX3+2
    LDA #C_POINT
    STA IC1COM
    LDX #CIOB1
    JMP CIOV

; ED_GETROW  Read the next row into READBUF.  C=1 at end of file.
ED_GETROW:
    LDA #<READBUF
    LDY #>READBUF
    LDX EI_SCH+5                 ; row size (schema byte 5)
    JSR EF_GETN
    LDA IC1BLL                   ; bytes actually read
    CMP EI_SCH+5
    BCC EDG_EOF                  ; less than a row = end of file
    CLC
    RTS
EDG_EOF:
    SEC
    RTS

; ED_MATCH  Does the row in READBUF pass the WHERE clause?  C=1 = yes
; (always yes when there is no WHERE).
ED_MATCH:
    LDA PL_WHERE
    CMP #$FF                     ; $FF = no WHERE clause
    BEQ EDM_YES
    JMP EW_PRED
EDM_YES:
    SEC
    RTS

; ED_INC  Count one more row deleted / updated.
ED_INC:
    INC ED_NL
    BNE EDI_RTS
    INC ED_NH
EDI_RTS:
    RTS

; ED_FINISH  Close the table and print "--- n rows deleted ---" (or updated).
; Input:  A(lo)/Y(hi) = the message (ED_MSG, or UP_MSG from ENGUPD.ASM).
; Returns C=0.
ED_FINISH:
    STA ED_MP
    STY ED_MP+1
    JSR EF_CLOS
    LDA ED_NL
    STA EI_LO
    LDA ED_NH
    STA EI_HI
    JSR ST_NUM                   ; "--- n"
    LDA ED_MP
    LDY ED_MP+1
    JSR OUTS                     ; " rows deleted"
    JSR ST_END                   ; " ---"
    CLC
    RTS

ED_MSG:  dta c' rows deleted',0
ED_NL:   dta 0          ; rows deleted / updated
ED_NH:   dta 0
ED_POS:  dta 0,0,0      ; file position saved by ED_NOTE
ED_MP:   dta 0,0        ; ED_FINISH's message
