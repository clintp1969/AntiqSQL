import java.sql.*;
public class Smoke {
 public static void main(String[] args)throws Exception {
 Class.forName("org.antiqsql.jdbc.AntiqDriver");
 try(Connection c=DriverManager.getConnection("jdbc:antiqsql://"+args[0]); Statement s=c.createStatement(); ResultSet r=s.executeQuery(args[1])) {
 var m=r.getMetaData(); for(int i=1;i<=m.getColumnCount();i++)System.out.print(m.getColumnLabel(i)+"\t");System.out.println();
 while(r.next()){for(int i=1;i<=m.getColumnCount();i++)System.out.print(r.getObject(i)+"\t");System.out.println();}
 }
 }
}
