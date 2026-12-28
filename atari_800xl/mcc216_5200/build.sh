#!/usr/bin/perl -w
use strict;

my $wanted_variant = shift @ARGV;

my $name="mcc216 5200";

#variants...
my $PAL = 1;
my $NTSC = 0;

my $SVIDEO = 1;
my $VGA = 2;

#Added like this to the generated qsf
#set_parameter -name TV 1

my %variants = 
(
#	"SIMPLE" =>
#	{
#		"TV" => $NTSC,
#		"SCANDOUBLE" => 0,
#		"VIDEO" => $VGA,
#		"internal_ram" => 16384,
#		"internal_rom" => 1,
#		"ext_clock" => 0
#	},
	"NTSC_SVIDEO" =>
	{
		"TV" => $NTSC,
		"SCANDOUBLE" => 0,
		"VIDEO" => $SVIDEO,
		"internal_ram" => 0,
		"internal_rom" => 0,
		"ext_clock" => 0
	},
	"NTSC_RGB" => 
	{
		"TV" => $NTSC,
		"SCANDOUBLE" => 0,
		"VIDEO" => $VGA,
		"internal_ram" => 0,
		"internal_rom" => 0,
		"ext_clock" => 0
	},
	"NTSC_VGA" => 
	{
		"TV" => $NTSC,
		"SCANDOUBLE" => 1,
		"VIDEO" => $VGA,
		"internal_ram" => 0,
		"internal_rom" => 0,
		"ext_clock" => 0
	}
);

if (not defined $wanted_variant or (not exists $variants{$wanted_variant} and $wanted_variant ne "ALL"))
{
	die "Provide variant of ALL or ".join ",",sort keys %variants;
}

foreach my $variant (sort keys %variants)
{
	next if ($wanted_variant ne $variant and $wanted_variant ne "ALL");
	print "Building $variant of $name\n";

	my $dir = "build_$variant";
	`rm -rf $dir`;
	mkdir $dir;
	`cp atari5200core_mcc.vhd $dir`;
	`cp *pll*.* $dir`;
	`cp ../mcc_common/*remote_update*.* $dir`;
	`cp ../mcc_common/*delayed_reconfig*.* $dir`;
	`cp sdram_ctrl_3_ports.v $dir`;
	`cp zpu_rom.vhdl $dir`;
	`cp atari5200core.sdc $dir`;
	`mkdir $dir/common`;
	`mkdir $dir/common/a8core`;
	`mkdir $dir/common/components`;
	`mkdir $dir/common/zpu`;
	`mkdir $dir/svideo`;
	`cp ../common/rtl/a8core/* ./$dir/common/a8core`;
	`cp -r ../common/rtl/pokeymax ./$dir/common`;
	`rm -r ./$dir/common/pokeymax/tb_* ./$dir/common/pokeymax/SID/investigation ./$dir/common/pokeymax/AMY/amy1_core_flat.vhd ./$dir/common/pokeymax/AMY/amy1_dpram_sim.vhd`;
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

	chdir $dir;
	`../makeqsf ../atari5200core.qsf ./svideo ./common/a8core ./common/pokeymax ./common/pokeymax/*/ ./common/components ./common/zpu ./common/components/usbhostslave`;

	foreach my $key (sort keys %{$variants{$variant}})
	{
		my $val = $variants{$variant}->{$key};
		`echo set_parameter -name $key $val >> atari5200core.qsf`;
	}

	`quartus_sh --flow compile atari5200core > build.log 2> build.err`;

	`quartus_cpf --convert ../output_file.cof`;
	my $vga = 1;
	if ($variant =~ /SVIDEO/)
	{
		$vga = 0;
	}
	
	#TODO - generate automated version number
	#my $version = `svn info  | grep Revision: | cut -d' ' -f 2`;
	#chomp $version;
	#$version = `date +%y%m`;
	#my $version2 = `date +%d`;
	#chomp $version;
	#chomp $version2;

	my $version = `../../mcc_common/version.pl`;
	my $cmd = "wine ../rbf2arg/rbf2arg.exe $vga A $version \"Atari 5200 $variant\" output_files/atari5200core.rbf output_files/atari5200core_$variant.arg";
	print "Running $cmd\n";
	`$cmd`;
	
	chdir "..";
}


#--for the MCC216 S-Video
#--rbf2arg 0 A <version.revison> "description" <filename.rbf> <filename.arg>
#--for the MCC216 VGA
#--rbf2arg 1 A <version.revison> "description" <filename.rbf> <filename.arg>


