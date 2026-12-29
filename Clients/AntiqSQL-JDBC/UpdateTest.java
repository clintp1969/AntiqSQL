package org.antiqsql.jdbc;
import java.sql.*;import java.net.*;import java.io.*;import java.util.*;import java.util.concurrent.*;
public class UpdateTest {
 public static void main(String[] args)throws Exception{
 String q="UPDATE JDBCTEST t SET t.VAL = 35, t.NAME = 't.VAL, WHERE' WHERE t.ID = 1";
 String expected="UPDATE JDBCTEST t SET VAL= 35,NAME= 't.VAL, WHERE' WHERE t.ID = 1";
 if(!AntiqDriver.rewriteUpdate(q).equals(expected))throw new AssertionError(AntiqDriver.rewriteUpdate(q));
 try(ServerSocket server=new ServerSocket(0)){
 var pool=Executors.newSingleThreadExecutor();
 try{String[] commands={"INSERT INTO JDBCTEST (NAME, VAL) VALUES ('Penguin', 2.71)",expected,"DELETE FROM JDBCTEST WHERE NAME='Penguin'","UPDATE JDBCTEST SET VAL=35 WHERE ID=-1"};String[] replies={"","--- 1 rows updated ---","--- 1 rows deleted ---","--- 0 rows updated ---"};
 var task=pool.submit(()->{for(int i=0;i<commands.length;i++){try(Socket s=server.accept();var in=new BufferedReader(new InputStreamReader(s.getInputStream()));var out=new PrintWriter(s.getOutputStream(),true)){out.println("SQL>");String actual=in.readLine();if(!AntiqDriver.wireCommand(commands[i]).equals(actual))throw new AssertionError(actual);if(!replies[i].isEmpty())out.println(replies[i]);out.println("SQL>");if(!".BYE".equals(in.readLine()))throw new AssertionError();}}return null;});
 try(Connection c=new AntiqDriver().connect("jdbc:antiqsql://localhost:"+server.getLocalPort(),new Properties());Statement st=c.createStatement()){
 if(st.execute(commands[0])||st.getUpdateCount()!=1)throw new AssertionError();st.getMoreResults();if(st.getUpdateCount()!=-1)throw new AssertionError();
 if(st.executeUpdate(q)!=1)throw new AssertionError();try(PreparedStatement ps=c.prepareStatement("DELETE FROM JDBCTEST WHERE NAME=?")){ps.setString(1,"Penguin");if(ps.executeUpdate()!=1||ps.getUpdateCount()!=1)throw new AssertionError();}if(st.executeLargeUpdate(commands[3])!=0)throw new AssertionError();}task.get(5,TimeUnit.SECONDS);
 }finally{pool.shutdownNow();}}
 System.out.println("Update tests passed");}
}
