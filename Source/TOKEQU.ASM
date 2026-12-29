; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; TOKEQU.ASM - shared equates for the SQL tokenizer core (TOKCORE.ASM).
; Included by ANTIQSQL.ASM.
; =============================================================================

; --- zero page ---
; $CB-$D1: safe from OS/CIO trashing; TOKRUN never calls CIO or the FP ROM.
; $D4-$E1: overlap the FP ROM work area but safe during TOKRUN (no FP calls).
; In AntiqSQL the engine reuses $CB-$D1 for other ZP purposes after TOKRUN returns.
SRC    = $CB           ; /$CC  address of the text (INBUF)
OUT    = $CD           ; /$CE  address of the token buffer (TOKBUF)
IDX    = $CF           ; scan position in the text (0-based)
SLEN   = $D0           ; text length
OPOS   = $D1           ; write offset in the token buffer (multiple of 4)
RETLO  = $D4           ; TOKRUN result lo; overlaps FR0 ($D4) -- safe, engine reads
RETHI  = $D5           ;   it before any FP call; $FF = error flag
KP     = $D6           ; /$D7  current keyword in the keyword list during a lookup
WP     = $D8           ; /$D9  address of the current word in the text
COUNT  = $DA           ; tokens emitted
TSUB   = $DB           ; record being built: sub
TSTART = $DC           ;   start (0-based here, written 1-based)
TLEN   = $DD           ;   length
KWID   = $DE           ; keyword id while searching the keyword list
QCH    = $DF           ; quote char that opened the current string
KWBASE = $E0           ; /$E1  address of the keyword list (KWTAB)

; --- token types (TYPE byte of a 4-byte token record) ---
; T_END = 0: uninitialized output buffer reads as terminated.
; T_ERR = $FF: distinguishes error from all valid types; RETHI is set
; to T_ERR on tokenizer failure.
T_END  = 0
T_KW   = 1
T_ID   = 2
T_NUM  = 3
T_STR  = 4
T_SYM  = 5
T_ERR  = $FF

; --- two-char operator codes (SUB of a SYMBOL token) ---
; Single-char symbols use the character itself as SUB (e.g. '+' = $2B).
; Two-char ops (<= >= <> !=) use these small codes (1-3) instead, so the
; parser can test for a two-char op with a simple CMP against 1, 2, or 3.
OP_LE  = 1
OP_GE  = 2
OP_NE  = 3

; --- error codes ---
E_CHAR = 1              ; unrecognized character in input
E_STR  = 2              ; unterminated string literal
E_FULL = 3              ; token buffer full (> MAXOUT tokens)

MAXOUT = 248           ; 62 tokens at 4 bytes each; 8 bytes remain for
                       ;   the mandatory END or ERROR record
