import java.sql.*;
import java.net.*;
import java.io.*;
import java.util.concurrent.*;
public class MetadataTest {
 public static void main(String[] args) throws Exception {
  try(ServerSocket server=new ServerSocket(0)) {
   var pool=Executors.newSingleThreadExecutor();
   try {
    var task=pool.submit(()->{try(Socket s=server.accept();var in=new BufferedReader(new InputStreamReader(s.getInputStream()));var out=new PrintWriter(s.getOutputStream(),true)){
     out.println("SQL>"); if(!".SCHEMA".equals(in.readLine()))throw new AssertionError();
     out.println("TABLES:");out.println("  FAMILY  SCH 001\u009b");out.println("  JDBCTESTSCH 001\u009b");out.println("999 FREE SECTORS");out.println("SQL>");if(!".BYE".equals(in.readLine()))throw new AssertionError();}
    for (String command : new String[]{".SCHEMA", ".SCHEMA FAMILY", "SELECT ID FROM FAMILY"}) {
     try(Socket s=server.accept();var in=new BufferedReader(new InputStreamReader(s.getInputStream()));var out=new PrintWriter(s.getOutputStream(),true)) {
      out.println("SQL>"); if(!command.equals(in.readLine()))throw new AssertionError(command);
      switch(command) {
       case ".SCHEMA" -> {out.println("TABLES:");out.println("  FAMILY  SCH 001");}
       case ".SCHEMA FAMILY" -> {out.println("TABLE: FAMILY");out.println("  1 ID INT* 2 2");out.println("  2 NAME CHAR 21 4");out.println("  3 AGE INT 2 25");out.println("  4 VAL REAL 6 27");}
       default -> {out.println("*T1");out.println("ID");out.println("1");out.println("--- 1 rows returned ---");}
      }
      out.println("SQL>");if(!".BYE".equals(in.readLine()))throw new AssertionError();
     }
    }return null;});
    Class.forName("org.antiqsql.jdbc.AntiqDriver");
    try(Connection c=DriverManager.getConnection("jdbc:antiqsql://localhost:"+server.getLocalPort())) {
     var m=c.getMetaData();
     try(var r=m.getTypeInfo()) {
      var md=r.getMetaData();
      if(md.getColumnCount()!=18||md.getColumnType(2)!=Types.INTEGER||md.getColumnType(7)!=Types.SMALLINT||md.getColumnType(12)!=Types.BOOLEAN)throw new AssertionError("Type info metadata");
      String[] names={"INT","INT AUTO","REAL","CHAR"}; int[] codes={Types.SMALLINT,Types.SMALLINT,Types.REAL,Types.VARCHAR}, sizes={5,5,10,252};
      for(int i=0;i<4;i++) {
       if(!r.next()||!names[i].equals(r.getString("TYPE_NAME"))||r.getInt("DATA_TYPE")!=codes[i]||r.getInt("PRECISION")!=sizes[i]||r.getBoolean("AUTO_INCREMENT")!=(i==1))throw new AssertionError("Type info row "+i);
       String params=r.getString("CREATE_PARAMS");
       if(i==3?!"length".equals(params):params!=null||!r.wasNull())throw new AssertionError("CREATE_PARAMS "+i);
      }
      if(r.next())throw new AssertionError("Extra type");
     }
     try(var r=m.getTables(null,null,"%",null)){for(String name:new String[]{"FAMILY","JDBCTEST"})if(!r.next()||!name.equals(r.getString("TABLE_NAME")))throw new AssertionError(name);if(r.next())throw new AssertionError();}
     try(var r=m.getColumns(null,null,"FAMILY","%")) {
      String[] names={"ID","NAME","AGE","VAL"}, types={"INT AUTO","CHAR","INT","REAL"};
      for(int i=0;i<4;i++)if(!r.next()||!names[i].equals(r.getString("COLUMN_NAME"))||!types[i].equals(r.getString("TYPE_NAME"))||r.getInt("DATA_TYPE")!=(i==1?Types.VARCHAR:i==3?Types.REAL:Types.SMALLINT)||!(i==0?"YES":"NO").equals(r.getString("IS_AUTOINCREMENT")))throw new AssertionError("Column "+i); else { int size=r.getInt("COLUMN_SIZE"); boolean missing=r.wasNull(); if(missing||size!=(i==1?20:i==0||i==3?-1:5))throw new AssertionError("Size "+i); }
      if(r.next())throw new AssertionError("Extra column");
     }
     try(var st=c.createStatement();var r=st.executeQuery("SELECT ID FROM FAMILY")){if(!"INT".equals(r.getMetaData().getColumnTypeName(1))||r.getMetaData().getColumnType(1)!=Types.SMALLINT||!r.next()||r.getInt(1)!=1)throw new AssertionError("Query metadata");}
     ResultSet[] rs={m.getProcedures(null,null,"%"),m.getProcedureColumns(null,null,"%","%"),m.getFunctions(null,null,"%"),m.getFunctionColumns(null,null,"%","%")};int[] counts={9,20,6,17};for(int i=0;i<rs.length;i++){if(rs[i].next()||rs[i].getMetaData().getColumnCount()!=counts[i])throw new AssertionError(i);rs[i].close();}
    }task.get(5,TimeUnit.SECONDS);System.out.println("Metadata tests passed");
   }finally{pool.shutdownNow();}
  }
 }
}
