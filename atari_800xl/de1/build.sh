#!/usr/bin/perl -w
use strict;

# ./build.sh ALL|LIST|variant [variants built at the same time, default 3]
# LIST only prints the variants, for ../buildall.sh
my $wanted_variant = shift @ARGV;
my $jobs = shift @ARGV;
$jobs = 3 if (not defined $jobs);
die "Usage: $0 ALL|LIST|variant [jobs]\n" unless ($jobs =~ /^[1-9][0-9]*$/);
$| = 1;
my $running = 0;

my $name="de1";

#variants...
my $PAL = 1;
my $NTSC = 0;

my $RGB = 1; # i.e. not scandoubled
my $VGA = 2;

#Added like this to the generated qsf
#set_parameter -name TV 1

my %variants = 
(
#	"PAL" => 
#	{
#		"TV" => $PAL
#	},
#	"NTSC" =>
#	{
#		"TV" => $NTSC
#	},
	"BOTH" =>
	{
		"TV" => 2,
		"GPIO" => 1
	},
	"PRIVATE" =>
	{
		"TV" => 2,
		"GPIO" => 2
	}
);

if (defined $wanted_variant and $wanted_variant eq "LIST")
{
	print "$_\n" foreach (sort keys %variants);
	exit 0;
}

if (not defined $wanted_variant or (not exists $variants{$wanted_variant} and $wanted_variant ne "ALL"))
{
	die "Provide variant of ALL or ".join ",",sort keys %variants;
}

foreach my $variant (sort keys %variants)
{
	next if ($wanted_variant ne $variant and $wanted_variant ne "ALL");

	# Wait for a free slot
	if ($running >= $jobs)
	{
		wait();
		$running--;
	}

	print "Building $variant of $name\n";

	my $dir = "build_$variant";
	`rm -rf $dir`;
	mkdir $dir;
	`cp atari800core_de1.vhd $dir`;
	`cp *pll*.* $dir`;
	`cp *.v $dir`;
	`cp *.vhd* $dir`;
	`cp atari800core.sdc $dir`;
	`mkdir $dir/common`;
	`mkdir $dir/common/a8core`;
	`mkdir $dir/common/components`;
	`mkdir $dir/common/zpu`;
	`cp ../common/rtl/a8core/* ./$dir/common/a8core`;
	`cp ../common/rtl/pokeymax/pokey/pokey.vhdl ../common/rtl/pokeymax/pokey/pokey_[!m]*.vhdl ./$dir/common/a8core`;
	`cp ../common/rtl/components/* ./$dir/common/components`;
	`cp ../common/rtl/zpu/* ./$dir/common/zpu`;

	# From here on everything is in $dir, so it can run beside the other variants
	my $pid = fork();
	die "fork failed: $!" if (not defined $pid);
	if ($pid)
	{
		$running++;
		next;
	}

	chdir $dir;
	`../makeqsf ../atari800core.qsf ./common/a8core ./common/components ./common/zpu`;
	`cat ../atari800core.qsf_$variant >> atari800core.qsf`;

	foreach my $key (sort keys %{$variants{$variant}})
	{
		my $val = $variants{$variant}->{$key};
		`echo set_parameter -name $key $val >> atari800core.qsf`;
	}

	`quartus_sh --flow compile atari800core > build.log 2> build.err`;

	`quartus_cpf --convert ../output_file.cof`;
	
	my $status = `grep -h "Flow Status" output_files/*.flow.rpt 2> /dev/null`;
	$status =~ s/^[;\s]*Flow Status\s*;\s*//;
	$status =~ s/[;\s]*$//;
	$status = "no flow report, see build.log" if ($status eq "");
	print "Done $variant of $name: $status\n";
	exit 0;
}

while (wait() != -1) {}

