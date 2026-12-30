# Raising the token limit

There is a hard limit of 62 tokens per command.

## Why?

Why 62?  TOKBUF is 256 bytes of 4-byte records (type, sub, start, len). Every consumer reads it as TOKBUF+n,X with X as a byte offset, so an 8-bit X can reach only 64 records. One record goes to the T_END terminator and one is spare, which leaves 62. Changing that means changing how about ~170 TOKBUF references across 17 files index the buffer, along with every place that steps the pointer by 4.

Risky.... and massive, since I do that pattern everywhere.

### As a side show

INBUF holds 254 characters. At about 4 characters per token including spaces, that's roughly 60 tokens, so ordinary statements run into both limits at about the same point. Little things like math and parens skew this a lot.

## What to do?

A. 4 parallel arrays of 128 entries (TOKTYP,X, TOKSUB,X,TOKST,X, TOKLEN,X), X = token index 
 New limit 127 tokens
 RAM 1 page of memory
 Code? Probably smaller: ADC #4 stepping becomes INX, and +4 look-aheads become +1
 Risk?  Every freaking file gets touched
 
B.  Merge type and sub into one code byte, as 3 parallel arrays of 85 
  New limit, 85
  RAM?  None, but existing limit stays
  Code?  Smaller?  a keyword test becomes one CMP #$80+KW_FROM 
  Risk: all type checks have to be touched.

C. Some sort of token compression.  
  Risk: cludgey