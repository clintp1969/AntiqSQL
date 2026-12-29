# AntiqSQL Clients

Accessing AntiqSQL over the network

## What's here?

- [Python](client.py)
- [Perl](sqlnet.pl)
- [BASIC](BASIC.LST)
- [BASIC-demo](BOOKS.LST)
- [AntiqSQL-JDBC/README.md](AntiqSQL-JDBC)


### What you need to use the clients
- AntiqSQL running on hardware (or emulator)
	- With FujiNet
	- Put into network mode with `.NET`
	- This will be your Server.  
		- You will need it's IP address.  
		- Examples below use 192.168.68.109

## Scripted clients

### How to run client.py
usage: client.py [-h] [--timeout TIMEOUT] [--typed] host [sql]

```
C:\github\AntiqSQL\Clients>python client.py 192.168.68.109
SQL> select * from family;
*T1,3-20,3-20
ID,NAME,TVSHOW
1,"SIMPSON","THE SIMPSONS"
2,"JETSON","THE JETSONS"
3,"FLINTSTONE","THE FLINTSTONES"
4,"GRIFFIN","FAMILY GUY"
5,"BELCHER","BOBS BURGERS"
6,"HILL","KING OF THE HILL"
7,"SMITH","RICK AND MORTY"
8,"SMITH","AMERICAN DAD"
9,"PICKLES","RUGRATS"
10,"SCOOBY GANG","SCOOBY DOO"
11,"NO FAMILY","TELETUBBIES"
--- 11 rows returned ---
SQL> .bye
```

Exit the client by typing .BYE or .QUIT at the prompt

***Note:*** The extra line at the beginning of table output is formatting information which the Python client prints but ignores.

### How to run sqlnet.pl
Usage: sqlnet.pl host [sqlcommand]
```
SQL>select * from family;
┌──┬───────────┬────────────────┐
│ID│NAME       │TVSHOW          │
├──┼───────────┼────────────────┤
│1 │SIMPSON    │THE SIMPSONS    │
│2 │JETSON     │THE JETSONS     │
│3 │FLINTSTONE │THE FLINTSTONES │
│4 │GRIFFIN    │FAMILY GUY      │
│5 │BELCHER    │BOBS BURGERS    │
│6 │HILL       │KING OF THE HILL│
│7 │SMITH      │RICK AND MORTY  │
│8 │SMITH      │AMERICAN DAD    │
│9 │PICKLES    │RUGRATS         │
│10│SCOOBY GANG│SCOOBY DOO      │
│11│NO FAMILY  │TELETUBBIES     │
└──┴───────────┴────────────────┘
--- 11 rows returned ---
SQL>.bye
BYE
```

The Perl client uses the formatting information to format the output nicely.  

## Atari BASIC Clients

There are two .LST files here.  CLIENT.LST is a drop-in piece of code to enable the Atari to talk to a AntiqSQL Server.  It starts at line 20000.  

The file BOOKS.LST is a small demonstration program to enter (and manage) a list of books on a remote AntiqSQL Server.

They can both be read by using the `ENTER` command at a BASIC prompt and require the FujiNet N: device to work properly.

For details, see the manual in this directory.

### ASM routines

There are three

- CSVFIELD.ASM
	- Used for quickly parsing a line of CSV to find a particular column's data
- INSTR.ASM
	- Used to implent a BASIC-like INSTR() command callable from USR()
- RDLINE.ASM
	- A small piece of code used to help get over a FujiNet N: bug.  Namely, in raw streaming mode there's no way to trigger reads beyond 127 bytes in BASIC.  `INPUT`, `GET`, etc.. will all hang at byte 127.  
	See the listing for details.

***NOTE:*** RDLINE requires that the particular version of AUTOEXEC.SYS (NDEV.COM) be installed on the client system because it relies on a specific driver layout to set the TRIP flag.

## JDBC driver

**AI NOTICE** 
Coded with ChatGPT assistance -- I am not a Java programmer, have no interest in it.

This is a fully functioning JDBC driver to talk to AntiqSQL in network mode.  Once installed you can use modern tools to play in AntiqSQL.  You should be able to use any tool that accepts a JDBC driver.

I've tested it using DataGrip and it works fine.  


 
