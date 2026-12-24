#!/usr/bin/env python3
"""Runs the boot image through several scenarios in parallel (see emulate.py)."""
import os, re, struct, subprocess, sys, tempfile
from concurrent.futures import ProcessPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import emulate as E
from unicorn.arm_const import *

IMG = sys.argv[1] if len(sys.argv) > 1 else 'out/shield-uboot.img'
# Shared with the worker processes through the environment
T = os.environ.setdefault('SHIELDTEST_DIR', '') or tempfile.mkdtemp(prefix='shieldtest')
os.environ['SHIELDTEST_DIR'] = T
INITRD = b'INITRD' * 5000

# The parts of the Linux port's tegra124-nvidia-shieldtablet-vendor.dts that
# U-Boot modifies or must leave alone
DTS = '''/dts-v1/;
/ { #address-cells = <2>; #size-cells = <2>; model = "test"; compatible = "nvidia,shieldtablet", "nvidia,tegra124";
  memory@80000000 { device_type = "memory"; reg = <0 0x80000000 0 0x7da00000>; };
  chosen { bootargs = "from-dt"; linux,initrd-start = <0x82580000>; linux,initrd-end = <0x83700000>; };
  psci { compatible = "arm,psci"; method = "smc"; cpu_off = <0x84000002>; cpu_on = <0x84000003>; };
};'''

def make_sd():
    root = f'{T}/root'; os.makedirs(f'{root}/extlinux')
    # A zImage header, then an endless loop
    z = bytearray(struct.pack('<I', 0xe1a00000) * 8 + struct.pack('<4I', 0xeafffffe, 0x016f2818, 0, 0x300000))
    open(f'{root}/zImage', 'wb').write(z.ljust(0x300000, b'\0'))
    open(f'{root}/initramfs', 'wb').write(INITRD)
    subprocess.run(['dtc', '-q', '-O', 'dtb', '-o', f'{root}/shield.dtb'], input=DTS.encode(), check=True)
    open(f'{root}/extlinux/extlinux.conf', 'w').write(
        'timeout 1\ndefault linux\nlabel linux\n  kernel /zImage\n  initrd /initramfs\n  fdt /shield.dtb\n  append root=/dev/mmcblk1p2 test-args ${vendor_bootargs}\n')
    subprocess.run(['dtc', '-q', '-O', 'dtb', '-o', f'{T}/vendor.dtb'], input=b'/dts-v1/; / { chosen { bootargs = "tegraid=40.0.0 lp0_vec=4096@0xfdaff000"; }; };', check=True)
    subprocess.run(['mkfs.ext4', '-q', '-F', '-O', '^metadata_csum,^64bit', '-d', root, f'{T}/p1', '32M'], check=True)
    mbr = bytearray(512); mbr[446:462] = struct.pack('<B3sB3sII', 0x80, b'\0' * 3, 0x83, b'\0' * 3, 2048, 65536); mbr[510:] = b'\x55\xaa'
    with open(f'{T}/sd', 'wb') as f: f.write(mbr.ljust(1 << 20, b'\0') + open(f'{T}/p1', 'rb').read())

def go(*a):
    m = E.Machine(E.args([IMG, *a])).run()
    return m, re.sub(r'\x1b\[[0-9;?]*[A-Za-z]', '', m.uart.decode('latin1'))

def clean(m): assert not m.faults, m.faults

def t_no_card():
    m, o = go('--until', 'Power off'); clean(m)
    assert 'CPU is in NS mode' in o and 'No bootable extlinux.conf found' in o and 'Boot Menu' in o, o

def t_volume_down():
    m, o = go('--sd', f'{T}/sd', '--voldown', '1', '--until', 'Power off'); clean(m)
    assert 'Boot Menu' in o and m.done != 'kernel', o

def t_other_load_address():
    m, o = go('--load', '0x80a00000', '--until', 'NS mode'); clean(m)
    assert 'CPU is in NS mode' in o, o

def t_boot_linux():
    m, o = go('--sd', f'{T}/sd', '--vendor-dtb', f'{T}/vendor.dtb', '--until', 'Boot Menu'); clean(m)
    assert m.done == 'kernel', o
    uc = m.uc; r = lambda i: uc.reg_read(UC_ARM_REG_R0 + i)
    assert r(0) == 0, 'r0'
    # ARM boot protocol: SVC, IRQs off, MMU and D-cache off
    assert uc.reg_read(UC_ARM_REG_CPSR) & 0xdf == 0xd3, 'mode'
    sctlr = uc.reg_read(UC_ARM_REG_CP_REG, (15, 0, 0, 1, 0, 0, 0))
    assert not sctlr & 5, f'SCTLR {sctlr:#x}'
    size = struct.unpack('>I', uc.mem_read(r(2) + 4, 4))[0]
    dts = subprocess.run(['dtc', '-q', '-I', 'dtb', '-O', 'dts'], input=bytes(uc.mem_read(r(2), size)), capture_output=True, check=True).stdout.decode()
    g = lambda p: re.search(p + r' = (.*);', dts).group(1)
    mem = [int(x, 16) for x in re.search(r'memory@80000000 \{.*?reg = <(.*?)>', dts, re.S).group(1).split()]
    assert mem == [0, 0x80000000, 0, 0x7d800000], f'memory node {mem}'
    assert g('bootargs') == '"root=/dev/mmcblk1p2 test-args tegraid=40.0.0 lp0_vec=4096@0xfdaff000"', g('bootargs')
    num = lambda p: int(g(p).strip('<>').split()[-1], 16)
    s, e = num('linux,initrd-start'), num('linux,initrd-end')
    assert bytes(uc.mem_read(s, e - s)) == INITRD, 'initrd'
    assert 'compatible = "arm,psci"' in dts and 'cpu_on = <0x84000003>' in dts, 'psci node changed'

def t_corrupt_copy_is_caught():
    """TEXT_BASE memory that does not hold data: shim must stop with a red bar."""
    m = E.Machine(E.args([IMG, '--seconds', '3', '--wall', '5']))
    m.uc.hook_add(E.UC_HOOK_MEM_READ, lambda uc, t, a, n, v, _: uc.mem_write(0x88100100, b'\xde\xad\xbe\xef'), begin=0x88100000, end=0x88100003)
    m.run()
    px = lambda y: bytes(m.uc.mem_read(E.FB + E.PITCH * y + 40, 4))
    assert px(10) == b'\xff' * 4 and px(70) == bytes([0xff, 0, 0, 0xff]), (px(10), px(70))
    assert not m.uart

def run(n):
    try: globals()[n](); return n, None
    except Exception as e: return n, f'{type(e).__name__}: {e}'

if __name__ == '__main__':
    make_sd()
    bad = 0
    with ProcessPoolExecutor(5) as ex:
        for n, err in ex.map(run, [k for k in list(globals()) if k.startswith('t_')]):
            print('FAIL' if err else 'ok  ', n[2:], (err or '')[-2500:]); bad += bool(err)
    sys.exit(bad)
