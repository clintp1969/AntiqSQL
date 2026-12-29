#!/usr/bin/perl -w

my $bold = "\e[1m";
my $reset = "\e[0m";
my $dim = "\e[2m";

sub unpack_atari_float {
    my ($bytes) = @_;
    die "Expected 6 bytes" unless defined $bytes && length($bytes) == 6;

    # Extract first byte as integer, remaining 5 bytes as 10 hex (BCD) digits
    my ($exp_byte, $digits) = unpack('C H10', $bytes);

    # Exponent byte of 0x00 represents zero
    return 0.0 if $exp_byte == 0;

    # Bit 7 is sign (1 = negative), lower 7 bits are excess-64 base-100 exponent
    my $sign = ($exp_byte & 0x80) ? -1 : 1;
    my $exp  = ($exp_byte & 0x7F) - 64;

    # Insert decimal point after the first two BCD digits (first byte of mantissa)
    my $mantissa = substr($digits, 0, 2) . '.' . substr($digits, 2);

    # Calculate final value: sign * mantissa * (100 ** exponent)
    return $sign * ($mantissa + 0) * (100 ** $exp);
}

sub schema {
	my($schemafile) = @_;
	
	open my $fh, '<:raw', $schemafile or die "Cannot open $schemafile: $!";
	local $/;
	my $data = <$fh>;
	close $fh;
	
    my ($magic, $version, $ncol, $enull, $stride, $nrows, $next_id, $reserved) =
        unpack('a2 C C C C v v a2', $data);

    my $schema = {
        version  => $version,
        ncol     => $ncol,
        enull    => $enull,     # null-bitmap bytes per row
        stride   => $stride,    # row data bytes (excludes status byte)
        nrows    => $nrows,
        next_id  => $next_id,
        columns  => [],
		bytes    => substr($data, 0, 12),
    };
	
	# 16 bytes per column, starting at offset 12
    for my $i (0 .. $ncol - 1) {
        my $off = 12 + $i * 16;
        my ($name, $type, $size, $col_offset, $flags, $col_reserved) =
            unpack('a10 C C C C a2', substr($data, $off, 16));

        $name =~ s/\s+$//;      # strip trailing spaces

		my %typeTab = ( 1 => "INT", 2 => "REAL", 3 => "CHAR");

        push @{$schema->{columns}}, {
			bytes   => substr($data, $off, 16),
            name    => $name,
            type    => $type,       # 1=INT 2=REAL 3=CHAR
			typeName=> $typeTab{$type},
            size    => $size,       # bytes: INT=2, REAL=6, CHAR(n)=n+1
            offset  => $col_offset, # byte offset within row data
            flags   => $flags,      # bit 0 = AUTO
            auto    => ($flags & 1) ? 1 : 0,
        };
    }
	
	return $schema;
}
sub getRows
{
	my($datafile, $schema) = @_;
	
	open my $fh, '<:raw', $datafile or die "Cannot open $datafile: $!";
	local $/;
	my $data = <$fh>;
	close $fh;
	
	my $offset = 0;
	my(@rows);
	while (length($data) > 0)
	{
		my $row = {
			offset  => $offset,
			nulls   => [],
			fields  => []
		};

		my $bytes = substr($data, 0, $schema->{stride}, "");	
		$row->{bytes} = $bytes;

		$row->{live}  = unpack("C", substr($bytes, 0, 1, ""));

		for(my $i = 0; $i<$schema->{enull}; $i++)
		{
			my $nullByte = unpack("C", substr($bytes, 0, 1, ""));
			push @{$row->{nulls}}, $nullByte;
		}
		
		for my $col (@{$schema->{columns}})
		{
			if ($col->{type} == 1 )
			{
				push(@{$row->{fields}}, unpack("C", substr($bytes, 0, 2, "")));
			}
			if ($col->{type} == 3 )
			{
				my $b = substr($bytes, 0, $col->{size}, "");
				my $str = unpack('C/a*', $b); 
				push(@{$row->{fields}}, $str);
			}
			if ($col->{type} == 2)
			{
				my $b = substr($bytes, 0, 6, "");
				push(@{$row->{fields}}, unpack_atari_float($b));
			}
		}
		push @rows, $row;
				
		$offset+=$schema->{stride};
	}
	return @rows;
}
sub AsHex
{
	my($bytes) = @_;
	
	my $out = "";
	
	my $toggle = 1;
	while(length($bytes) > 0)
	{
		my $b = unpack("C", substr($bytes, 0, 1, ""));
		if ( $toggle == 1 ) 
		{
			$a = $reset;
			$toggle=0;
		}
		else
		{
			$a = $dim;
			$toggle=1;
		}
		$out .= $a . sprintf("%02x", $b) . $reset;
	}
	
	$out .= $reset;
	return $out;
}

if (! @ARGV )
{
	print "Usage: $0 table.sch\n";
	exit;
}

my $path = $ARGV[0];
if ( ! -f $path )
{
	die "Can't find $path";
}
my $sch=schema($path);
$path =~ m/(\w+)\.SCH$/i;
my $table = uc($1);
printf("Table: $bold%06s$reset\n", $table);
printf("  Null bytes: %d  Stride size: %d  Rows: %d\n", $sch->{enull}, $sch->{stride}, $sch->{nrows});
printf("   Col Count: %d   Next Id: %d\n", $sch->{ncol}, $sch->{next_id});
printf("$bold    Column    Type  Offset  Size   Auto?$reset\n");
foreach my $c (@{$sch->{columns}})
{
	printf("%10s %d-%4s     %3d   %3d     %s\n", $c->{name}, $c->{type}, $c->{typeName}, $c->{offset}, $c->{size}, $c->{auto}?'Y':'-');
}
printf("--------------------------------------------\n");

$path =~ s/\.sch$/.dat/i;
my @rows = getRows($path, $sch);
foreach my $r (@rows)
{
	printf("     %s\n", AsHex($r->{bytes}));
	printf("%04x ", $r->{offset});
	printf("$bold");
	printf("%1d ", $r->{live});
	foreach my $nb (@{$r->{nulls}})
	{
		printf("%s ", scalar reverse(sprintf("%08b ", $nb)));
	}

	my $i=0;
	foreach my $c (@{$sch->{columns}}) 
	{
		my $data = @{$r->{fields}}[$i++];
		if ( $c->{type} == 3 )
		{
			printf("%-" . $c->{size} ."s ", $data);
		}
		else
		{
			printf("%6s ", $data);
		}
	}
	
	print "$reset\n";
}

