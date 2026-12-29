## ATR Builds 

### AntiqSQL.atr

- Latest release build of AntiqSQL
	- Assumes D1: for both DATA and TEMP drive
- Patched DOS 2.5 to allow 6 open files at once
- AUTORUN.SYS which is the N: driver for FujiNet
- AUTORUN.SQL loads when AntiqSQL starts
- HELP.SQL a quick-help guide
- CARDEMO.SQL, CREATFAM.SQL a couple of quick demonstrations.  Can be loaded with .LOAD

Boot this disk without BASIC, from DOS load AntiqSQL.XEX
	
### Tests.atr

- The regression test suite for AntiqSQL
- CSV files used during the regression
