# Ryu-LiveDisk

Makes the **Ryū OS live disk**: the bootable ISO that runs Ryū OS straight from a DVD, a USB stick or a virtual machine, and offers to install it. It is Ryū OS's counterpart to Void Linux's [void-mklive](https://github.com/void-linux/void-mklive). Created by **David Kendig**.

Ryū OS's build makes the system tree. Ryu-LiveDisk turns that tree into the disk.

## What's on the disk

| Path | What it is |
|---|---|
| `boot/grub/` | The GRUB boot menu, made from `iso/grub.cfg`. `grub-mkrescue` makes the disk a hybrid BIOS + UEFI image, so it boots as a DVD, from a USB stick, and in VirtualBox with BIOS or EFI firmware. |
| `boot/vmlinuz`, `boot/initrd.img` | The kernel, and the initramfs from `mklive.sh initramfs`. |
| `ryuos/rootfs.sfs` | The whole system as one squashfs image, zstd level 19 by default. |

## How it boots

`initramfs/init` is a small BusyBox script:

1. **It finds the boot medium.** It looks for the disk labelled `RYUOS`. Failing that, it takes any CD, USB or virtual disk that has `ryuos/rootfs.sfs`.
2. **It mounts the squashfs straight from the medium.** The image is read on demand, not copied into RAM, which keeps memory use low.
3. **It stacks a RAM overlay on top.** That overlay is a tmpfs of up to 75% of RAM, so changes are allowed but are lost at shutdown.
4. **It marks the live session.** It writes `/run/ryu/live`. When Ryū OS sees that file, the desktop opens without a login and offers the installer, and the installer copies the untouched image from `/run/ryu/lower`.

The same initramfs boots an installed system. With `root=LABEL=…`, `root=UUID=…` or `root=/dev/…` on the kernel command line, it mounts that file system directly. Ryū OS ships it in `/boot` for that reason.

| Boot option | Effect |
|---|---|
| `ryu.label=NAME` | Look for a medium with this label (default `RYUOS`). |
| `ryu.toram` | Copy the system image into RAM first. The boot is slower, but the system runs faster and the medium can be removed. |
| `ryu.debug` | Trace every step of the initramfs. |
| `ryu.nogui` | Boot to a console login without the desktop. Ryū OS reads this one itself. |

The boot menu has four entries: **Ryū OS**, **load into RAM**, **console only** and **verbose boot**. Verbose boot also mirrors the logs to the serial port. On UEFI there is a fifth entry, **UEFI firmware settings**.

## Using it

`mklive.sh` runs as root on Void Linux:

```sh
./mklive.sh initramfs out/initrd.img
./mklive.sh iso -k vmlinuz -i out/initrd.img -b background.png -v 0.1.26 /path/to/rootfs out/RyuOS-0.1.26-x86_64.iso
```

`iso` writes the ISO and a `.sha256` file next to it.

| Option | Meaning | Default |
|---|---|---|
| `-k FILE` | The kernel. | required |
| `-i FILE` | The initramfs. | required |
| `-v VER` | The version shown in the boot menu. | `VERSION_ID` from the tree's `/etc/os-release` |
| `-l LABEL` | The volume label the initramfs looks for. | `RYUOS` |
| `-b FILE` | The boot menu background (PNG). | none |
| `-c COMP`, `-L LEVEL` | The squashfs compression and level. | `zstd`, `19` |
| `-w DIR` | The work folder holding the disk's file tree. Keep it between runs: if the system tree hasn't changed since the last squashfs, that squashfs is reused, so rebuilding the ISO takes seconds instead of minutes. | `OUT.iso.d` |

`iso/grub.cfg` is a template: `@VERSION@` and `@LABEL@` are filled in.

**Requirements (Void packages):**
* **initramfs:** `busybox-static`, `cpio` and `zstd`.
* **ISO:** `squashfs-tools`, `grub`, `grub-i386-efi`, `grub-x86_64-efi`, `xorriso` and `mtools`.

The Ryū OS build distro has all of them.

## How Ryū OS uses it

Ryū OS's build (`core/build/build.sh`) finds this folder through `LIVEDISK_SRC` in its `core/config/build.conf`. The default is the `Ryu-LiveDisk` folder next to the Ryū OS folder. Two of its stages call `mklive.sh`:

| Stage | What it does |
|---|---|
| `initramfs` | `mklive.sh initramfs`. |
| `iso` | Copies the kernel and the initramfs into the system's `/boot`, so an installed system can boot. Renders the boot menu background (the aurora) with RyūGlass. Then runs `mklive.sh iso`. |

The finished ISO and its `.sha256` file are copied into this repository's **`iso/`** folder, next to the boot menu template. Git ignores them there. That's where `tools/create-vbox-vm.ps1` looks for the ISO by default.

After changing something here, rebuild just those stages from the Ryū OS folder:

```powershell
.\build.ps1 -Stage initramfs,iso
```

## Testing the disk (`tools/`)

**`qemu-test.py`** boots the ISO in QEMU on VirtualBox-like hardware (PIIX, IDE CD-ROM, e1000 network, HDA sound, USB tablet). It can send keystrokes and mouse clicks and saves screenshots to `$WORK/test`. It runs inside the Ryū OS build distro:

```sh
python3 tools/qemu-test.py --mode bios --do "wait 90; shot desktop; key meta_l-ret; wait 20; type ryu-welcome\n; wait 5; shot terminal"
```

* **Modes:**
  * `direct` loads the kernel and initramfs straight from the ISO and logs the serial console.
  * `bios` and `uefi` boot the whole disk through GRUB, with SeaBIOS or OVMF firmware.
* **Graphics:** `--vga` picks the adapter: `std`, `vmware` (like VirtualBox's VMSVGA) or `virtio`.
* **Which ISO:** `--iso` picks the ISO; the default is the newest `$WORK/out/RyuOS-*.iso`.
* **Extra packages:** it needs `qemu-system-amd64`, plus `edk2-ovmf` for `uefi`.

**`create-vbox-vm.ps1`** creates a VirtualBox VM for the disk, on Windows:

```powershell
.\tools\create-vbox-vm.ps1 -Start                      # BIOS, 4 GB, the newest ISO in iso\
.\tools\create-vbox-vm.ps1 -Name "Ryu OS (EFI)" -Efi -MemoryMB 2048
```

## What ties it to Ryū OS

A port to another distribution would change these:
* the names: the label `RYUOS`, the image path `ryuos/rootfs.sfs`, and `/run/ryu`;
* the boot menu's text;
* the `ryu.*` boot options.

## License

Ryu-LiveDisk is © 2026 David Kendig, under the [MIT License](LICENSE).

The disks it makes also contain GRUB (GPL-3.0-or-later) and BusyBox (GPL-2.0-only), which `mklive.sh` takes from the build system's Void packages. Each keeps its own license. Ryū OS's NOTICE lists them, with where to get their source.
