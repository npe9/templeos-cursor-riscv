/* tests/tether/tether_x86_64.S -- the x86-64 tethered asm stepper (docs/SELF_HOST_PER_ISA.md
 * section 9, T3). Linked as the BLOB of tests/x86/harness/exec_x86_64.S (long mode, low 1 GiB
 * identity-mapped, both PICs masked). Same protocol as tether_arm64.S; see that file.
 * Slots: the 16 GPRs in encoding order (rax rcx rdx rbx rsp rbp rsi rdi r8..r15) and rflags.
 * A fault prints "F <vector> <rip - CODE>" from the stub's own 32-entry IDT. x86 fetch is
 * coherent with stores, so no cache maintenance is needed before running a line.
 */
  .set COM1,    0x3F8
  .set CODE,    0x00880000
  .set CTX,     0x00890000        /* 17 slots of 8 bytes                                     */
  .set SCRATCH, 0x00900000        /* rbx points here at boot                                 */
  .set USTACK,  0x00a00000
  .set NSLOT,   17

  .code64
  .text
  .globl _start
_start:
  mov   %rsp, stubsp(%rip)
  /* the IDT: 32 interrupt gates, selector = the current CS */
  mov   %cs, %r8w
  lea   idt(%rip), %rdi
  lea   vtab(%rip), %rsi
  mov   $32, %ecx
1:  mov   (%rsi), %rax
  mov   %ax, (%rdi)
  mov   %r8w, 2(%rdi)
  movw  $0x8E00, 4(%rdi)
  shr   $16, %rax
  mov   %ax, 6(%rdi)
  shr   $16, %rax
  mov   %eax, 8(%rdi)
  movl  $0, 12(%rdi)
  add   $16, %rdi
  add   $8, %rsi
  loop  1b
  lidt  idtr(%rip)
  /* the context: zero, rbx = SCRATCH, rsp = USTACK, rflags = 2 (the always-one bit) */
  mov   $CTX, %edi
  mov   $NSLOT, %ecx
  xor   %eax, %eax
  rep stosq
  movq  $SCRATCH, CTX+3*8
  movq  $USTACK, CTX+4*8
  movq  $2, CTX+16*8
  lea   banner(%rip), %rsi
  call  puts
  call  state

loop:
  call  getc
  cmp   $'E', %al
  jne   loop
  mov   $CODE, %r14d
2:  call  getc
  cmp   $10, %al
  je    3f
  call  hexval
  shl   $4, %al
  mov   %al, %r15b
  call  getc
  call  hexval
  or    %al, %r15b
  mov   %r15b, (%r14)
  inc   %r14
  jmp   2b
3:  /* trailer: jmp back (E9 rel32) */
  lea   back(%rip), %rax
  sub   %r14, %rax
  sub   $5, %rax
  movb  $0xE9, (%r14)
  mov   %eax, 1(%r14)
  /* load the context and run; nothing after popfq changes flags (mov does not) */
  mov   %rsp, stubsp(%rip)
  pushq CTX+16*8
  popfq
  mov   CTX+1*8, %rcx
  mov   CTX+2*8, %rdx
  mov   CTX+3*8, %rbx
  mov   CTX+5*8, %rbp
  mov   CTX+6*8, %rsi
  mov   CTX+7*8, %rdi
  mov   CTX+8*8, %r8
  mov   CTX+9*8, %r9
  mov   CTX+10*8, %r10
  mov   CTX+11*8, %r11
  mov   CTX+12*8, %r12
  mov   CTX+13*8, %r13
  mov   CTX+14*8, %r14
  mov   CTX+15*8, %r15
  mov   CTX+4*8, %rsp
  mov   CTX, %rax
  jmp   tether_code             /* = CODE, by ld --defsym */
back:
  mov   %rax, CTX
#ifndef CONTROL_SKIP_STORE
  mov   %rcx, CTX+1*8           /* the control drops this store: rcx's change is lost */
#endif
  mov   %rdx, CTX+2*8
  mov   %rbx, CTX+3*8
  mov   %rsp, CTX+4*8
  mov   %rbp, CTX+5*8
  mov   %rsi, CTX+6*8
  mov   %rdi, CTX+7*8
  mov   %r8, CTX+8*8
  mov   %r9, CTX+9*8
  mov   %r10, CTX+10*8
  mov   %r11, CTX+11*8
  mov   %r12, CTX+12*8
  mov   %r13, CTX+13*8
  mov   %r14, CTX+14*8
  mov   %r15, CTX+15*8
  mov   stubsp(%rip), %rsp
  pushfq
  popq  CTX+16*8
  call  state
  jmp   loop

/* [rsp] = vector, [rsp+8] = error code (0 if the CPU pushes none), [rsp+16] = rip */
fault:
  mov   (%rsp), %r12
  mov   16(%rsp), %r13
  mov   stubsp(%rip), %rsp
  mov   $'F', %al
  call  tx
  mov   $' ', %al
  call  tx
  mov   %r12, %rax
  call  hex64
  mov   $' ', %al
  call  tx
  mov   %r13, %rax
  sub   $CODE, %rax
  call  hex64
  mov   $10, %al
  call  tx
  call  state
  jmp   loop

  .irp v,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
vec\v:
  .if (\v == 8) || (\v == 10) || (\v == 11) || (\v == 12) || (\v == 13) || (\v == 14) || (\v == 17) || (\v == 21) || (\v == 29) || (\v == 30)
  .else
  pushq $0                      /* the CPU pushed no error code for this vector */
  .endif
  pushq $\v
  jmp   fault
  .endr

/* ── COM1. These clobber rax, rcx, rdx only (al = the byte). ── */
getc:
  mov   $COM1+5, %dx
1:  in    %dx, %al
  test  $1, %al
  jz    1b
  mov   $COM1, %dx
  in    %dx, %al
  movzbl %al, %eax
  ret
tx:
  mov   %al, %cl
  mov   $COM1+5, %dx
1:  in    %dx, %al
  test  $0x20, %al
  jz    1b
  mov   %cl, %al
  mov   $COM1, %dx
  out   %al, %dx
  ret
hexval:
  sub   $'0', %al
  cmp   $10, %al
  jb    1f
  or    $0x20, %al
  sub   $('a' - '0' - 10), %al
1:  and   $15, %al
  ret
puts:                           /* rsi = string */
1:  lodsb
  test  %al, %al
  jz    2f
  call  tx
  jmp   1b
2:  ret
hex64:                          /* rax as 16 hex digits; clobbers rbx, rsi too */
  mov   %rax, %rbx
  mov   $16, %esi
1:  rol   $4, %rbx
  mov   %bl, %al
  and   $15, %al
  cmp   $10, %al
  jb    2f
  add   $('a' - 10 - '0'), %al
2:  add   $'0', %al
  call  tx
  dec   %esi
  jnz   1b
  ret
state:
  push  %r12
  push  %r13
  mov   $'S', %al
  call  tx
  mov   $CTX, %r12d
  mov   $NSLOT, %r13d
1:  mov   $' ', %al
  call  tx
  mov   (%r12), %rax
  call  hex64
  add   $8, %r12
  dec   %r13d
  jnz   1b
  mov   $10, %al
  call  tx
  pop   %r13
  pop   %r12
  ret

  .data
  .balign 16
idt:    .skip 32*16
idtr:   .word 32*16 - 1
        .quad idt
vtab:
  .irp v,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
  .quad vec\v
  .endr
stubsp: .quad 0
banner:
  .ascii "\nTETHER x86-64\nREGS"
  .ascii " rax rcx rdx rbx rsp rbp rsi rdi r8 r9 r10 r11 r12 r13 r14 r15 rflags\n"
  .byte 0
