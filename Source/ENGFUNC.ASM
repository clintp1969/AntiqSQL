; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; ENGFUNC.ASM - scalar functions and string concatenation (||).
;
; Functions:
;   COALESCE(a, b, ...)  first non-NULL argument (1..8 args); NULL if all NULL
;   LEN(s)               INT: number of characters in s
;   UPPER(s), LOWER(s)   case conversion, ASCII a-z <-> A-Z only
;   SUBSTR(s, start [, len])  substring, 1-based; out of range -> empty string
;   ABS(x)               absolute value; INT or REAL; ABS(-32768) -> NULL
;   ROUND(x [, n])       round to n decimals (0..4), halves away from zero;
;                        INT argument passes through unchanged
;   CHR(x)               1-character CHAR string from code x (0..255); else NULL
;   ASC(s)               INT code of the first character; NULL if empty
;   a || b               string concatenation; non-CHAR operands converted to text
;   IF(cond, a, b)       a if cond is true, else b (false or NULL cond -> b)
;   TRIM(mode, c, s)     s without leading (mode bit 1) and/or trailing (bit 2)
;                        copies of c's first character; mode 3 = both
;   INSTR(s, f [, start])  INT: 1-based position of f in s at or after start
;                        (default 1); 0 if not found
; Except COALESCE and IF, any NULL argument yields NULL.
; Function ids are also positions in the name tables; || has no name, so it
; has the last id.
;
; Parsing (called from PARSE.ASM):
;   FN_PARSE  - OPERAND saw an identifier followed by '('; match against function
;               name table and parse argument list; emit  W_FN id nargs  bytecode
;   FN_KW     - OPERAND saw a keyword other than NULL; handles ASC (a keyword in
;               ORDER BY ... ASC) followed by '('
;   FN_CAT    - called at the end of EXPR's +/- loop; two adjacent '|' tokens
;               become a concatenation operator; emits  W_FN FN_CATID 2
;
; Type inference (called from ENGEXPR.ASM EX_INFER):
;   EXI_FN    - infers the result type/size for W_FN bytecodes
;   EXF_W     - helper: text width of an inferred stack entry (for || sizing)
;
; Evaluation (called from ENGWHERE.ASM EW_LOOP):
;   EW_DO_FN  - dispatcher; reads id and nargs from PL_CODE, checks for NULL
;               arguments (except COALESCE), then jumps via FN_JL/FN_JH table
;
; Strings built by UPPER, LOWER, CHR, and || are stored in SPOOL ($BB00, 256
; bytes).  FN_PTOP is the next free byte; EW_EVAL resets it to 0 before each
; expression.  SUBSTR and TRIM do not copy: they just adjust the pointer and
; length in the EWSTK slot pointing into the source string.
;
; The evaluation stack (EWSTK): each slot is 8 bytes.
;   Slot layout: [type][val_lo][val_hi][length or unused][...spare...]
;     type 0 (EWT_NULL)  - null value
;     type 1 (EWT_INT)   - signed 16-bit: lo at +1, hi at +2
;     type 2 (EWT_CHAR)  - string: lo ptr at +1, hi ptr at +2, length at +3
;     type 3 (EWT_REAL)  - 6-byte BCD float at +1..+6
;   FN_B  = slot index of the first argument (= slot for the result)
;   FN_BX = FN_B * 8 (byte offset into EWSTK)
;   EWSP  = stack depth (slots used); FN_DONE sets EWSP = FN_B + 1
;
; ZP used: $CB/$CC as a temporary string pointer (non-critical range).
; IOCBs: none.
; FP ROM: ROUND uses FMUL/FDIV/FADD via EW_FPCALL; || uses FASC via EW_FPCALL.
;         Both save/restore $E4 and $E8-$ED around the call.
; =============================================================================

W_FN     = 21           ; WHERE bytecode opcode: function call; followed by id, nargs
SPOOL    = $BB00        ; 256-byte string pool for strings built at run-time

; Function ids (used in bytecode and in the FN_JL/FN_JH dispatch table)
FN_COAL  = 0            ; COALESCE
FN_LEN   = 1            ; LEN
FN_UPPER = 2            ; UPPER
FN_LOWER = 3            ; LOWER
FN_SUBS  = 4            ; SUBSTR
FN_ABS   = 5            ; ABS
FN_ROUND = 6            ; ROUND
FN_CHR   = 7            ; CHR
FN_ASC   = 8            ; ASC
FN_RAND  = 9            ; RAND() (no arguments)
FN_IF    = 10           ; IF(cond, a, b)
FN_TRIM  = 11           ; TRIM(mode, c, s)
FN_INSTR = 12           ; INSTR(s, f [, start])
FN_CATID = 13           ; || (concatenation; no name, so after the named ones)
RANDOM   = $D20A        ; POKEY: a new random byte on every read

; -----------------------------------------------------------------------------
; Parser
; -----------------------------------------------------------------------------

; FN_PARSE  Parse a function call: scan FN_NL/FN_NH for the name, parse the
;   comma-separated argument list, validate arg count against FN_MINA/FN_MAXA.
;   The CPU stack carries id and nargs across recursive EXPR calls, so nested
;   functions work correctly.
;   Input:  current token is '(' (already seen by OPERAND).
;   Emits:  [arg bytecodes...] W_FN id nargs  into PL_CODE.
;   Errors: M_VALUE if name not found or arg count out of range.
FN_PARSE:
    LDA #0
    STA FN_I
FNP_LP:
    LDX FN_I
    CPX #FN_NNAMES
    BCS FNP_BAD         ; unknown function name
    LDA FN_NL,X
    LDY FN_NH,X
    JSR OF_WORD
    BCS FNP_GOT
    INC FN_I
    JMP FNP_LP
FNP_GOT:
    LDA FN_I            ; name-table position = function id
FNP_GOT2:               ; entry point from FN_KW (ASC keyword case)
    PHA
    LDA #'('
    JSR EXPSYM
    LDA #0
    PHA
    LDA #')'
    JSR ACCSYM          ; zero-argument call (RAND)
    BCS FNP_CNT
FNP_ARG:
    JSR FN_ARG1         ; EXPR, or OREXPR for IF's condition
    PLA
    CLC
    ADC #1
    PHA
    LDA #','
    JSR ACCSYM          ; C=1 if ',' consumed
    BCS FNP_ARG         ; more arguments to parse
    LDA #')'
    JSR EXPSYM
FNP_CNT:
    PLA
    STA FN_N
    PLA
    STA FN_ID
    LDX FN_ID
    LDA FN_N
    CMP FN_MINA,X       ; too few arguments
    BCC FNP_BAD
    CMP FN_MAXA,X       ; too many arguments
    BEQ FNP_EMIT
    BCS FNP_BAD
FNP_EMIT:
    LDA #W_FN
    JSR EMITW
    LDA FN_ID
    JSR EMITW
    LDA FN_N
    JMP EMITW
FNP_BAD:
    LDA #M_VALUE        ; wrong name or arg count
    JMP PERRM

; FN_ARG1  Parse one function argument for FN_PARSE: IF's first argument is a
;   condition (OREXPR), every other argument an EXPR.
;   CPU stack on entry: return address, then FN_PARSE's arg count and id.
FN_ARG1:
    TSX
    LDA $0103,X         ; arguments parsed so far
    BNE FA1_E
    LDA $0104,X         ; function id
    CMP #FN_IF
    BNE FA1_E
    JMP OREXPR
FA1_E:
    JMP EXPR

; FN_KW  OPERAND falls here when the current token is a keyword.  The only
;   keyword that doubles as a function name is ASC (also ORDER BY direction).
;   Checks for K_ASC followed by '(' and routes into FN_PARSE's argument loop.
;   Input:  PT = TOKBUF offset of the keyword.
;   Errors: OPE (EXPECTED VALUE) for any other keyword at an operand position.
FN_KW:
    LDX PT
    LDA TOKBUF+1,X      ; keyword id (TOKBUF byte 1)
    CMP #K_ASC
    BNE FNK_BAD
    LDA TOKBUF+4,X      ; next token's type (look-ahead, TOKBUF+4)
    CMP #T_SYM
    BNE FNK_BAD
    LDA TOKBUF+5,X      ; next token's symbol value (TOKBUF+5)
    CMP #'('
    BNE FNK_BAD
    JSR ADVANCE
    LDA #FN_ASC
    JMP FNP_GOT2
FNK_BAD:
    JMP OPE

; FN_CAT  Called at the end of EXPR's additive loop.  Two consecutive T_SYM '|'
;   tokens (the tokenizer emits '|' as T_SYM) become the concatenation operator;
;   emits W_FN FN_CATID 2.
;   Input:  PT = TOKBUF offset of the token after the left operand.
;   Returns: RTS if no '||' (normal return from the additive loop).
FN_CAT:
    LDX PT
    LDA TOKBUF,X        ; current token type
    CMP #T_SYM
    BNE FNC_RTS
    LDA TOKBUF+1,X      ; symbol character
    CMP #'|'
    BNE FNC_RTS
    LDA TOKBUF+4,X      ; next token's type (look-ahead)
    CMP #T_SYM
    BNE FNC_RTS
    LDA TOKBUF+5,X      ; next token's symbol character
    CMP #'|'
    BNE FNC_RTS
    ; found ||: parse the right operand and emit
    JSR ADVANCE
    JSR ADVANCE
    JSR TERM
    LDA #W_FN
    JSR EMITW
    LDA #FN_CATID
    JSR EMITW
    LDA #2
    JSR EMITW
    JMP EX2             ; loop for more || (or +, -)
FNC_RTS:
    RTS

; -----------------------------------------------------------------------------
; EXI_FN  Type inference for W_FN.  Called from EX_INFER.
;   Reads id and nargs from PL_CODE[EX_PC+1,+2], advances EX_PC past both.
;   FN_B = EX_SP - nargs = slot of the first argument and the result.
;
;   Return-type rules:
;     LEN, ASC, INSTR         -> INT (size 2)
;     CHR                     -> CHAR (size 2: len byte + 1 char)
;     UPPER, LOWER, SUBSTR    -> CHAR, same size as the string argument
;                                (SUBSTR with a literal length n: n+1 if smaller)
;     ABS, ROUND              -> same type as the first argument
;     COALESCE                -> widest type/size among all arguments
;                                (INT+REAL mix -> REAL; widest CHAR size)
;     IF                      -> as COALESCE, over the two values only
;     TRIM                    -> CHAR, same size as s (the third argument)
;     ||                      -> CHAR, size = sum of text widths + 1 (capped 255)
;
;   Outputs: EX_TS/EX_SS updated; EX_SP reduced by nargs-1.
; -----------------------------------------------------------------------------
EXI_FN:
    LDA PL_CODE+1,X     ; function id (EX_PC already points past W_FN)
    STA FN_ID
    LDA PL_CODE+2,X     ; nargs
    STA FN_N
    INC EX_PC
    INC EX_PC
    LDA EX_SP
    SEC
    SBC FN_N            ; first argument's slot index
    STA FN_B
    TAX
    LDA EX_TS,X         ; first argument's inferred type
    STA FN_T
    LDA EX_SS,X         ; first argument's inferred size
    STA FN_S
    LDA FN_ID
    CMP #FN_LEN
    BEQ EXF_INT         ; LEN -> INT
    CMP #FN_ASC
    BEQ EXF_INT         ; ASC -> INT
    CMP #FN_INSTR
    BEQ EXF_INT         ; INSTR -> INT
    CMP #FN_TRIM
    BEQ EXF_TRIM        ; TRIM -> CHAR, size of s
    CMP #FN_CHR
    BEQ EXF_CHR1        ; CHR -> CHAR(2)
    CMP #FN_CATID
    BEQ EXF_CAT         ; || -> CHAR (computed width)
    CMP #FN_COAL
    BEQ EXF_COAL        ; COALESCE -> widest of arguments
    CMP #FN_IF
    BEQ EXF_IF          ; IF -> widest of its two values
    CMP #FN_RAND
    BEQ EXF_REAL        ; RAND -> REAL
    CMP #FN_ABS
    BCS EXF_ARG0        ; ABS (5), ROUND (6): result = argument's type (ids
                        ; 7 and up are all handled above)
    ; UPPER (2), LOWER (3), SUBSTR (4): result = CHAR, same size as the argument
    LDA #EWT_CHAR
    STA FN_T
    LDA FN_ID
    CMP #FN_SUBS
    BNE EXF_ARG0
    JSR EXF_SUBN        ; SUBSTR(s, start, n) with a literal n: size n+1
EXF_ARG0:
    LDA FN_T            ; unchanged for ABS/ROUND
    LDY FN_S
    JMP EXF_PUSH
EXF_INT:
    LDA #EWT_INT
    LDY #2              ; INT stored size = 2 bytes
    JMP EXF_PUSH
EXF_REAL:
    LDA #EWT_REAL
    LDY #6              ; REAL stored size = 6 bytes
    JMP EXF_PUSH
EXF_CHR1:
    LDA #EWT_CHAR
    LDY #2              ; CHR produces a 1-character CHAR (len byte + 1 char)
    JMP EXF_PUSH
EXF_TRIM:
    LDX FN_B
    LDA EX_SS+2,X       ; size of s, the third argument
    JMP EXF_CS
EXF_CAT:
    ; || result size = sum of text widths + 1 (length prefix), capped at 255
    LDX FN_B            ; slot of left operand
    JSR EXF_W           ; A = text width of left operand
    STA FN_S
    INX                 ; slot of right operand
    JSR EXF_W           ; A = text width of right operand
    CLC
    ADC FN_S            ; sum of widths
    BCS EXF_CMAX        ; overflow: cap at 255
    ADC #1              ; add length prefix byte
    BCC EXF_CS
EXF_CMAX:
    LDA #255            ; max CHAR size
EXF_CS:
    TAY
    LDA #EWT_CHAR
    JMP EXF_PUSH
EXF_IF:
    ; IF: copy the first value's type/size over the condition's slot, then
    ; take the widest of the two values exactly as COALESCE does
    LDX FN_B
    LDA EX_TS+1,X
    STA EX_TS,X
    STA FN_T
    LDA EX_SS+1,X
    STA EX_SS,X
    STA FN_S
EXF_COAL:
    ; COALESCE: scan all arguments; promote to REAL on INT+REAL mix;
    ; track the widest size; FN_T/FN_S already set to first arg's type/size
    LDX FN_B
EXF_CL:
    INX
    CPX EX_SP           ; checked all arguments?
    BCS EXF_CD
    LDA EX_SS,X         ; this argument's size
    CMP FN_S
    BCC EXF_C1
    STA FN_S            ; widest seen so far
EXF_C1:
    LDA EX_TS,X         ; this argument's type
    CMP #EWT_REAL
    BNE EXF_CL
    LDA FN_T
    CMP #EWT_INT        ; current result INT?
    BNE EXF_CL
    LDA #EWT_REAL       ; INT + REAL mix -> promote to REAL
    STA FN_T
    LDA #6              ; REAL stored size = 6 bytes
    STA FN_S
    JMP EXF_CL
EXF_CD:
    LDA FN_T
    LDY FN_S
EXF_PUSH:
    LDX FN_B
    STX EX_SP           ; collapse stack to the first argument's slot
    JMP EXI_PUSH

; EXF_W  Maximum text width of the inferred value at stack slot X, for || sizing.
;   Input:  X = slot index (EX_TS/EX_SS must be filled).
;   Output: A = character count: CHAR = size-1; INT = 6 ("-32768"); REAL = 14.
EXF_W:
    LDA EX_TS,X
    CMP #EWT_CHAR
    BNE EXW_N
    LDA EX_SS,X         ; CHAR: size includes the length byte
    SEC
    SBC #1
    RTS
EXW_N:
    CMP #EWT_REAL
    BEQ EXW_R
    LDA #6              ; INT: "-32768" = 6 characters
    RTS
EXW_R:
    LDA #14             ; REAL: FASC produces at most 14 characters
    RTS

; EXF_SUBN  Size SUBSTR(s, start, n) by n when n is a plain number literal.
; The bytecode is  ... W_NUM tok W_FN id nargs  with EX_PC just past nargs.
; Token offsets are multiples of 4, so a byte 2 followed by an aligned byte is
; a W_NUM, not the tail of another instruction.
; Input:  FN_N = argument count, FN_S = size of s.  Output: FN_S = n+1 if smaller.
EXF_SUBN:
    LDA FN_N
    CMP #3
    BNE ESN_X           ; no length argument
    LDX EX_PC
    LDA PL_CODE-5,X
    CMP #W_NUM
    BNE ESN_X           ; n is not a literal
    LDA PL_CODE-4,X     ; n's token offset
    TAX
    AND #3
    BNE ESN_X
    LDA TOKBUF+3,X      ; digit count
    STA EX_L
    LDY TOKBUF+2,X      ; 1-based start in INBUF
    LDA #0
    STA EX_I            ; value so far
ESN_D:
    LDA INBUF-1,Y
    SEC
    SBC #'0'
    CMP #10
    BCS ESN_X           ; '.' (REAL) or not a digit
    STA EX_D
    LDA EX_I
    CMP #26
    BCS ESN_X           ; value*10 would pass 255
    ASL
    STA EX_P            ; value*2
    ASL
    ASL                 ; value*8, carry clear
    ADC EX_P            ; value*10
    ADC EX_D
    BCS ESN_X
    STA EX_I
    INY
    DEC EX_L
    BNE ESN_D
    ADC #1              ; carry clear: + the length byte
    BCS ESN_X
    CMP FN_S
    BCS ESN_X           ; not smaller than s
    STA FN_S
ESN_X:
    RTS

; -----------------------------------------------------------------------------
; EW_DO_FN  Evaluate a W_FN bytecode.  Called from EW_LOOP.
;   Reads id and nargs from PL_CODE[EWPC], sets FN_B and FN_BX.
;   COALESCE (id=0) handles NULL itself; all others NULL the result if any
;   argument slot is NULL (type 0).  Dispatches via FN_JL/FN_JH.
;   Input:  PL_CODE[EWPC] = id, [EWPC+1] = nargs; EWSTK[FN_BX..] = arg slots.
;   Output: EWSTK[FN_BX] = result slot; EWSP updated.
; -----------------------------------------------------------------------------
EW_DO_FN:
    LDX EWPC            ; EWPC points past W_FN; now at the id byte
    LDA PL_CODE,X
    STA FN_ID           ; function id
    LDA PL_CODE+1,X
    STA FN_N            ; nargs
    INC EWPC
    INC EWPC
    LDA EWSP
    SEC
    SBC FN_N            ; first argument's slot index
    STA FN_B
    ASL
    ASL
    ASL                 ; slot -> byte offset (8 bytes per slot)
    STA FN_BX           ; byte offset of the first arg slot
    LDA FN_ID
    BEQ FN_DOCOAL       ; COALESCE handles NULL itself
    CMP #FN_IF
    BEQ FNE_GO          ; IF handles NULL itself
    ; any NULL argument -> NULL result
    LDX FN_BX
    LDY FN_N
    BEQ FNE_GO          ; no arguments (RAND)
FNE_NL:
    LDA EWSTK,X         ; slot type
    BEQ FN_NULL         ; NULL argument: result is NULL
    TXA
    CLC
    ADC #8              ; next slot
    TAX
    DEY
    BNE FNE_NL
FNE_GO:
    ; dispatch via function id
    LDX FN_ID
    LDA FN_JL,X
    STA FN_V            ; build jump vector in FN_V
    LDA FN_JH,X
    STA FN_V+1
    LDX FN_BX           ; byte offset of first arg slot (passed to evaluators)
    JMP (FN_V)

; FN_DONE  Common exit: adjust EWSP so the result slot is the top of stack.
FN_DONE:
    LDA FN_B
    CLC
    ADC #1
    STA EWSP            ; result replaces all arguments
    JMP EW_LOOP

; FN_NULL  Set the result slot to NULL and return.
FN_NULL:
    LDX FN_BX           ; byte offset of the result slot
    LDA #EWT_NULL
    STA EWSTK,X         ; type = NULL
    JMP FN_DONE

; --- COALESCE(a, b, ...) ---
; Return the first non-NULL argument; NULL if all are NULL.
; The chosen slot is copied to FN_BX to become the result.
; Input: FN_BX = byte offset of first slot; FN_N = arg count.
FN_DOCOAL:
    LDX FN_BX
    LDY FN_N
FCO_LP:
    LDA EWSTK,X         ; slot type
    BNE FCO_GOT         ; non-NULL: use this slot
    TXA
    CLC
    ADC #8              ; next slot
    TAX
    DEY
    BNE FCO_LP
    JMP FN_NULL         ; all NULL

; --- IF(cond, a, b) ---
; X = FN_BX (condition slot; a at +8, b at +16).  True = INT or REAL nonzero
; (a zero REAL is all zero bytes); NULL, CHAR and zero are false.  The chosen
; slot is copied to the result by COALESCE's FCO_GOT, which follows.
FN_DOIF:
    LDA EWSTK,X
    BEQ FIF_B           ; NULL condition: b
    CMP #EWT_CHAR
    BEQ FIF_B
    LDA EWSTK+1,X
    ORA EWSTK+2,X
    BEQ FIF_B           ; zero: b
    TXA
    CLC
    ADC #8              ; a
    BNE FIF_CP          ; always taken
FIF_B:
    TXA
    CLC
    ADC #16             ; b
FIF_CP:
    TAX
FCO_GOT:
    ; copy the chosen slot to FN_BX (the result position)
    LDY FN_BX           ; destination
    LDA #8
    STA FN_T            ; 8 bytes per slot
FCO_CP:
    LDA EWSTK,X
    STA EWSTK,Y
    INX
    INY
    DEC FN_T
    BNE FCO_CP
    JMP FN_DONE

; --- LEN(s) ---
; Return INT = length of CHAR argument.  NULL if not CHAR.
; Input: X = FN_BX.
FN_DOLEN:
    LDA EWSTK,X
    CMP #EWT_CHAR
    BNE FNL_NUL         ; not CHAR -> NULL
    LDA EWSTK+3,X       ; length (slot byte +3)
    STA EWSTK+1,X       ; INT lo byte
    LDA #0
    STA EWSTK+2,X       ; INT hi byte = 0
    LDA #EWT_INT
    STA EWSTK,X         ; type = INT
    JMP FN_DONE
FNL_NUL:
    JMP FN_NULL

; --- ASC(s) ---
; Return INT = code of the first character of a CHAR.
; NULL if not CHAR or empty.  Uses $CB/$CC as a temporary pointer.
; Input: X = FN_BX.
FN_DOASC:
    LDA EWSTK,X
    CMP #EWT_CHAR
    BNE FNL_NUL         ; not CHAR -> NULL
    LDA EWSTK+3,X
    BEQ FNL_NUL         ; empty string -> NULL
    LDA EWSTK+1,X       ; string pointer lo
    STA $CB
    LDA EWSTK+2,X       ; string pointer hi
    STA $CC
    LDY #0
    LDA ($CB),Y         ; first character
    STA EWSTK+1,X       ; INT lo byte = character code
    LDA #0
    STA EWSTK+2,X       ; INT hi byte = 0
    LDA #EWT_INT
    STA EWSTK,X
    JMP FN_DONE

; --- CHR(x) ---
; Return CHAR(1) for code x (0..255).
; NULL if x is not INT or if x > 255 (hi byte nonzero).
; Input: X = FN_BX.
FN_DOCHR:
    LDA EWSTK,X
    CMP #EWT_INT
    BNE FNL_NUL         ; not INT -> NULL
    LDA EWSTK+2,X       ; INT hi byte
    BNE FNL_NUL         ; value > 255 -> NULL
    LDA FN_PTOP
    STA FN_T            ; start position in SPOOL
    LDA EWSTK+1,X       ; character code
    JSR FN_PUT
    JMP FN_SRES

; --- UPPER(s) / LOWER(s) ---
; Both share the same code; FN_ID distinguishes them.  Copies characters to
; SPOOL converting a-z <-> A-Z (ASCII only); other characters pass through.
; NULL if not CHAR.  Input: X = FN_BX; FN_ID = FN_UPPER or FN_LOWER.
FN_DOUP:
FN_DOLOW:
    LDA EWSTK,X
    CMP #EWT_CHAR
    BNE FNL_NUL         ; not CHAR -> NULL
    LDA EWSTK+1,X       ; string pointer lo
    STA $CB
    LDA EWSTK+2,X       ; string pointer hi
    STA $CC
    LDA EWSTK+3,X       ; string length
    STA FN_L
    LDA FN_PTOP
    STA FN_T            ; start of this string in SPOOL
    LDY #0
FNU_LP:
    CPY FN_L
    BCS FNU_D           ; all characters copied
    LDA ($CB),Y
    LDX FN_ID
    CPX #FN_UPPER
    BNE FNU_LO
    ; UPPER: a-z -> A-Z
    CMP #'a'
    BCC FNU_PUT
    CMP #'z'+1
    BCS FNU_PUT
    SEC
    SBC #32             ; a-z -> A-Z
    JMP FNU_PUT
FNU_LO:
    ; LOWER: A-Z -> a-z
    CMP #'A'
    BCC FNU_PUT
    CMP #'Z'+1
    BCS FNU_PUT
    CLC
    ADC #32             ; A-Z -> a-z
FNU_PUT:
    JSR FN_PUT          ; preserves X, Y
    INY
    BNE FNU_LP          ; Y = 0 would wrap (max 255 chars)
FNU_D:                  ; falls into FN_SRES

; FN_SRES  Store a CHAR result pointing to SPOOL[FN_T..FN_PTOP) in the slot.
;   SPOOL is page-aligned ($BB00), so slot+1 = FN_T (offset within the page),
;   slot+2 = >SPOOL ($BB), slot+3 = FN_PTOP - FN_T (length).
;   Input: FN_T = start offset; FN_PTOP = end offset; FN_BX = slot offset.
FN_SRES:
    LDX FN_BX
    LDA #EWT_CHAR
    STA EWSTK,X         ; type = CHAR
    LDA FN_T
    STA EWSTK+1,X       ; pointer lo = offset within SPOOL page
    LDA #>SPOOL
    STA EWSTK+2,X       ; pointer hi = SPOOL page ($BB)
    LDA FN_PTOP
    SEC
    SBC FN_T            ; FN_PTOP - FN_T = length
    STA EWSTK+3,X
    JMP FN_DONE

; FN_PUT  Append byte A to SPOOL at FN_PTOP.  Drops the byte if SPOOL is full.
;   Preserves X and Y.
FN_PUT:
    STX FN_SX
    LDX FN_PTOP
    CPX #255            ; SPOOL full (256 bytes, 0-255)
    BCS FNP_FULL        ; SPOOL full: drop
    STA SPOOL,X
    INC FN_PTOP
FNP_FULL:
    LDX FN_SX
    RTS

; --- SUBSTR(s, start [, len]) ---
; Return a substring of s starting at 1-based position start, up to len chars.
; Returns a view into the source (pointer and length adjusted, no SPOOL copy).
; Slots: s at FN_BX, start at FN_BX+8, len at FN_BX+16 (only when FN_N=3).
; NULL if s is not CHAR or start is not INT.
; Out-of-range or zero-length -> empty string.
; Input: X = FN_BX; FN_N = 2 or 3.
FN_DOSUBS:
    LDA EWSTK,X         ; s type
    CMP #EWT_CHAR
    BNE FNS_NUL
    LDA EWSTK+8,X       ; start type (slot 1 = X+8)
    CMP #EWT_INT
    BNE FNS_NUL
    ; start must be 1..length (hi byte must be 0)
    LDA EWSTK+10,X      ; start hi byte (slot 1 = X+8, so hi = X+10)
    BNE FNS_EMPTY       ; start > 255: out of range
    LDA EWSTK+9,X       ; start lo byte
    BEQ FNS_EMPTY       ; start = 0: out of range (1-based)
    CMP EWSTK+3,X       ; start vs string length
    BEQ FNS_S1
    BCS FNS_EMPTY       ; start > length: empty
FNS_S1:
    STA FN_T            ; FN_T = start position
    ; chars remaining from start = length - start + 1
    LDA EWSTK+3,X       ; string length
    SEC
    SBC FN_T
    CLC
    ADC #1              ; + 1 = chars remaining
    STA FN_L
    LDA FN_N
    CMP #3
    BNE FNS_SET         ; no len argument
    ; len argument is at slot 2 (FN_BX + 16)
    LDA EWSTK+16,X      ; len type (slot 2 = X+16)
    CMP #EWT_INT
    BNE FNS_NUL         ; not INT -> NULL
    LDA EWSTK+18,X      ; len hi byte
    BMI FNS_EMPTY       ; negative len -> empty
    BNE FNS_SET         ; len >= 256: take rest
    LDA EWSTK+17,X      ; len lo byte
    BEQ FNS_EMPTY       ; len = 0: empty
    CMP FN_L
    BCS FNS_SET         ; len >= remaining: take rest
    STA FN_L            ; limit to len
FNS_SET:
    ; advance pointer by start - 1
    LDA EWSTK+1,X       ; pointer lo
    CLC
    ADC FN_T            ; + start
    STA EWSTK+1,X
    BCC FNS_S2
    INC EWSTK+2,X       ; carry into hi byte
FNS_S2:
    LDA EWSTK+1,X
    SEC
    SBC #1              ; net: pointer += start - 1
    STA EWSTK+1,X
    BCS FNS_S3
    DEC EWSTK+2,X       ; borrow into hi byte
FNS_S3:
    LDA FN_L
    STA EWSTK+3,X       ; update length
    JMP FN_DONE
FNS_EMPTY:
    LDA #0
    STA EWSTK+3,X       ; empty string
    JMP FN_DONE
FNS_NUL:
    JMP FN_NULL

; --- ABS(x) ---
; Absolute value of INT or REAL.  NULL for non-numeric or ABS(-32768).
; INT: negate if negative; -32768 ($8000) has no positive INT representation.
; REAL: bit 7 of the exponent byte (slot+1) is the sign.
; Input: X = FN_BX.
FN_DOABS:
    LDA EWSTK,X
    CMP #EWT_REAL
    BEQ FNA_R
    CMP #EWT_INT
    BNE FNS_NUL         ; not numeric -> NULL
    LDA EWSTK+2,X       ; INT hi byte
    BPL FNA_D           ; already non-negative
    CMP #$80            ; hi byte exactly $80?
    BNE FNA_NEG
    LDA EWSTK+1,X
    BEQ FNS_NUL         ; hi=$80, lo=$00: -32768 has no positive INT -> NULL
FNA_NEG:
    SEC
    LDA #0
    SBC EWSTK+1,X       ; negate (two's complement)
    STA EWSTK+1,X
    LDA #0
    SBC EWSTK+2,X
    STA EWSTK+2,X
    JMP FN_DONE
FNA_R:
    LDA EWSTK+1,X       ; REAL byte 0: exponent + sign
    AND #$7F            ; clear sign bit (bit 7)
    STA EWSTK+1,X
FNA_D:
    JMP FN_DONE

; --- ROUND(x [, n]) ---
; Round x to n decimal places (0..4), halves away from zero.  INT passes through.
; REAL: scale up by 10^n, add +/-0.5, truncate the BCD fraction, scale back.
;
; Atari BCD: FR0[0] = exponent byte ($40 = 100^0..1, $41 = 100^1..2, bit 7 = sign).
; e = (FR0[0] & $7F) - $40 = number of whole base-100 pairs; bytes FR0[e+2..5]
; are fractional.  e < 0 means |value| < 1.
;
; Input:  X = FN_BX; FN_N = 1 (no n, rounds to 0 places) or 2 (n at FN_BX+8).
FN_DOROUND:
    LDA EWSTK,X
    CMP #EWT_REAL
    BEQ FNR_R
    CMP #EWT_INT
    BNE FNS_NUL         ; not numeric -> NULL
    JMP FN_DONE         ; INT: already whole
FNR_R:
    LDA #0
    STA FN_L            ; decimal places (0..4)
    LDA FN_N
    CMP #2
    BNE FNR_GO          ; no n: round to 0 places
    ; n is at slot 1 (FN_BX+8)
    LDA EWSTK+8,X       ; n type
    CMP #EWT_INT
    BNE FNS_NUL         ; n not INT -> NULL
    LDA EWSTK+10,X      ; n hi byte
    BMI FNR_GO          ; negative n -> 0 places
    BNE FNR_4           ; n >= 256: cap at 4
    LDA EWSTK+9,X       ; n lo byte
    CMP #5
    BCC FNR_N
FNR_4:
    LDA #4              ; cap at 4 places
FNR_N:
    STA FN_L
FNR_GO:
    LDY #0
FNR_LD:                 ; copy 6 bytes from EWSTK slot to FR0
    LDA EWSTK+1,X
    STA FR0,Y
    INX
    INY
    CPY #6
    BNE FNR_LD
    LDA FR0             ; exponent byte = 0: value is zero
    BEQ FNR_ST          ; nothing to round
    AND #$80
    STA FN_SGN          ; sign bit ($00 or $80)
    LDA FN_L
    BEQ FNR_HALF        ; 0 places: no scale-up needed
    JSR FNR_POW         ; FR1 = 10^n
    LDA #<FMUL
    LDY #>FMUL
    JSR EW_FPCALL       ; FR0 *= 10^n (shift decimals into whole part)
    BCS FNR_NUL
FNR_HALF:
    ; add +0.5 or -0.5 to round away from zero
    LDA FN_SGN          ; $00 positive, $80 negative
    ORA #$3F            ; $3F = exponent for 0.5 (100^-1 in Atari BCD)
    STA FR1             ; $3F (pos) or $BF (neg)
    LDA #$50            ; 0.5 in BCD mantissa
    STA FR1+1
    LDA #0
    STA FR1+2
    STA FR1+3
    STA FR1+4
    STA FR1+5
    LDA #<FADD
    LDY #>FADD
    JSR EW_FPCALL       ; FR0 += +/-0.5 (rounds half away from zero)
    BCS FNR_NUL
    ; truncate: zero the fractional bytes of FR0
    ; e = (FR0[0] & $7F) - $40 = whole base-100 pairs; FR0[e+2..5] are fractional
    LDA FR0
    AND #$7F            ; mask off sign
    SEC
    SBC #$40            ; e = exponent - $40 (negative means |value| < 1)
    BCC FNR_ZERO        ; |value| < 1: zero the whole thing
    CLC
    ADC #2              ; first fractional byte = e+2 (FR0[0]=exp, FR0[1..e+1]=whole)
    TAX
FNR_TR:
    CPX #6
    BCS FNR_SC          ; no fractional bytes
    LDA #0
    STA FR0,X           ; zero fractional byte
    INX
    BNE FNR_TR          ; always taken (X stays in 2..6 range)
FNR_ZERO:
    ; |value| < 1 (or became so after rounding): result is 0
    LDX #5
    LDA #0
FNR_Z:
    STA FR0,X
    DEX
    BPL FNR_Z
    JMP FNR_ST
FNR_SC:
    ; scale back down
    LDA FN_L
    BEQ FNR_ST          ; 0 places: no scale-down needed
    JSR FNR_POW         ; FR1 = 10^n again
    LDA #<FDIV
    LDY #>FDIV
    JSR EW_FPCALL       ; FR0 /= 10^n
    BCS FNR_NUL
FNR_ST:
    ; copy FR0 back to the EWSTK slot
    LDX FN_BX
    LDY #0
FNR_SV:
    LDA FR0,Y
    STA EWSTK+1,X       ; store into slot
    INX
    INY
    CPY #6
    BNE FNR_SV
    JMP FN_DONE
FNR_NUL:
    JMP FN_NULL         ; FP error

; FNR_POW  Load FR1 = 10^FN_L (FN_L must be 1..4) from the FNR_PT table.
;   Each entry: [exponent_byte, mantissa1, mantissa2, mantissa3]; last two
;   FR1 bytes are always 0.  Index = FN_L * 4 - 4 (table base offset -4).
FNR_POW:
    LDA FN_L
    ASL
    ASL                 ; * 4 (4 bytes per table entry)
    TAX
    LDA FNR_PT-4,X      ; -4 because FN_L starts at 1
    STA FR1
    LDA FNR_PT-3,X
    STA FR1+1
    LDA FNR_PT-2,X
    STA FR1+2
    LDA FNR_PT-1,X
    STA FR1+3
    LDA #0
    STA FR1+4
    STA FR1+5
    RTS
; Atari BCD powers of 10: [exponent_byte, mantissa1, mantissa2, mantissa3].
; Exponent $40 = 100^0 (1..99), $41 = 100^1 (100..9999), $42 = 100^2.
; Mantissa BCD pairs: $10 = "10", $01 = "01".
FNR_PT:  dta $40,$10,$00,$00    ; 10
         dta $41,$01,$00,$00    ; 100  (mantissa $01 = "01.00...")
         dta $41,$10,$00,$00    ; 1000
         dta $42,$01,$00,$00    ; 10000

; --- a || b ---
; Concatenate two values as text.  FN_TEXT converts each operand (CHAR copied
; directly; INT uses digit extraction; REAL uses FASC).  Left at FN_BX,
; right at FN_BX+8; both are appended to SPOOL then FN_SRES sets the slot.
FN_DOCAT:
    LDA FN_PTOP
    STA FN_T            ; string starts here in SPOOL
    JSR FN_TEXT         ; append left operand
    LDX FN_BX
    TXA
    CLC
    ADC #8              ; right operand slot
    TAX
    JSR FN_TEXT         ; append right operand
    JMP FN_SRES

; --- RAND() ---
; REAL in [0, 1), fresh on every evaluation (works per-row in SELECT / WHERE).
; Uses POKEY RANDOM ($D20A); nibbles above 9 are discarded and re-read.
; A leading $00 mantissa byte is shifted out (exponent decremented) to normalize.
; A fairly high casualty rate of thrown away random bytes but still faster than BASIC
; Input: X = FN_BX (result slot; no arguments).
FN_DORAND:
    LDA #EWT_REAL
    STA EWSTK,X
    LDA #$3F
    STA EWSTK+1,X       ; exponent = 100^-1 (0.something)
    LDY #5
FNR_LP:
    LDA RANDOM
    STA FN_T
    CMP #$A0
    BCS FNR_LP          ; high nibble above 9: discard
    AND #$0F
    CMP #10
    BCS FNR_LP          ; low nibble above 9: discard
    LDA FN_T
    STA EWSTK+2,X       ; store BCD mantissa byte
    INX
    DEY
    BNE FNR_LP
    LDX FN_BX
    LDY #5              ; normalize: at most 5 shifts
FNR_NRM:
    LDA EWSTK+2,X
    BNE FNR_D           ; leading mantissa byte nonzero: normalized
    LDA EWSTK+3,X       ; shift mantissa left one byte
    STA EWSTK+2,X
    LDA EWSTK+4,X
    STA EWSTK+3,X
    LDA EWSTK+5,X
    STA EWSTK+4,X
    LDA EWSTK+6,X
    STA EWSTK+5,X
    LDA #0
    STA EWSTK+6,X
    DEC EWSTK+1,X       ; exponent - 1
    DEY
    BNE FNR_NRM
    STA EWSTK+1,X       ; all digits zero: exponent = 0
FNR_D:
    JMP FN_DONE

; --- TRIM(mode, c, s) ---
; Slots: mode at FN_BX (INT), c at +8 (CHAR), s at +16 (CHAR).  Like SUBSTR the
; result is a view of s: the pointer moves past leading copies of c's first
; character (mode bit 1) and the length drops past trailing ones (mode bit 2).
; c = '' trims nothing.  Uses $CB/$CC (s) and EI_LO/EI_HI (c) as pointers.
FTR_NUL:
    JMP FN_NULL
FN_DOTRIM:
    LDA EWSTK,X
    CMP #EWT_INT
    BNE FTR_NUL
    LDA EWSTK+8,X
    CMP #EWT_CHAR
    BNE FTR_NUL
    LDA EWSTK+16,X
    CMP #EWT_CHAR
    BNE FTR_NUL
    LDA EWSTK+1,X
    STA FN_D            ; mode: bit 0 = left, bit 1 = right
    LDA EWSTK+17,X
    STA $CB             ; s pointer
    LDA EWSTK+18,X
    STA $CC
    LDA EWSTK+19,X
    STA FN_L            ; s length
    LDA EWSTK+11,X
    BEQ FTR_SET         ; c = '': nothing to trim
    LDA EWSTK+9,X
    STA EI_LO           ; c pointer
    LDA EWSTK+10,X
    STA EI_HI
    LDY #0
    LDA (EI_LO),Y
    STA FN_VL           ; the character to trim
    LSR FN_D            ; bit 0 -> carry
    BCC FTR_R           ; no left trim
FTR_LL:
    LDA FN_L
    BEQ FTR_SET         ; nothing left
    LDA ($CB),Y         ; Y = 0: first character
    CMP FN_VL
    BNE FTR_R
    INC $CB             ; drop it: pointer + 1, length - 1
    BNE FTR_L1
    INC $CC
FTR_L1:
    DEC FN_L
    JMP FTR_LL
FTR_R:
    LSR FN_D            ; (old) bit 1 -> carry
    BCC FTR_SET         ; no right trim
FTR_RL:
    LDY FN_L
    BEQ FTR_SET         ; nothing left
    DEY
    LDA ($CB),Y         ; last character
    CMP FN_VL
    BNE FTR_SET
    STY FN_L            ; drop it
    JMP FTR_RL
FTR_SET:
    LDX FN_BX
    LDA #EWT_CHAR
    STA EWSTK,X
    LDA $CB
    STA EWSTK+1,X
    LDA $CC
    STA EWSTK+2,X
    LDA FN_L
    STA EWSTK+3,X
    JMP FN_DONE
; --- INSTR(s, f [, start]) ---
; Slots: s at FN_BX, f at +8 (both CHAR), start at +16 (INT, only if FN_N = 3).
; Returns the 1-based position of the first f in s at or after start, else 0.
; start < 1 counts as 1.  An empty f is found at start (if start <= LEN(s)+1).
; Scans 0-based positions FN_D = start-1 .. LEN(s)-LEN(f) (FN_VH), moving the
; s pointer ($CB/$CC) along with FN_D; f is at EI_LO/EI_HI, length FN_S.
FIN_NUL:
    JMP FN_NULL
FN_DOINSTR:
    LDA EWSTK,X
    CMP #EWT_CHAR
    BNE FIN_NUL
    LDA EWSTK+8,X
    CMP #EWT_CHAR
    BNE FIN_NUL
    LDA #0
    STA FN_D            ; 0-based start, default 0
    LDA FN_N
    CMP #3
    BNE FIN_GO          ; no start argument
    LDA EWSTK+16,X
    CMP #EWT_INT
    BNE FIN_NUL
    LDA EWSTK+18,X      ; start hi
    BMI FIN_GO          ; negative: from 1
    BNE FIN_ZERO        ; 256 or more: past any string
    LDY EWSTK+17,X      ; start lo
    BEQ FIN_GO          ; 0: from 1
    DEY
    STY FN_D
FIN_GO:
    LDA EWSTK+9,X
    STA EI_LO           ; f pointer
    LDA EWSTK+10,X
    STA EI_HI
    LDA EWSTK+11,X
    STA FN_S            ; f length
    LDA EWSTK+3,X       ; s length
    SEC
    SBC FN_S
    BCC FIN_ZERO        ; f longer than s
    STA FN_VH           ; last 0-based position f can start at
    LDA EWSTK+1,X
    CLC
    ADC FN_D
    STA $CB             ; s pointer + start
    LDA EWSTK+2,X
    ADC #0
    STA $CC
FIN_LP:
    LDA FN_VH
    CMP FN_D
    BCC FIN_ZERO        ; past the last possible position
    LDY #0
FIN_CMP:
    CPY FN_S
    BCS FIN_HIT         ; every byte of f matched (an empty f too)
    LDA ($CB),Y
    CMP (EI_LO),Y
    BNE FIN_NX
    INY
    BNE FIN_CMP
FIN_NX:
    INC $CB
    BNE FIN_N1
    INC $CC
FIN_N1:
    INC FN_D
    BNE FIN_LP          ; (FN_D never passes 255 here)
FIN_ZERO:
    LDA #0
    BEQ FIN_RES         ; always
FIN_HIT:
    LDA FN_D
    CLC
    ADC #1              ; 1-based
FIN_RES:
    LDX FN_BX
    STA EWSTK+1,X
    LDA #0
    STA EWSTK+2,X
    LDA #EWT_INT
    STA EWSTK,X
    JMP FN_DONE

; FN_TEXT  Append the EWSTK slot at byte offset X to SPOOL as text.
;   CHAR: characters copied directly.
;   INT:  signed decimal via repeated subtraction against I2R_PWL/I2R_PWH
;         (10000, 1000, 100, 10 in ENGREAL.ASM); leading zeros suppressed.
;   REAL: FASC via EW_FPCALL (saves/restores $E4, $E8-$ED); INBUFF points one
;         byte before LBUFF for a negative number (to include '-').
;   Preserves nothing.
FN_TEXT:
    LDA EWSTK,X
    CMP #EWT_CHAR
    BEQ FNT_CHR
    CMP #EWT_REAL
    BNE FNTB1
    JMP FNT_REAL
FNTB1:
    ; --- INT to decimal ---
    LDA EWSTK+1,X       ; lo byte
    STA FN_VL
    LDA EWSTK+2,X       ; hi byte
    STA FN_VH
    BPL FNT_POS         ; non-negative: no minus
    LDA #'-'
    JSR FN_PUT
    SEC
    LDA #0
    SBC FN_VL
    STA FN_VL
    LDA #0
    SBC FN_VH
    STA FN_VH           ; -32768 negates to 32768, which fits unsigned 16-bit
FNT_POS:
    LDA #0
    STA FN_LZ           ; no nonzero digit yet
    LDY #0              ; I2R_PWL/I2R_PWH[0..3]: 10000, 1000, 100, 10
FNT_DIG:
    LDA #0
    STA FN_D            ; digit for this place
FNT_SUB:
    ; count how many times I2R_PWL/I2R_PWH[Y] fits in FN_VH:FN_VL
    SEC
    LDA FN_VL
    SBC I2R_PWL,Y
    TAX
    LDA FN_VH
    SBC I2R_PWH,Y
    BCC FNT_DN          ; borrow: digit found
    STA FN_VH           ; accepted: update running value
    STX FN_VL
    INC FN_D
    JMP FNT_SUB
FNT_DN:
    LDA FN_D
    ORA FN_LZ           ; nonzero if already emitting
    BEQ FNT_SKIP        ; suppress leading zero
    LDA FN_D
    ORA #'0'            ; digit to ASCII
    JSR FN_PUT
    STA FN_LZ           ; past leading zeros
FNT_SKIP:
    INY
    CPY #4
    BNE FNT_DIG         ; 4 entries: 10000, 1000, 100, 10
    LDA FN_VL           ; units digit (always emit)
    ORA #'0'
    JMP FN_PUT
FNT_CHR:
    ; --- CHAR: copy characters directly ---
    LDA EWSTK+1,X       ; string pointer lo
    STA $CB
    LDA EWSTK+2,X       ; string pointer hi
    STA $CC
    LDA EWSTK+3,X       ; string length
    STA FN_L
    LDY #0
FNT_CL:
    CPY FN_L
    BCS FNT_CD
    LDA ($CB),Y
    JSR FN_PUT
    INY
    BNE FNT_CL
FNT_CD:
    RTS
FNT_REAL:
    ; --- REAL: convert to text with FASC ---
    LDY #0
FNT_RL:
    LDA EWSTK+1,X       ; copy 6 bytes into FR0
    STA FR0,Y
    INX
    INY
    CPY #6
    BNE FNT_RL
    LDA #<FASC
    LDY #>FASC
    JSR EW_FPCALL       ; EW_FPCALL saves/restores $E4, $E8-$ED
    ; FASC sets INBUFF one byte before LBUFF for a negative number (includes '-')
    LDA INBUFF          ; actual start of the FASC string (lo)
    STA FASCP           ; FASCP ($BA/$BB): safe copy outside FP ZP
    LDA INBUFF+1
    STA FASCP+1
    LDY #0
FNT_RC:
    LDA (FASCP),Y       ; FASC marks the last character with bit 7 set
    BMI FNT_RLAST       ; last character
    JSR FN_PUT
    INY
    BNE FNT_RC
FNT_RLAST:
    AND #$7F            ; strip FASC end-of-string marker
    JMP FN_PUT

; --- dispatch and name tables ---
; FN_JL/FN_JH: evaluator addresses indexed by function id (FN_COAL=0..FN_CATID=13).
FN_JL:   dta <FN_DOCOAL,<FN_DOLEN,<FN_DOUP,<FN_DOLOW,<FN_DOSUBS
         dta <FN_DOABS,<FN_DOROUND,<FN_DOCHR,<FN_DOASC,<FN_DORAND
         dta <FN_DOIF,<FN_DOTRIM,<FN_DOINSTR,<FN_DOCAT
FN_JH:   dta >FN_DOCOAL,>FN_DOLEN,>FN_DOUP,>FN_DOLOW,>FN_DOSUBS
         dta >FN_DOABS,>FN_DOROUND,>FN_DOCHR,>FN_DOASC,>FN_DORAND
         dta >FN_DOIF,>FN_DOTRIM,>FN_DOINSTR,>FN_DOCAT

; FN_MINA/FN_MAXA: argument count limits, indexed by function id 0..13.
;        COAL LEN UP LOW SUBS ABS ROUND CHR ASC RAND IF TRIM INSTR CAT
FN_MINA: dta 1,  1,  1, 1,  2,   1,  1,    1,  1,  0,   3, 3,   2,    2
FN_MAXA: dta 8,  1,  1, 1,  3,   1,  2,    1,  1,  0,   3, 3,   3,    2

; FN_NL/FN_NH: name string pointers, indexed by function id (FN_NNAMES names;
; || has none).  IF reuses DRW_IF (PARSE.ASM, the IF of DROP TABLE IF EXISTS).
FN_NNAMES = 13
FN_NL:   dta <FNN_COAL,<FNN_LEN,<FNN_UP,<FNN_LOW,<FNN_SUBS
         dta <FNN_ABS,<FNN_ROUND,<FNN_CHR,<FNN_ASC,<FNN_RAND
         dta <DRW_IF,<FNN_TRIM,<FNN_INSTR
FN_NH:   dta >FNN_COAL,>FNN_LEN,>FNN_UP,>FNN_LOW,>FNN_SUBS
         dta >FNN_ABS,>FNN_ROUND,>FNN_CHR,>FNN_ASC,>FNN_RAND
         dta >DRW_IF,>FNN_TRIM,>FNN_INSTR
FNN_COAL:  dta c'COALESCE',0
FNN_LEN:   dta c'LEN',0
FNN_UP:    dta c'UPPER',0
FNN_LOW:   dta c'LOWER',0
FNN_SUBS:  dta c'SUBSTR',0
FNN_ABS:   dta c'ABS',0
FNN_ROUND: dta c'ROUND',0
FNN_CHR:   dta c'CHR',0
FNN_ASC:   dta c'ASC',0
FNN_RAND:  dta c'RAND',0
FNN_TRIM:  dta c'TRIM',0
FNN_INSTR: dta c'INSTR',0

; FN_* scratch variables are zero-page equates in ENGINE.ASM.
