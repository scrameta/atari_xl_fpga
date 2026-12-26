# All three AMY players: make, make install (to bin/), make check, make clean
PLAYERS = amy_drums amybox amyconv

all install check clean:
	for p in $(PLAYERS); do $(MAKE) -C $$p $@ || exit 1; done

.PHONY: all install check clean
