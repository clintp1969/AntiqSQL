; =============================================================================
; RDLINE.ASM - fast line reader for an Atari BASIC AntiqSQL client (CLIENT4.BAS)
; Assemble with MADS; CLIENT4.BAS POKEs the bytes into page 6 from DATA lines.
;
; Call from BASIC:  R = USR(1536, ADR(L$), ADR(B$), T)
;   L$  line buffer, DIMmed 255 and filled to full length once.  Each line is
;       written to L$(1..n) without its end-of-line byte.
;   B$  block buffer, DIMmed 127 and filled to full length once.  Raw bytes
;       read from N: land here; BASIC never reads it.
;   T   address of the N: handler's TRIP flag (see below).
; Returns R = H*256 + N:
;   H = 0  no complete line yet; N = bytes of the line collected so far.
;          Call again: the partial line stays in L$ and RDLINE carries on.
;   H = 1  a complete line of N bytes is in L$ (N may be 0: an empty line)
;   H = 2  255 bytes of a longer line are in L$; the rest follows on the
;          next calls (print it without a newline)
;   H = 4  error: N = CIO status (136 = the connection was closed)
;
; Why it is written this way: the FujiNet N: handler's GET waits for its
; TRIP flag, which only the PROCEED interrupt sets, and it reads at most 127
; bytes per SIO request.  When more than 127 bytes are already waiting, no
; new interrupt comes, so a plain GET or INPUT hangs after 127 bytes.
; RDLINE sets TRIP itself, then asks with STATUS: with TRIP set and the
; handler's buffer empty, STATUS polls the FujiNet and reads up to 127
; waiting bytes into the handler's buffer, and DVSTAT reports how many were
; waiting.  RDLINE then takes exactly that many (at most 127) with one GET
; CHARACTERS call, so the handler's buffer runs out exactly at the end of the
; call and its GET never waits.
;
; The N: channel is IOCB #1, opened by BASIC (OPEN #1,12,3: CR LF -> EOL).
; Page 6 ($0600-$06FF) must be free; the routine and its state use ~$D4 bytes.
; Not relocatable: the arguments are patched into the routine's own operands.
; =============================================================================

CIOV   = $E456          ; OS: CIO entry
ICCOM  = $0342          ; IOCB command        (+$10 for IOCB #1)
ICBAL  = $0344          ; IOCB buffer address lo
ICBAH  = $0345          ; IOCB buffer address hi
ICBLL  = $0348          ; IOCB buffer length lo (after a GET: bytes read)
ICBLH  = $0349          ; IOCB buffer length hi
DVSTAT = $02EA          ; OS status bytes; N: STATUS: waiting lo, waiting hi, connected, error
FR0    = $D4            ; USR return value (lo $D4, hi $D5)
IOCB1  = $10            ; IOCB #1 offset
EOL    = $9B            ; ATASCII end of line

    org $0600
    pla                 ; argument count (3)
    pla
    sta LST+2           ; ADR(L$) into the line-store operand
    pla
    sta LST+1
    pla
    sta BLD+2           ; ADR(B$) into the block-load operand
    sta BHI+1           ; and into FILL's buffer address
    pla
    sta BLD+1
    sta BLO+1
    pla
    sta TRP+2           ; T into FILL's TRIP store
    pla
    sta TRP+1

; --- copy bytes from the block to the line until EOL or the block runs out ---
LOOP:
    ldx BPOS
    cpx BCNT
    bcc HAVE            ; bytes left in the block
    jsr FILL            ; block used up: read the next one
    bcs ERR
    lda BCNT
    beq NONE            ; nothing waiting yet
    ldx #0
HAVE:
BLD:
    lda $FFFF,x         ; next byte of B$ (operand = ADR(B$))
    inx
    stx BPOS
    cmp #EOL
    beq EOLN            ; end of the line
    ldy LLEN
LST:
    sta $FFFF,y         ; append to L$ (operand = ADR(L$))
    iny
    sty LLEN
    cpy #255
    bne LOOP
    lda #2              ; L$ full: return 255 bytes of a longer line
    bne RET

; H = 0: no complete line yet.  LLEN is kept, so the next call continues it.
NONE:
    lda LLEN
    sta FR0
    lda #0
    sta FR0+1
    rts

; H = 1 (or 2 via RET): return the line length and start a new line.
EOLN:
    lda #1
RET:
    sta FR0+1
    lda LLEN
    sta FR0
    lda #0
    sta LLEN
    rts

; H = 4: error, N = CIO status.  Whatever was in the block is dropped.
ERR:
    sta FR0
    lda #4
    sta FR0+1
    lda #0
    sta BCNT
    sta BPOS
    rts

; -----------------------------------------------------------------------------
; FILL  Read the next block from N: into B$.
; Out: C=0, BCNT = bytes in the block (0 = nothing waiting yet), BPOS = 0;
;      C=1, A = CIO status on an error (136 if the connection was closed).
; -----------------------------------------------------------------------------
FILL:
    lda #1
TRP:
    sta $FFFF           ; TRIP = 1 (operand = T) so STATUS really polls
    ldx #IOCB1
    lda #13             ; STATUS
    sta ICCOM,x
    jsr CIOV            ; handler reads up to 127 waiting bytes into its buffer
    lda DVSTAT+1        ; bytes waiting, capped at 127 = what the handler read
    bne FCAP
    lda DVSTAT
    bpl FN
FCAP:
    lda #127
FN:
    sta BCNT
    bne FREAD
    lda DVSTAT+2        ; nothing waiting: still connected?
    bne FOK
    ldy #136            ; connection closed: report end of file
    bne FERR
FREAD:
    ldx #IOCB1
    sta ICBLL,x         ; take exactly what the handler holds
    lda #0
    sta ICBLH,x
BLO:
    lda #0              ; ADR(B$) lo (patched)
    sta ICBAL,x
BHI:
    lda #0              ; ADR(B$) hi (patched)
    sta ICBAH,x
    lda #7              ; GET CHARACTERS
    sta ICCOM,x
    jsr CIOV
    bmi FERR
    ldx #IOCB1
    lda ICBLL,x         ; bytes actually read
    sta BCNT
FOK:
    lda #0
    sta BPOS
    clc
    rts
FERR:
    tya                 ; CIO status
    sec
    rts

; --- state kept between calls (reloaded to 0 when BASIC POKEs the routine) ---
BPOS: dta 0             ; next unread byte in B$
BCNT: dta 0             ; bytes in B$
LLEN: dta 0             ; bytes of the current line in L$

    .if * > $0700
    .error "code runs past page 6"
    .endif
