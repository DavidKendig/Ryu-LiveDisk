#!/bin/bash
# Ryu-LiveDisk: makes the Ryū OS live disk, a hybrid BIOS + UEFI ISO that boots the system
# straight from a compressed image.
#
#   mklive.sh initramfs OUT.img
#       Builds the initramfs: a static busybox and initramfs/init. The same initramfs boots
#       the live disk (it finds the medium and stacks a RAM overlay on the squashfs) and an
#       installed system (root=... on the kernel command line).
#
#   mklive.sh iso -k VMLINUZ -i INITRD [options] ROOTFS OUT.iso
#       Packs ROOTFS (a complete system tree) into a squashfs and builds the ISO around it,
#       with GRUB's boot menu from iso/grub.cfg.
#         -k FILE   the kernel                                   (required)
#         -i FILE   the initramfs, from `mklive.sh initramfs`    (required)
#         -v VER    version shown in the boot menu (default: VERSION_ID in ROOTFS/etc/os-release)
#         -l LABEL  volume label the initramfs looks for         (default: RYUOS)
#         -b FILE   boot menu background, a PNG                  (default: none)
#         -c COMP   squashfs compression                         (default: zstd)
#         -L LEVEL  compression level                            (default: 19)
#         -w DIR    work folder for the ISO tree. Keep it between runs: when ROOTFS has not
#                   changed since the last squashfs, that squashfs is reused.
#                   (default: OUT.iso.d)
#
# Runs as root on Void Linux. Needs busybox-static, cpio and zstd for the initramfs; and
# squashfs-tools, grub, grub-i386-efi, grub-x86_64-efi, xorriso and mtools for the ISO.
set -Eeuo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

c_b=$'\e[1m' c_r=$'\e[1;31m' c_off=$'\e[0m'
[ -t 1 ] || { c_b='' c_r='' c_off=''; }
info() { printf '    %s\n' "$*"; }
die()  { printf '%smklive:%s %s\n' "$c_r" "$c_off" "$*" >&2; exit 1; }
usage() { sed -n '2,/^set -E/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit "${1:-0}"; }
need() { local c; for c in "$@"; do command -v "$c" >/dev/null || die "$c is missing (see mklive.sh help)"; done; }
need_root() { [ "$(id -u)" -eq 0 ] || die "run as root (device nodes and root-owned files go into the images)"; }

initramfs() {
    [ $# -eq 1 ] || usage 2
    local out="$1" d bb
    need_root; need cpio zstd
    bb="$(command -v busybox.static || echo /usr/bin/busybox.static)"
    [ -x "$bb" ] || die "busybox.static not found (xbps-install busybox-static)"
    d="$(mktemp -d)"
    mkdir -p "$d"/{bin,dev,proc,sys,run,newroot}
    install -m755 "$bb" "$d/bin/busybox"
    install -m755 "$HERE/initramfs/init" "$d/init"
    mknod -m 600 "$d/dev/console" c 5 1
    mknod -m 666 "$d/dev/null" c 1 3
    mkdir -p "$(dirname "$out")"
    (cd "$d" && find . -print0 | cpio --null -o -H newc --owner=0:0 --quiet) | zstd -19 -q -f -o "$out"
    rm -rf "$d"
    info "initramfs: $out ($(du -h "$out" | cut -f1))"
}

iso() {
    local kernel='' initrd='' version='' label=RYUOS bg='' comp=zstd level=19 work='' opt OPTIND=1
    while getopts k:i:v:l:b:c:L:w:h opt; do
        case "$opt" in
        k) kernel="$OPTARG" ;; i) initrd="$OPTARG" ;; v) version="$OPTARG" ;; l) label="$OPTARG" ;;
        b) bg="$OPTARG" ;; c) comp="$OPTARG" ;; L) level="$OPTARG" ;; w) work="$OPTARG" ;;
        h) usage ;; *) usage 2 ;;
        esac
    done
    shift $((OPTIND - 1))
    [ $# -eq 2 ] || usage 2
    local rootfs="$1" out="$2"
    need_root; need mksquashfs grub-mkrescue xorriso
    [ -f "$kernel" ] || die "kernel not found: ${kernel:-(give it with -k)}"
    [ -f "$initrd" ] || die "initramfs not found: ${initrd:-(give it with -i)}"
    [ -x "$rootfs/sbin/init" ] || [ -L "$rootfs/sbin/init" ] || die "$rootfs has no /sbin/init: not a system tree"
    [[ "$label" =~ ^[A-Z0-9_]{1,32}$ ]] || die "the label must be 1-32 capital letters, digits or _"
    [ -z "$bg" ] || [ -f "$bg" ] || die "background not found: $bg"
    if [ -z "$version" ] && [ -r "$rootfs/etc/os-release" ]; then
        version="$(. "$rootfs/etc/os-release" && echo "${VERSION_ID:-}")"
    fi
    work="${work:-$out.d}"

    mkdir -p "$work/boot/grub" "$work/ryuos" "$(dirname "$out")"
    rm -rf "$work/boot/grub/"*
    cp "$kernel" "$work/boot/vmlinuz"
    cp "$initrd" "$work/boot/initrd.img"
    [ -z "$bg" ] || cp "$bg" "$work/boot/grub/ryu.png"
    sed -e "s/@VERSION@/$version/g" -e "s/@LABEL@/$label/g" "$HERE/iso/grub.cfg" >"$work/boot/grub/grub.cfg"

    # Squash again only when the system tree changed since the last image.
    local sfs="$work/ryuos/rootfs.sfs"
    if [ -s "$sfs" ] && [ -z "$(find "$rootfs" -newer "$sfs" -print -quit 2>/dev/null)" ]; then
        info "system tree unchanged: reusing rootfs.sfs"
    else
        info "squashfs ($comp -$level)"
        # Written under another name first: an interrupted run must not leave a partial image
        # that the next run would take for an up-to-date one.
        rm -f "$sfs" "$sfs.part"
        mksquashfs "$rootfs" "$sfs.part" -noappend -quiet -no-progress -b 1M \
            -comp "$comp" -Xcompression-level "$level" \
            -no-xattrs -wildcards -e 'proc/*' 'sys/*' 'dev/*' 'run/*' 'tmp/*'
        mv "$sfs.part" "$sfs"
    fi
    info "rootfs.sfs: $(du -h "$sfs" | cut -f1)"

    # The log stays outside the work folder: everything in that folder goes onto the disk.
    local log
    log="$(mktemp)"
    rm -f "$out" "$work/grub-mkrescue.log"
    grub-mkrescue -o "$out" "$work" --compress=xz -volid "$label" >"$log" 2>&1 ||
        { tail -20 "$log" >&2; rm -f "$log"; die "grub-mkrescue failed"; }
    rm -f "$log"
    (cd "$(dirname "$out")" && sha256sum "$(basename "$out")" >"$(basename "$out").sha256")
    info "ISO: $out ($(du -h "$out" | cut -f1)), label $label"
}

cmd="${1:-help}"; [ $# -gt 0 ] && shift
case "$cmd" in
initramfs) initramfs "$@" ;;
iso) iso "$@" ;;
help|-h|--help) usage ;;
*) die "unknown command: $cmd (see mklive.sh help)" ;;
esac
