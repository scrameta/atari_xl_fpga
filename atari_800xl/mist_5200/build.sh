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

my $name="mist 5200";

#variants...
my $NTSC = 0;

my $RGB = 1; # i.e. not scandoubled
my $VGA = 2;

#Added like this to the generated qsf
#set_parameter -name TV 1

my %variants = 
(
	"NTSC_Normal" =>
	{
		csync => '0'
	},
	"NTSC_CompositeSync" =>
	{
		csync => '1'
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
	`cp atari5200core_mist.vhd $dir`;
	`cp *pll*.* $dir`;
	`cp *mist_sector*.* $dir`;
	`cp *.v $dir`;
	`cp *.vhdl $dir`;
	`cp zpu_rom.vhdl $dir`;
	`cp atari5200core.sdc $dir`;
	`mkdir $dir/common`;
	`mkdir $dir/common/a8core`;
	`mkdir $dir/common/components`;
	`mkdir $dir/common/zpu`;
	`cp ../common/rtl/a8core/* ./$dir/common/a8core`;
	`cp -r ../common/rtl/pokeymax ./$dir/common`;
	`rm -r ./$dir/common/pokeymax/tb_* ./$dir/common/pokeymax/SID/investigation ./$dir/common/pokeymax/AMY/core_development ./$dir/common/pokeymax/AMY/amy1_core_flat.vhd ./$dir/common/pokeymax/AMY/amy1_dpram_sim.vhd`;
	`rm ./$dir/common/a8core/atari800core_helloworld.vhd`;
	`rm ./$dir/common/a8core/atari800nx_core_simple_sdram.vhd`;
	`rm ./$dir/common/a8core/atari800xl.vhd`;
	`rm ./$dir/common/a8core/internalromram_fast.vhd`;
	`rm ./$dir/common/a8core/internalromram_simple.vhd`;
	`cp -r ../common/rtl/components/* ./$dir/common/components`;
	`mv ./$dir/common/components/*cyclone3/* ./$dir/common/components/`;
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
	`../makeqsf ../atari5200core.qsf ./common/a8core ./common/pokeymax ./common/pokeymax/*/ ./common/components ./common/zpu`;

	foreach my $key (sort keys %{$variants{$variant}})
	{
		my $val = $variants{$variant}->{$key};
		`echo set_parameter -name $key $val >> atari5200core.qsf`;
	}

	`quartus_sh --flow compile atari5200core > build.log 2> build.err`;

	`quartus_cpf --convert ../output_file.cof`;
	
	my $status = `grep -h "Flow Status" output_files/*.flow.rpt 2> /dev/null`;
	$status =~ s/^[;\s]*Flow Status\s*;\s*//;
	$status =~ s/[;\s]*$//;
	$status = "no flow report, see build.log" if ($status eq "");
	print "Done $variant of $name: $status\n";
	exit 0;
}

while (wait() != -1) {}

