# Now()

What about a now() function?  Timestamp rows, etc.. and roll into maybe the Date stuff in the future.

## Does anybody really know what time it is?

- Altirra	APETIME emulation, when enabled  (can verify -- this turns out to be untrue)
- Physical FujiNet	APETIME, synchronized via network time  (can't verify)
- FujiNet-PC	APETIME (can verify)
- AtariMax APE	Original APETIME implementation (google said it was ok?)

## APETIME?

Looks pretty standard SIO.  Set with a low timeout to test.

SIO command $93 to device $45

$0300	DDEVIC	$45
$0301	DUNIT	$01
$0302	DCOMND	$93
$0303	DSTATS	$40
$0304–0305	DBUF	Address of six-byte buffer
$0306	DTIMLO	Timeout in seconds
$0307	DUNUSE	$00
$0308–0309	DBYT	$0006
$030A	DAUX1	$EE
$030B	DAUX2	$A0

JSR SIOV at $E459

## What if no APETIME is found?

DTIMLO goes boom?

Have any NOW() statements throw an error.  (ugly)
Make the user do a .SETTIME before calling NOW()  (ugly)

## Cost

About 1 page of memory.
