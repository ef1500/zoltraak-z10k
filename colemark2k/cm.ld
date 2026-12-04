/* Like fpga/sw/link.ld, with two changes:
   - .result (the io block, cm.h) goes first in dmem, so it is always at 0x4000.
   - dmem is linked at 0x4000 instead of 0x1000. The core only decodes
     address bits 11:2 for data, so to the core (and the harness, the ISS
     and the testbenches) 0x4000 is dmem word 0, exactly like 0x1000. Spike
     keeps its boot ROM at 0x1000-0x1FFF, though, so 0x4000 is what lets the
     very same binary also run on Spike. */
ENTRY(_start)
MEMORY {
  IMEM (rx) : ORIGIN = 0x0000, LENGTH = 4K
  DMEM (rw) : ORIGIN = 0x4000, LENGTH = 4K - 16
}
SECTIONS {
  .text : { *(.text.start) *(.text .text.*) } > IMEM
  .data : { KEEP(*(.result)) *(.rodata .rodata.* .srodata .srodata.*) *(.data .data.* .sdata .sdata.*)
            . = ALIGN(4); _bss = .; *(.bss .bss.* .sbss .sbss.* COMMON) . = ALIGN(4); _ebss = .; } > DMEM
  _stack_top = ORIGIN(DMEM) + LENGTH(DMEM);
  /DISCARD/ : { *(.comment) *(.riscv.attributes) *(.note*) *(.eh_frame*) }
}
