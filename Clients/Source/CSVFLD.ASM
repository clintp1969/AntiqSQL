; =============================================================================
; CSVFLD.ASM - one field of a CSV line, for Atari BASIC (CSVFLD.BAS)
; Assemble with MADS; CSVFLD.BAS POKEs the bytes into a string from DATA lines.
;
; Call from BASIC:
;   R = USR(ADR(CSVFLD$), ADR(L$), LEN(L$), ADR(B$), LEN(B$), COL)
; Copies field COL (1 = first) of the CSV line L$ into B$(1..N).
; Returns R = H*256 + N:
;   H = 1  the field exists; N = its length (0 = an empty field)
;   H = 0  no such field: too few fields, COL = 0 or above 255, or the call
;          does not have exactly 5 arguments (they are still removed from
;          the stack, so a wrong call can't crash BASIC)
; BASIC can't be told a string's new length, so B$ must be filled to its
; full DIM length once (LEN(B$) = room) and the field read as B$(1,N), only
; when N > 0 (B$(1,0) is ERROR 5).  A field longer than B$ is cut to fit.
;
; CSV rules: a comma outside quotes ends a field; a quote outside quotes
; starts quoted text; inside quotes a comma is plain text, "" is one quote
; character and a single " ends the quoted text.  The quotes themselves are
; not copied, so "SMITH, J" gives SMITH, J.
;
; Relocatable: only relative branches, no JMP/JSR to its own labels, no data
; or patched operands inside the code, so it runs wherever BASIC put CSVFLD$.
; It never calls CIO, so $CB-$D1 are safe scratch; $D6-$D8 are FR0 bytes
; BASIC does not read back from a USR call.
; =============================================================================

FR0  = $D4              ; USR return value (lo $D4 = N, hi $D5 = H)
LP   = $CB              ; (2) ADR(L$)
BP   = $CD              ; (2) next free byte of B$
LL   = $CF              ; LEN(L$)
BC   = $D0              ; LEN(B$): room for the field
COL  = $D1              ; the field wanted
FLD  = $D6              ; the field being read (1 = first)
QUO  = $D7              ; 1 = inside quotes
NOUT = $D8              ; characters stored in B$

    org $4000           ; any address: the code is relocatable

    pla                 ; argument count
    cmp #5
    beq ARGS
    tax                 ; wrong count: pull its 2*X bytes off the stack
    beq ZERO
DROP:
    pla
    pla
    dex
    bne DROP
ZERO:
    lda #0              ; no such field: R = 0
    sta FR0
    sta FR0+1
    rts

ARGS:
    pla
    sta LP+1            ; ADR(L$)
    pla
    sta LP
    pla                 ; LEN(L$) high byte: ignored
    pla
    sta LL
    pla
    sta BP+1            ; ADR(B$)
    pla
    sta BP
    pla                 ; LEN(B$) high byte: ignored
    pla
    sta BC
    pla
    tax                 ; COL high byte
    pla
    sta COL
    txa
    bne ZERO            ; COL > 255: no such field
    lda COL
    beq ZERO            ; COL = 0: no such field
    lda #0
    sta NOUT
    sta QUO
    tay                 ; Y = next character of L$
    lda #1
    sta FLD

LOOP:
    cpy LL
    bcs EOL             ; end of the line
    lda (LP),y
    iny
    ldx QUO
    bne INQ
    cmp #','
    bne NOTCOM
    lda FLD             ; comma outside quotes: end of field FLD
    cmp COL
    beq FOUND
    inc FLD
    bne LOOP
    beq LOOP            ; (FLD wrapped past 255: COL can't match any more)
NOTCOM:
    cmp #'"'
    bne CHAR
    inc QUO             ; quote outside quotes: quoted text starts
    bne LOOP

INQ:
    cmp #'"'
    bne CHAR            ; inside quotes everything else is text
    cpy LL
    bcs ENDQ            ; quote at the very end: closes the quotes
    lda (LP),y
    cmp #'"'
    bne ENDQ
    iny                 ; "" = one quote character (A = '"')
    bne CHAR            ; (Y <= 255 here, so never 0)
ENDQ:
    lda #0
    sta QUO
    beq LOOP

; A = a text character: store it if this is the wanted field and B$ has room.
CHAR:
    ldx FLD
    cpx COL
    bne LOOP
    ldx NOUT
    cpx BC
    bcs LOOP            ; B$ full: the rest of the field is cut
    ldx #0
    sta (BP,x)
    inc BP
    bne CH1
    inc BP+1
CH1:
    inc NOUT
    bne LOOP            ; NOUT >= 1 here

EOL:
    lda FLD             ; the line ended inside field FLD
    cmp COL
    bne NOTF
FOUND:
    lda NOUT
    sta FR0
    lda #1
    sta FR0+1
    rts

NOTF:
    lda #0              ; too few fields: R = 0
    sta FR0
    sta FR0+1
    rts
