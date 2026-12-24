#!/usr/bin/env python3
"""
Smoke test: run the real boot image on an emulated Cortex-A15 with just enough
of a Tegra K1 mocked around it, entered the way NVIDIA's 5.2.0 bootloader does.

Not a hardware emulator. It proves the control flow and that nothing touches
what must stay alone (firmware RAM, secure registers, display clocks). It says
nothing about signal timing, voltages, caches or real USB/SD behaviour.
"""
import argparse, mmap, struct, sys, time
from unicorn import *
from unicorn.arm_const import *

FB, W, H, PITCH = 0xad012000, 1200, 1920, 1216 * 4
CARVEOUT = 0xfd800000
CAR, GPIO, MC = 0x60006000, 0x6000d000, 0x70019000
port = lambda c: ord(c) - 65

def map_file(path):
    with open(path, 'rb') as f: return mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)

class SD:
    """SD card behind an SDHCI-like host, reads only."""
    def __init__(s, m, img):
        s.m, s.img, s.r, s.sts, s.app, s.resp = m, img, {}, 0, False, [0] * 4
        s.writes = 0
    def powered(s):
        return s.img is not None and s.m.gpio_out('R', 0)
    def read(s, o, n):
        if o & ~3 == 0x10 or 0x10 <= o < 0x20:
            b = struct.pack('<4I', *s.resp)
            return int.from_bytes(b[o - 0x10:o - 0x10 + n], 'little')
        if o == 0x24: return 0x01ff0000
        if o == 0x2c: return s.r.get(o, 0) | 2
        if o == 0x2f: return 0
        if o == 0x30: return s.sts
        if o == 0x40: return 0x376cd08c        # 3.3 V, SDMA, high speed
        if o == 0xfe: return 0x0303 & (1 << 8 * n) - 1
        return s.r.get(o, 0)
    def write(s, o, n, v):
        if o == 0x30: s.sts &= ~v; return
        s.r[o] = v
        if o == 0x0e: s.cmd(v >> 8 & 63)
    def cmd(s, c):
        if not s.powered():
            s.sts = 1 | 1 << 15 | 1 << 16; return
        arg, app, s.app = s.r.get(8, 0), s.app, False
        s.sts, data = 1, None
        blk = s.r.get(4, 0) & 0xfff
        r1 = 0x920
        if c == 55: s.app, r1 = True, 0x920
        elif c == 8 and s.r.get(0x0e, 0) & 0x20: s.sts |= 1 << 15 | 1 << 16   # eMMC only
        elif c == 8: r1 = arg
        elif app and c == 41: r1 = 0xc0ff8000
        elif c == 1: s.sts |= 1 << 15 | 1 << 16
        elif c == 3: r1 = 0x12340500
        elif c in (2, 9):
            size = len(s.img) // (512 * 1024) - 1
            csd = [0x400e0032, 0x5b590000 | size >> 16, (size & 0xffff) << 16 | 0x7f80, 0x0a400000]
            q = csd if c == 9 else [0x03534453, 0x44454d55, 0x10000000, 0x00000000]
            v = (q[0] << 96 | q[1] << 64 | q[2] << 32 | q[3]) >> 8
            s.resp = [v >> 32 * i & 0xffffffff for i in range(4)]; return
        elif app and c == 51: data = bytes.fromhex('0235800000000000')
        elif app and c == 13: data = bytes(64)
        elif c == 6 and not app: data = bytes(blk)
        elif c in (17, 18):
            n = s.r.get(6, 1)
            data = s.img[arg * 512:arg * 512 + n * 512]
        elif c in (24, 25): s.writes += 1; s.m.bad(f'SD write, sector {arg}'); s.sts |= 2
        s.resp[0] = r1
        if data is not None:
            s.m.uc.mem_write(s.r[0], bytes(data)); s.sts |= 2

class Machine:
    def __init__(s, a):
        s.a, s.t, s.uart, s.regs, s.faults, s.i2c = a, 0, bytearray(), {}, [], []
        s.dirty = s.done = None
        s.uc = uc = Uc(UC_ARCH_ARM, UC_MODE_ARM); uc.ctl_set_cpu_model(UC_CPU_ARM_CORTEX_A15)
        # Firmware RAM is left unmapped: any access stops the run
        uc.mem_map(0x80000000, CARVEOUT - 0x80000000)
        for b, n in ((0x50000000, 0x8000000), (0x60000000, 0x100000), (0x70000000, 0x100000), (0x7d000000, 0x10000)):
            uc.mmio_map(b, n, s.rd, b, s.wr, b)
        uc.mem_map(0x40000000, 0x40000)
        s.sd = {0x700b0400: SD(s, map_file(a.sd) if a.sd else None), 0x700b0600: SD(s, None)}
        s.regs[CAR + 0x50] = 0x80000000                  # 12 MHz crystal
        s.regs[CAR + 0xa0] = 0x4801980c                  # PLLP 408 MHz, locked
        s.regs[CAR + 0xd0] = 0x48019a0c                  # PLLD running
        # PLLC stays 0: not every PLL has to have been set up
        s.regs[CAR + 0x90] = 0x4800840c; s.regs[CAR + 0xc0] = 0x4803c00c   # PLLM, PLLU
        s.regs[CAR + 0xe0] = 0x4800960c                  # PLLX
        s.regs[CAR + 0x28] = 0x20003333                  # not U-Boot's SCLK setup
        for o in (0x10, 0x14, 0x18, 0x358, 0x35c, 0x280, 0x284): s.regs[CAR + o] = 0xffffffff
        s.regs[0x70000804] = 0x00014013                  # Tegra124
        # The bootloader left something on screen
        uc.mem_write(FB, struct.pack('<I', 0xff402000) * (PITCH // 4) * H)
    def bad(s, m):
        if m not in s.faults: s.faults.append(m); print('!! VIOLATION:', m, f'pc={s.uc.reg_read(UC_ARM_REG_PC):#x}')
    def gpio_out(s, p, bit):
        i = port(p); b = GPIO + (i >> 2) * 0x100 + (i & 3) * 4
        return all(s.regs.get(b + o, 0) >> bit & 1 for o in (0, 0x10, 0x20))
    def rd(s, uc, off, n, base):
        a = base + off
        if a == 0x60005010: s.t += 3; return s.t & 0xffffffff
        if a & ~0x1ff in s.sd: return s.sd[a & ~0x1ff].read(a & 0x1ff, n)
        if a & ~0xff == 0x70006300: return 0x60 if a & 0xff == 0x14 else 0
        if a & ~0xfff == GPIO and a & 0xf0 == 0x30:
            i = (a >> 8 & 15) * 4 + (a >> 2 & 3)
            v = 0xff
            if i == port('Q') and s.a.voldown and s.t < s.a.voldown * 1e6: v &= ~(1 << 7)
            if i == port('V') and s.a.sd: v &= ~(1 << 2)
            return v
        if a == MC + 0x50: return 2048
        if a == MC + 0x70: return 0xffffffff             # reads so when non-secure
        if a & ~0xfff == 0x7000d000:
            o = a & 0xfff
            if o == 0x60: return 0x81
            if o == 0x68: return 0x80
            if o == 0x54: return 0
        return s.regs.get(a & ~3, 0) >> 8 * (a & 3) & (1 << 8 * n) - 1
    def wr(s, uc, off, n, v, base):
        a = base + off
        if a & ~0x1ff in s.sd: s.sd[a & ~0x1ff].write(a & 0x1ff, n, v); return
        if a & ~0xff == 0x70006300:
            if a & 0xff == 0 and not s.regs.get(0x7000630c, 0) & 0x80:
                s.uart.append(v & 255)
                if s.a.until and s.uart.endswith(s.a.until): s.done = 'text'; uc.emu_stop()
                if s.a.verbose: sys.stdout.write(chr(v & 255)); sys.stdout.flush()
        if a & ~0xfff == MC: s.bad(f'memory controller write {a:#x}={v:#x}')
        if 0x50000000 <= a < 0x58000000: s.bad(f'display/host1x/GPU write {a:#x}={v:#x}')
        if a & ~0xfff == CAR:
            o = a & 0xfff
            for lo, hi, what in ((0x80, 0xb0, 'PLLC/PLLM/PLLP'), (0xd0, 0xe0, 'PLLD'), (0x4b8, 0x4c8, 'PLLD2'),
                                 (0x110, 0x114, 'PWM clock'), (0x138, 0x140, 'DISP1/2 clock'), (0x180, 0x184, 'HOST1X clock'),
                                 (0x20, 0x30, 'CPU/system clock')):
                if lo <= o < hi: s.bad(f'{what} write {a:#x}={v:#x}')
            if o in (4, 0x300) and v & 0x1c020000: s.bad(f'display block reset {a:#x}={v:#x}')
        s.regs[a & ~3] = v if n == 4 else s.regs.get(a & ~3, 0) & ~((1 << 8 * n) - 1 << 8 * (a & 3)) | v << 8 * (a & 3)
        if a & ~0xfff == GPIO and a & 0x80:              # masked access
            r = a & ~0x80; i = a & ~3; m = v >> 8 & 255
            s.regs[r] = s.regs.get(r, 0) & ~m | v & m
        if a == 0x7000e400 and v & 0x10: s.done = 'reset'; uc.emu_stop()
        if s.t > s.a.seconds * 1e6: s.done = 'time limit'; uc.emu_stop()
    def run(s):
        a, uc = s.a, s.uc
        img = open(a.image, 'rb').read()
        assert img[:8] == b'ANDROID!'
        ks, _, rs = struct.unpack('<3I', img[8:20]); page = struct.unpack('<I', img[36:40])[0]
        uc.mem_write(a.load, img[page:page + ks])
        r = page + (ks + page - 1) // page * page
        uc.mem_write(0x82580000, img[r:r + rs])
        if a.vendor_dtb: uc.mem_write(0x83980000, open(a.vendor_dtb, 'rb').read())
        uc.reg_write(UC_ARM_REG_CPSR, 0x1d3)
        uc.reg_write(UC_ARM_REG_R0, 0); uc.reg_write(UC_ARM_REG_R1, 0xffffffff); uc.reg_write(UC_ARM_REG_R2, 0x83980000)
        def entry(uc, addr, size, _): s.done = 'kernel'; uc.emu_stop()
        def tb(uc, addr, size, _):
            if s.t > a.seconds * 1e6 or time.time() - s.t0 > a.wall: s.done = s.done or 'time limit'; uc.emu_stop()
        uc.hook_add(UC_HOOK_CODE, entry, begin=a.kernel, end=a.kernel + 3)
        uc.hook_add(UC_HOOK_BLOCK, tb)
        def fault(uc, acc, addr, size, v, _):
            s.bad(f'access to unmapped {addr:#x}'); return False
        uc.hook_add(UC_HOOK_MEM_UNMAPPED, fault)
        s.t0 = time.time()
        try: uc.emu_start(a.load, 0)
        except UcError as e: s.bad(f'CPU stopped: {e}')
        if a.screen: s.shot(a.screen)
        return s
    def shot(s, path):
        from PIL import Image
        Image.frombuffer('RGBA', (W, H), bytes(s.uc.mem_read(FB, PITCH * H)), 'raw', 'RGBA', PITCH, 1).convert('RGB').save(path)

def args(argv=None):
    p = argparse.ArgumentParser()
    p.add_argument('image'); p.add_argument('--sd'); p.add_argument('--vendor-dtb'); p.add_argument('--screen')
    p.add_argument('--load', type=lambda x: int(x, 0), default=0x80080000)
    p.add_argument('--kernel', type=lambda x: int(x, 0), default=0x82000000)
    p.add_argument('--voldown', type=float, default=0, help='hold Volume Down for this many emulated seconds')
    p.add_argument('--seconds', type=float, default=60); p.add_argument('--wall', type=float, default=50)
    p.add_argument('--until', type=str.encode, help='stop once this text was printed')
    p.add_argument('-v', '--verbose', action='store_true')
    return p.parse_args(argv)

if __name__ == '__main__':
    m = Machine(args()).run()
    if not m.a.verbose: print(m.uart.decode('latin1'))
    print(f'--- stopped: {m.done}, {m.t/1e6:.1f} s emulated, {len(m.faults)} violations')
    sys.exit(bool(m.faults))
