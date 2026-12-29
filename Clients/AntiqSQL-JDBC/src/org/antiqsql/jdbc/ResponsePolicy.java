package org.antiqsql.jdbc;
import java.util.Locale;
/** Unknown SQL diagnostics fail closed; known shell output is informational. */
final class ResponsePolicy {
    static boolean isError(String sql, String line) {
        String text = line.strip().toUpperCase(Locale.ROOT);
        if (text.isEmpty() || text.startsWith("---")) return false;
        if (text.matches(".*(?:NOT FOUND|TYPE MISMATCH|UNKNOWN COMMAND|TABLE EXISTS|DUPLICATE COLUMN|WRONG VALUE COUNT|DISK FULL|ERROR).*")) return true;
        String command = sql.stripLeading().toUpperCase(Locale.ROOT);
        if (command.startsWith(".PRINT ")) return false;
        if (command.startsWith(".SCHEMA") && (text.startsWith("TABLE") || text.matches(".*SCH +[0-9]+.*") || text.contains("FREE SECTORS") || text.matches("(?:VER:|NULLB:|NEXT_ID:|#|[0-9]+ +).*"))) return false;
        if (command.matches("\\.(DRIVE|TEMP)(?: .* )?" ) && text.matches(".*[A-Z][0-9]?:.*")) return false;
        return !text.matches("[0-9]+ ROWS IMPORTED");
    }
}
