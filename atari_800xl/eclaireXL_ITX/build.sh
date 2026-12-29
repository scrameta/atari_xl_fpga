#!/usr/bin/perl -w
use strict;

my $wanted_variant = shift @ARGV;

my $name="eclaireXL";

#Added like this to the generated qsf
#set_parameter -name TV 1

#PokeyMAX: sid, quad, psg, sample, copper, amy, sio_fifo and audio_routing are the options of the common atari800core

my %variants = 
(
	"A2EBAv3rom" =>
	{
		"internal_ram" => 65536,
		"internal_rom" => 1,
		"fpga" => "5CEBA2F23C8",
		"postfix" => "v3",
		"convert" => "v3a",
		"sid" => 0,
		"psg" => 1,
		"sample" => 1,
		"new_sdram" => 0 # nearly full, and some have an AS4C16M16S: the pin constraints for the new one do not cover its 2.0ns hold
	},
	"A4EBAv3rom" =>
	{
		"internal_ram" => 131072,
		"internal_rom" => 1,
		"fpga" => "5CEBA4F23C8",
		"postfix" => "v3",
		"convert" => "v3b",
		"sid" => 1,
		"quad" => 1,
		"psg" => 1,
		"sample" => 1,
		"copper" => 1,
		"amy" => 1,
		"sio_fifo" => 1,
		"audio_routing" => 1,
		"enable_vbxe" => 1
	},
	"A2EBArom" =>
	{
		"internal_ram" => 65536,
		"internal_rom" => 1,
		"fpga" => "5CEBA2F23C8",
		"postfix" => "v1",
		"sid" => 0,
		"psg" => 1,
		"sample" => 1
	},
	"A4EBArom" =>
	{
		"internal_ram" => 131072,
		"internal_rom" => 1,
		"fpga" => "5CEBA4F23C8",
		"postfix" => "v2",
		"sid" => 1,
		"quad" => 1,
		"psg" => 1,
		"sample" => 1,
		"copper" => 1,
		"amy" => 1,
		"sio_fifo" => 1,
		"audio_routing" => 1
	},
	"A2EBAprotorom" =>
	{
		"internal_ram" => 65536,
		"internal_rom" => 1,
		"fpga" => "5CEBA2F23C8",
		"postfix" => "proto",
		"sid" => 0
	},
#	"A2EBAproto" =>
#	{
#		"internal_ram" => 0,
#		"internal_rom" => 0,
#		"fpga" => "5CEBA2F23C8",
#		"postfix" => "proto"
#	},
#	"A2EBAproto_hdmiOnGPIO" =>
#	{
#		"internal_ram" => 0,
#		"internal_rom" => 0,
#		"fpga" => "5CEBA2F23C8",
#		"postfix" => "proto",
#		"hdmiOnGPIO" => 1
#	},
#	"A2EBA" =>
#	{
#		"internal_ram" => 65536,
#		"internal_rom" => 0,
#		"fpga" => "5CEBA2F23C8",
#		"postfix" => "v1"
#	},
#	"A4EBA" =>
#	{
#		"internal_ram" => 131072,
#		"internal_rom" => 0,
#		"fpga" => "5CEBA4F23C8",
#		"postfix" => "v2"
#	},
#	"A4EBAB" =>
#	{
#		"internal_ram" => 131072,
#		"internal_rom" => 0,
#		"fpga" => "5CEBA4F23C8",
#		"postfix" => "v2"
#	}
);

if (not defined $wanted_variant or (not exists $variants{$wanted_variant} and $wanted_variant ne "ALL"))
{
	die "Provide variant of ALL or ".join ",",sort keys %variants;
}

foreach my $variant (sort keys %variants)
{
	next if ($wanted_variant ne $variant and $wanted_variant ne "ALL");
	print "Building $variant of $name\n";

	my $postfix = $variants{$variant}->{"postfix"};
	delete $variants{$variant}->{"postfix"};

	my $convertpostfix = $postfix;
	if (exists $variants{$variant}->{"convert"})
	{
		$convertpostfix = $variants{$variant}->{"convert"};
		delete $variants{$variant}->{"convert"};
	}

	print `./makemif$postfix BUILD`;

	my $dir = "build_$variant";
	`rm -rf $dir`;
	mkdir $dir;
	`cp -a *pll* $dir`;
	`cp -a *fifo* $dir`;
	`cp -a *zpu_rom* $dir`;
	`cp -a *altddio* $dir`;
 	`cp *.hex ./$dir/`;
	#`cp -a *serial_loader* $dir`;
	`cp *.v $dir`;
	`cp clkctrl* -r $dir`;
	`cp ddioclkctrl* -r $dir`;
	`cp *.vhd* $dir`;
	`cp atari800core*.sdc $dir`;
	`mkdir $dir/common`;
	`mkdir $dir/common/a8core`;
	`mkdir $dir/common/components`;
	`mkdir $dir/common/zpu`;
	`mkdir $dir/svideo`;
 	`mkdir $dir/hdmi`;
	mkdir "./$dir/common/components/usbhostslave";
	`cp ../common/rtl/components/usbhostslave/trunk/RTL/*/*.v ./$dir/common/components/usbhostslave`;
	`cp ../common/rtl/a8core/* ./$dir/common/a8core`;
	`cp -r ../common/rtl/a8core/vbxe ./$dir/common/a8core`;
	`cp -r ../common/rtl/pokeymax ./$dir/common`;
	`rm -r ./$dir/common/pokeymax/tb_* ./$dir/common/pokeymax/SID/investigation ./$dir/common/pokeymax/AMY/amy1_core_flat.vhd ./$dir/common/pokeymax/AMY/amy1_dpram_sim.vhd`;
	`rm ./$dir/common/a8core/atari800core_helloworld.vhd`;
	`rm ./$dir/common/a8core/atari800nx_core_simple_sdram.vhd`;
	`rm ./$dir/common/a8core/atari800xl.vhd`;
	`rm ./$dir/common/a8core/internalromram_fast.vhd`;
	`rm ./$dir/common/a8core/internalromram_simple.vhd`;
	`cp -r ../common/rtl/components/* ./$dir/common/components`;
	`mv ./$dir/common/components/*cycloneV/* ./$dir/common/components/`;
	`cp ../common/rtl/zpu/* ./$dir/common/zpu`;
	`cp ./svideo/* ./$dir/svideo`;
 	`cp ./hdmi/* ./$dir/hdmi`;
 	`cp -r ./sfl/synthesis/* ./$dir/`;
	`cp zpu_rom$postfix.mif build_$variant/zpu_rom.mif`;

	chdir $dir;

	my $fpga = $variants{$variant}->{"fpga"};
	
 	`../makeqsf ../atari800core_eclaireXL$postfix.qsf ./hdmi ./svideo ./common/a8core ./common/a8core/vbxe ./common/pokeymax ./common/pokeymax/*/ ./common/components ./common/zpu ./common/components/usbhostslave`;

	`echo set_global_assignment -name DEVICE $fpga >> atari800core_eclaireXL$postfix.qsf`;

	foreach my $key (sort keys %{$variants{$variant}})
	{
		my $val = $variants{$variant}->{$key};
		`echo set_parameter -name $key $val >> atari800core_eclaireXL$postfix.qsf`;
	}

	`quartus_sh --flow compile atari800core_eclaireXL$postfix > build.log 2> build.err`;

	`quartus_cpf --convert ../convert$convertpostfix.cof`;
	if ($convertpostfix eq "proto")
	{
		`quartus_cpf --convert ../convertprotosmall.cof`;
	}
	
	chdir "..";
}

