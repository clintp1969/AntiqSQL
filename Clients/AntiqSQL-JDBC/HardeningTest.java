package org.antiqsql.jdbc;
import java.sql.*;
import java.util.*;
public class HardeningTest {
 public static void main(String[] args) throws Exception {
  Properties p=new Properties();p.setProperty("transactionCompatibility","false");
  Connection c=new AntiqDriver().connect("jdbc:antiqsql://localhost",p);
  try {c.setAutoCommit(false);throw new AssertionError();} catch(SQLFeatureNotSupportedException expected){}
  var t=AntiqDriver.parse(List.of("*T2","N","40000","--- 1 rows returned ---")).tables.get(0);
  ResultSet r=AntiqDriver.result(t);r.next();
  try {r.getShort(1);throw new AssertionError();}catch(SQLException expected){}
  r.close();try{r.next();throw new AssertionError();}catch(SQLException expected){}
  for(var lines:List.of(List.of("*T4","N","--- 0 rows returned ---"),List.of("*T1","N","--- 1 rows returned ---"))) {
   try{AntiqDriver.parse(lines);throw new AssertionError();}catch(SQLException expected){}
  }
  if(ResponsePolicy.isError(".SCHEMA","TABLES:")||!ResponsePolicy.isError("SELECT * FROM X","TABLE NOT FOUND"))throw new AssertionError();
  System.out.println("Hardening tests passed");
 }
}
