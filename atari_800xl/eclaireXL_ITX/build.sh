#!/usr/bin/perl -w
use strict;
use Fcntl qw(:flock);

# ./build.sh ALL|LIST|variant [variants built at the same time, default 3]
# LIST only prints the variants, for ../buildall.sh
my $wanted_variant = shift @ARGV;
my $jobs = shift @ARGV;
$jobs = 3 if (not defined $jobs);
die "Usage: $0 ALL|LIST|variant [jobs]\n" unless ($jobs =~ /^[1-9][0-9]*$/);
$| = 1;
my $running = 0;

my $name="eclaireXL";

#Added like this to the generated qsf
#set_parameter -name TV 1

#PokeyMAX: sid, sid_mono, quad, psg, sample, copper, amy, sio_fifo and audio_routing are the options of the common atari800core

#area: parts that Quartus is to make small rather than fast
my $area = ["atari800core:atari800|pokeymax_atari:pokeymax1", "zpucore:zpu|zpu_config_regs:config_regs"];

#registers: parts whose short shift registers are to stay registers, instead of a block RAM each
my $registers = ["atari800core:atari800|pokeymax_atari:pokeymax1|pokeymax_core:core", "atari800core:atari800|gtia:gtia1"];

#proto has the board of v1 one level down
my $proto_area = [map { "atari800core_eclaireXL:newboard|$_" } @$area];
my $proto_registers = [map { "atari800core_eclaireXL:newboard|$_" } @$registers];

#a2_options: PokeyMAX on the A2 boards. There is no room for the samples and copper as well
my @a2_options =
(
	"sid" => 1,
	"sid_mono" => 0, # 1 leaves out the second SID, if it does not fit
	"psg" => 1,
	"copper" => 0,
	"sample" => 0,
	"sio_fifo" => 1,
	"save_logic" => 1
);

#small_pll_reconfig: all boards use pll_reconfig_small. Set it to 0 in a variant for Altera's altera_pll_reconfig instead

my %variants = 
(
	"A2EBAv3rom" =>
	{
		"internal_ram" => 65536,
		"internal_rom" => 1,
		"fpga" => "5CEBA2F23C8",
		"postfix" => "v3",
		"convert" => "v3a",
		@a2_options,
		"area" => $area,
		"registers" => $registers,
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
		"enable_vbxe" => 1,
		"enable_cpu_cache" => 1,
		"registered_decoder" => 1,
		"enable_65816" => 1
	},
	"A2EBArom" =>
	{
		"internal_ram" => 65536,
		"internal_rom" => 1,
		"fpga" => "5CEBA2F23C8",
		"postfix" => "v1",
		@a2_options,
		"area" => $area,
		"registers" => $registers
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
		"audio_routing" => 1,
		"enable_cpu_cache" => 1,
		"registered_decoder" => 1,
		"enable_65816" => 1
	},
	"A2EBAprotorom" =>
	{
		"internal_ram" => 65536,
		"internal_rom" => 1,
		"fpga" => "5CEBA2F23C8",
		"postfix" => "proto",
		@a2_options,
		"area" => $proto_area,
		"registers" => $proto_registers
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

	# The makemif files are shared: wait for any other build.sh that is preparing its files here
	open(my $lock, ">", "build.lock") or die "build.lock: $!";
	flock($lock, LOCK_EX) or die "build.lock: $!";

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
	`mkdir $dir/common/cpu_65816`;
	`mkdir $dir/common/components`;
	`mkdir $dir/common/zpu`;
	`mkdir $dir/svideo`;
 	`mkdir $dir/hdmi`;
	mkdir "./$dir/common/components/usbhostslave";
	`cp ../common/rtl/components/usbhostslave/trunk/RTL/*/*.v ./$dir/common/components/usbhostslave`;
	`cp ../common/rtl/a8core/* ./$dir/common/a8core`;
	`cp -r ../common/rtl/a8core/vbxe ./$dir/common/a8core`;
	`cp ../common/rtl/cpu_65816/*.vhdl ./$dir/common/cpu_65816`;
	system("../copy_pokeymax.sh ./$dir/common/pokeymax") == 0 or die "copy_pokeymax.sh failed";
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

	flock($lock, LOCK_UN);

	# From here on everything is in $dir, so it can run beside the other variants
	my $pid = fork();
	die "fork failed: $!" if (not defined $pid);
	if ($pid)
	{
		$running++;
		next;
	}

	chdir $dir;

	my $fpga = $variants{$variant}->{"fpga"};
	
 	`../makeqsf ../atari800core_eclaireXL$postfix.qsf ./hdmi ./svideo ./common/a8core ./common/a8core/vbxe ./common/cpu_65816 ./common/pokeymax ./common/pokeymax/*/ ./common/components ./common/zpu ./common/components/usbhostslave`;

	`echo set_global_assignment -name DEVICE $fpga >> atari800core_eclaireXL$postfix.qsf`;

	if (exists $variants{$variant}->{"area"})
	{
		open(my $qsf, ">>", "atari800core_eclaireXL$postfix.qsf") or die "qsf: $!";
		print $qsf "set_instance_assignment -name OPTIMIZATION_TECHNIQUE AREA -to \"$_\"\n" foreach (@{$variants{$variant}->{"area"}});
		close($qsf);
		delete $variants{$variant}->{"area"};
	}

	if (exists $variants{$variant}->{"registers"})
	{
		open(my $qsf, ">>", "atari800core_eclaireXL$postfix.qsf") or die "qsf: $!";
		print $qsf "set_instance_assignment -name AUTO_SHIFT_REGISTER_RECOGNITION OFF -to \"$_\"\n" foreach (@{$variants{$variant}->{"registers"}});
		close($qsf);
		delete $variants{$variant}->{"registers"};
	}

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
	
	my $status = `grep -h "Flow Status" output_files/*.flow.rpt 2> /dev/null`;
	$status =~ s/^[;\s]*Flow Status\s*;\s*//;
	$status =~ s/[;\s]*$//;
	$status = "no flow report, see build.log" if ($status eq "");
	print "Done $variant of $name: $status\n";
	exit 0;
}

while (wait() != -1) {}

