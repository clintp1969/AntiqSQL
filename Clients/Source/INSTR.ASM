; =============================================================================
; INSTR.ASM - find one string inside another, for Atari BASIC (INSTR.BAS)
; Assemble with MADS; INSTR.BAS POKEs the bytes into a string from DATA lines.
;
; Call from BASIC:
;   P = USR(ADR(INSTR$), ADR(T$), LEN(T$), ADR(S$), LEN(S$), START)
; Returns P = position (1 = first character) of the first S$ in T$ that
; starts AFTER position START, or 0 if there is none.  START = 0 searches
; from the beginning; feeding a result back in as START finds the next one:
;   P=0
;   P=USR(...,P): IF P THEN (use it) and repeat
; Also 0 when S$ is empty, START is above 255, S$ would run past the end of
; T$, or the call does not have exactly 5 arguments (the arguments are still
; removed from the stack, so a wrong call can't crash BASIC).  Upper and
; lower case differ.
; Lengths are taken as one byte (strings up to 255 characters).
;
; Relocatable: only relative branches, no JMP/JSR to its own labels, no data
; or patched operands inside the code, so it runs wherever BASIC put INSTR$.
; It never calls CIO, so $CB-$D0 are safe scratch for the length of the call.
; =============================================================================

FR0  = $D4              ; USR return value (lo $D4, hi $D5); FR0 also counts
                        ; the 0-based index of the candidate being tried
TP   = $CB              ; (2) address in T$ of the candidate being tried
SP   = $CD              ; (2) ADR(S$)
SL   = $CF              ; LEN(S$)
CNT  = $D0              ; LEN(T$) at first, then candidates left to try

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
    beq ZERO

ARGS:
    pla
    sta TP+1            ; ADR(T$)
    pla
    sta TP
    pla                 ; LEN(T$) high byte: ignored
    pla
    sta CNT             ; LEN(T$)
    pla
    sta SP+1            ; ADR(S$)
    pla
    sta SP
    pla                 ; LEN(S$) high byte: ignored
    pla
    sta SL              ; LEN(S$)
    pla
    tay                 ; START high byte
    pla
    tax                 ; START low byte
    tya
    bne ZERO            ; START > 255: no match
    lda SL
    beq ZERO            ; empty S$: no match

; Candidates are T$ positions 1 .. LEN(T$)-LEN(S$)+1; skip the first START.
    lda CNT
    sec
    sbc SL
    bcc ZERO            ; S$ longer than T$
    sta CNT
    inc CNT             ; CNT = last candidate position (1..255)
    txa                 ; START = candidates skipped
    cmp CNT
    bcs ZERO            ; START is past the last candidate
    stx FR0             ; index of the first candidate tried
    lda CNT
    sec
    sbc FR0
    sta CNT             ; candidates left to try (at least 1)
    txa
    clc
    adc TP
    sta TP              ; TP = ADR(T$) + START
    bcc OUTER
    inc TP+1

; Compare S$ with the LEN(S$) characters at TP.
OUTER:
    ldy #0
INNER:
    lda (SP),y
    cmp (TP),y
    bne NEXT            ; differs: try the next position
    iny
    cpy SL
    bne INNER
    inc FR0             ; all matched: position = index + 1
    lda #0
    sta FR0+1
    rts

NEXT:
    inc FR0
    inc TP
    bne NX1
    inc TP+1
NX1:
    dec CNT
    bne OUTER

ZERO:
    lda #0
    sta FR0
    sta FR0+1
    rts
