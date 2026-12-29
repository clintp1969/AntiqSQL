#!/usr/bin/perl
use strict;
use warnings;
use IO::Socket::INET;
use IO::Select;
use Text::CSV;
use Socket qw(MSG_PEEK);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

sub is_socket_alive {
    my ($sock) = @_;
    return 0 unless defined $sock && defined $sock->connected;

    my $sel = IO::Select->new($sock);
    if ($sel->can_read(0)) {
        my $buf = '';
        my $res = recv($sock, $buf, 1, MSG_PEEK);
        # 0 bytes read (empty string) means remote end sent FIN (EOF)
        return 0 if !defined($res) || length($buf) == 0;
    }
    return 1;
}

{
    my $count = 0;
    sub busy {
        my $spinner = "|/-\\";
        my $char    = substr($spinner, $count++ % length($spinner), 1);
        print "$char\b";
    }
}

sub format_elapsed {
    my ($elapsed) = @_;

    my $total_ms = int($elapsed * 1000 + 0.5);
    my $min      = int($total_ms / 60_000);
    my $sec      = int(($total_ms % 60_000) / 1000);
    my $ms       = $total_ms % 1000;

    return sprintf("%02d:%02d.%03d Elapsed", $min, $sec, $ms);
}

sub parse_decimals {
    # Returns length of left part (including sign), right part, decimal flag, minus flag
    my ($num) = @_;

    if (defined $num && $num =~ /^([+-]?\d*)(?:\.(\d*))?$/) {
        my ($raw_left, $raw_right) = ($1, $2);

        # Ensure at least one digit exists overall (rejects '.', '-', etc.)
        return (0, 0, 0, 0) unless $raw_left =~ /\d/ || (defined $raw_right && $raw_right ne '');

        my $left  = ($raw_left eq '' || $raw_left eq '-' || $raw_left eq '+') ? "${raw_left}0" : $raw_left;
        my $right = $raw_right // '';

        return (
            length($left),
            length($right),
            length($right) > 0 ? 1 : 0,
            $num < 0 ? 1 : 0
        );
    }

    return (0, 0, 0, 0);
}

sub process_table {
    my (@lines) = @_;

    s/[\r\n]+$// for @lines;

    my $tline   = substr(shift(@lines), 2);  # Strip leading '*T'
    my $headers = shift(@lines);
    my $total   = pop(@lines);

    my $csv = Text::CSV->new({ binary => 1, auto_diag => 1, blank_is_undef => 1 });
    my @table;

    foreach my $line (@lines) {
        if ($csv->parse($line)) {
            my @fields = $csv->fields();
            push @table, \@fields;
        }
        else {
            warn "CSV parse error on line: " . $csv->error_diag() . "\n";
        }
    }

    my @tab_struct;
    my @thead = split(",", $tline);
    my @head  = split(",", $headers);

    for (my $i = 0; $i < @thead; $i++) {
        die "Invalid column definition: $thead[$i]\n"
            unless $thead[$i] =~ /^(\d+)(?:-(\d+))?/;

        push @tab_struct, {
            header => $head[$i],
            type   => $1,
            width  => $2,
            max    => length($head[$i]),
        };
    }

    return (\@tab_struct, \@table, \@thead, $total);
}

sub process_body {
    my ($tab_struct, $table, $thead, $total) = @_;
    my %decimal_struct;

    foreach my $fields (@{$table}) {
        for (my $i = 0; $i < @{$thead}; $i++) {
            my $val        = $fields->[$i];
            my $raw_length = defined($val) ? length($val) : 4;  # 4 for "null"

            if ($tab_struct->[$i]->{type} == 2) {  # Real / Numeric
                $decimal_struct{$i} //= { left => 0, right => 0, dec => 0, minus => 0, hasnull => 0 };
                my $dc = $decimal_struct{$i};

                if (!defined $val) {
                    $dc->{hasnull} = 1;
                }
                else {
                    my ($l, $r, $d, $m) = parse_decimals($val);
                    $dc->{left}  = $l if $l > $dc->{left};
                    $dc->{right} = $r if $r > $dc->{right};
                    $dc->{dec}   = $d if $d > $dc->{dec};
                    $dc->{minus} = $m if $m > $dc->{minus};
                }
            }
            else {
                $tab_struct->[$i]->{max} = $raw_length
                    if $raw_length > $tab_struct->[$i]->{max};
            }
        }
    }

    # Compute format strings after finalizing all column widths
    foreach my $d (keys %decimal_struct) {
        my $dc = $decimal_struct{$d};

        # Note: $dc->{left} already includes the sign character from parse_decimals
        my $totlen = $dc->{left} + $dc->{dec} + $dc->{right};
        $totlen = $tab_struct->[$d]->{max} if $tab_struct->[$d]->{max} > $totlen;
        $totlen = 4 if $dc->{hasnull} && $totlen < 4;

        $tab_struct->[$d]->{max} = $totlen;
        $dc->{format} = $dc->{dec}
            ? "%${totlen}.$dc->{right}f"
            : "%${totlen}d";
    }

    return ($tab_struct, $table, $total, \%decimal_struct);
}

sub print_border {
    my ($tab_struct, $left, $dash, $midconnector, $right) = @_;

    print $left;
    for (my $i = 0; $i < @{$tab_struct}; $i++) {
        print $dash x $tab_struct->[$i]->{max};
        print $midconnector if $i < @{$tab_struct} - 1;
    }
    print "$right\n";
}

sub print_table {
    my ($tab_struct, $table, $total, $decimal_struct) = @_;

    print_border($tab_struct, "\xDA", "\xC4", "\xC2", "\xBF");

    # Header
    print "\xB3";
    for (my $i = 0; $i < @{$tab_struct}; $i++) {
        my $max = $tab_struct->[$i]->{max};
        printf("%-${max}s\xB3", $tab_struct->[$i]->{header});
    }
    print "\n";

    print_border($tab_struct, "\xC3", "\xC4", "\xC5", "\xB4");

    # Body
    for my $row (@{$table}) {
        print "\xB3";
        for (my $i = 0; $i < @{$tab_struct}; $i++) {
            my $max = $tab_struct->[$i]->{max};
            my $val = $row->[$i];

            if (defined $val) {
                if ($tab_struct->[$i]->{type} == 2) {
                    printf($decimal_struct->{$i}->{format}, $val);
                }
                elsif ($tab_struct->[$i]->{type} == 1) {
                    printf("%${max}s", $val);
                }
                else {
                    printf("%-${max}s", $val);
                }
            }
            else {
                print "\e[2m";  # DIM
                if ($tab_struct->[$i]->{type} == 3) {
                    printf("%-${max}s", "null");
                }
                else {
                    printf("%${max}s", "null");
                }
                print "\e[0m";  # RESET
            }
            print "\xB3";
        }
        print "\n";
    }

    print_border($tab_struct, "\xC0", "\xC4", "\xC1", "\xD9");
    print "$total\n";
}

sub read_response {
    my ($sock, $noprint) = @_;
    my @batch;

    while (my $response = <$sock>) {
        last if !@batch && $response =~ /^SQL>/;

        if ((!@batch && $response =~ /^\*T/) || @batch) {
            push @batch, $response;
            busy();

            if ($response =~ /^--- \d+ rows returned ---/) {
                print " \b";  # Clear trailing spinner character
                my ($t, $b, $tot, $dc) = process_body(process_table(@batch));
                print_table($t, $b, $tot, $dc);
                @batch = ();
            }
        }
        else {
            print $response unless $noprint;
        }
    }
}

##
## MAIN
##

if (@ARGV == 0) {
    print "Usage: $0 host [sqlcommand]\n";
    exit 1;
}

my $host = $ARGV[0] or die "No hostname specified\n";

my $socket = IO::Socket::INET->new(
    PeerHost => $host,
    PeerPort => 6502,
    Proto    => 'tcp',
) or die "Cannot connect to server: $!\n";

$| = 1;
my $banner = <$socket>;
die "Didn't get initial prompt (got " . ($banner // 'EOF') . ")\n"
    unless defined $banner && $banner =~ /^SQL>/;

my $start;
while (1) {
    last unless is_socket_alive($socket);

    my $command = "";
    if (@ARGV > 1) {
        $command = $ARGV[1] . "\n";
        $start   = clock_gettime(CLOCK_MONOTONIC);
    }
    else {
        print "SQL>";
        while (my $line = <STDIN>) {
            if ($command eq "" && $line =~ /^\s*$/) {
                print "SQL>";
                next;
            }
            $line =~ s/\t/ /g;
            $command .= $line;
            last if $command =~ /^\s*\./ || $command =~ /;/;

            chomp $command;
            $command .= " ";
            print ">>>>";
        }

        if ($command ne "") {
            chomp $command;
            $command .= "\n";
        }
    }

    last unless $command;
    print $socket $command;
    read_response($socket);

    if (@ARGV > 1) {
        print $socket ".BYE\n";
        read_response($socket, 1);
        last;
    }
}

$socket->close();

if ($start) {
    my $et = clock_gettime(CLOCK_MONOTONIC) - $start;
    print format_elapsed($et) . "\n";
}
