package org.antiqsql.jdbc;
import java.sql.*;
import java.util.*;
import java.net.*;
import java.io.*;
import java.lang.reflect.*;
import java.math.*;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ConcurrentHashMap;
import java.util.logging.Logger;
public class AntiqDriver implements Driver  {
    static  {
        try {
            DriverManager.registerDriver(new AntiqDriver());
        }catch(SQLException e) {
            throw new ExceptionInInitializerError(e);
        }
    }
    static final Map<String,Object> locks=new ConcurrentHashMap<>();
    public boolean acceptsURL(String u) {
        return u!=null&&u.startsWith("jdbc:antiqsql://");
    }
    public Connection connect(String u,Properties p)throws SQLException {
        if(!acceptsURL(u))return null;
        try {
            return new Session(URI.create(u.substring(5)),u,p).connection();
        }catch(IllegalArgumentException e) {
            throw new SQLException(e);
        }
    }
    public int getMajorVersion() {
        return 0;
    } public int getMinorVersion() {
        return 1;
    } public boolean jdbcCompliant() {
        return false;
    } public DriverPropertyInfo[] getPropertyInfo(String u,Properties p) {
        return new DriverPropertyInfo[0];
    } public Logger getParentLogger() {
        return Logger.getLogger("org.antiqsql");
    }
    interface Call {
        Object call(String n,Object[] a)throws Throwable;
    }
    static <T>T proxy(Class<T> c,Call f) {
        return c.cast(java.lang.reflect.Proxy.newProxyInstance(c.getClassLoader(),new Class<?>[] {
            c
        },(o,m,a)-> {
            String n=m.getName();if(n.equals("toString"))return "AntiqSQL "+c.getSimpleName();if(n.equals("hashCode"))return System.identityHashCode(o);if(n.equals("equals"))return o==a[0];if(n.equals("isWrapperFor"))return ((Class<?>)a[0]).isInstance(o);if(n.equals("unwrap")) {
                if(((Class<?>)a[0]).isInstance(o))return o;throw new SQLException("Not a wrapper");
            }return f.call(n,a==null?new Object[0]:a);
        }));
    }
    static SQLFeatureNotSupportedException unsupported(String n) {
        return new SQLFeatureNotSupportedException(n,"0A000");
    }
    record Col(String name,int type,int width) {
    } record Field(String value,boolean quoted) {
    }
    static List<Field> csv(String s)throws SQLException {
        List<Field> r=new ArrayList<>();
        int i=0;
        while(true) {
            StringBuilder b=new StringBuilder();
            boolean q=i<s.length()&&s.charAt(i)=='"';
            if(q) {
                i++;
                boolean end=false;
                while(i<s.length()) {
                    char c=s.charAt(i++);
                    if(c=='"') {
                        if(i<s.length()&&s.charAt(i)=='"') {
                            b.append(c);
                            i++;
                        }else {
                            end=true;
                            break;
                        }
                    }else b.append(c);
                }if(!end)throw new SQLException("Unclosed CSV quote");
            }else while(i<s.length()&&s.charAt(i)!=',')b.append(s.charAt(i++));
            r.add(new Field(b.toString(),q));
            if(i==s.length())return r;
            if(s.charAt(i++)!=',')throw new SQLException("Invalid CSV");
        }
    }
    static class Table {
        List<Col> cols=new ArrayList<>();
        List<Object[]> rows=new ArrayList<>();
    }
    static class Reply {
        List<Table> tables=new ArrayList<>();
        List<String> text=new ArrayList<>();
    }
    static Reply parse(List<String> lines)throws SQLException {
        Reply r=new Reply();
        for(int i=0;i<lines.size();i++) {
            String l=lines.get(i);
            if(!l.startsWith("*T")) {
                r.text.add(l);
                continue;
            }Table t=new Table();
            if(!l.matches("\\*T(?:[12]|3-[1-9][0-9]{0,2})(?:,(?:[12]|3-[1-9][0-9]{0,2}))*"))throw new SQLException("Invalid type descriptor: "+l,"HY000");
            String[] d=l.substring(2).split(",");
            if(++i>=lines.size())throw new SQLException("Missing headings");
            List<Field> h=csv(lines.get(i));
            if(h.size()!=d.length)throw new SQLException("Heading count");
            for(int j=0;j<d.length;j++) {
                String x=d[j];
                t.cols.add(new Col(h.get(j).value(),x.equals("1")?Types.SMALLINT:x.equals("2")?Types.REAL:Types.VARCHAR,x.startsWith("3-")?Integer.parseInt(x.substring(2)):x.equals("1")?5:10));
            }boolean done=false;
            while(++i<lines.size()) {
                l=lines.get(i);
                if(l.matches("--- \\d+ rows returned ---")) {
                    if(!l.equals("--- "+t.rows.size()+" rows returned ---"))throw new SQLException("Result row count mismatch","HY000");
                    done=true;
                    break;
                }List<Field> fs=csv(l);
                if(fs.size()!=d.length)throw new SQLException("Field count");
                Object[] row=new Object[d.length];
                for(int j=0;j<d.length;j++) {
                    Field f=fs.get(j);
                    if(!f.quoted()&&f.value().isEmpty())continue;
                    row[j]=switch(t.cols.get(j).type()) {
                        case Types.SMALLINT->Short.valueOf(f.value());
                        case Types.REAL->new BigDecimal(f.value());
                        default->f.value();
                    };
                }t.rows.add(row);
            }if(!done)throw new SQLException("Incomplete result");
            r.tables.add(t);
        }return r;
    }
    static String normalize(String sql)throws SQLException {
        if(sql==null)throw new SQLException("Null SQL","22001");
        if(sql.stripLeading().startsWith("."))return sql.stripLeading();
        StringBuilder b=new StringBuilder();
        char quote=0;
        for(int i=0;i<sql.length();i++) {
            char c=sql.charAt(i);
            if(quote!=0) {
                if(c=='\r'||c=='\n')throw new SQLException("Newline inside quoted SQL","22001");
                b.append(c);
                if(c==quote) {
                    if(i+1<sql.length()&&sql.charAt(i+1)==quote)b.append(sql.charAt(++i));
                    else quote=0;
                }continue;
            }
            if(c==39||c==34) {
                quote=c;
                b.append(c);
                continue;
            }
            if(c=='-'&&i+1<sql.length()&&sql.charAt(i+1)=='-') {
                while(i+1<sql.length()&&sql.charAt(i+1)!='\r'&&sql.charAt(i+1)!='\n')i++;
                c=' ';
            }
            if(c=='/'&&i+1<sql.length()&&sql.charAt(i+1)=='*') {
                int end=sql.indexOf("*/",i+2);
                if(end<0)throw new SQLException("Unclosed SQL comment","42000");
                i=end+1;
                c=' ';
            }
            if(c==' '||c=='\t'||c=='\r'||c=='\n') {
                if(b.length()>0&&b.charAt(b.length()-1)!=' ')b.append(' ');
            }else b.append(c);
        }
        if(quote!=0)throw new SQLException("Unclosed SQL quote","42000");
        return b.toString().strip();
    }
    static String compact(String sql) {
        if(sql.startsWith("."))return sql;
        StringBuilder out=new StringBuilder();
        char quote=0;
        for(int i=0;i<sql.length();i++) {
            char c=sql.charAt(i);
            if(quote!=0) {
                out.append(c);
                if(c==quote) {
                    if(i+1<sql.length()&&sql.charAt(i+1)==quote)out.append(sql.charAt(++i));
                    else quote=0;
                }continue;
            }
            if(c==39||c==34) {
                quote=c;
                out.append(c);
                continue;
            }
            if(c==' ') {
                int j=i+1;
                while(j<sql.length()&&sql.charAt(j)==' ')j++;
                i=j-1;
                if(out.length()==0||j==sql.length())continue;
                char a=out.charAt(out.length()-1),b=sql.charAt(j);
                String ops="=<>!+-*/|";
                // Keep separated operators separated; do not manufacture comments or compound operators.
                if(ops.indexOf(a)>=0&&ops.indexOf(b)>=0) {
                    out.append(' ');
                    continue;
                }
                // Keep decimal/identifier dots separated unless joining a qualified name.
                if(a=='.'||b=='.') {
                    if((a=='.'&&Character.isLetter(b))||(b=='.'&&(Character.isLetter(a)||a=='_')))continue;
                    out.append(' ');
                    continue;
                }
                if("(),;".indexOf(a)>=0||"(),;".indexOf(b)>=0||ops.indexOf(a)>=0||ops.indexOf(b)>=0)continue;
                out.append(' ');
            }else out.append(c);
        }return out.toString();
    }
    static String wireCommand(String sql)throws SQLException {
        sql=compact(rewriteUpdate(normalize(sql)));
        if(sql.isEmpty()||sql.contains("\n")||sql.contains("\r")||!StandardCharsets.US_ASCII.newEncoder().canEncode(sql))throw new SQLException("AntiqSQL requires one nonempty ASCII command. Statement was not sent to the server.","22001");
        if(sql.length()>254)throw new SQLException("AntiqSQL statement is "+sql.length()+" bytes; maximum is 254 bytes. Statement was not sent to the server.","22001");
        return sql;
    }
    static String rewriteUpdate(String sql) {
        var head=java.util.regex.Pattern.compile("(?i)^UPDATE +[A-Z_][A-Z0-9_]* +(?:AS +)?([A-Z_][A-Z0-9_]*) +SET +").matcher(sql);
        if(!head.find())return sql;
        String alias=head.group(1);
        StringBuilder out=new StringBuilder(sql.substring(0,head.end()));
        var target=java.util.regex.Pattern.compile("(?i) *"+java.util.regex.Pattern.quote(alias)+" *\\. *([A-Z_][A-Z0-9_]*) *(?==)");
        int depth=0;
        char quote=0;
        boolean assignment=true;
        for(int i=head.end();i<sql.length();) {
            char c=sql.charAt(i);
            if(quote==0&&depth==0&&assignment) {
                var m=target.matcher(sql);
                m.region(i,sql.length());
                if(m.lookingAt()) {
                    out.append(m.group(1));
                    i=m.end();
                    assignment=false;
                    continue;
                }assignment=false;
            }
            if(quote==0&&depth==0&&Character.isLetter(c)) {
                int j=i+1;
                while(j<sql.length()&&(Character.isLetterOrDigit(sql.charAt(j))||sql.charAt(j)=='_'))j++;
                String word=sql.substring(i,j);
                if(word.equalsIgnoreCase("WHERE")||word.equalsIgnoreCase("FROM")) {
                    out.append(sql.substring(i));
                    break;
                }out.append(word);
                i=j;
                continue;
            }
            out.append(c);
            i++;
            if(quote!=0) {
                if(c==quote) {
                    if(i<sql.length()&&sql.charAt(i)==quote)out.append(sql.charAt(i++));
                    else quote=0;
                }continue;
            }if(c==39||c==34)quote=c;
            else if(c=='(')depth++;
            else if(c==')')depth--;
            else if(c==','&&depth==0)assignment=true;
        }return out.toString();
    }
    static int affected(String sql,Reply r)throws SQLException {
        for(String l:r.text) {
            var m=java.util.regex.Pattern.compile("(?i)^--- (\\d+) rows (updated|deleted|inserted) ---$").matcher(l.strip());
            if(m.matches())return Integer.parseInt(m.group(1));
        }
        String q=normalize(sql);
        if(q.matches("(?is)^INSERT +INTO +[A-Z_][A-Z0-9_]*(?: *\\([^)]*\\))? +VALUES *\\(.*\\) *;?$"))return 1;
        if(q.matches("(?is)^INSERT\\b.*"))return Statement.SUCCESS_NO_INFO;
        return 0;
    }
    static class Session {
        final URI uri;
        final String url;
        boolean closed,readOnly,autoCommit=true;
        Connection conn;
        final boolean compatibility;
        final List<Statement> statements=new ArrayList<>();
        Session(URI u,String url,Properties p) {
            compatibility=Boolean.parseBoolean(p==null?"true":p.getProperty("transactionCompatibility","true"));
            uri=u;
            this.url=url;
            if(u.getHost()==null)throw new IllegalArgumentException("Missing host");
        }
        Reply run(String sql)throws SQLException {
            if(closed)throw new SQLException("Closed connection");
            sql=wireCommand(sql);
            int port=uri.getPort()<0?6502:uri.getPort();
            synchronized(locks.computeIfAbsent(uri.getHost().toLowerCase()+":"+port,k->new Object())) {
                try(Socket s=new Socket()) {
                    s.connect(new InetSocketAddress(uri.getHost(),port),10000);
                    s.setSoTimeout(120000);
                    BufferedReader in=new BufferedReader(new InputStreamReader(s.getInputStream(),StandardCharsets.ISO_8859_1));
                    OutputStream out=s.getOutputStream();
                    read(in);
                    out.write((sql+"\n").getBytes(StandardCharsets.US_ASCII));
                    out.flush();
                    List<String> lines=read(in);
                    try {
                        out.write(".BYE\n".getBytes(StandardCharsets.US_ASCII));
                        out.flush();
                        s.setSoTimeout(2000);
                        while(in.readLine()!=null) {
                        }
                    }catch(IOException cleanup) {
                        Logger.getLogger("org.antiqsql").warning("Disconnect failed after complete response: "+cleanup);
                    }try {
                        return parse(lines);
                    }catch(IllegalArgumentException bad) {
                        throw new SQLException("Invalid protocol value","HY000",bad);
                    }
                }catch(IOException|RuntimeException e) {
                    throw new SQLException("AntiqSQL transport failure; execution outcome may be unknown; do not blindly retry","08006",e);
                }
            }
        }
        static List<String> read(BufferedReader in)throws IOException {
            List<String> l=new ArrayList<>();
            String s;
            while((s=in.readLine())!=null) {
                if(s.equals("SQL>"))return l;
                l.add(s);
            }throw new EOFException("Missing SQL> marker");
        }
        Connection connection() {
            conn=proxy(Connection.class,(n,a)->switch(n) {
                case "createStatement"->statement();
                case "prepareStatement"->prepared((String)a[0]);
                case "getMetaData"->metadata();
                case "close","abort"-> {
                    for(Statement st:statements)st.close();statements.clear();closed=true;yield null;
                }
                case "isClosed"->closed;
                case "isValid"-> {
                    if((Integer)a[0]<0)throw new SQLException("Negative timeout");if(closed)yield false;try {
                        run(".SCHEMA");yield true;
                    }catch(SQLException e) {
                        yield false;
                    }
                }
                case "getAutoCommit"->autoCommit;
                case "setAutoCommit"-> {
                    if(!compatibility&&!(Boolean)a[0])throw unsupported("Transactions");autoCommit=(Boolean)a[0];yield null;
                }
                case "commit"->null;
                case "rollback"->throw new SQLFeatureNotSupportedException("AntiqSQL changes are immediate and cannot be rolled back","0A000");
                case "getTransactionIsolation"->Connection.TRANSACTION_NONE;
                case "setTransactionIsolation"-> {
                    if((Integer)a[0]!=0)throw unsupported(n);yield null;
                }
                case "getCatalog","getSchema","getWarnings"->null;
                case "setCatalog","setSchema","clearWarnings","setNetworkTimeout","setClientInfo"->null;
                case "getNetworkTimeout"->120000;
                case "getClientInfo"->a.length==0?new Properties():null;
                case "nativeSQL"->a[0];
                case "isReadOnly"->readOnly;
                case "setReadOnly"-> {
                    readOnly=(Boolean)a[0];yield null;
                }
                case "getHoldability"->ResultSet.HOLD_CURSORS_OVER_COMMIT;default->throw unsupported(n);
            });
            return conn;
        }
        PreparedStatement prepared(String sql) {
            Statement st=statement();
            return proxy(PreparedStatement.class,new Call() {
                final Map<Integer,String> params=new HashMap<>();final List<String> batch=new ArrayList<>();public Object call(String n,Object[] a)throws Throwable {
                    if(n.equals("clearParameters")) {
                        params.clear();return null;
                    }
                    if(Set.of("setNull","setString","setNString","setShort","setInt","setLong","setByte","setFloat","setDouble","setBigDecimal","setBoolean","setObject").contains(n)) {
                        int i=(Integer)a[0];if(i<1)throw new SQLException("Invalid parameter index","07009");params.put(i,literal(n.equals("setNull")?null:a[1]));return null;
                    }
                    if(n.equals("addBatch")&&a.length==0) {
                        batch.add(bind(sql,params));return null;
                    }if(n.equals("clearBatch")) {
                        batch.clear();return null;
                    }
                    if(n.equals("executeBatch")||n.equals("executeLargeBatch")) {
                        int[] counts=new int[batch.size()];int i=0;try {
                            for(String q:batch) {
                                counts[i]=st.executeUpdate(q);i++;
                            }
                        }catch(SQLException e) {
                            throw new BatchUpdateException(e.getMessage(),e.getSQLState(),0,Arrays.copyOf(counts,i),e);
                        }finally {
                            batch.clear();
                        }if(n.equals("executeLargeBatch"))return Arrays.stream(counts).asLongStream().toArray();return counts;
                    }
                    if(a.length==0) {
                        switch(n) {
                            case "execute":return st.execute(bind(sql,params));
                case "executeQuery":return st.executeQuery(bind(sql,params));
                case "executeUpdate":return st.executeUpdate(bind(sql,params));
                case "executeLargeUpdate":return st.executeLargeUpdate(bind(sql,params));
                        }
                    }
                    for(Method m:Statement.class.getMethods())if(m.getName().equals(n)&&m.getParameterCount()==a.length) {
                        try {
                            return m.invoke(st,a);
                        }catch(IllegalArgumentException e) {
                            continue;
                        }catch(InvocationTargetException e) {
                            throw e.getCause();
                        }
                    }throw unsupported(n);
                }
            });
        }
        Statement statement() {
            Statement created=proxy(Statement.class,new Call() {
                Reply r;int idx,max,count=-1;boolean shut;ResultSet rs;SQLWarning warnings;public Object call(String n,Object[] a)throws Throwable {
                    switch(n) {
                        case "execute","executeQuery","executeUpdate","executeLargeUpdate":if(shut||closed)throw new SQLException("Closed statement");if(rs!=null)rs.close();String sql=(String)a[0];if(readOnly&&(!normalize(sql).toUpperCase(Locale.ROOT).startsWith("SELECT ")||normalize(sql).toUpperCase(Locale.ROOT).matches(".*\\bINTO +OUTFILE\\b.*")))throw new SQLException("Read only");count=-1;r=run(sql);idx=0;rs=null;for(String l:r.text)if(ResponsePolicy.isError(sql,l))throw new SQLException(l,l.contains("NOT FOUND")?"42S02":"HY000");else if(!l.isBlank()&&!l.startsWith("---"))warnings=new SQLWarning(l,"01000",0,warnings);boolean has=!r.tables.isEmpty();if(!has)count=affected(sql,r);if(has) {
                            Table t=r.tables.get(0);if(max>0&&t.rows.size()>max)t.rows=new ArrayList<>(t.rows.subList(0,max));rs=result(t);
                        }if(n.equals("executeQuery")) {
                            if(!has)throw new SQLException("No result set");return rs;
                        }if(n.equals("execute"))return has;if(has)throw new SQLException("Unexpected result set");if(n.equals("executeLargeUpdate"))return (long)count;return count;
                case "getResultSet":return rs;
                case "getMoreResults":if(rs!=null)rs.close();count=-1;if(r!=null&&++idx<r.tables.size()) {
                            rs=result(r.tables.get(idx));return true;
                        }rs=null;return false;
                case "getUpdateCount":return count;
                case "getLargeUpdateCount":return (long)count;
                case "getConnection":return conn;
                case "close":if(rs!=null)rs.close();shut=true;return null;
                case "isClosed":return shut;
                case "setMaxRows":max=(Integer)a[0];return null;
                case "getMaxRows":return max;
                case "getResultSetType":return ResultSet.TYPE_FORWARD_ONLY;
                case "getResultSetConcurrency":return ResultSet.CONCUR_READ_ONLY;
                case "getWarnings":return warnings;
                case "clearWarnings":warnings=null;return null;
                case "getFetchSize","getQueryTimeout","getMaxFieldSize":return 0;
                case "setFetchSize","setQueryTimeout","setMaxFieldSize","setEscapeProcessing","setPoolable","closeOnCompletion":return null;
                case "isPoolable","isCloseOnCompletion":return false;
                default:throw unsupported(n);
                    }
                }
            });
            statements.add(created);
            return created;
        }
        DatabaseMetaData metadata() {
            return proxy(DatabaseMetaData.class,(n,a)->switch(n) {
                case "getConnection"->conn;
                case "getURL"->url;
                case "getUserName"->"";
                case "getDatabaseProductName","getDriverName"->"AntiqSQL";
                case "getDatabaseProductVersion"->"1.0";
                case "getDriverVersion"->"0.1";
                case "getDriverMajorVersion","getDatabaseMajorVersion"->1;
                case "getDriverMinorVersion","getDatabaseMinorVersion"->0;
                case "getJDBCMajorVersion"->4;
                case "getJDBCMinorVersion"->2;
                case "getIdentifierQuoteString"->" ";
                case "getSearchStringEscape"->"\\";
                case "getMaxTableNameLength"->8;
                case "getMaxColumnNameLength"->10;
                case "getMaxColumnsInTable"->15;
                case "getMaxStatementLength"->254;
                case "getMaxRowSize"->255;
                case "getDefaultTransactionIsolation"->0;
                case "storesUpperCaseIdentifiers","supportsOuterJoins","supportsLimitedOuterJoins","supportsColumnAliasing","supportsGroupBy","allTablesAreSelectable"->true;
                case "getTables"->tables((String)a[2]);
                case "getColumns"->columns((String)a[2],(String)a[3]);
                case "getTypeInfo"->typeInfo();
                case "getSchemas"->result(table("TABLE_SCHEM,TABLE_CATALOG"));
                case "getCatalogs"->result(table("TABLE_CAT"));
                case "getTableTypes"-> {
                    Table t=table("TABLE_TYPE");t.rows.add(new Object[] {
                        "TABLE"
                    });yield result(t);
                }
                case "getProcedures"->result(table("PROCEDURE_CAT,PROCEDURE_SCHEM,PROCEDURE_NAME,RESERVED1,RESERVED2,RESERVED3,REMARKS,PROCEDURE_TYPE,SPECIFIC_NAME"));
                case "getProcedureColumns"->result(table("PROCEDURE_CAT,PROCEDURE_SCHEM,PROCEDURE_NAME,COLUMN_NAME,COLUMN_TYPE,DATA_TYPE,TYPE_NAME,PRECISION,LENGTH,SCALE,RADIX,NULLABLE,REMARKS,COLUMN_DEF,SQL_DATA_TYPE,SQL_DATETIME_SUB,CHAR_OCTET_LENGTH,ORDINAL_POSITION,IS_NULLABLE,SPECIFIC_NAME"));
                case "getFunctions"->result(table("FUNCTION_CAT,FUNCTION_SCHEM,FUNCTION_NAME,REMARKS,FUNCTION_TYPE,SPECIFIC_NAME"));
                case "getFunctionColumns"->result(table("FUNCTION_CAT,FUNCTION_SCHEM,FUNCTION_NAME,COLUMN_NAME,COLUMN_TYPE,DATA_TYPE,TYPE_NAME,PRECISION,LENGTH,SCALE,RADIX,NULLABLE,REMARKS,CHAR_OCTET_LENGTH,ORDINAL_POSITION,IS_NULLABLE,SPECIFIC_NAME"));
                case "getPrimaryKeys"->result(table("TABLE_CAT,TABLE_SCHEM,TABLE_NAME,COLUMN_NAME,KEY_SEQ,PK_NAME"));
                case "getIndexInfo"->result(table("TABLE_CAT,TABLE_SCHEM,TABLE_NAME,NON_UNIQUE,INDEX_QUALIFIER,INDEX_NAME,TYPE,ORDINAL_POSITION,COLUMN_NAME,ASC_OR_DESC,CARDINALITY,PAGES,FILTER_CONDITION"));
                case "getImportedKeys","getExportedKeys","getCrossReference"->result(table("PKTABLE_CAT,PKTABLE_SCHEM,PKTABLE_NAME,PKCOLUMN_NAME,FKTABLE_CAT,FKTABLE_SCHEM,FKTABLE_NAME,FKCOLUMN_NAME,KEY_SEQ,UPDATE_RULE,DELETE_RULE,FK_NAME,PK_NAME,DEFERRABILITY"));
                case "getSQLKeywords","getNumericFunctions","getStringFunctions","getSystemFunctions","getTimeDateFunctions","getExtraNameCharacters","getCatalogTerm","getSchemaTerm","getProcedureTerm","getCatalogSeparator"->"";default-> {
                    Method m=Arrays.stream(DatabaseMetaData.class.getMethods()).filter(x->x.getName().equals(n)).findFirst().orElseThrow();if(m.getReturnType()==boolean.class)yield false;if(m.getReturnType()==int.class)yield 0;throw unsupported(n);
                }
            });
        }
        // Native declaration syntax, independent of projected result metadata.
        ResultSet typeInfo() {
            Table t=table("TYPE_NAME,DATA_TYPE,PRECISION,LITERAL_PREFIX,LITERAL_SUFFIX,CREATE_PARAMS,NULLABLE,CASE_SENSITIVE,SEARCHABLE,UNSIGNED_ATTRIBUTE,FIXED_PREC_SCALE,AUTO_INCREMENT,LOCAL_TYPE_NAME,MINIMUM_SCALE,MAXIMUM_SCALE,SQL_DATA_TYPE,SQL_DATETIME_SUB,NUM_PREC_RADIX");
            for(int i=0;i<t.cols.size();i++) {
                Col c=t.cols.get(i);
                int type=switch(c.name()) {
                    case "NULLABLE","SEARCHABLE","MINIMUM_SCALE","MAXIMUM_SCALE" -> Types.SMALLINT;
                    case "CASE_SENSITIVE","UNSIGNED_ATTRIBUTE","FIXED_PREC_SCALE","AUTO_INCREMENT" -> Types.BOOLEAN;
                    default -> c.type();
                };
                t.cols.set(i,new Col(c.name(),type,c.width()));
            }
            short nullable=DatabaseMetaData.typeNullable;
            short searchable=DatabaseMetaData.typeSearchable;
            // JDBC requires ordering by DATA_TYPE, then closest native match.
            t.rows.add(new Object[]{"INT",Types.SMALLINT,5,null,null,null,nullable,false,searchable,false,false,false,null,(short)0,(short)0,null,null,10});
            t.rows.add(new Object[]{"INT AUTO",Types.SMALLINT,5,null,null,null,nullable,false,searchable,false,false,true,null,(short)0,(short)0,null,null,10});
            t.rows.add(new Object[]{"REAL",Types.REAL,10,null,null,null,nullable,false,searchable,false,false,false,null,null,null,null,null,10});
            t.rows.add(new Object[]{"CHAR",Types.VARCHAR,252,"'","'","length",nullable,true,searchable,null,false,false,null,null,null,null,null,null});
            return result(t);
        }
        List<String> names()throws SQLException {
            List<String> names=new ArrayList<>();
            for(String l:run(".SCHEMA").text) {
                var m=java.util.regex.Pattern.compile("^\\s+([A-Z0-9_]{1,8})\\s*SCH\\s+\\d+").matcher(l);
                if(m.find())names.add(m.group(1));
            }return names;
        }
        ResultSet tables(String p)throws SQLException {
            Table t=table("TABLE_CAT,TABLE_SCHEM,TABLE_NAME,TABLE_TYPE,REMARKS,TYPE_CAT,TYPE_SCHEM,TYPE_NAME,SELF_REFERENCING_COL_NAME,REF_GENERATION");
            for(String name:names())if(match(name,p))t.rows.add(new Object[] {
                null,null,name,"TABLE",null,null,null,null,null,null
            });
            return result(t);
        }
        ResultSet columns(String p,String cp)throws SQLException {
            Table t=table("TABLE_CAT,TABLE_SCHEM,TABLE_NAME,COLUMN_NAME,DATA_TYPE,TYPE_NAME,COLUMN_SIZE,BUFFER_LENGTH,DECIMAL_DIGITS,NUM_PREC_RADIX,NULLABLE,REMARKS,COLUMN_DEF,SQL_DATA_TYPE,SQL_DATETIME_SUB,CHAR_OCTET_LENGTH,ORDINAL_POSITION,IS_NULLABLE,SCOPE_CATALOG,SCOPE_SCHEMA,SCOPE_TABLE,SOURCE_DATA_TYPE,IS_AUTOINCREMENT,IS_GENERATEDCOLUMN");
            for(String name:names())if(match(name,p))for(String l:run(".SCHEMA "+name).text) {
                var m=java.util.regex.Pattern.compile("^\\s*(\\d+)\\s+(\\S+)\\s+(INT\\*?|REAL|CHAR)\\s+(\\d+)\\s+(\\d+)\\s*$").matcher(l);
                if(!m.matches()||!match(m.group(2),cp))continue;
                String k=m.group(3);
                int type=k.startsWith("INT")?Types.SMALLINT:k.equals("REAL")?Types.REAL:Types.VARCHAR;
                int size=type==Types.VARCHAR?Integer.parseInt(m.group(4))-1:type==Types.SMALLINT?5:10;
                // Intentional catalog metadata compatibility workaround.
                // INT AUTO and REAL accept no size parameter in AntiqSQL DDL.
                // DataGrip generated INT AUTO(5) and REAL(10) with positive sizes,
                // and INT AUTO(0) and REAL(0) with SQL NULL. getTypeInfo() with
                // NULL CREATE_PARAMS did not change that behavior. A COLUMN_SIZE
                // of -1 suppresses the parentheses (live verified 2026-12-28).
                // This is observed, potentially undocumented client behavior,
                // not standard JDBC precision semantics. Other clients are untested.
                // Keep actual precision in getTypeInfo() and ResultSetMetaData.
                t.rows.add(new Object[] {
                    null,null,name,m.group(2),type,k.equals("INT*")?"INT AUTO":k,(k.equals("INT*")||k.equals("REAL"))?-1:size,null,null,10,DatabaseMetaData.columnNullable,null,null,null,null,type==Types.VARCHAR?size:null,Integer.parseInt(m.group(1)),"YES",null,null,null,null,k.endsWith("*")?"YES":"NO","NO"
                });
            }return result(t);
        }
    }
    static String literal(Object v)throws SQLException {
        if(v==null)return "NULL";
        if(v instanceof Boolean b)return b?"1":"0";
        if(v instanceof Number) {
            try {
                return new BigDecimal(v.toString()).toPlainString();
            }catch(NumberFormatException e) {
                throw new SQLException("Invalid numeric parameter","22003",e);
            }
        }if(v instanceof String x) {
            if(x.indexOf(39)>=0||x.indexOf(10)>=0||x.indexOf(13)>=0||x.indexOf(0)>=0||x.indexOf(155)>=0)throw new SQLException("Unsupported character in string parameter","22000");
            return "'"+x+"'";
        }throw unsupported("Parameter type "+v.getClass().getName());
    }
    static String bind(String sql,Map<Integer,String> p)throws SQLException {
        sql=normalize(sql);
        StringBuilder b=new StringBuilder();
        char quote=0;
        int i=0;
        for(int j=0;j<sql.length();j++) {
            char c=sql.charAt(j);
            if(quote!=0) {
                b.append(c);
                if(c==quote) {
                    if(j+1<sql.length()&&sql.charAt(j+1)==quote)b.append(sql.charAt(++j));
                    else quote=0;
                }
            }else if(c==39||c==34) {
                quote=c;
                b.append(c);
            }else if(c=='?') {
                String v=p.get(++i);
                if(v==null)throw new SQLException("Missing parameter "+i,"07001");
                b.append(v);
            }else b.append(c);
        }for(int k:p.keySet())if(k>i)throw new SQLException("Invalid parameter index","07009");
        return b.toString();
    }
    static boolean match(String s,String p) {
        if(p==null)return true;
        StringBuilder b=new StringBuilder();
        for(char c:p.toUpperCase(Locale.ROOT).toCharArray())b.append(c=='%'?".*":c=='_'?".":java.util.regex.Pattern.quote(String.valueOf(c)));
        return s.matches(b.toString());
    }
    static Table table(String names) {
        Table t=new Table();
        for(String n:names.split(",")) {
            int type=Set.of("DATA_TYPE","COLUMN_SIZE","BUFFER_LENGTH","DECIMAL_DIGITS","NUM_PREC_RADIX","NULLABLE","SQL_DATA_TYPE","SQL_DATETIME_SUB","CHAR_OCTET_LENGTH","ORDINAL_POSITION","PRECISION","LENGTH").contains(n)?Types.INTEGER:Set.of("KEY_SEQ","UPDATE_RULE","DELETE_RULE","DEFERRABILITY","SOURCE_DATA_TYPE","PROCEDURE_TYPE","FUNCTION_TYPE","COLUMN_TYPE","SCALE","RADIX","TYPE").contains(n)?Types.SMALLINT:n.equals("NON_UNIQUE")?Types.BOOLEAN:Set.of("CARDINALITY","PAGES").contains(n)?Types.BIGINT:Types.VARCHAR;
            t.cols.add(new Col(n,type,type==Types.VARCHAR?255:10));
        }return t;
    }
    static ResultSet result(Table t) {
        return proxy(ResultSet.class,new Call() {
            int pos=-1;boolean nul,closed;public Object call(String n,Object[] a)throws Throwable {
                if(closed&&!n.equals("close")&&!n.equals("isClosed"))throw new SQLException("Closed result set");switch(n) {
                    case "next":return ++pos<t.rows.size();
                case "close":closed=true;return null;
                case "isClosed":return closed;
                case "wasNull":return nul;
                case "getMetaData":return resultMeta(t);
                case "findColumn":return index(t,a[0])+1;
                case "getRow":return pos+1;
                case "getType":return ResultSet.TYPE_FORWARD_ONLY;
                case "getConcurrency":return ResultSet.CONCUR_READ_ONLY;
                case "getWarnings","getStatement":return null;
                case "clearWarnings":return null;
                case "isBeforeFirst":return pos<0;
                case "isAfterLast":return pos>=t.rows.size();
                case "isFirst":return pos==0;
                case "isLast":return pos==t.rows.size()-1;
                case "getFetchSize":return 0;
                case "setFetchSize":return null;
                }if(n.startsWith("get")&&a.length>0) {
                    if(pos<0||pos>=t.rows.size())throw new SQLException("Cursor not on row");Object v=t.rows.get(pos)[index(t,a[0])];nul=v==null;String s=v==null?"0":v.toString();try {
                        return switch(n) {
                            case "getObject"-> {
                                if(a.length>1&&a[1] instanceof Class<?> k&&v!=null&&!k.isInstance(v))throw unsupported("getObject conversion");yield v;
                            }
                case "getString","getNString"->v==null?null:s;
                case "getInt"->NumericConversions.decimal(s).setScale(0,RoundingMode.DOWN).intValueExact();
                case "getShort"->NumericConversions.decimal(s).setScale(0,RoundingMode.DOWN).shortValueExact();
                case "getLong"->NumericConversions.decimal(s).setScale(0,RoundingMode.DOWN).longValueExact();
                case "getByte"->NumericConversions.decimal(s).setScale(0,RoundingMode.DOWN).byteValueExact();
                case "getFloat"->Float.parseFloat(s);
                case "getDouble"->Double.parseDouble(s);
                case "getBigDecimal"->v==null?null:new BigDecimal(s);
                case "getBoolean"->!s.equals("0")&&!s.equalsIgnoreCase("false");default->throw unsupported(n);
                        };
                    }catch(ArithmeticException|NumberFormatException e) {
                        throw new SQLException("Numeric conversion failed","22003",e);
                    }
                }throw unsupported(n);
            }
        });
    }
    static int index(Table t,Object a)throws SQLException {
        if(a instanceof Integer i&&i>=1&&i<=t.cols.size())return i-1;
        for(int i=0;i<t.cols.size();i++)if(t.cols.get(i).name().equalsIgnoreCase(a.toString()))return i;
        throw new SQLException("Unknown column "+a);
    }
    static ResultSetMetaData resultMeta(Table t) {
        return proxy(ResultSetMetaData.class,(n,a)-> {
            if(n.equals("getColumnCount"))return t.cols.size();Col c=t.cols.get(index(t,a[0]));return switch(n) {
                case "getColumnName","getColumnLabel"->c.name();
                case "getColumnType"->c.type();
                case "getColumnTypeName"->c.type()==Types.SMALLINT?"INT":c.type()==Types.REAL?"REAL":c.type()==Types.INTEGER?"INTEGER":c.type()==Types.BIGINT?"BIGINT":c.type()==Types.BOOLEAN?"BOOLEAN":"CHAR";
                case "getColumnClassName"->c.type()==Types.SMALLINT?"java.lang.Short":c.type()==Types.REAL?"java.math.BigDecimal":c.type()==Types.INTEGER?"java.lang.Integer":c.type()==Types.BIGINT?"java.lang.Long":c.type()==Types.BOOLEAN?"java.lang.Boolean":"java.lang.String";
                case "getPrecision","getColumnDisplaySize"->c.width();
                case "getScale"->0;
                case "isNullable"->ResultSetMetaData.columnNullableUnknown;
                case "isSigned"->c.type()!=Types.VARCHAR;
                case "isReadOnly","isSearchable"->true;
                case "isAutoIncrement","isWritable","isDefinitelyWritable","isCurrency"->false;
                case "isCaseSensitive"->c.type()==Types.VARCHAR;
                case "getTableName","getSchemaName","getCatalogName"->"";default->throw unsupported(n);
            };
        });
    }
}
