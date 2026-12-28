"""Run the installed shell entry point against synthetic factory data."""
import os
from pathlib import Path
import struct
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    os.chdir(work)
    for name in ('mnt/audio', 'etc', 'bin', 'net'):
        Path(name).mkdir(parents=True)
    for name, mac in [('bt', '02:11:22:33:44:55'), ('wlan', '02:11:22:33:44:66')]:
        Path(f'etc/{name}-address').write_text(mac)
    for name, body in [('mount', 'echo "$@" >> calls'), ('umount', 'echo umount >> calls'),
                       ('btmgmt', 'echo bt >> calls; echo "addr 02:11:22:33:44:55"')]:
        cmd = Path('bin') / name
        cmd.write_text('#!/bin/sh\n' + body + '\n')
        cmd.chmod(0o755)
    os.environ['PATH'] = tmp + '/bin:' + os.environ['PATH']
    for side in (1, 2):
        Path(f'mnt/audio/spk_{side}_cal_r').write_text(str(100 * side))
        Path(f'mnt/audio/spk_{side}_ambient').write_text(str(10 + side))
    src = (root / 'platform/libexec/tb9707f-ids').read_text()
    for old, new in [('/run/tb9707f-ids', 'mnt'), ('/run/tb9707f-factory', 'out'),
                     ('/etc/tb9707f', 'etc'), ('/etc/systemd/network', 'net'),
                     ('/lib/firmware/cirrus', 'fw')]:
        src = src.replace(old, str(work / new))
    Path('ids').write_text(src.replace('if ! resolve_persist; then', 'if ! true; then'))
    fw = Path('fw/tb9707f-speakers.bin')
    fw.parent.mkdir()
    dst = work / 'out' / fw.name
    fw.symlink_to(dst)
    ready = Path('out/speakers-ready')

    def run(ok):
        subprocess.run(['dash', 'ids'], check=True, stdout=subprocess.PIPE, timeout=4)
        assert ready.exists() == ok
        assert not list(Path('out').glob('.speakers.*'))

    expected = b'Y7C1' + struct.pack('>8I', 100, 1, 101, 11, 200, 1, 201, 12)
    run(True)
    calls = Path('calls').read_text().splitlines()
    assert len(calls) == 2 and 'ro,noload,' in calls[0] and calls[1] == 'umount'
    assert fw.read_bytes() == expected
    inode = dst.stat().st_ino
    run(True)
    assert inode == dst.stat().st_ino
    subprocess.run(['dash', 'ids', '--bluetooth'], check=True, timeout=4)
    assert Path('calls').read_text().splitlines()[4:] == ['bt']
    key = Path('mnt/audio/spk_2_cal_r')
    key.unlink()
    run(False)
    for bad in ('', '0', '-1', '01', '2147483647', '1\n', '12x'):
        key.write_text(bad)
        run(False)
    assert dst.read_bytes() == expected
    key.write_text('200')
    ambient = Path('mnt/audio/spk_2_ambient')
    ambient.write_text('2147483648')
    run(False)
    ambient.write_text('12')
    fw.unlink()
    scene = expected + (struct.pack('>I', 24) + bytes(92)) * 2
    for data, ok in [(expected, True), (scene, True), (expected + bytes(192), False),
                     (expected[:-1], False), (expected[:-1] + b'X', False)]:
        fw.write_bytes(data)
        inode = fw.stat().st_ino
        run(ok)
        assert fw.read_bytes() == data and fw.stat().st_ino == inode
    print('PASS calibration, pinned addresses, Bluetooth split, invalid inputs and preservation')
