OUTPUT_FORMAT(elf64-x86-64)
ENTRY(kstart)
SECTIONS
{
    . = 0xffffffff80200000;
    __text = .;
    .text : { *(.text.kstart) *(.text .text.*) }
    . = ALIGN(4096);
    __rodata = .;
    .rodata : {
        *(.rodata .rodata.*)
        . = ALIGN(8);
        __extable = .;    KEEP(*(.extable))    __extable_end = .;
        __smap_sites = .; KEEP(*(.smap_sites)) __smap_sites_end = .;
    }
    . = ALIGN(4096);
    __data = .;
    .data : { *(.data .data.*) . = ALIGN(512); }
    __bss = .;
    .bss : { *(.bss .bss.*) *(COMMON) }
    . = ALIGN(4096);
    __end = .;
    /DISCARD/ : { *(.note*) *(.comment*) }
}
ASSERT(__bss - __text <= 0x80000, "kernel image exceeds the loader window")
ASSERT(sys_table_end - sys_table == abi_nsys * 24, "system call table does not match abi.inc")
