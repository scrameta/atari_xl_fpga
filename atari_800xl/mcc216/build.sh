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

my $name="mcc216";

#variants...
my $SVIDEO = 1;
my $VGA = 2;

#Added like this to the generated qsf
#set_parameter -name TV 1

my %variants = 
(
#	"SIMPLE" =>
#	{
#		"TV" => $PAL,
#		"SCANDOUBLE" => 0,
#		"VIDEO" => $VGA,
#		"internal_ram" => 16384,
#		"internal_rom" => 1,
#		"ext_clock" => 0
#	},
	"SVIDEO" => 
	{
		"VIDEO" => $SVIDEO,
		"internal_ram" => 0,
		"internal_rom" => 0,
		"ext_clock" => 0
	},
	"VGA" =>
	{
		"VIDEO" => $VGA,
		"internal_ram" => 0,
		"internal_rom" => 0,
		"ext_clock" => 0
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
	`cp atari800core_mcc.vhd $dir`;
	`cp switch_pal_ntsc.vhd $dir`;
	`cp ntsc.mif  pal.mif $dir`;
	`cp *pll*.* $dir`;
	`cp *clkctrl*.* $dir`;
	`cp ../mcc_common/*remote_update*.* $dir`;
	`cp ../mcc_common/*delayed_reconfig*.* $dir`;
	`cp sdram_ctrl_3_ports.v $dir`;
	`cp zpu_rom* $dir`;
	`cp atari800core.sdc $dir`;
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
	mkdir "./$dir/common/components/usbhostslave";
	`cp ../common/rtl/components/usbhostslave/trunk/RTL/*/*.v ./$dir/common/components/usbhostslave`;
	`cp ../common/rtl/zpu/* ./$dir/common/zpu`;
	`cp ./svideo/* ./$dir/svideo`;

	# From here on everything is in $dir, so it can run beside the other variants
	my $pid = fork();
	die "fork failed: $!" if (not defined $pid);
	if ($pid)
	{
		$running++;
		next;
	}

	chdir $dir;
	`../makeqsf ../atari800core.qsf ./svideo ./common/a8core ./common/pokeymax ./common/pokeymax/*/ ./common/components ./common/zpu ./common/components/usbhostslave`;

	foreach my $key (sort keys %{$variants{$variant}})
	{
		my $val = $variants{$variant}->{$key};
		`echo set_parameter -name $key $val >> atari800core.qsf`;
	}

	`quartus_sh --flow compile atari800core > build.log 2> build.err`;

	`quartus_cpf --convert ../output_file.cof`;
	my $vga = 1;
	if ($variant =~ /SVIDEO/)
	{
		$vga = 0;
	}
	
	##TODO - generate automated version number
	#my $version = `svn info  | grep Revision: | cut -d' ' -f 2`;
	#chomp $version;
	#$version = `date +%y%m`;
	#my $version2 = `date +%d`;
	#chomp $version;
	#chomp $version2;
	my $version = `../../mcc_common/version.pl`;
	my $cmd = "wine ../rbf2arg/rbf2arg.exe $vga A $version \"Atari 800XL $variant\" output_files/atari800core.rbf output_files/atari800core_$variant.arg";
	print "Running $cmd\n";
	`$cmd`;
	
	my $status = `grep -h "Flow Status" output_files/*.flow.rpt 2> /dev/null`;
	$status =~ s/^[;\s]*Flow Status\s*;\s*//;
	$status =~ s/[;\s]*$//;
	$status = "no flow report, see build.log" if ($status eq "");
	print "Done $variant of $name: $status\n";
	exit 0;
}

while (wait() != -1) {}


#--for the MCC216 S-Video
#--rbf2arg 0 A <version.revison> "description" <filename.rbf> <filename.arg>
#--for the MCC216 VGA
#--rbf2arg 1 A <version.revison> "description" <filename.rbf> <filename.arg>


