#!/usr/bin/perl -w

my $stagedir = "z:\\Staging";
my $sourceimage = "z:\\dos\\dos2.5\\Dos25Fixed.atr";
my $atrfs = "z:\\Compilertools\\atrfs-windows-amd64.exe";
my $buildarena = "z:\\temp\\buildarena";
my $final = "z:\\Diskettes\\";

die "Must run from AntiqSQL top level directory." unless ( -d "Source" and -d "Build" and -d "Output");

die "Argument error: need a distribution name.  (AntiqSQL, Tests, etc..)" unless @ARGV > 0;
my $diskName = $ARGV[0];

my @files = ();
opendir(SD, $stagedir) || die "Cannot open staging directory $stagedir: $!";
while(my $fh = readdir(SD))
{
	next if ( $fh =~ /^\./);
	my $fullpath = $stagedir . "\\" . $fh;
	next unless (-f $fullpath);
	push @files, uc($fullpath);
}

closedir(SD);

print "Clearing $buildarena\\* for $diskName...\n";
system("del $buildarena\\* /q");

print "Getting source image $sourceimage ...\n";
system("copy \"$sourceimage\" \"$buildarena\\disk01.atr\"");

die unless (-f $buildarena . "\\disk01.atr");

my $cnt=1;
my $cnt_padded;
my $n_padded;
my $status;
$|=1;
for my $file (@files) 
{
	$file =~ m/(\w+\.\w+)$/;
	print ".";
	my $n = $cnt+1;
	$cnt_padded = sprintf('%02d', $cnt);
	$n_padded   = sprintf('%02d', $n);
	my $cmd = "$atrfs add $file if=$buildarena\\disk$cnt_padded.atr of=$buildarena\\disk$n_padded.atr";
	$status = system("$cmd >NUL");
    die "atrfs failed\n$cmd" unless ($status == 0);
	$cnt = $n;
}
print "\n";
my $lastBuildName = "$buildarena\\disk$n_padded.atr";
die "\nFailed\n" unless (-f $lastBuildName);

my ($sec,$min,$hour,$mday,$mon,$year,$wday,$yday,$isdst) =
                                            localtime(time);
my $finalName = sprintf('%s%s%04d%02d%02d_%02d%02d.atr', $final, $diskName, $year+1900, $mon+1, $mday, $hour, $min);
system("copy $lastBuildName $finalName");

die "\nFailed to write\n" unless (-f $finalName);
print "$finalName written.\n";

chdir("Build") or die "Can't find Build directory";
unlink glob("*$diskName*.atr");
system("copy $finalName .");
chdir("..");

