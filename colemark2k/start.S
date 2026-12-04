# Reset entry: stack at the top of dmem (below the LED word), call main,
# then halt on the jump to self the harness watches for.
    .section .text.start
    .globl _start
_start:
    la   sp, _stack_top
    call main
halt:
    j    halt
