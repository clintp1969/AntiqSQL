"""Synchronous AntiqSQL client; optional typed results, Python 3 standard library."""
import argparse
import re
import socket
from decimal import Decimal, InvalidOperation
from dataclasses import dataclass, field


@dataclass
class Table:
    columns: list
    rows: list = field(default_factory=list)


def descriptor(line):
    if not re.fullmatch(r'\*T(?:[12]|3-\d+)(?:,(?:[12]|3-\d+))*', line):
        raise ValueError('Invalid column descriptor: ' + line)
    return [(int(x[0]), int(x[2:]) if x.startswith('3-') else None)
            for x in line[2:].split(',')]


def fields(line):
    """CSV fields with quoting retained (NULL differs from quoted empty CHAR)."""
    pattern = re.compile(r'(?:"((?:[^"]|"")*)"|([^",]*))(,|$)')
    pos = 0
    result = []
    while True:
        m = pattern.match(line, pos)
        if not m:
            raise ValueError('Malformed CSV row')
        quoted = m[1] is not None
        result.append((m[1].replace('""', '"') if quoted else m[2], quoted))
        if not m[3]:
            return result
        pos = m.end()


def typed_row(line, columns):
    values = fields(line)
    if len(values) != len(columns):
        raise ValueError('CSV field count differs from descriptor')
    result = []
    for (value, quoted), (_, kind, _) in zip(values, columns):
        if not quoted and value == '':
            result.append(None)
        elif kind == 1:
            result.append(int(value))
        elif kind == 2:
            result.append(Decimal(value))
        else:
            result.append(value)
    return tuple(result)


def response(stream, typed=False, emit=print):
    tables = []
    pending = None
    active = None
    for raw in stream:
        line = raw.rstrip(b'\r\n').decode('ascii', errors='backslashreplace')
        if line == 'SQL>':
            if pending is not None or active is not None:
                raise ValueError('Incomplete table response')
            return tables
        if not typed:
            emit(line)
            continue
        if pending is not None:
            names = [v for v, _ in fields(line)]
            if len(names) != len(pending):
                raise ValueError('Heading count differs from descriptor')
            active = Table([(n, k, w) for n, (k, w) in zip(names, pending)])
            tables.append(active)
            pending = None
        elif active is not None:
            if re.fullmatch(r'--- \d+ rows returned ---', line):
                emit(line)
                active = None
            else:
                active.rows.append(typed_row(line, active.columns))
        elif line.startswith('*T'):
            pending = descriptor(line)
        else:
            emit(line)
    raise EOFError('Connection closed before ready marker')


def drain(stream):
    """After .BYE/.QUIT/.NET: read the server's reply until it closes the connection.

    Closing before reading it can leave the reply buffered for the next client.
    """
    try:
        for _ in stream:
            pass
    except OSError:
        pass


def send(sock, command):
    data = command.encode('ascii')
    if not data or len(data) > 254 or b'\r' in data or b'\n' in data:
        raise ValueError('Enter one ASCII command of 1-254 bytes')
    sock.sendall(data + b'\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('host')
    parser.add_argument('sql', nargs='?')
    parser.add_argument('--timeout', type=float, default=120)
    parser.add_argument('--typed', action='store_true', help='Decode table results using *T metadata')
    args = parser.parse_args()
    with socket.create_connection((args.host, 6502), args.timeout) as sock:
        with sock.makefile('rb') as stream:
            # Skip anything before the first ready marker, e.g. output an
            # earlier client left unread.
            response(stream, emit=lambda line: None)
            while True:
                try:
                    command = args.sql if args.sql is not None else input('SQL> ')
                except EOFError:
                    command = '.BYE'
                if not command.strip():
                    if args.sql is not None:
                        raise ValueError('Empty command')
                    continue
                send(sock, command)
                if command.strip().upper() in ('.BYE', '.QUIT', '.NET'):
                    drain(stream)
                    break
                for table in response(stream, typed=args.typed):
                    print(table.columns)
                    for row in table.rows:
                        print(row)
                if args.sql is not None:
                    send(sock, '.BYE')
                    drain(stream)
                    break


if __name__ == '__main__':
    try:
        main()
    except (OSError, EOFError, ValueError, InvalidOperation) as exc:
        raise SystemExit(str(exc))
