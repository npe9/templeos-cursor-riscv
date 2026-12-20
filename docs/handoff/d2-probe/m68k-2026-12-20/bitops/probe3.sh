# probe3.sh LINES TAG ELFPREFIX: types LINES at the m68k/arm64/x86-64 prompt images ELFPREFIX_<arch>.elf
S=/private/tmp/claude-501/s/332688629608/scratchpad; cd $S
run() { local a=$1; shift; python3 probe.py ${3}_$a.elf $1 "$@" ; }
python3 probe.py ${3}_m68k.elf $1 qemu-system-m68k -M virt -cpu m68040 -m 512M -nographic > $2_m68k.txt 2>&1 &
python3 probe.py ${3}_arm64.elf $1 qemu-system-aarch64 -M virt -cpu cortex-a57 -m 512M -nographic > $2_arm64.txt 2>&1 &
python3 probe.py ${3}_x86-64.elf $1 qemu-system-x86_64 -M q35 -cpu max -m 512 -nographic -serial mon:stdio -display none > $2_x86-64.txt 2>&1 &
wait
for a in m68k arm64 x86-64; do echo "== $a"; grep -a "^ans\|lowering\|rror\|fault" $2_$a.txt | head; done
