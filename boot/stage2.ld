OUTPUT_FORMAT(elf64-x86-64)
ENTRY(_start)
SECTIONS
{
    . = 0x8000;
    .text : { *(.text.start) *(.text .text.*) }
    .rodata : { *(.rodata .rodata.*) }
    .data : { *(.data .data.*) }
    /DISCARD/ : { *(.note*) *(.comment*) }
}
ASSERT(. <= 0x8000 + 31 * 512, "stage 2 does not fit in its 31 sectors")
