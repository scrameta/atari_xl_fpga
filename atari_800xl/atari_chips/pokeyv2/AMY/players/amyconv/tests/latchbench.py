"""latchbench.py [SET ...] [--secs S] [--cmd US] - does the 6502 ever wait on the copper's start
latch (CCTRL bit 6)? Each tune of each set (default: all four, in full): the player in py65
against a timed copper model, closed loop, so its polls of CCTRL see the latch as busy for as long
as the copper needs to take the start. The normal player and one that doesn't merge events
(NOMERGE, assembled here). Exits 1 if any frame waits.

Run make first (it makes build/setN); needs cc65 and py65, and CC65_HOME if cc65's files aren't in share/cc65.

copbench.py can't show this: there the latch always reads as free. The copper's clocks follow
copper.vhdl but are a model, not a measurement on the hardware. --cmd is the time AMY takes for a
command (2.44 us); a large one (--cmd 200) makes the copper slow enough to give waits, which shows
that the bench sees them."""
import sys, os, argparse, subprocess, collections, concurrent.futures
H = os.path.dirname(os.path.abspath(__file__)); AMYCONV = os.path.join(H, '..')
sys.path.insert(0, H); sys.path.insert(1, os.path.join(AMYCONV, 'tools'))
sys.path.insert(2, os.path.join(AMYCONV, '..', '..', '..', '..', '..', 'common/rtl/pokeymax/sample/copper_tools'))
CLK = 57.344                # MHz, the core
PHI = 1.773447              # MHz, the 6502 (PAL)
FRAME = 20000               # us
BASE = 0x2E00               # the player's jump table


class TimedCopper:
    """copper.Model one instruction at a time, with the clocks of copper.vhdl; times in us"""
    def __init__(self, copper, img, cmd):
        mem = bytearray(65536); mem[0xE000:0xE000 + len(img)] = img
        self.m = copper.Model(mem, 0x1FF, {})
        self.cmd = cmd; self.now = 0.0; self.next_tick = 1000.0
        self.cur = None; self.n = 0                       # the thread in its slice, instructions so far
        self.fifo = collections.deque(); self.amy_free = 0.0

    def ram(self, before, extra):
        self.now += (3 * (self.m.ramacc - before) + extra) / CLK

    def amy(self, reg):
        """a register write; AMY's command FIFO holds four"""
        self.now += 3 / CLK
        while self.fifo and self.fifo[0] <= self.now: self.fifo.popleft()
        if len(self.fifo) >= 4: self.now = self.fifo.popleft()
        start = max(self.now, self.amy_free); self.fifo.append(start)
        self.amy_free = start + (self.cmd if reg == 0xC0 else 0.02)

    def step(self):
        """one unit of work; False if there is nothing to do"""
        m = self.m; before = m.ramacc
        if self.cur is None:
            if m.queue:
                q = len(m.queue); w = len(m.writes); i = m.instr; m.serve()
                if len(m.queue) < q:                      # a call to a waiting thread has run, too
                    self.ram(before, 1 + 3 * (m.instr - i))
                    for _, reg, _ in m.writes[w:]: self.amy(reg)
                    return True
            if self.now >= self.next_tick:
                m.tick += 1; self.next_tick += 1000.0; m.do_tick(); self.now += 8 * 4 / CLK
                return True
            t = m.pick()
            if t is None: return False
            m.cur = self.cur = t; self.n = 0; m.th[t].locked = False
            m.ramacc += 6; self.ram(before, 2)            # its context in
            return True
        t = self.cur; th = m.th[t]; self.n += 1; w = len(m.writes)
        r = m.one(t, th)
        self.ram(before, 3)
        for _, reg, _ in m.writes[w:]: self.amy(reg)
        before = m.ramacc
        end = r in ('stall', 'save')
        if not end:
            m.serve(exclude=t)
            end = r == 'wait' or not m.running >> t & 1 or (self.n >= 16 and not th.locked)
        if end: m.ramacc += 6; self.cur = None; th.locked = False      # its context out
        self.ram(before, 0)
        return True

    def advance(self, t):
        while self.now < t:
            if not self.step(): self.now = min(t, max(self.next_tick, self.now))


class Rig:
    def __init__(self, copper, d, xex, cmd):
        from py65.devices.mpu6502 import MPU
        from py65.memory import ObservableMemory
        from copbench import load_xex
        self.cop = TimedCopper(copper, open(os.path.join(d, 'copper_conv.bin'), 'rb').read(), cmd)
        self.mem = mem = ObservableMemory(); load_xex(os.path.join(d, xex + '.xex'), mem)
        self.mpu = MPU(memory=mem)
        self.t0 = 0.0; self.c0 = 0                        # time and cycle count at the last call
        self.wait = 0.0; self.busy_since = None; self.starts = 0
        self.reg = {}; self.params = []
        cfg = {0xD21C: 1, 0xD217: 0x3F, 0xD220: 0x07}     # a PokeyMAX with the copper
        mem.subscribe_to_read(list(cfg), lambda a: cfg[a])
        mem.subscribe_to_read(range(0xD2C0, 0xD2D0), lambda a: 0)
        mem.subscribe_to_read(range(0xD296, 0xD2A0), lambda a: 0)
        mem.subscribe_to_read([0xD295], self.read_cctrl)
        mem.subscribe_to_write([0xD20C], lambda a, v: None)
        mem.subscribe_to_write(range(0xD2C0, 0xD2C8), lambda a, v: None)
        mem.subscribe_to_write(range(0xD295, 0xD2A0), self.write)

    def sync(self):
        t = self.t0 + (self.mpu.processorCycles - self.c0) / PHI
        self.cop.advance(t)
        return t

    def read_cctrl(self, a):
        t = self.sync(); busy = bool(self.cop.m.queue)
        if busy and self.busy_since is None: self.busy_since = t
        if not busy and self.busy_since is not None:
            self.wait += t - self.busy_since; self.busy_since = None
        return 0x41 if busy else 0x01

    def write(self, a, v):
        self.sync(); m = self.cop.m; a &= 255
        if a == 0x95:
            if v & 2: m.kill(255); m.queue.clear(); self.params = []
        elif a == 0x98:
            assert not m.queue, 'start while the latch is full'
            m.post(v & 7, self.reg[0x96] | self.reg[0x97] << 8, self.reg[0x9D], self.params[:8], bool(v & 0x80))
            self.params = []; self.starts += 1
        elif a == 0x9E:
            assert not m.queue, 'parameter while the latch is full'
            self.params.append(v)
        elif a == 0x99: raise SystemExit('CKILL: not modelled here')
        else: self.reg[a] = v

    def call(self, addr, a=0, us=FRAME):
        """a call at the start of a period of us"""
        self.mem[0x600:0x604] = [0x20, addr & 255, addr >> 8, 0xEA]
        c = self.mpu; c.pc = 0x600; c.a = a; c.sp = 255; self.c0 = c.processorCycles
        while c.pc != 0x603: c.step()
        self.t0 += us


def symbol(lbl, name):
    for l in open(lbl):
        p = l.split()
        if len(p) == 3 and p[2] == '.' + name: return int(p[1], 16)
    raise KeyError(name)


def run(job):
    n, t, xex, secs, cmd = job
    os.environ['AMYCONV_SET'] = str(n)
    sys.argv = ['copbench', str(n)]                       # copbench and mkconv take the set when imported
    import copper, mkconv
    d = os.path.join(AMYCONV, 'build', 'set%d' % n)
    name, who, sap, song, frames = mkconv.TUNES[t]
    if secs: frames = min(frames, int(secs * 50))
    rig = Rig(copper, d, xex, cmd)
    rig.call(BASE + 3, us=2 * FRAME)                      # chip_init
    rig.call(BASE + 6, us=2 * FRAME)                      # cop_init
    rig.mem[symbol(os.path.join(d, 'amyconv.lbl' if xex == 'player' else xex + '.lbl'), 'revc')] = 1
    rig.call(BASE + 15, us=2 * FRAME)                     # ext_mode
    rig.call(BASE + 9, t, us=2 * FRAME)                   # start_tune (two quiet frames)
    waits = []
    for _ in range(frames + 2):
        w = rig.wait; rig.call(BASE + 12); waits.append(rig.wait - w)
    rig.cop.advance(rig.t0)
    if rig.cop.m.err: raise SystemExit('%s: the copper stopped a thread with an error' % name)
    return name, xex, frames, rig.starts, sum(w > 0 for w in waits), max(waits)


def tunes(n):
    out = subprocess.run([sys.executable, '-c', 'import mkconv; print(len(mkconv.TUNES))'], cwd=os.path.join(AMYCONV, 'tools'), check=True,
                         env=dict(os.environ, AMYCONV_SET=str(n)), stdout=subprocess.PIPE, text=True)
    return range(int(out.stdout.split()[-1]))


def nomerge(n):
    """build/setN/nomerge.xex, linked as the Makefile links player.xex"""
    d = 'build/set%d' % n
    if not os.path.exists(os.path.join(AMYCONV, d, 'player.xex')): raise SystemExit('no %s: run make first' % d)
    cc = os.environ.get('CC65_HOME')
    if not cc:
        import shutil
        cc = os.path.join(os.path.dirname(os.path.dirname(shutil.which('ca65'))), 'share', 'cc65')
    for c in (['ca65', '-g', '-t', 'atari', '-D', 'NOMERGE', '-I', d, 'src/amyconv.s', '-o', d + '/nomerge.o'],
              ['ld65', '-C', cc + '/cfg/atari-asm.cfg', '-o', d + '/nomerge.xex', d + '/nomerge.o',
               cc + '/lib/atari.lib', '-Ln', d + '/nomerge.lbl']):
        subprocess.run(c, cwd=AMYCONV, check=True)


def main():
    p = argparse.ArgumentParser()
    p.add_argument('sets', nargs='*', type=int); p.add_argument('--secs', type=float)
    p.add_argument('--cmd', type=float, default=2.44)
    a = p.parse_args(); jobs = []
    for n in a.sets or (1, 2, 3, 4):
        nomerge(n)
        jobs += [(n, t, x, a.secs, a.cmd) for t in tunes(n) for x in ('player', 'nomerge')]
    bad = 0
    # a new process for each run: mkconv reads its set when it is imported
    with concurrent.futures.ProcessPoolExecutor(max_tasks_per_child=1) as ex:
        for name, xex, frames, starts, nw, worst in ex.map(run, jobs):
            print('%-24s %-8s %6d frames %6d starts, %5d frames wait, worst %6.0f us' % (
                name, xex, frames, starts, nw, worst), flush=True)
            bad += nw > 0
    print('no waits' if not bad else '%d runs wait' % bad)
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
