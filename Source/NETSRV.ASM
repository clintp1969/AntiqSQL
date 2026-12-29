; Copyright 2026 Clinton Pierce
; Licensed under the Apache Non-AI License 2.0
; =============================================================================
; NETSRV.ASM - .NET: take SQL commands over a FujiNet N: device.
;
; .NET (prompt or script) checks that an N: handler is loaded (HATABS), opens
; IOCB #7 as a TCP listener on port 6502 and turns network mode on (NT_ON).
; PROMPT then calls NT_LINE instead of reading the keyboard:
;   no client yet:  listen (XIO 65 accept, retried; ESC stops network mode)
;   client:         send "SQL>" (the ready marker, also after every command),
;                   read one line (CR ignored, LF or $9B ends it), echo it on
;                   the screen, and hand it to the normal prompt code.
; While a client is connected every output line goes to it (OF_DFLT sets the
; OUTFILE redirect to IOCB #7: CR LF line ends, SELECTs always CSV, no
; inverse video).  ".NET" from the client (or .QUIT) ends network mode and
; returns to the local SQL> prompt; a client that disconnects is dropped
; (XIO 99) and the listener waits for the next one.
;
; Protocol for a client: connect, read lines until one is "SQL>", then send
; one statement per line and read the reply up to the next "SQL>" line.
;
; Handler notes (FujiNet NDEV; nettest.bas is the BASIC reference):
;   XIO 65  accept: errors while no client is waiting, so it is retried
;   XIO 15  flush:  output is otherwise only sent at $9B or 127 bytes; our
;                   lines end CR LF, so NT_LINE flushes after each reply
;   XIO 99  close the client socket; the listener stays open
; Reading does NOT go through the handler: its GET waits for an interrupt and
; never returns if the client goes away, and its STATUS is cached until an
; interrupt.  NT_GETB talks to the
; FujiNet directly over SIO instead, like the handler does internally:
; 'S' status (fresh every time: DVSTAT = bytes waiting, DVSTAT+2 = connected)
; and 'R' read (only what is waiting, so it never blocks).  While idle it
; polls and checks ESC, so ESC works with a client connected too.  Writes
; and the XIOs still go through the handler on IOCB #7.
; =============================================================================

HATABS = $031A          ; OS device handler table: 3-byte entries [letter][vector]
SOUNDR = $41            ; OS: SIO beep volume (0 = quiet); default 3
RTCLK2 = $14            ; OS: real-time clock, low byte (+1 every 1/60 s)
CIOB7  = $70            ; IOCB #7 offset for CIOV
DVSTAT = $02EA          ; OS: 4 status bytes (FujiNet: waiting lo/hi, connected, error)
DCB    = $0300          ; OS SIO device control block (12 bytes)
SIOV   = $E459          ; OS SIO entry
NT_RX  = $0480          ; 128-byte receive buffer (OS user area $0480-$057D)

; --- .NET command (from DLM_ISDEV, ENGSCR.ASM: prompt, script or client) ---
NT_CMD:
    LDA NT_ON
    BEQ NT_START
    JSR NT_OFF          ; .NET again (from the client): back to local mode
    JMP DLM_CONT
NT_START:
    LDX #0              ; is an N: handler loaded?
NTS_H:
    LDA HATABS,X
    CMP #'N'
    BEQ NTS_OK
    INX
    INX
    INX
    CPX #36                      ; 12 entries × 3 bytes = end of table
    BCC NTS_H
    LDA #<NT_MNOH
    LDY #>NT_MNOH
    JSR OUTSF
    JMP DLM_CONT
NTS_OK:
    JSR NT_OPEN
    BPL NTS_ON
    LDA ICSTA+CIOB7     ; CIO_SCAN only looks at #1-#6
    STA CIO_ST
    JSR NT_CL7
    LDX #0              ; "CIO ERROR nnn"
    JSR ENG_EMSG
    JMP DLM_CONT
NTS_ON:
    LDA #0
    STA SOUNDR          ; no SIO beeps while serving
    LDA #1
    STA NT_ON           ; PROMPT now takes its lines from NT_LINE
    JMP DLM_CONT        ; a script carries on; the prompt starts listening

; NT_LINE  From PROMPT in network mode: return one command line in INBUF/SLEN.
NT_LINE:
    LDA NT_CON
    BNE NTL_RDY
    JSR NT_ACC          ; wait for a client (ESC: leaves network mode)
NTL_RDY:
    LDA #<PRMSG         ; "SQL>" = ready for the next command
    LDY #>PRMSG
    JSR OUTSF           ; to the client (OF_FLUSH on IOCB #7, CR LF)
    LDA #15
    JSR NT_XIO          ; XIO 15: send it now
    LDA #0
    STA NT_N
NTL_GET:
    JSR NT_GETB         ; next byte from the client (polls; ESC leaves)
    BCS NT_DROP         ; the client has gone
    CMP #$0D
    BEQ NTL_GET         ; CR: ignore (CR LF line ends)
    CMP #$0A
    BEQ NTL_END                  ; LF: end of line
    CMP #$9B
    BEQ NTL_END                  ; Atari EOL: end of line
    LDX NT_N
    CPX #254
    BCS NTL_GET         ; line too long: drop the rest
    STA INBUF,X
    INC NT_N
    BNE NTL_GET
NTL_END:
    LDX NT_N
    LDA #EOL            ; echo the command on the Atari screen
    STA INBUF,X
    INX
    STX ICBLL
    LDX #0
    STX ICBLH
    LDA #<INBUF
    STA ICBAL
    LDA #>INBUF
    STA ICBAH
    LDA #C_PUTCH
    STA ICCOM
    JSR CIOV
    LDA NT_N            ; set SLEN after the CIO call ($D0 is not safe across CIOV)
    STA SLEN
    RTS

; NT_DROP  The client went away: close its socket and listen again.
NT_DROP:
    JSR NT_DROPC
    JMP NT_LINE

; NT_BYE  .BYE from the client: say BYE, close this client, keep listening
; (network mode stays on).  Without a client it does nothing.
NT_BYE:
    LDA NT_CON
    BEQ NTB_X
    LDA #<NT_WBYE
    LDY #>NT_WBYE
    JSR OUTSF           ; "BYE" to the client
    LDA #15
    JSR NT_XIO          ; send it now
    JSR NT_DROPC
NTB_X:
    JMP DLM_CONT        ; back to PROMPT: listens for the next client

; NT_DROPC  Drop the client: close IOCB #7 (client and listener) and open a
; fresh listener, output back to the screen, "DISCONNECTED" there.
; Closing the whole channel, not just the client (XIO 99), throws away output
; the client never read; with XIO 99 the next client receives it.  If the
; listener can't be reopened: network mode off, back to the local prompt.
NT_DROPC:
    JSR NT_CL7
    LDA #0
    STA NT_CON
    STA OLEN                     ; discard any partial line before redirecting output
    JSR OF_DFLT
    LDA #<NT_MBYE
    LDY #>NT_MBYE
    JSR OUTSF
    JSR NT_OPEN
    BMI NT_QUIT
    RTS

; NT_ACC  Listen until a client connects.  ESC returns to local mode.
NT_ACC:
    LDA #<NT_MLIS
    LDY #>NT_MLIS
    JSR OUTSF
NTA_LP:
    JSR NT_ESC
    LDA #65
    JSR NT_XIO          ; XIO 65: accept; error while nobody is waiting
    BMI NTA_LP
    LDA #0
    STA NT_RP           ; empty receive buffer for the new client
    STA NT_RC
    LDA RTCLK2          ; let the connection settle
    CLC
    ADC #20             ; ~1/3 s (20 × 1/60 s)
NTA_W:
    CMP RTCLK2
    BNE NTA_W
    LDA #<NT_MCON
    LDY #>NT_MCON
    JSR OUTSF           ; "CONNECTED" on the screen
    LDA #1
    STA NT_CON
    JMP OF_DFLT         ; from now on output goes to the client

; NT_ESC  If ESC was pressed: leave network mode and go to the local prompt
; (resets the stack; no return).  Otherwise returns.
NT_ESC:
    LDA CH
    AND #$3F
    CMP #K_ESC
    BNE NTE_RTS
    LDA #$FF
    STA CH
NT_QUIT:
    JSR NT_OFF
    LDX #$FF
    TXS                 ; drop PROMPT's JSR NT_LINE and everything above it
    JMP PROMPT
NTE_RTS:
    RTS

; NT_GETB  Next byte from the client in A, C=0; C=1 = the client has gone.
; Bytes come from NT_RX; when it is empty, poll the FujiNet directly (SIO 'S')
; until something is waiting, checking ESC each time, then read up to 128
; bytes of it (SIO 'R').  Nothing waiting and DVSTAT+2 = 0 = disconnected.
NT_GETB:
    LDX NT_RP
    CPX NT_RC
    BCC NTG_HAVE
    JSR NT_ESC
    LDA #'S'                     ; 'S' = status command
    LDY #<DVSTAT
    LDX #>DVSTAT
    JSR NT_SIO4         ; 4 status bytes into DVSTAT
    BMI NTG_GONE        ; SIO error: treat as gone
    LDA DVSTAT+1        ; bytes waiting (hi)
    BNE NTG_128
    LDA DVSTAT          ; bytes waiting (lo)
    BNE NTG_CAP
    LDA DVSTAT+2        ; nothing waiting: still connected?
    BNE NT_GETB         ; yes: keep polling
NTG_GONE:
    SEC
    RTS
NTG_CAP:
    CMP #129
    BCC NTG_RD                   ; <= 128: read all waiting
NTG_128:
    LDA #128                     ; cap at NT_RX buffer size
NTG_RD:
    STA NT_RC           ; read that many bytes into NT_RX
    PHA
    LDA #'R'                     ; 'R' = read command
    LDY #<NT_RX
    LDX #>NT_RX
    STA DCB+2                    ; DCOMND
    STY DCB+4                    ; DBUFLO
    STX DCB+5                    ; DBUFHI
    PLA
    JSR NT_SIOGO
    BMI NTG_GONE
    LDX #0
    STX NT_RP                    ; start reading from the beginning of NT_RX
NTG_HAVE:
    LDA NT_RX,X
    INC NT_RP
    CLC
    RTS

; NT_SIO4  SIO command A (Atari <- FujiNet), 4 bytes, buffer Y(lo)/X(hi).
; NT_SIOGO  same with DCB+2/+4/+5 already set and the byte count in A.
; Unit 1 (our "N:" = N1:).  Returns N=1 on an SIO error.
NT_SIO4:
    STA DCB+2           ; DCOMND
    STY DCB+4           ; DBUFLO
    STX DCB+5           ; DBUFHI
    LDA #4              ; 4 bytes (DVSTAT)
NT_SIOGO:
    STA DCB+8           ; DBYTLO
    STA DCB+10          ; DAUX1 = byte count (as the handler does)
    LDA #0
    STA DCB+9           ; DBYTHI
    STA DCB+11          ; DAUX2
    LDA #$71
    STA DCB             ; DDEVIC: FujiNet network device
    LDA #1
    STA DCB+1           ; DUNIT
    LDA #$40
    STA DCB+3           ; DSTATS: read
    LDA #$1F
    STA DCB+6           ; DTIMLO: 31-second timeout
    JSR SIOV
    LDY DCB+3           ; DSTATS: N=1 if error
    RTS

; NT_OFF  Leave network mode: tell the client, close it and the listener,
; output back to the screen.
NT_OFF:
    LDA NT_CON
    BEQ NTO_1
    LDA #<NT_MOFF
    LDY #>NT_MOFF
    JSR OUTSF           ; "NETWORK OFF" to the client
    LDA #15
    JSR NT_XIO          ; XIO 15: flush to client
    LDA #99
    JSR NT_XIO          ; XIO 99: close the client socket
NTO_1:
    JSR NT_CL7          ; close the listener
    LDA #0
    STA NT_ON
    STA NT_CON
    JSR OF_DFLT
    LDA #3
    STA SOUNDR          ; SIO beeps back on (OS default)
    LDA #<NT_MOFF
    LDY #>NT_MOFF
    JMP OUTSF           ; "NETWORK OFF" on the screen

NT_CL7:
    LDX #CIOB7
    JMP CIO_CLOS

; NT_OPEN  OPEN #7,12,0,"N:TCP://:6502/": listen for clients.  N=1 on error.
NT_OPEN:
    LDX #CIOB7
    LDA #C_OPEN
    STA ICCOM,X
    LDA #<NT_URL
    STA ICBAL,X
    LDA #>NT_URL
    STA ICBAH,X
    LDA #12                      ; read/write
    STA ICAX1,X
    LDA #0
    STA ICAX2,X
    JMP CIOV

; NT_XIO  XIO A,#7,12,0,"N:" (as in nettest.bas).  N=1 on error.
NT_XIO:
    LDX #CIOB7
    STA ICCOM,X
    LDA #<NT_DEV
    STA ICBAL,X
    LDA #>NT_DEV
    STA ICBAH,X
    LDA #12
    STA ICAX1,X
    LDA #0
    STA ICAX2,X
    JMP CIOV

; OF_DFLT  Output defaults: to the network client (OUTFILE-style redirect on
; IOCB #7, CSV) when one is connected, else to the screen.  Called by
; OF_OPEN / OF_CLOSE (ENGOUTF.ASM) so every statement, error or OUTFILE
; ends up back here.  OF_SCRN: screen defaults.  Both return C=0.
OF_DFLT:
    LDA NT_CON
    BEQ OF_SCRN
    LDA #1
    STA OF_ACT
    STA OF_CSV
    LDA #CIOB7
    STA OF_CH
    LDA #','
    STA OF_SEP
    CLC
    RTS
OF_SCRN:
    LDA #0
    STA OF_ACT
    STA OF_CSV
    LDA #CIOB6
    STA OF_CH
    LDA #' '
    STA OF_SEP
    CLC
    RTS

; NT_THDR  Network mode: send a column-type line before the table header so a
; client can lay the table out.  "*T", then per column its type (1 INT,
; 2 REAL, 3 CHAR), CHAR followed by "-" and its width, comma-separated:
; e.g. *T1,2,3-10,1.  Sent only when output goes to the client (OF_CH = #7),
; so never on the screen or into an OUTFILE.  Called by ES_PRINT_HDR.
NT_THDR:
    LDA OF_CH
    CMP #CIOB7
    BNE NTH_RTS         ; not writing to the network client
    LDA #'*'
    JSR OUTC
    LDA #'T'
    JSR OUTC
    LDA #0
    STA ES_SCIIDX       ; column iterator 0..DISP_NCOLS-1
NTH_LP:
    LDA ES_SCIIDX
    CMP DISP_NCOLS
    BCS NTH_END
    TAX
    BEQ NTH_NOC         ; no comma before the first column
    LDA #','
    JSR OUTC
NTH_NOC:
    JSR ES_COLEV
    LDY #10             ; schema record +10 = type
    LDA (EVEC),Y
    PHA
    ORA #'0'            ; type digit
    JSR OUTC
    PLA
    CMP #3
    BNE NTH_NX          ; INT / REAL: no width
    LDA #'-'
    JSR OUTC
    INY                 ; schema record +11 = stored size, n+1 for CHAR(n)
    LDA (EVEC),Y
    SEC
    SBC #1
    JSR OUTDEC
NTH_NX:
    INC ES_SCIIDX
    JMP NTH_LP
NTH_END:
    JMP FLUSH
NTH_RTS:
    RTS

NT_ON:   dta 0          ; 1 = network mode (.NET)
NT_CON:  dta 0          ; 1 = a client is connected
NT_N:    dta 0          ; NT_LINE: characters read
NT_RP:   dta 0          ; next byte in NT_RX
NT_RC:   dta 0          ; bytes in NT_RX
OF_CH:   dta CIOB6      ; channel OF_FLUSH writes to: #6 OUTFILE, #7 client
NT_URL:  dta c'N:TCP://:6502/',$9B
NT_DEV:  dta c'N:',$9B
NT_MNOH: dta c'NO N: HANDLER',0
NT_MLIS: dta c'LISTENING ON PORT 6502 (ESC STOPS)',0
NT_MCON: dta c'CONNECTED',0
NT_MBYE: dta c'DISCONNECTED',0
NT_MOFF: dta c'NETWORK OFF',0
NT_WBYE: dta c'BYE',0   ; .BYE command name (DLM_ISDEV) and the reply to the client
