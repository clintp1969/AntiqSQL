package org.antiqsql.jdbc;
import java.sql.*;import java.util.*;
public class CompactTest {
 public static void main(String[] args)throws Exception{
 String[][] cases={{"SELECT A, B FROM T WHERE LNAME = 'a  b'","SELECT A,B FROM T WHERE LNAME='a  b'"},{"SELECT A - - B, A / * B FROM T","SELECT A- -B,A/ *B FROM T"},{"SELECT COUNT ( * ), T . NAME FROM T","SELECT COUNT(*),T.NAME FROM T"},{".PRINT a  b  ",".PRINT a  b  "},{".vacuum T",".vacuum T"},{"UPDATE T t SET t.A = 1 WHERE t.B = 2","UPDATE T t SET A=1 WHERE t.B=2"}};
 for(String[] c:cases)if(!AntiqDriver.wireCommand(c[0]).equals(c[1]))throw new AssertionError(AntiqDriver.wireCommand(c[0]));
 String prefix="SELECT '";String exact=prefix+"x".repeat(254-prefix.length()-1)+"'";
 if(AntiqDriver.wireCommand(exact).length()!=254)throw new AssertionError();
 try(Connection c=new AntiqDriver().connect("jdbc:antiqsql://localhost:1",new Properties());Statement st=c.createStatement()){
 try{st.execute(exact+";");throw new AssertionError();}catch(SQLException e){if(!"22001".equals(e.getSQLState())||!e.getMessage().contains("255 bytes"))throw e;}
 try(PreparedStatement ps=c.prepareStatement("SELECT ?")){ps.setString(1,"x".repeat(246));try{ps.execute();throw new AssertionError();}catch(SQLException e){if(!"22001".equals(e.getSQLState())||!e.getMessage().contains("255 bytes"))throw e;}}
 }
 System.out.println("Compaction and length tests passed");
 }
}
