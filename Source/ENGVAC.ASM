; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; ENGVAC.ASM - .VACUUM table : drop the rows DELETE marked (status 0) and
; rewrite T.DAT packed into full sectors.
; Reached from DLM_GO (ENGSCR.ASM), so it works at the prompt
; and inside .LOAD scripts.
;
;   pass 1  T.DAT -> SQLTEMP.TMP, live rows only (counting kept / removed)
;   pass 2  SQLTEMP.TMP -> T.DAT  (always, so the file is packed)
;   then    the .SCH row count is set to the kept count and the header and
;           column records are written back
; Prints "n ROWS KEPT, m REMOVED".  Errors print a message (no EERR here: we
; are not inside ENGINE) and close what is open.
; Caveat: if pass 2 fails part way, T.DAT is truncated; SQLTEMP.TMP still holds
; every live row at that point.
; =============================================================================

; -----------------------------------------------------------------------------
; VACUUM  Entry from DLM_GO (ENGSCR.ASM): .VACUUM tablename
; Reached both at the prompt and from .LOAD scripts.
; Inputs:  INBUF holds the meta-command line; DLM_WE = index past ".VACUUM".
;          SCH1 (= EI_SCH): schema buffer used for the .SCH read.
; Outputs: "n ROWS KEPT, m REMOVED" on success, or error message.
;          Jumps to DLM_CONT when done (does not use EERR: no active ENGINE).
; -----------------------------------------------------------------------------
VACUUM:
    ; --- extract the table name from INBUF (the word after ".VACUUM") ---
    LDX DLM_WE                   ; DLM_WE = INBUF index just after the command word
VC_SK:
    CPX DL_LEN                   ; DL_LEN = line length
    BCS VC_NOARG                 ; ran off the end without finding a name
    LDA INBUF,X
    CMP #' '                     ; skip leading spaces
    BNE VC_NM
    INX
    BNE VC_SK
VC_NM:
    STX VC_NS                    ; VC_NS = start of the name in INBUF
VC_NE:
    CPX DL_LEN                   ; scan until end of line or a space
    BCS VC_NEND
    LDA INBUF,X
    CMP #' '
    BEQ VC_NEND
    INX
    BNE VC_NE
VC_NEND:
    TXA
    SEC
    SBC VC_NS                    ; name length
    BEQ VC_NOARG                 ; zero length: no argument
    CMP #9
    BCS VC_NOARG                 ; 8-char DOS name limit
    STA VC_NL

    ; --- read the schema into SCH1 (alias for EI_SCH) ---
    LDA #<SCHEXT                 ; ".SCH\0"
    LDY #>SCHEXT
    JSR VC_FNAME                 ; build FNAME = H1:NAME.SCH
    LDA #4                       ; read mode
    JSR EF_OPEN
    BPL VC_S1
    JSR CIO_SCAN                 ; save CIO status before closing
    JSR EF_CLOS
    JSR CIO_NF                   ; print "FILE NOT FOUND" or "CIO ERROR nnn"
    JMP DLM_CONT
VC_S1:
    LDA #<SCH1
    LDY #>SCH1
    LDX #<SCHBSZ                 ; schema buffer size (255 bytes)
    JSR EF_GETN
    JSR EF_CLOS
    LDA SCH1                     ; check magic byte [0] = 'S'
    CMP #'S'
    BNE VC_BAD
    LDA SCH1+1                   ; check magic byte [1] = 'Q'
    CMP #'Q'
    BEQ VC_P1
VC_BAD:
    LDA #<METABAD_MSG
    LDY #>METABAD_MSG
    JMP VC_MSG
VC_NOARG:
    LDA #<METAARG_MSG
    LDY #>METAARG_MSG
    JMP VC_MSG
VC_CIO1:
    JMP VC_CIO                   ; relay: out of branch range from pass 1

    ; --- pass 1: copy live rows from T.DAT -> SQLTEMP.TMP ---
VC_P1:
    LDA #0
    STA VC_KL                    ; kept count lo
    STA VC_KH                    ; kept count hi
    STA VC_RL                    ; removed count lo
    STA VC_RH                    ; removed count hi
    STA OB_BASE                  ; OB_BASE=0: OB_FNAME builds "SQLTEMP.TMP"
    JSR OB_FNAME                 ; FNAME = SQLTEMP.TMP
    LDA #8                       ; write (create/truncate)
    JSR LS_OPEN                  ; open SQLTEMP.TMP on IOCB #3
    BMI VC_CIO1
    LDA #<DATEXT                 ; ".DAT\0"
    LDY #>DATEXT
    JSR VC_FNAME                 ; FNAME = H1:NAME.DAT
    LDA #4                       ; read mode
    JSR EF_OPEN
    BMI VC_CIO1
VC_R1:
    LDA #<READBUF
    LDY #>READBUF
    LDX SCH1+5                   ; SCH1+5 = row size
    JSR EF_GETN                  ; one row from T.DAT
    LDA IC1BLL                   ; bytes read
    CMP SCH1+5                   ; short read = EOF
    BCC VC_E1
    LDA READBUF                  ; status byte: 1=live, 0=deleted
    CMP #1
    BEQ VC_KEEP                  ; live: keep it
    INC VC_RL                    ; deleted
    BNE VC_R1
    INC VC_RH
    JMP VC_R1
VC_KEEP:
    LDA #<READBUF
    LDY #>READBUF
    LDX SCH1+5
    JSR LS_PUTN                  ; live row to SQLTEMP.TMP
    BMI VC_CIO1
    INC VC_KL
    BNE VC_R1
    INC VC_KH
    JMP VC_R1
VC_E1:
    JSR EF_CLOS                  ; close T.DAT (IOCB #1)
    JSR LS_CLOS                  ; close SQLTEMP.TMP (IOCB #3)

    ; --- pass 2: copy SQLTEMP.TMP back -> T.DAT (overwrites / truncates it).
    ; Always runs: writing every row through one open packs the rows into full
    ; sectors (DOS 2 starts each append in a new sector, so single INSERTs
    ; leave one row per sector on D:). ---
    LDA #0
    JSR OB_FNAME                 ; FNAME = SQLTEMP.TMP (OB_BASE still 0)
    LDA #4                       ; read mode
    JSR LS_OPEN                  ; open SQLTEMP.TMP on IOCB #3
    BMI VC_CIO
    LDA #<DATEXT
    LDY #>DATEXT
    JSR VC_FNAME                 ; FNAME = H1:NAME.DAT
    LDA #8                       ; write (create/truncate)
    JSR EF_OPEN                  ; truncates old T.DAT
    BMI VC_CIO
VC_R2:
    LDA #<READBUF
    LDY #>READBUF
    LDX SCH1+5
    JSR LS_GETN                  ; one row from SQLTEMP.TMP
    LDA IC3BLL                   ; bytes read on IOCB #3
    CMP SCH1+5                   ; short read = EOF
    BCC VC_E2
    LDA #<READBUF
    LDY #>READBUF
    LDX SCH1+5
    JSR EF_PUTN                  ; write the row to T.DAT (IOCB #1)
    BMI VC_CIO
    JMP VC_R2
VC_E2:
    JSR EF_CLOS                  ; close T.DAT (IOCB #1)
    JSR LS_CLOS                  ; close SQLTEMP.TMP (IOCB #3)

    ; --- update .SCH row count to the kept count and write it back ---
VC_HDR:
    LDA VC_KL                    ; row count (schema [6-7])
    STA SCH1+6
    LDA VC_KH
    STA SCH1+7
    JSR VC_WSCH
    BMI VC_CIO

    ; --- print "n ROWS KEPT, m REMOVED" ---
    LDA VC_KL
    STA EI_LO                    ; kept count
    LDA VC_KH
    STA EI_HI
    JSR ST_NUM                   ; "---" + kept count
    LDA #<VC_M1
    LDY #>VC_M1
    JSR OUTS
    LDA VC_RL
    STA EI_LO                    ; removed count
    LDA VC_RH
    STA EI_HI
    JSR OUTDEC16
    LDA #<VC_M2
    LDY #>VC_M2
    JSR OUTS
    JSR ST_END                   ; " ---" and flush
    JMP DLM_CONT                 ; return to the script / prompt loop

VC_CIO:
    JSR CIO_SCAN                 ; save CIO status before closing
VC_CIO2:
    JSR EF_CLOS                  ; safe if already closed
    JSR LS_CLOS                  ; safe if already closed
    LDX #0
    JSR ENG_EMSG                 ; print "CIO ERROR nnn" using the saved status
    JMP DLM_CONT
VC_MSG:
    ; generic message path: A(lo)/Y(hi) = zero-terminated error message
    JSR OUTSF
    JMP DLM_CONT

; VC_WSCH  Write SCH1 (the schema header + all column records) to the .SCH file.
; Output: N=0 = OK (file closed); N=1 = CIO error (file still open; caller
;         should jump to VC_CIO for cleanup).
; Also called by .IMPORT (ENGIMP.ASM) after updating the row count and NEXT_ID.
; The .SCH file size is 12 + ncol*16 bytes (ncol = SCH1[3], at most 15).
VC_WSCH:
    LDA #<SCHEXT                 ; ".SCH\0"
    LDY #>SCHEXT
    JSR VC_FNAME                 ; build FNAME = H1:NAME.SCH
    LDA #8                       ; write (overwrites the file)
    JSR EF_OPEN
    BMI VCW_RTS
    LDA SCH1+3                   ; ncol: column record count
    ASL
    ASL
    ASL
    ASL                          ; ncol * 16 (each column record is 16 bytes)
    CLC
    ADC #12                      ; + 12-byte header
    TAX
    LDA #<SCH1
    LDY #>SCH1
    JSR EF_PUTN                  ; write schema to .SCH
    BMI VCW_RTS
    JSR EF_CLOS
    LDA #0
VCW_RTS:
    RTS

; VC_FNAME  Build FNAME = .DRIVE device + uppercased table name + extension + $9B.
; Input:  A(lo)/Y(hi) = pointer to a zero-terminated extension string
;                       (e.g. SCHEXT = ".SCH\0", DATEXT = ".DAT\0").
;         VC_NS = INBUF index of the name start; VC_NL = name length.
; Output: FNAME ready for CIO OPEN.
; Also used by VC_WSCH.  Separate from EFNAME because it reads the name from
; INBUF (the raw meta-command line) rather than from TOKBUF.
VC_FNAME:
    STA MSGP                     ; extension pointer lo
    STY MSGP+1                   ;   hi
    JSR DEV_DRV                  ; device prefix into FNAME
    LDA VC_NL
    STA VC_T2                    ; chars to copy
    LDX VC_NS                    ; first name char in INBUF
    LDY #3                       ; FNAME position after device prefix
VCF_NM:
    LDA INBUF,X                  ; read a char from the table name
    JSR TOUPPER                  ; table names are always uppercase in FNAME
    STA FNAME,Y
    INX
    INY
    DEC VC_T2
    BNE VCF_NM                  ; loop until all name chars are copied
    STY VC_T                     ; FNAME position past the name
    LDY #0
VCF_EXT:
    LDA (MSGP),Y                 ; next extension char
    BEQ VCF_END                  ; zero terminator: done
    LDX VC_T
    STA FNAME,X
    INC VC_T
    INY
    BNE VCF_EXT
VCF_END:
    LDX VC_T
    LDA #$9B                     ; ATASCII EOL for CIO
    STA FNAME,X
    RTS

VC_M1:   dta c' rows kept, ',0
VC_M2:   dta c' removed',0
VACCMD:  dta c'VACUUM',0
VC_NS:   dta 0          ; table name: INBUF index
VC_NL:   dta 0          ;             length
VC_KL:   dta 0          ; rows kept
VC_KH:   dta 0
VC_RL:   dta 0          ; rows removed
VC_RH:   dta 0
VC_T:    dta 0
VC_T2:   dta 0
