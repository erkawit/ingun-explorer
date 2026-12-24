#!/bin/bash
# A USB drive made from an image for discs: other programs read its FAT32 and
# its split install.wim, and a computer without a disk starts from it.
set -euo pipefail
for tool in wimcapture genisoimage fsck.fat mcopy qemu-system-x86_64 grub-mkstandalone; do
  command -v $tool > /dev/null && continue
  sudo apt-get update -q
  sudo apt-get install -yq wimtools genisoimage dosfstools mtools qemu-system-x86 ovmf grub-common grub-efi-amd64-bin > /dev/null
  break
done
export LC_ALL=C.UTF-8
R=$PWD; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; cd "$T"
mkdir -p iso/{efi/boot,boot,sources/sxs,"sources/A long folder name"} src/a src/b out
cat > grub.cfg <<'G'
serial --unit=0
terminal_output serial
insmod part_msdos
insmod fat
search --file /sources/install2.swm --set=r
cat ($r)/hello.txt
halt
G
grub-mkstandalone -O x86_64-efi -o iso/efi/boot/bootx64.efi boot/grub/grub.cfg=grub.cfg
for i in $(seq 40); do head -c $((RANDOM * 24 + 1)) /dev/urandom > "src/a/file $i"; done
cp -r /usr/share/doc/bash src/b
wimcapture src iso/sources/install.wim One --compress=LZX > /dev/null
wimappend src/b iso/sources/install.wim Two > /dev/null
echo STARTED-FROM-USB > iso/hello.txt; echo boot > iso/sources/boot.wim; : > iso/boot/empty.dat; echo x > "iso/sources/A long folder name/ไฟล์ ทดสอบ.txt"
for i in $(seq 300); do echo "$i" > "iso/sources/sxs/Microsoft-Windows-Package-$i.cab"; done
genisoimage -quiet -udf -allow-limited-size -J -joliet-long -V CCCOMA_X64FRE -o w.iso iso

(cd "$R" && dart run tool/ci/usb_layout.dart "$T/w.iso" "$T/stick.img" 8000000000 $((8 << 20)) $((3 << 20)))
dd if=stick.img of=part.img bs=1M skip=1 conv=sparse status=none
fsck.fat -n part.img
mcopy -s -i part.img ::/ out/
wimapply out/sources/install.swm 1 back --ref='out/sources/install*.swm' > /dev/null
diff -r src back
ls out/sources; rm out/sources/install*.swm iso/sources/install.wim
diff -r iso out
timeout 60 qemu-system-x86_64 -m 512 -display none -monitor none -serial file:log -bios /usr/share/ovmf/OVMF.fd -net none \
  -drive if=none,id=s,file=stick.img,format=raw,snapshot=on -device qemu-xhci -device usb-storage,drive=s || true
tr -d '\0' < log | grep -a STARTED-FROM-USB
