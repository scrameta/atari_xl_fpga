# SID combined waves: models and sound

- `sidwaves/`: the captures. Column 21 is the 6581 and column 22 the 8580 used in PokeyMAX.
- `wavemodel/sid_circuit.py`: the combined waves from a resistor network of the bit drivers, selector
  transistors and pulse line. 11 values per chip. Plot: `circuit_vs_capture.png`.
- `wavemodel/sid_simple.py`: the same from shifts, adds and a compare. Plot: `simple_formula.png`.
  The VHDL (`SID/wave_formula*.vhdl` in the common repo) is a simpler and slightly different version of
  this, with its own constants in `SID/wave_constants.vhdl`.
- `sound/`: plays a tune on the SID VHDL in simulation, with the waves from flash, exact logic and the
  formula, and writes WAVs and a page (`compare.html`) to switch between them while playing. See the top of `sound/run.sh`.

Both models print their error against the captures: `./sid_circuit.py ../sidwaves`. They need numpy.
The generator of the exact logic is `rtl/pokeymax/tb_sid_waves/make_wave_logic.py` in the common repo.
