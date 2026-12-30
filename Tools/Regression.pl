#!/usr/bin/perl
use strict;
use warnings;
use IO::Socket::INET;

my $workArea = "Z:\\HostDrive\\"; 
if ( ! -d $workArea )
{
	die "\\workArea must be set to an H1 drive used by the test host";
}
my $testFiles = "C:\\github\\AntiqSQL\\Tests";
die "Test files area $testFiles does not exist and does not contain tests" unless (-d $testFiles and -f "$testFiles\\TESTSEL.SQL");

my $socket = IO::Socket::INET->new(
    PeerHost => '127.0.0.1',
    PeerPort => 6502,
    Proto    => 'tcp',
) or die "Cannot connect to server: $!\n";

sub read_response  {
	my($test, $fh) = @_;
	print "$test\n";
	my $line = 0;
	print $socket ".LOAD $test\n";
	while(my $response = <$socket>)
	{
	   last if ($response =~ /SQL>/ and $line > 0 );
	   print $fh "$response";
	   $line++;
	}
}

my @tests = sort
			grep { ! (/TESTRAND/ or /CARDDEMO/ or /CREATFAM/) }  # These are non-deterministic
			map { s/.*?(\w+\.SQL)$/$1/r } 
			glob("c:\\github\\AntiqSQL\\Tests\\*.SQL");

system("copy c:\\github\\AntiqSQL\\Tests\\*.* z:\\HostDrive\\");

$_ = <$socket>;   # Get the first prompt

open(my $fh, ">testoutput.txt") || die "Cannot open output file";

print scalar(localtime()) . "\n";
foreach my $test (@tests)
{
	read_response($test, $fh);
}

close($fh);
$socket->close();
print scalar(localtime()) . "\n";

system("diff testoutput.txt golden_tests.txt");

print "If not ok, please break.  Otherwise <enter> to purge temp files.";
$_=<>;

my @purge = qw ( XIMPOUT.CSV INVTEST.TXT LIMTEST.TXT INTREAL.TXT WIDEOUT.TXT SQLTEMP.TMP SQLTMP2.TMP SQLTMP3.TMP SQLTMP4.TMP );
foreach(@purge)
{
	if (-f "$workArea$_") {
		print "Purging $workArea$_\n";
		unlink("$workArea$_");
	}
}


