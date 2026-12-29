; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; ENGREAL.ASM - REAL (Atari 6-byte BCD float) support for the WHERE / SELECT
; expression evaluator.
;
; Labels resolve globally (MADS includes); routines here are called from
; ENGWHERE.ASM and ENGSELECT.ASM.
;
; -------------------------------------------------------------------------
; Atari 6-byte BCD float format (FR0 / EWSTK slot bytes 1-6)
; -------------------------------------------------------------------------
; Byte 0  exponent+sign: bit 7 = sign (0=positive, 1=negative)
;                        bits 6-0 = biased exponent E (bias = 64)
; Bytes 1-5  5 BCD pairs, each holding 2 decimal digits packed as:
;             upper nibble = tens digit, lower nibble = units digit (00-99)
;
; Value = sum(byte[i] * 100^(E-64-i+1)) for i=1..5, with the sign bit.
; Examples:
;   3     -> $40 03 00 00 00 00   (E=64 -> 100^0;  3*1 = 3)
;   100   -> $41 01 00 00 00 00   (E=65 -> 100^1;  1*100 = 100)
;   3.14  -> $40 03 14 00 00 00   (3*1 + 14*0.01 = 3.14)
;  -32768 -> $C2 03 27 68 00 00   (E=66, neg; 3*10000 + 27*100 + 68 = 32768)
;
; Zero is represented as all 6 bytes = $00 (no sign bit, exponent 0).
;
; -------------------------------------------------------------------------
; Comparison without FP ROM calls
; -------------------------------------------------------------------------
; Normalized floats are compared byte-by-byte (EW_REAL_CMP): for same-sign
; values a lexicographic byte comparison gives the numeric order because
; exponent is stored first and BCD pairs are ordered MSB first.  For
; negative values a bigger byte means a bigger magnitude (more negative).
;
; -------------------------------------------------------------------------
; INT -> REAL promotion (EW_I2R)
; -------------------------------------------------------------------------
; Decimal extraction via iterated subtraction of powers of 10, then packing
; into base-100 BCD pairs.  Uses no FP ROM; runs in ZP scratch ILO-IDIG.
;
; -------------------------------------------------------------------------
; FP ROM save/restore (EW_FPCALL)
; -------------------------------------------------------------------------
; AFP, FADD, FSUB, FMUL, FDIV all use FR0/FR1/FRE/FR2/$EC-$ED ($D4-$FF).
; The engine keeps live state in ESAVED ($E4) and EROW..$ED ($E8-$ED, 6
; bytes), which overlap that range.  EW_FPCALL saves them to FPSV before
; the ROM call and restores them after, then returns carry from the ROM.
;
; -------------------------------------------------------------------------
; Routines (in order):
;   EW_XEQ      -- type-dispatch for equality comparisons (from EW_CMP2)
;   EW_XCMP     -- type-dispatch for ordered comparisons (from EW_CMP2)
;   EW_REAL_CMP -- byte-wise compare two REAL slots; returns $FF/0/1
;   EW_GETAB    -- copy slots Y and X to RA and RB (6 bytes each)
;   EW_PROMOTE  -- promote INT slot to REAL when mixed with REAL
;   EW_I2R      -- convert INT slot X to REAL in place
;   EW_CP_REAL  -- push a REAL column value from READBUF
;   EW_RLIT     -- push a REAL literal token via AFP
;   EW_PUSH_FR0 -- push FR0 as a new REAL slot
;   EW_RARITH   -- REAL arithmetic (op in A; INT operands promoted first)
;   EW_ISNUM    -- carry = type A is INT or REAL
;   EW_RNEG     -- unary minus on a non-INT stack slot (flip sign bit)
;   EW_FPCALL   -- save engine ZP, JSR to FP ROM, restore; return carry
; -------------------------------------------------------------------------
; ZP and buffer use:
;   EVEC ($EC/$ED): pattern pointer in LIKE; REAL column record pointer here
;   EI_LO/EI_HI ($A0/$A1): value pointer in LIKE; promoted slot offset here
;   RSAVX/RSAVY: saved X and Y register across EW_GETAB / EW_PROMOTE
;   RA/RB: 6-byte copies of REAL slots for byte-wise comparison
;   ILO/IHI/ISGN/ITMP/ICNT/IB0/IB1/IDIG: EW_I2R working storage
;   FPVEC/FPSV: EW_FPCALL target address and 7-byte save area
; =============================================================================
; Atari FP ROM entry points; the four arithmetic calls return C=1 on overflow or divide by zero
; Atari FP ROM entry points (all in $D800-$DFFF ROM)
FSUB   = $DA60          ; FR0 = FR0 - FR1
FADD   = $DA66          ; FR0 = FR0 + FR1
FMUL   = $DADB          ; FR0 = FR0 * FR1
FDIV   = $DB28          ; FR0 = FR0 / FR1
INBUFF = $F3            ; /$F4 (FP ZP) pointer to the text AFP parses

; =============================================================================
; EW_XEQ / EW_XCMP   Type-dispatch for CHAR or REAL comparisons.
;
; Called from EW_CMP2 (ENGWHERE.ASM) after both operands are confirmed
; non-NULL and of the same type, and that type is not EWT_INT.
;
; Entry: Y = byte offset of slot A (second operand), X = byte offset of slot B.
; EW_XEQ exits with Z flag: Z=1 -> equal, Z=0 -> not equal.
; EW_XCMP exits with A: $FF -> A<B, 0 -> A=B, 1 -> A>B.
; =============================================================================
EW_XEQ:
    LDA EWSTK,Y         ; type of slot A
    CMP #EWT_CHAR
    BNE EW_REAL_CMP     ; not CHAR: REAL compare
    JMP EW_STR_EQ       ; CHAR equality (ENGWHERE.ASM)
EW_XCMP:
    LDA EWSTK,Y
    CMP #EWT_CHAR
    BNE EW_REAL_CMP     ; not CHAR: REAL ordered compare
    JMP EW_STR_CMP      ; CHAR ordered compare (ENGWHERE.ASM)

; =============================================================================
; EW_REAL_CMP  Ordered compare of two REAL slots.
;
; Entry: Y = byte offset of slot A, X = byte offset of slot B.
; Exit:  A = $FF (N set) -> A < B
;        A = 0  (Z set) -> A = B
;        A = 1  (N,Z clear) -> A > B
;
; Algorithm: copy both slots to RA and RB, then compare byte by byte.
; Atari normalized floats sort correctly byte-by-byte for same-sign values:
; exponent comes first (larger exponent -> larger magnitude), then BCD mantissa
; bytes from most significant to least significant.
; For negative values: a larger byte means a larger magnitude, which is a
; smaller (more negative) value, so the comparison is inverted.
; Signs are compared first; if they differ the negative one is immediately
; smaller (regardless of magnitude).
; =============================================================================
EW_REAL_CMP:
    JSR EW_GETAB
    LDA RA
    EOR RB
    BPL ERC_SAME        ; same sign
    LDA RA
    BMI ERC_LT          ; A negative
    BPL ERC_GT          ; B negative
ERC_SAME:
    LDX #0
ERC_LP:
    LDA RA,X
    CMP RB,X
    BNE ERC_DIFF        ; bytes differ
    INX
    CPX #6
    BNE ERC_LP
    LDA #0              ; A = B
    RTS
ERC_DIFF:
    LDA RA              ; exponent/sign byte (RA[0])
    BMI ERC_NEG         ; both negative: reversed ordering
    BCS ERC_GT
ERC_LT:
    LDA #$FF            ; A < B
    RTS
ERC_NEG:
    BCS ERC_LT          ; A greater magnitude -> A more negative
                        ; carry clear: A smaller magnitude -> A > B
ERC_GT:
    LDA #1              ; A > B
    RTS

; =============================================================================
; EW_GETAB  Copy REAL value bytes from two stack slots into RA and RB.
;
; Entry: Y = byte offset of slot A in EWSTK, X = byte offset of slot B.
; Exit:  RA[0..5] = slot A value bytes 1-6; RB[0..5] = slot B value bytes 1-6.
;        X = slot B offset (restored).
; =============================================================================
EW_GETAB:
    STX RSAVX           ; save B offset; Y needed as running index
    LDX #0
EGA1:
    LDA EWSTK+1,Y       ; slot A value bytes (+1 past type byte)
    STA RA,X
    INY
    INX
    CPX #6
    BNE EGA1
    LDY RSAVX           ; slot B offset
    LDX #0
EGA2:
    LDA EWSTK+1,Y       ; slot B value bytes
    STA RB,X
    INY
    INX
    CPX #6
    BNE EGA2
    RTS

; =============================================================================
; EW_PROMOTE  Promote an INT slot to REAL when mixed with a REAL operand.
;
; Called from EW_CMP2 (ENGWHERE.ASM) when A and B have different types.
; Entry: Y = byte offset of slot A, X = byte offset of slot B (both popped).
; Exit:  C=1 = one slot promoted in place; X and Y restored.
;        C=0 = no valid promotion (CHAR, NULL, or type mismatch); caller pushes NULL.
; Valid cases: A=INT + B=REAL -> promote A.  A=REAL + B=INT -> promote B.
; =============================================================================
EW_PROMOTE:
    STX RSAVX           ; EW_I2R uses X
    STY RSAVY
    LDA EWSTK,Y         ; type of slot A
    CMP #EWT_INT
    BNE EP_A            ; A not INT
    LDA EWSTK,X         ; type of slot B
    CMP #EWT_REAL
    BNE EP_FAIL         ; not INT+REAL
    TYA
    TAX                 ; slot A offset -> X for EW_I2R
    JSR EW_I2R
    JMP EP_OK
EP_A:
    CMP #EWT_REAL
    BNE EP_FAIL         ; A is CHAR or NULL
    LDA EWSTK,X         ; type of slot B
    CMP #EWT_INT
    BNE EP_FAIL         ; not REAL+INT
    JSR EW_I2R          ; promote B (X already = slot B offset)
EP_OK:
    LDX RSAVX
    LDY RSAVY
    SEC
    RTS
EP_FAIL:
    LDX RSAVX
    LDY RSAVY
    CLC
    RTS

; =============================================================================
; EW_I2R  Convert the INT in EWSTK slot X to REAL in place.
;
; Entry: X = byte offset of the slot (slot[0]=type, [1]/[2]=INT lo/hi).
; Exit:  slot X rewritten as EWT_REAL (6 bytes); X preserved; Y trashed.
;
; Method: sign/magnitude split, digit extraction by repeated subtraction of
; powers 10000/1000/100/10 (I2R_PWL/I2R_PWH), pack two digits per mantissa
; byte (upper nibble = tens, lower = units), choose the smallest exponent
; ($40/$41/$42 for E=64/65/66) that covers the magnitude, set sign bit.
; Examples: 3->$40 03 00..  100->$41 01 00..  -32768->$C2 03 27 68 00 00
; =============================================================================
EW_I2R:
    LDA EWSTK+1,X       ; INT lo byte
    STA ILO
    LDA EWSTK+2,X       ; INT hi byte
    STA IHI
    STA ISGN            ; bit 7 = sign; needed after negation
    BPL I2R_POS         ; non-negative
    SEC
    LDA #0
    SBC ILO
    STA ILO
    LDA #0
    SBC IHI
    STA IHI             ; |value| (32768 fits unsigned)
I2R_POS:
    LDY #0              ; power index: 0=10000, 1=1000, 2=100, 3=10
I2R_DIG:
    LDA #0
    STA ICNT            ; digit count for this power
I2R_SUB:
    SEC
    LDA ILO
    SBC I2R_PWL,Y       ; lo byte of power[Y]
    STA ITMP            ; tentative lo result
    LDA IHI
    SBC I2R_PWH,Y       ; hi byte
    BCC I2R_NEXT        ; underflow: digit done
    STA IHI
    LDA ITMP
    STA ILO
    INC ICNT
    JMP I2R_SUB
I2R_NEXT:
    LDA ICNT
    STA IDIG,Y
    INY
    CPY #4
    BNE I2R_DIG         ; next power
    LDA ILO
    STA IDIG+4          ; units digit (remainder after subtracting 10s)
    ; Pack two decimal digits per mantissa byte.
    LDA IDIG+1          ; thousands digit
    ASL
    ASL
    ASL
    ASL                 ; -> upper nibble
    ORA IDIG+2          ; hundreds into lower nibble
    STA IB1
    LDA IDIG+3          ; tens digit
    ASL
    ASL
    ASL
    ASL
    ORA IDIG+4          ; units into lower nibble
    STA IB0
    LDA #EWT_REAL
    STA EWSTK,X         ; upgrade type INT->REAL
    LDA #0
    STA EWSTK+1,X       ; zero all 6 bytes; exponent filled below
    STA EWSTK+2,X
    STA EWSTK+3,X
    STA EWSTK+4,X
    STA EWSTK+5,X
    STA EWSTK+6,X
    LDA IDIG+0          ; ten-thousands digit (0-3 for 16-bit)
    BEQ I2R_2           ; value < 10000
    STA EWSTK+2,X       ; mantissa byte 1: ten-thousands
    LDA IB1
    STA EWSTK+3,X       ; mantissa byte 2: thousands+hundreds
    LDA IB0
    STA EWSTK+4,X       ; mantissa byte 3: tens+units
    LDA #$42            ; E=66: mantissa * 100^2
    BNE I2R_EXP
I2R_2:
    LDA IB1             ; thousands+hundreds pair
    BEQ I2R_1           ; value < 100
    STA EWSTK+2,X       ; mantissa byte 1: thousands+hundreds
    LDA IB0
    STA EWSTK+3,X       ; mantissa byte 2: tens+units
    LDA #$41            ; E=65: mantissa * 100^1
    BNE I2R_EXP
I2R_1:
    LDA IB0             ; tens+units pair
    BEQ I2R_RTS         ; value = 0: all zeros already (zero = all $00, no sign)
    STA EWSTK+2,X       ; mantissa byte 1: tens+units
    LDA #$40            ; E=64: mantissa * 100^0
I2R_EXP:
    BIT ISGN            ; test sign bit
    BPL I2R_STE         ; positive
    ORA #$80            ; set sign bit
I2R_STE:
    STA EWSTK+1,X       ; exponent+sign byte
I2R_RTS:
    RTS

; Decimal power table for the extraction loop (little-endian 16-bit values)
I2R_PWL: dta <10000,<1000,<100,<10   ; low bytes: $10,$E8,$64,$0A
I2R_PWH: dta >10000,>1000,>100,>10   ; high bytes: $27,$03,$00,$00

; =============================================================================
; EW_CP_REAL  Push a REAL column value from READBUF onto the eval stack.
;
; Entry: EVEC -> the column record (16 bytes; byte 12 = row byte offset).
;        READBUF holds the current source row.
; Exit:  a new EWT_REAL slot is pushed; jumps to EW_LOOP.
; =============================================================================
EW_CP_REAL:
    LDY #12             ; column record byte 12 = row byte offset
    LDA (EVEC),Y        ; col.offset
    STA RSAVY           ; save across EW_STK_X
    JSR EW_STK_X        ; X = new slot byte offset
    LDA #EWT_REAL
    STA EWSTK,X
    LDY RSAVY           ; col.offset as READBUF index
    LDA #6
    STA ICNT            ; 6 REAL bytes to copy
ECR_LP:
    LDA READBUF,Y
    STA EWSTK+1,X       ; +1 past type byte
    INY
    INX
    DEC ICNT
    BNE ECR_LP
    INC EWSP            ; push the new slot
    JMP EW_LOOP

; =============================================================================
; EW_RLIT  Push a REAL literal from a token onto the eval stack.
;
; Entry: RST = token start in INBUF (1-based); RLN = token length.
; Exit:  EWT_REAL slot pushed (via EW_PUSH_FR0), or NULL on AFP error.
;
; Copies the token text to LBUFF, appends a space (AFP stops on non-numeric),
; sets INBUFF -> LBUFF and CIX=0, then calls AFP ($D800) via EW_FPCALL.
; RST is 1-based, so RST-1 is the 0-based INBUF index.
; =============================================================================
EW_RLIT:
    LDA RST
    SEC
    SBC #1              ; RST is 1-based
    TAY
    LDX #0
ERL_CP:
    CPX RLN             ; all token chars copied?
    BCS ERL_END
    LDA INBUF,Y
    STA LBUFF,X
    INY
    INX
    JMP ERL_CP
ERL_END:
    LDA #' '            ; AFP stops on non-numeric
    STA LBUFF,X
    LDA #<LBUFF
    STA INBUFF          ; INBUFF -> LBUFF (AFP reads from here)
    LDA #>LBUFF
    STA INBUFF+1
    LDA #0
    STA CIX             ; start AFP at index 0
    LDA #<AFP
    LDY #>AFP
    JSR EW_FPCALL
    BCC EW_PUSH_FR0     ; AFP error: push NULL
    JMP EW_PUSH_NULL

; =============================================================================
; EW_PUSH_FR0  Push FR0 as a new EWT_REAL stack slot.
;
; Entry: FR0 ($D4-$D9) = 6-byte BCD float from an FP ROM call.
; Jumps to EW_LOOP when done.
; =============================================================================
EW_PUSH_FR0:
    JSR EW_STK_X        ; X = new slot byte offset
    LDA #EWT_REAL
    STA EWSTK,X
    LDY #0
EPF_LP:
    LDA FR0,Y           ; FR0 $D4-$D9: one byte of the BCD float
    STA EWSTK+1,X       ; +1 past type byte
    INX
    INY
    CPY #6
    BNE EPF_LP
    INC EWSP            ; push
    JMP EW_LOOP

; =============================================================================
; EW_RARITH  REAL (or mixed INT/REAL) arithmetic.
;
; Entry: A = operation (0=ADD 1=SUB 2=MUL 3=DIV); Y = slot A offset (popped);
;        X = slot B offset.
; Called from EW_INT2 when both operands are not EWT_INT.
; Promotes any INT operand to REAL, loads FR0/FR1, calls FADD/FSUB/FMUL/FDIV.
; CHAR or NULL operand, or FP overflow/divide-by-zero: push NULL.
; ERA_OPL/ERA_OPH: lo/hi byte table of FP ROM addresses indexed by op.
; =============================================================================
EW_RARITH:
    STA ROP             ; 0=ADD 1=SUB 2=MUL 3=DIV
    LDA EWSTK,Y         ; type of A
    JSR EW_ISNUM
    BCC ERA_NULL        ; CHAR or NULL
    LDA EWSTK,X         ; type of B
    JSR EW_ISNUM
    BCC ERA_NULL
    STX RSAVX           ; EW_I2R uses X
    STY RSAVY
    LDA EWSTK,Y         ; type of A
    CMP #EWT_INT
    BNE ERA_B           ; already REAL
    TYA
    TAX                 ; slot A offset -> X for EW_I2R
    JSR EW_I2R
    LDX RSAVX
ERA_B:
    LDA EWSTK,X         ; type of B
    CMP #EWT_INT
    BNE ERA_GO          ; already REAL
    JSR EW_I2R
ERA_GO:
    LDX RSAVX
    LDY RSAVY
    JSR EW_GETAB        ; RA = A, RB = B
    LDX #5
ERA_LD:
    LDA RA,X
    STA FR0,X           ; A -> FR0
    LDA RB,X
    STA FR1,X           ; B -> FR1
    DEX
    BPL ERA_LD
    LDX ROP
    LDA ERA_OPL,X       ; FP ROM routine address
    LDY ERA_OPH,X
    JSR EW_FPCALL       ; saves/restores engine ZP
    BCC EW_PUSH_FR0     ; FP error: NULL
ERA_NULL:
    JMP EW_PUSH_NULL

; FP ROM routine address table, indexed by operation (0=+, 1=-, 2=*, 3=/)
ERA_OPL: dta <FADD,<FSUB,<FMUL,<FDIV
ERA_OPH: dta >FADD,>FSUB,>FMUL,>FDIV

; =============================================================================
; EW_ISNUM  Test whether a type code represents a numeric type.
;
; Entry: A = type code (EWT_NULL=0, EWT_INT=1, EWT_CHAR=2, EWT_REAL=3).
; Exit:  carry set = numeric (EWT_INT or EWT_REAL); carry clear = not numeric.
; =============================================================================
EW_ISNUM:
    CMP #EWT_INT
    BEQ EIN_YES
    CMP #EWT_REAL
    BEQ EIN_YES
    CLC                 ; not numeric
    RTS
EIN_YES:
    SEC
    RTS

; =============================================================================
; EW_RNEG  Unary minus on a non-INT stack slot (from EW_OP_NEG).
;
; Entry: X = byte offset of the slot (popped by EW_OP_NEG before the BNE here).
; EWT_REAL: flips bit 7 of the exponent byte (the sign bit), re-pushes in place.
; Zero ($00 exponent) is left unchanged (-0 = 0).
; Anything else (CHAR, NULL): push NULL.
; =============================================================================
EW_RNEG:
    LDA EWSTK,X         ; type
    CMP #EWT_REAL
    BNE ERN_NULL        ; not REAL: NULL
    LDA EWSTK+1,X       ; exponent byte (0.0 = all $00)
    BEQ ERN_DONE        ; zero: -0 = 0
    EOR #$80            ; flip sign bit
    STA EWSTK+1,X
ERN_DONE:
    INC EWSP            ; re-push
    JMP EW_LOOP
ERN_NULL:
    JMP EW_PUSH_NULL

; =============================================================================
; EW_FPCALL  FP ROM call wrapper that preserves engine ZP state.
;
; Entry: A/Y = lo/hi byte of the FP ROM routine.
; Exit:  FR0 as set by the ROM; carry from the ROM preserved.
;
; The FP ROM ($D800-$DFFF) owns $D4-$FF.  The engine keeps live state in
; ESAVED ($E4) and EROW-EVEC ($E8-$ED).  EW_FPCALL saves both to FPSV
; before the call and restores them after, without touching carry.
; EFC_GO does JMP (FPVEC) wrapped in a JSR so the ROM's RTS returns here.
; =============================================================================
EW_FPCALL:
    STA FPVEC
    STY FPVEC+1
    LDA ESAVED          ; ESAVED ($E4)
    STA FPSV
    LDX #5
EFC_SV:
    LDA EROW,X          ; EROW-EVEC ($E8-$ED)
    STA FPSV+1,X
    DEX
    BPL EFC_SV
    JSR EFC_GO
    LDA FPSV
    STA ESAVED
    LDX #5
EFC_RS:
    LDA FPSV+1,X
    STA EROW,X
    DEX
    BPL EFC_RS
    RTS                 ; ROM's carry preserved
EFC_GO:
    JMP (FPVEC)         ; ROM's RTS returns to our caller (above JSR EFC_GO)

; =============================================================================
; Data -- working storage for ENGREAL routines
; =============================================================================
; EW_REAL_CMP / EW_RARITH working copies of REAL slot bytes
RA:      dta 0,0,0,0,0,0   ; 6-byte copy of slot A's REAL value (EW_GETAB)
RB:      dta 0,0,0,0,0,0   ; 6-byte copy of slot B's REAL value

; Saved register copies (across calls that use X or Y internally)
RSAVX:   dta 0             ; saved X (slot B byte offset)
RSAVY:   dta 0             ; saved Y (slot A byte offset or col.offset)

; EW_RARITH operation selector
ROP:     dta 0             ; FP operation: 0=ADD, 1=SUB, 2=MUL, 3=DIV

; EW_I2R working storage (decimal extraction + BCD packing)
ILO:     dta 0             ; |value| low byte
IHI:     dta 0             ; |value| high byte
ISGN:    dta 0             ; original IHI; bit 7 = negative flag
ITMP:    dta 0             ; lo-byte trial result for the borrow test
ICNT:    dta 0             ; digit count per power; also byte-copy count in EW_CP_REAL
IB0:     dta 0             ; BCD pair: (IDIG[3] << 4) | IDIG[4] (tens + units)
IB1:     dta 0             ; BCD pair: (IDIG[1] << 4) | IDIG[2] (thousands + hundreds)
IDIG:    dta 0,0,0,0,0     ; decimal digits: [0]=ten-thousands .. [4]=units

; EW_FPCALL target address and save area
FPVEC:   dta 0,0           ; lo/hi of the FP ROM routine (JMP indirect)
FPSV:    dta 0,0,0,0,0,0,0 ; 7-byte save: ESAVED ($E4) + EROW ($E8) through EVEC ($ED)
