/* Packed layout: separate R, RX and RW segments, no file padding. */
OUTPUT_FORMAT(elf64-x86-64)
ENTRY(_start)
PHDRS
{
    ro   PT_LOAD FILEHDR PHDRS FLAGS(4);
    text PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
}
SECTIONS
{
    . = SIZEOF_HEADERS;
    .rodata : { *(.rodata .rodata.*) } :ro
    . = ALIGN(4096);
    .text : { *(.text._start) *(.text .text.*) } :text
    . = ALIGN(4096);
    .data : { *(.data .data.*) } :data
    .bss : { *(.bss .bss.*) *(COMMON) } :data
    /DISCARD/ : { *(.note*) *(.comment*) *(.interp) *(.eh_frame*) }
}
