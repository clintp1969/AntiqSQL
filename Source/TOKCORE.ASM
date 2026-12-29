; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; TOKCORE.ASM - the SQL tokenizer, included by ANTIQSQL.ASM.
;
; Caller sets SRC (text address), SLEN (length 0-255), OUT (256-byte token
; buffer, TOKBUF) and KWBASE (keyword list, KWTAB), then JSRs TOKRUN.
; TOKRUN returns with the result in RETLO/RETHI: token count, or $FF00+error.
;
; Keyword list (KWTAB in ANTIQSQL.ASM): UPPERCASE words, each followed by one
; space, the whole list ended by "."  e.g. "SELECT FROM WHERE ."  A keyword's
; id (K_ constants in PARSE.ASM) is its 1-based position in this list.
;
; Output: 4-byte records, ended by a TYPE 0 (END) or TYPE 255 (ERROR) record:
;   +0 TYPE   0 END, 1 KEYWORD, 2 IDENT, 3 NUMBER, 4 STRING, 5 SYMBOL, 255 ERROR
;   +1 SUB    KEYWORD: keyword id (position in the list, 1-based)
;             SYMBOL:  the ATASCII char, or 1 '<=', 2 '>=', 3 '<>' / '!='
;             ERROR:   error code (1 bad char, 2 unterminated string,
;                      3 too many tokens - max 62)
;             others:  0
;   +2 START  1-based position in the text (STRING: first char inside quotes)
;   +3 LEN    length in the text (STRING: excludes the quotes)
; So a token's text is INBUF[START-1 .. START+LEN-2].
;
; Words are letters/digits/_ starting with a letter or _; matched
; case-insensitively against the keyword list, otherwise IDENT.  Numbers are
; digits and '.', with a leading '-' when it can't be subtraction (see
; SYMBOL).  Strings use '...' or "..." (no escapes).  Spaces separate tokens.
; =============================================================================

; =============================================================================
; TOKRUN  Tokenize one SQL line into 4-byte token records in OUT (TOKBUF).
; Called by the main prompt loop (ANTIQSQL.ASM) and DOLOAD (META.ASM).
;
; Set before calling:
;   SRC ($CB/$CC)    pointer to input text
;   SLEN ($D0)       length (0-255); bytes past SLEN are not read
;   OUT ($CD/$CE)    pointer to the token buffer (at least 252 bytes, zeroed)
;   KWBASE ($E0/$E1) pointer to the keyword list (KWTAB)
;
; Returns in RETHI ($D5) / RETLO ($D4):
;   RETHI = 0, RETLO = token count  on success
;   RETHI = T_ERR ($FF), RETLO = error code  on error; the last OUT record
;   is then T_ERR with START = error position, SUB = error code.
;
; ZP $D4-$E1 is clobbered (IDX, OPOS, COUNT, TSUB, TSTART, TLEN, KWID, QCH,
; KP, WP) — these overlap the FP ROM ZP and are only valid inside TOKRUN.
; Does not call CIO or any FP ROM routine.
; =============================================================================
TOKRUN:
    LDA #0
    STA IDX             ; start scanning at position 0
    STA OPOS            ; output buffer starts empty
    STA COUNT           ; no tokens emitted yet

; -----------------------------------------------------------------------------
; Main loop: skip spaces, then dispatch on the first character of the next token.
; TSTART is recorded before consuming any character, so every record has the
; right source position.  The character is uppercased for classification tests
; only; the original text is not modified (tokens reference SRC via START/LEN).
; -----------------------------------------------------------------------------
NEXT:
    LDY IDX
    STY TSTART          ; remember start position before consuming the char
    CPY SLEN
    BCS DONE            ; IDX >= SLEN: end of input
    LDA (SRC),Y
    CMP #' '
    BEQ SKIP
    JSR UPC             ; uppercase for classification tests
    JSR ISALPHA
    BCS WORD            ; letter or '_': keyword or identifier
    JSR ISDIGIT
    BCS NUMBER          ; digit: start of a number
    CMP #$27            ; $27 = single-quote 
    BEQ STRING
    CMP #$22            ; $22 = double-quote 
    BEQ STRING
    JMP SYMBOL          ; anything else: punctuation / operator
SKIP:
    INC IDX
    BNE NEXT

; End of input: write the END record and return the token count.
DONE:
    LDA #0
    STA TSUB
    STA TLEN
    STA RETHI           ; 0 = success
    JSR PUT4            ; A = 0 = T_END; writes the terminator record
    LDA COUNT
    STA RETLO           ; return value = number of tokens (excluding END)
    RTS

; -----------------------------------------------------------------------------
; WORD: keyword or identifier.
; IDX enters on the first character (letter or _); TSTART already holds it.
; The loop steps IDX first, then checks the next character.
; KWFIND matches the word case-insensitively against KWBASE; a match emits
; T_KW (SUB = keyword id), otherwise T_ID (SUB = 0).
; -----------------------------------------------------------------------------
WORD:
    INC IDX             ; advance past this char; check the one after it
    LDY IDX
    CPY SLEN
    BCS WEND            ; hit end of input: word is done
    LDA (SRC),Y
    JSR UPC             ; uppercase for ISALNUM test
    JSR ISALNUM
    BCS WORD
WEND:
    JSR SETLEN          ; TLEN = IDX - TSTART
    JSR KWFIND          ; A = keyword id (1-based) or 0 if no match
    STA TSUB
    BEQ ISID            ; Z=1 -> not a keyword
    LDA #T_KW
    BNE EMITN
ISID:
    LDA #T_ID

; EMITN  Shared emit path: A = token type, TSUB/TSTART/TLEN already set.
EMITN:
    JSR EMIT
    JMP NEXT

; -----------------------------------------------------------------------------
; NUMBER: scan one or more digits and optional '.' into a T_NUM token.
; For a negative literal, SYMBOL jumps here while still pointing at '-',
; so the '-' is included in the token text.
; TSUB = 0: integer vs. real is not distinguished here; the parser infers it
; from the token text.
; -----------------------------------------------------------------------------
NUMBER:
    INC IDX             ; advance past the current digit (or '-')
    LDY IDX
    CPY SLEN
    BCS NEND            ; reached end of input
    LDA (SRC),Y
    CMP #'.'
    BEQ NUMBER          ; '.' is part of a real literal, e.g. 3.14
    JSR ISDIGIT
    BCS NUMBER          ; another digit: keep going
NEND:
    JSR SETLEN
    LDA #0
    STA TSUB            ; T_NUM has no sub-type
    LDA #T_NUM
    BNE EMITN

; -----------------------------------------------------------------------------
; STRING: '...' or "...".  START/LEN in the record cover the text INSIDE
; the quotes; the quote characters are not included.  No escape sequences.
; QCH is set to the opening-quote char; TSTART is moved to the first char
; inside the quotes so START/LEN exclude the delimiters.
; -----------------------------------------------------------------------------
STRING:
    STA QCH             ; remember which quote char opened the string
    INC IDX             ; step past the opening quote
    LDA IDX
    STA TSTART          ; token "starts" at the first char inside the quotes
SLOOP:
    LDY IDX
    CPY SLEN
    BCS SERR            ; hit end of input before the closing quote
    LDA (SRC),Y
    CMP QCH             ; found the matching closing quote?
    BEQ SEND
    INC IDX
    BNE SLOOP
SEND:
    JSR SETLEN          ; TLEN = IDX - TSTART (excludes the closing quote char)
    INC IDX             ; step past the closing quote
    LDA #0
    STA TSUB
    LDA #T_STR
    BNE EMITN
SERR:
    DEC TSTART          ; error position: the opening quote, not the first char inside
    LDA #E_STR          ; error 2: unterminated string
    JMP ERROR

; -----------------------------------------------------------------------------
; SYMBOL: single-character punctuation and operators, plus the two-char ops
; <= >= <> !=.  On entry A holds the (uppercased) current character.
; A '-' followed by a digit is treated as a negative number literal unless the
; previous token is a value (ID, NUM, STR) or ')'; in that context it is a
; binary subtraction operator.
; SUB holds the character itself for single-char ops, or OP_LE/OP_GE/OP_NE
; for two-char ops.  An unrecognised character emits error E_CHAR.
; -----------------------------------------------------------------------------
SYMBOL:
    ; Negative number literal: '-' followed by a digit is part of the number,
    ; unless the previous token is a value (name/number/string) or ')',
    ; in which case it is subtraction: a-1 stays a - 1, but a = -1 gives -1.
    CMP #'-'
    BNE SYM0
    JSR PEEK2           ; look at the char one ahead of '-'
    CMP #'-'
    BNE SYM1
    JMP DONE            ; '--': a comment to the end of the input
SYM1:
    JSR ISDIGIT
    BCC SYMMIN          ; next char is not a digit: treat '-' as binary minus
    LDA OPOS
    BEQ SYNEG           ; OPOS=0 means no previous token: '-' is unary
    ; Check the previous token's type: value tokens (ID/NUM/STR) or ')' mean binary
    SEC
    SBC #4              ; OPOS-4 = offset of the previous token record
    TAY
    LDA (OUT),Y         ; TYPE byte of the previous record
    CMP #T_ID
    BEQ SYMMIN          ; after a name: binary (e.g. x-1)
    CMP #T_NUM
    BEQ SYMMIN          ; after a number: binary (e.g. 2-1)
    CMP #T_STR
    BEQ SYMMIN          ; after a string: binary (e.g. 's'-1 is unusual but consistent)
    CMP #T_SYM
    BNE SYNEG           ; not any value-like type or T_SYM: unary
    INY                 ; SUB byte of the previous T_SYM record
    LDA (OUT),Y
    CMP #')'
    BEQ SYMMIN          ; ')' closes an expression value: '-' that follows is binary
SYNEG:
    JMP NUMBER          ; '-' is unary: NUMBER will include the '-' in the token text
SYMMIN:
    LDA #'-'
SYM0:
    LDX #SYMN-1
SYLP:
    CMP SYMS,X          ; scan SYMS table backwards for a match
    BEQ SYFND
    DEX
    BPL SYLP
    CMP #'!'            ; '!' is only valid as part of '!='
    BNE BADCH
    JSR PEEK2
    CMP #'='
    BNE BADCH
    LDA #OP_NE
    BNE OP2
BADCH:
    LDA #E_CHAR         ; error 1: unrecognised character
    JMP ERROR

SYFND:
    STA TSUB            ; default: SUB = the char itself (single-char operator)
    CMP #'<'
    BEQ LT
    CMP #'>'
    BNE OP1             ; not '<' or '>': single-char op, skip lookahead
    JSR PEEK2           ; '>' : check for '>='
    CMP #'='
    BNE OP1             ; just '>', no second char
    LDA #OP_GE
    BNE OP2
LT:
    JSR PEEK2           ; '<' : check for '<=' or '<>'
    LDX #OP_LE
    CMP #'='
    BEQ LT2
    LDX #OP_NE
    CMP #'>'
    BNE OP1             ; just '<', no second char
LT2:
    TXA
OP2:
    STA TSUB            ; overwrite the char with the two-char op code
    INC IDX             ; consume the second character of the two-char operator
OP1:
    INC IDX             ; consume the (first/only) character
    JSR SETLEN
    LDA #T_SYM
    JMP EMITN

; -----------------------------------------------------------------------------
; Helpers
; -----------------------------------------------------------------------------

; SETLEN  Set TLEN = IDX - TSTART (the length of the token just scanned).
; Called after a scan loop has left IDX one past the last char of the token.
SETLEN:
    LDA IDX
    SEC
    SBC TSTART          ; IDX - TSTART = token length
    STA TLEN
    RTS

; PEEK2  Return the char at IDX+1 (one past the current position), or 0 at end.
; Used to look ahead for two-char operators (<=, >=, <>, !=) and to check
; whether '-' precedes a digit.  Preserves X.
PEEK2:
    LDY IDX
    INY
    CPY SLEN
    BCS PK0
    LDA (SRC),Y
    RTS
PK0:
    LDA #0
    RTS

; -----------------------------------------------------------------------------
; KWFIND  Compare the word SRC[TSTART..TSTART+TLEN-1] against every entry in
; the KWBASE keyword list (case-insensitive sequential scan).
; WP points to the word in SRC; KP walks through KWBASE.
; Returns A = keyword id (1-based, Z clear), or A = 0 (Z set) if not found.
; The keyword list is "KW1 KW2 ... KWn." where entries are UPPERCASE and
; each is followed by exactly one space; a bare '.' terminates the whole list.
; -----------------------------------------------------------------------------
KWFIND:
    LDA KWBASE
    STA KP
    LDA KWBASE+1
    STA KP+1            ; KP = start of keyword list
    LDA SRC
    CLC
    ADC TSTART
    STA WP
    LDA SRC+1
    ADC #0
    STA WP+1            ; WP = SRC + TSTART: pointer to the word being matched
    LDA #1
    STA KWID            ; keyword ids are 1-based
KWNEXT:
    LDY #0
    LDA (KP),Y
    CMP #'.'            ; '.' terminates the keyword list
    BEQ KWNONE
KWCMP:
    CPY TLEN
    BEQ KWEND           ; matched all TLEN chars; check the keyword terminator
    LDA (WP),Y
    JSR UPC             ; uppercase the word's char for comparison
    CMP (KP),Y          ; compare against the keyword char (already uppercase)
    BNE KWSKIP          ; mismatch: skip to the next keyword
    INY
    BNE KWCMP
KWEND:
    LDA (KP),Y          ; the keyword entry must end here too (space terminator)
    CMP #' '
    BEQ KWFOUND         ; exact match
KWSKIP:
    LDY #0              ; advance KP past the next space to the next keyword
KWS1:
    LDA (KP),Y
    INY
    CMP #' '
    BNE KWS1
    TYA                 ; Y = bytes to advance (past the space we just found)
    CLC
    ADC KP
    STA KP
    BCC KWS2
    INC KP+1
KWS2:
    INC KWID            ; next keyword's id
    BNE KWNEXT
KWFOUND:
    LDA KWID            ; return the 1-based id of the matched keyword
    RTS
KWNONE:
    LDA #0              ; not found: return 0 with Z set
    RTS

; -----------------------------------------------------------------------------
; EMIT  Append a token record (A = type); increment COUNT.
; Buffer-full check: if OPOS >= MAXOUT, there is no room.  EMIT peels its
; own return address off the stack (PLA PLA), so the subsequent JMP ERROR
; → PUT4 → RTS delivers control directly to TOKRUN's caller without returning
; through EMITN or any scan routine.  On success falls through to PUT4.
; -----------------------------------------------------------------------------
EMIT:
    LDX OPOS
    CPX #MAXOUT
    BCC EMOK
    PLA                 ; } peel EMIT's return address so PUT4's RTS
    PLA                 ; } returns to TOKRUN's caller
    LDA #E_FULL         ; error 3: too many tokens
    JMP ERROR
EMOK:
    INC COUNT           ; one more valid token
; -----------------------------------------------------------------------------
; PUT4  Write [type, TSUB, TSTART+1, TLEN] at OUT+OPOS; advance OPOS by 4.
; TSTART+1: token positions are stored 1-based (the START field in every record).
; -----------------------------------------------------------------------------
PUT4:
    LDY OPOS
    STA (OUT),Y
    INY
    LDA TSUB
    STA (OUT),Y
    INY
    LDX TSTART
    INX                 ; START is stored 1-based
    TXA
    STA (OUT),Y
    INY
    LDA TLEN
    STA (OUT),Y
    INY
    STY OPOS
    RTS

; -----------------------------------------------------------------------------
; ERROR  Write an error record and return error code to TOKRUN's caller.
; Input: A = error code (E_CHAR/E_STR/E_FULL), TSTART = error position (0-based).
; RETHI = T_ERR ($FF), RETLO = error code.  PUT4's RTS returns to TOKRUN's
; caller: the EMIT overflow path peeled its own return address (PLA PLA);
; callers that JMP ERROR directly (SERR, BADCH) are reached by JMP from NEXT,
; so TOKRUN's caller address is already the top of the return stack.
; -----------------------------------------------------------------------------
ERROR:
    STA TSUB
    STA RETLO
    LDA #0
    STA TLEN
    LDA #T_ERR
    STA RETHI
    JMP PUT4            ; PUT4 RTS returns to the caller of TOKRUN

; UPC  Uppercase a-z -> A-Z; other characters unchanged.
UPC:
    CMP #'a'
    BCC UPX             ; below 'a': not a lowercase letter
    CMP #'z'+1
    BCS UPX             ; above 'z': not a lowercase letter
    AND #$DF            ; lowercase -> uppercase
UPX:
    RTS

; ISALNUM  Carry set if A is a letter (A-Z), digit (0-9), or underscore.
; A must already be uppercased (call UPC first if the source may be lowercase).
; Falls through to ISALPHA if not a digit; ISALPHA then checks A-Z or _.
ISALNUM:
    JSR ISDIGIT
    BCS ISX             ; digit: return C set
; ISALPHA  Carry set if A is A-Z or _.  A must be uppercased.
ISALPHA:
    CMP #'_'
    BEQ ISY             ; underscore is a valid identifier char
    CMP #'A'
    BCC ISN             ; below 'A': not a letter
    CMP #'Z'+1
    BCS ISN             ; above 'Z': not a letter
ISY:
    SEC
ISX:
    RTS
ISN:
    CLC
    RTS

; ISDIGIT  Carry set if A is '0'-'9'.
ISDIGIT:
    CMP #'0'
    BCC ISN             ; below '0': not a digit
    CMP #'9'+1
    BCS ISN             ; above '9': not a digit
    SEC
    RTS

; SYMS  Valid single-character symbols.  SYLP scans this table backwards.
; A SYMBOL token's SUB is the char itself for entries here.
; '|' is here for '||' (concatenation); the parser pairs two '|' tokens.
SYMS:
    dta c'=<>+-*/,();.'
    dta c'|'            ; '||' concatenation (ENGFUNC.ASM FN_CAT)
SYMN = * - SYMS         ; count of valid single-char symbols
