package org.antiqsql.jdbc;
import java.math.BigDecimal;
final class NumericConversions {
    static BigDecimal decimal(String value) { return new BigDecimal(value); }
}
