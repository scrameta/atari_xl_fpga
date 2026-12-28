// usage: sim <score> <output> [ticks]. Writes the mean output of each tick, two floats: 8580, 6581
#include "Vsid_player.h"
#include <cstdio>
#include <cstdint>
#include <cstdlib>

static float mean(uint32_t sum24) { return ((int32_t)(sum24 << 8) >> 8) / 57.f; }

int main(int argc, char **argv)
{
	Vsid_player *top = new Vsid_player;
	FILE *score = fopen(argv[1], "r");
	FILE *out = fopen(argv[2], "wb");
	long ticks, when;
	int addr, data;
	if (!score || !out || fscanf(score, "%ld", &ticks) != 1) return 1;
	if (argc > 3) ticks = atol(argv[3]);
	auto next = [&] { return fscanf(score, "%ld %d %d", &when, &addr, &data) == 3; };
	auto clock = [&] { top->CLK = 0; top->eval(); top->CLK = 1; top->eval(); };

	bool more = next();
	top->RESET_N = 0;
	for (int i = 0; i < 4; i++) clock();
	top->RESET_N = 1;
	for (long n = 0; n < ticks; n++)
	{
		top->WRITE = more && when <= n;
		if (top->WRITE)
		{
			top->ADDR = addr;
			top->DATA = data;
			more = next();
		}
		for (int k = 0; k < 57; k++) clock();
		float means[2] = {mean(top->SUM_8580), mean(top->SUM_6581)};
		fwrite(means, 4, 2, out);
	}
	return fclose(out);
}
