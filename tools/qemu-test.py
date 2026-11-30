#!/usr/bin/env python3
"""Boot-test the Ryū OS live disk in QEMU (VirtualBox-like hardware) and drive it.

Run inside the RyuOS-Build distro:

    python3 tools/qemu-test.py --mode direct --vga std \
        --do "wait 75; shot desktop; key meta_l-ret; wait 20; type ryu-welcome\\n; wait 8; shot terminal"

--iso PATH picks the ISO; the default is the newest $WORK/out/RyuOS-*.iso.
Modes:  direct  kernel+initrd from the ISO, serial console -> <name>-serial.log
        bios    full ISO boot through GRUB (SeaBIOS)
        uefi    full ISO boot through GRUB (OVMF)
VGA:    std (bochs-drm) | vmware (vmwgfx, like VirtualBox VMSVGA) | virtio
Actions (';'-separated): wait N | key QCODES | type TEXT | shot NAME | mouse X Y | click
Screenshots go to $WORK/test/<name>-<shot>.png
"""
import argparse
import glob
import os
import shutil
import socket
import subprocess
import sys
import time

WORK = os.environ.get("WORK", "/work")
T = os.path.join(WORK, "test")

KEYMAP = {" ": "spc", "\n": "ret", "-": "minus", "_": "shift-minus", ".": "dot", "/": "slash",
          "=": "equal", "+": "shift-equal", "&": "shift-7", "*": "shift-8", "(": "shift-9",
          ")": "shift-0", ";": "semicolon", ":": "shift-semicolon", "'": "apostrophe",
          '"': "shift-apostrophe", ",": "comma", "|": "shift-backslash", ">": "shift-dot",
          "<": "shift-comma", "$": "shift-4", "~": "shift-grave_accent", "!": "shift-1",
          "\\": "backslash", "@": "shift-2", "#": "shift-3", "%": "shift-5", "^": "shift-6",
          "[": "bracket_left", "]": "bracket_right", "{": "shift-bracket_left", "}": "shift-bracket_right",
          "?": "shift-slash", "`": "grave_accent", "\t": "tab"}


def qcode(ch):
    if ch in KEYMAP:
        return KEYMAP[ch]
    if ch.isdigit() or ("a" <= ch <= "z"):
        return ch
    if "A" <= ch <= "Z":
        return "shift-" + ch.lower()
    raise ValueError(f"no key for {ch!r}")


class Monitor:
    def __init__(self, path):
        for _ in range(100):
            try:
                self.s = socket.socket(socket.AF_UNIX)
                self.s.connect(path)
                break
            except OSError:
                time.sleep(0.1)
        self.s.settimeout(2)
        self._drain()

    def _drain(self):
        try:
            while self.s.recv(65536):
                pass
        except (socket.timeout, BlockingIOError):
            pass

    def cmd(self, c):
        self.s.sendall((c + "\n").encode())
        time.sleep(0.15)
        self._drain()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mode", default="direct", choices=["direct", "bios", "uefi"])
    ap.add_argument("--vga", default="std")
    ap.add_argument("--mem", default="3072")
    ap.add_argument("--name", default=None)
    ap.add_argument("--do", default="wait 90; shot desktop")
    ap.add_argument("--iso", default=None, help="the ISO to boot (default: newest $WORK/out/RyuOS-*.iso)")
    a = ap.parse_args()
    name = a.name or a.mode
    os.makedirs(T, exist_ok=True)
    for f in glob.glob(os.path.join(T, name + "-*.png")):
        os.remove(f)
    if a.iso:
        iso = a.iso
    else:
        found = sorted(glob.glob(os.path.join(WORK, "out", "RyuOS-*.iso")), key=os.path.getmtime)
        if not found:
            sys.exit(f"no ISO in {os.path.join(WORK, 'out')}; pass --iso PATH")
        iso = found[-1]
    if not os.path.isfile(iso):
        sys.exit(f"ISO not found: {iso}")
    mon = os.path.join(T, f"mon-{name}.sock")
    if os.path.exists(mon):
        os.remove(mon)
    args = ["qemu-system-x86_64", "-machine", "pc", "-cpu", "max", "-smp", "4", "-m", a.mem,
            "-accel", "tcg,thread=multi", "-vga", a.vga, "-display", "none",
            "-drive", f"file={iso},media=cdrom,if=ide,index=2,readonly=on",
            "-device", "e1000,netdev=n0", "-netdev", "user,id=n0",
            "-audiodev", "none,id=snd0", "-device", "intel-hda", "-device", "hda-duplex,audiodev=snd0",
            "-usb", "-device", "usb-tablet",
            "-serial", f"file:{T}/{name}-serial.log", "-monitor", f"unix:{mon},server,nowait"]
    if a.mode == "direct":
        d = os.path.join(T, "isofiles")
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(d)
        subprocess.run(["xorriso", "-osirrox", "on", "-indev", iso, "-extract", "/boot/vmlinuz", f"{d}/vmlinuz",
                        "-extract", "/boot/initrd.img", f"{d}/initrd.img"], check=True, capture_output=True)
        args += ["-kernel", f"{d}/vmlinuz", "-initrd", f"{d}/initrd.img",
                 "-append", "console=tty0 console=ttyS0,115200 loglevel=5 ryu.label=RYUOS"]
    elif a.mode == "bios":
        args += ["-boot", "d"]
    else:
        code = next(p for p in ["/usr/share/edk2/x64/OVMF_CODE.4m.fd", "/usr/share/edk2/ovmf/OVMF_CODE.fd",
                                "/usr/share/edk2-ovmf/x64/OVMF_CODE.fd"] if os.path.exists(p))
        vars_src = code.replace("CODE", "VARS")
        shutil.copy(vars_src, f"{T}/vars-{name}.fd")
        args += ["-drive", f"if=pflash,format=raw,readonly=on,file={code}",
                 "-drive", f"if=pflash,format=raw,file={T}/vars-{name}.fd"]
    print(f"booting {os.path.basename(iso)} mode={a.mode} vga={a.vga}", flush=True)
    q = subprocess.Popen(args)
    m = Monitor(mon)
    t0 = time.time()
    try:
        for step in [s.strip() for s in a.do.split(";") if s.strip()]:
            op, _, arg = step.partition(" ")
            if q.poll() is not None:
                print("QEMU exited early")
                break
            if op == "wait":
                time.sleep(float(arg))
            elif op == "key":
                m.cmd(f"sendkey {arg} 80")
                time.sleep(0.3)
            elif op == "type":
                for ch in arg.encode().decode("unicode_escape"):
                    m.cmd(f"sendkey {qcode(ch)} 40")
                    time.sleep(0.06)
            elif op == "shot":
                out = f"{T}/{name}-{arg}.png"
                m.cmd(f"screendump {out} -f png")
                time.sleep(1.0)
                print(f"[{time.time() - t0:5.0f}s] {out}", flush=True)
            elif op == "mouse":  # absolute position in pixels (usb-tablet)
                x, y = (int(v) for v in arg.split())
                m.cmd(f"mouse_move {x} {y}")
            elif op == "click":
                m.cmd("mouse_button 1")
                time.sleep(0.15)
                m.cmd("mouse_button 0")
            else:
                print(f"unknown action {step}")
    finally:
        try:
            m.cmd("quit")
        except OSError:
            pass
        try:
            q.wait(10)
        except subprocess.TimeoutExpired:
            q.kill()


if __name__ == "__main__":
    sys.exit(main())
