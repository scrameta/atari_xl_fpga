---------------------------------------------------------------------------
-- (c) 2020 mark watson
-- I am happy for anyone to use this for non-commercial use.
-- If my vhdl files are used commercially or otherwise sold,
-- please contact me for explicit permission at scrameta (gmail).
-- This applies for source and binary form and derived works.
---------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.AudioTypes.all;

-- Audio routing: takes two of the mixer's channel pairs as they pass and provides them back to
-- * the sample engine -> to record to ram
-- * sid ext           -> to use the filter (mutes original output)
ENTITY audio_capture IS
PORT
(
	CLK : IN STD_LOGIC;
	RESET_N : IN STD_LOGIC;

	-- from the mixer
	MIXER_AUDIO : IN SIGNED(15 downto 0);
	MIXER_LEFT : IN STD_LOGIC;
	MIXER_RIGHT : IN STD_LOGIC;
	MIXER_CHANNEL : IN UNSIGNED(2 downto 0);
	MIXER_MUTE : OUT STD_LOGIC;

	-- settings
	MIX_SEL1 : IN STD_LOGIC_VECTOR(2 downto 0);           -- the pair for AUDIO_OUT 0 and 1
	MIX_SEL2 : IN STD_LOGIC_VECTOR(2 downto 0);           -- the pair for AUDIO_OUT 2 and 3
	SID_USES_LEFT : IN STD_LOGIC;                         -- a SID has AUDIO_OUT 0 as its input
	SID_USES_RIGHT : IN STD_LOGIC;                        -- a SID has AUDIO_OUT 1 as its input

	AUDIO_OUT : OUT SIGNED_AUDIO_TYPE(3 downto 0)
);
END audio_capture;

ARCHITECTURE vhdl OF audio_capture IS
	signal audio_reg : SIGNED_AUDIO_TYPE(3 downto 0);
	signal audio_next : SIGNED_AUDIO_TYPE(3 downto 0);
BEGIN
	-- register
	process(clk,reset_n)
	begin
		if (reset_n='0') then
			audio_reg <= (others=>(others=>'0'));
		elsif (clk'event and clk='1') then
			audio_reg <= audio_next;
		end if;
	end process;

	-- next state
	process(audio_reg,MIXER_AUDIO,MIXER_LEFT,MIXER_RIGHT,MIXER_CHANNEL,MIX_SEL1,MIX_SEL2,SID_USES_LEFT,SID_USES_RIGHT)
	begin
		audio_next <= audio_reg;

		MIXER_MUTE <= '0';

		if (std_logic_vector(MIXER_CHANNEL)=MIX_SEL1) then
			if (MIXER_LEFT='1') then
				audio_next(0) <= MIXER_AUDIO;
				MIXER_MUTE <= SID_USES_LEFT;
			end if;

			if (MIXER_RIGHT='1') then
				audio_next(1) <= MIXER_AUDIO;
				MIXER_MUTE <= SID_USES_RIGHT;
			end if;
		end if;

		if (std_logic_vector(MIXER_CHANNEL)=MIX_SEL2) then
			if (MIXER_LEFT='1') then
				audio_next(2) <= MIXER_AUDIO;
			end if;

			if (MIXER_RIGHT='1') then
				audio_next(3) <= MIXER_AUDIO;
			end if;
		end if;
	end process;

	-- output
	AUDIO_OUT <= audio_reg;

END vhdl;
