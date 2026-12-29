### Tools

- Regression.pl
	- Connects to a networked AntiqSQL instance (127.0.0.1) and runs tests
	- The "diff" at the end might just be free sectors, don't worry about that
	- Should be empty otherwise
- golden_tests.txt
	- Used by the regression test as a benchmark.  Hand verified output.
- Strider.pl
	- Dump a physical database table in Hex.  Useful for debugging file format problems
	
## Build Scripts

Generally just for my use, but you can glean how the build works.

- builddev.bat
	- Builds the development version (H1:) in my work area
- buildrelease.bat
	- Start in the Tools folder
	- Builds the release version of the application 
		- D1: default drives
		- DOS 2.5 (patched for 6 open files)
		- Latest release AntiqSQL.XEX
		- AUTORUN.SYS -- NDEV.COM from FujiNet
		- Misc files (Autorun, CARDDEMO, CREATFAM, HELP)
	- Builds a disk of test files
		- DOS 2.5 (patched for 6 open files)
		- All of the regression test files
	- Calls builddisk.pl
- builddisk.pl (called by buildrelease.bat 2x)
