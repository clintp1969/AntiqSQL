# Known Bugs


### Leading parenthesis
The parser sometimes fails with expressions that lead with a parenthesis.  This fails:

```
SQL>SELECT (5*6)+(3*2)
SYNTAX ERROR: EXPECTED END
SELECT (5*6)+(3*2)
            ^
```

To work around it, simply make the expression start with a non-parenthesis character:

```
SQL>SELECT 0+(5*6)+(3*2)
0+(5*6)+(3
36
--- 1 rows returned ---
```

I will probably fix this someday.

### Keyword Column Names
If you accidentally create a column using a keyword as a name ("SELECT" or "RND") it's nearly impossible to fix and retain the data.

The easiest fix is to open the SCH file and rename the column with a hex editor.

### Disconnecting during long queries hangs everything
Disconnecting a network client when a long query is emitting output can hang AntiqSQL.  I think that as AntiqSQL is sending data down the pipe, it's not always diligent about checking to see if the socket is connected still.

Disconnecting between statements does not cause a problem.



