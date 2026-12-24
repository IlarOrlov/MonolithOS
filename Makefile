# Monolith build.  Needs only GNU binutils, make and coreutils.
AS      := as
LD      := ld
AR      := ar
OBJCOPY := objcopy
STRIP   := strip
B       := build

IMAGE      := $(B)/monolith.img
IMAGE_MB   := 64
FS_LBA     := 2048
FS_SECTORS := $(shell echo $$(( $(IMAGE_MB) * 2048 - $(FS_LBA) )))

# Programs that run with root privileges; they check the real user themselves.
SUID := su user power

COMMON  := $(patsubst common/%.s,$(B)/common/%.o,$(wildcard common/*.s))
KOBJ    := $(patsubst kernel/%.s,$(B)/kernel/%.o,$(wildcard kernel/*.s))
ULIB    := $(patsubst user/lib/%.s,$(B)/lib/%.o,$(wildcard user/lib/*.s))
PROGS   := $(sort $(patsubst user/bin/%.s,%,$(wildcard user/bin/*.s)))
BINS    := $(addprefix $(B)/bin/,$(PROGS))
INC     := $(wildcard include/*.inc)

export QEMU ?= qemu-system-x86_64
# This port of the computer leads to port 80 of Monolith.
WEB_PORT ?= 8080
QFLAGS  ?= -m 256M -cpu max -netdev user,id=n0,hostfwd=tcp:127.0.0.1:$(WEB_PORT)-:80 -device e1000,netdev=n0

.PHONY: all host run run-serial test clean
.SECONDARY:
all: $(IMAGE)

$(B)/common/%.o: common/%.s $(INC)
	@mkdir -p $(@D)
	$(AS) -Iinclude -o $@ $<
$(B)/kernel/%.o: kernel/%.s kernel/defs.inc $(INC)
	@mkdir -p $(@D)
	$(AS) -Iinclude -Ikernel -o $@ $<
$(B)/lib/%.o: user/lib/%.s $(INC)
	@mkdir -p $(@D)
	$(AS) -Iinclude -o $@ $<
$(B)/obj/%.o: user/bin/%.s $(INC)
	@mkdir -p $(@D)
	$(AS) -Iinclude -o $@ $<

$(B)/libmono.a: $(ULIB) $(COMMON)
	@rm -f $@
	$(AR) rcs $@ $^

# Position independent, W^X, no dynamic section.  Any absolute relocation is
# a bug (it would break ASLR), so the link is rejected when one is left.
$(B)/bin/%: $(B)/obj/%.o $(B)/libmono.a user/user.ld
	@mkdir -p $(@D)
	$(LD) -pie --no-dynamic-linker -n -z noexecstack --gc-sections -T user/user.ld -o $@ $< $(B)/libmono.a
	@if readelf -rW $@ | grep -q R_X86_64; then echo "$@: absolute relocation"; rm -f $@; exit 1; fi
	$(STRIP) -s $@

# /bin lives inside the kernel image and is covered by its boot-time hash.
$(B)/initrd.s: $(BINS) Makefile
	@{ echo '.section .rodata'; echo '.balign 16'; echo '.globl initrd_table, initrd_count'; \
	  echo 'initrd_table:'; \
	  for p in $(PROGS); do s=0; case " $(SUID) " in *" $$p "*) s=1;; esac; \
	    echo "98: .ascii \"$$p\""; echo ".org 98b+24, 0"; \
	    echo ".quad img_$$p, end_$$p - img_$$p, $$s"; done; \
	  echo '.quad 0, 0, 0, 0, 0, 0'; echo '.set initrd_count, $(words $(PROGS))'; \
	  for p in $(PROGS); do echo '.balign 16'; echo "img_$$p: .incbin \"$(B)/bin/$$p\""; \
	    echo "end_$$p:"; done; } > $@
$(B)/initrd.o: $(B)/initrd.s
	$(AS) -o $@ $<

$(B)/kernel.elf: $(KOBJ) $(COMMON) $(B)/initrd.o kernel/kernel.ld
	$(LD) -n --no-warn-rwx-segments -T kernel/kernel.ld -o $@ $(KOBJ) $(COMMON) $(B)/initrd.o
$(B)/kernel.bin: $(B)/kernel.elf
	$(OBJCOPY) -O binary -R .bss $< $@

# The loader embeds the kernel's size and SHA-256.
$(B)/kernel_hash.inc: $(B)/kernel.bin
	@sha256sum $< | cut -c1-64 | sed 's/../0x&,/g; s/,$$//; s/^/.byte /' > $@
$(B)/stage2.o: boot/stage2.s $(B)/kernel_hash.inc $(INC)
	$(AS) -Iinclude -I$(B) --defsym KSECTORS=$$(( $$(stat -c %s $(B)/kernel.bin) / 512 )) -o $@ $<
$(B)/stage2.bin: $(B)/stage2.o $(COMMON) boot/stage2.ld
	$(LD) --gc-sections --no-warn-rwx-segments -T boot/stage2.ld -o $(B)/stage2.elf $(B)/stage2.o $(COMMON)
	$(OBJCOPY) -O binary $(B)/stage2.elf $@
$(B)/mbr.bin: boot/mbr.s
	@mkdir -p $(@D)
	$(AS) --defsym FS_LBA=$(FS_LBA) --defsym FS_SECTORS=$(FS_SECTORS) -o $(B)/mbr.o $<
	$(LD) -Ttext 0x7c00 --oformat binary -o $@ $(B)/mbr.o

# Rebuilding only replaces the system area: files on an existing image stay.
$(IMAGE): $(B)/mbr.bin $(B)/stage2.bin $(B)/kernel.bin
	@[ -f $@ ] || truncate -s $(IMAGE_MB)M $@
	dd if=$(B)/mbr.bin of=$@ conv=notrunc status=none
	dd if=$(B)/stage2.bin of=$@ seek=1 conv=notrunc status=none
	dd if=$(B)/kernel.bin of=$@ seek=32 conv=notrunc status=none
	@touch $@
	@echo "$@ ready: kernel $$(stat -c %s $(B)/kernel.bin) bytes, $(words $(PROGS)) programs"

# Programs built for the host, to test them without a virtual machine.
HOSTLIB := $(patsubst user/lib/%.s,$(B)/host/lib/%.o,$(filter-out user/lib/crt.s,$(wildcard user/lib/*.s)))
$(B)/host/lib/%.o: user/lib/%.s tests/host/user.inc $(INC)
	@mkdir -p $(@D)
	$(AS) -Itests/host -Iinclude -o $@ $<
$(B)/host/%.o: user/bin/%.s tests/host/user.inc $(INC)
	@mkdir -p $(@D)
	$(AS) -Itests/host -Iinclude -o $@ $<
$(B)/host/libmono.a: $(HOSTLIB) $(COMMON)
	@rm -f $@
	$(AR) rcs $@ $^
$(B)/host/shim.o: tests/host/shim.s tests/host/user.inc $(INC)
	@mkdir -p $(@D)
	$(AS) -Itests/host -Iinclude -o $@ $<
$(B)/host/%: $(B)/host/%.o $(B)/host/shim.o $(B)/host/libmono.a
	$(LD) --gc-sections -z noexecstack -o $@ $< $(B)/host/shim.o $(B)/host/libmono.a
host: $(addprefix $(B)/host/,asm dis diff)

run: $(IMAGE)
	$(QEMU) $(QFLAGS) -drive file=$(IMAGE),format=raw,if=ide -serial stdio
run-serial: $(IMAGE)
	$(QEMU) $(QFLAGS) -drive file=$(IMAGE),format=raw,if=ide -nographic

test: $(IMAGE) host
	python3 tests/run.py $(TESTS)

clean:
	rm -rf $(B)
