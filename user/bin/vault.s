# vault - password-protected files
#   vault seal [-w] FILE [OUT]   encrypt (to FILE.vault); -w wipes the original
#   vault open FILE [OUT]        decrypt (to the name without .vault)
#   vault show FILE              decrypt to the terminal only
#
# Layout: magic 8, iterations 4, zero 4, salt 16, nonce 12, zero 4, tag 32, then
# the encrypted data.  PBKDF2-HMAC-SHA256 turns the password into two keys: one
# for ChaCha20, one for HMAC-SHA256 over everything except the tag.  The tag is
# checked before anything is decrypted.
.include "user.inc"

.set V_MAGIC, 0
.set V_ITER, 8
.set V_SALT, 16
.set V_NONCE, 32
.set V_TAG, 48
.set V_DATA, 80
.set ITERATIONS, 100000
.set MAX_ITER, 10000000
.set MAGIC, 0x0a31544c5541564d          # "MVAULT1\n"

BSS header, V_DATA
BSS pass1, 128
BSS pass2, 128
BSS keys, 64
BSS cipher, 64
BSS mac, 312
BSS tag, 32
BSS outname, 520
BSS f_wipe, 8

FN main
    ENTER
    lea 8(%rsi), %rbx
    mov (%rbx), %rbp
    test %rbp, %rbp
    jz .Lusage
    add $8, %rbx
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz .Lusage
    STR %rsi, "-w"
    call streq
    jne 1f
    movb $1, f_wipe(%rip)
    add $8, %rbx
    cmpq $0, (%rbx)
    je .Lusage
1:  mov %rbp, %rdi
    STR %rsi, "seal"
    call streq
    je seal
    cmpb $0, f_wipe(%rip)
    jne .Lusage
    xor %r15d, %r15d
    mov %rbp, %rdi
    STR %rsi, "open"
    call streq
    je unseal
    inc %r15d                           # to the terminal
    mov %rbp, %rdi
    STR %rsi, "show"
    call streq
    je unseal
.Lusage:
    DIE "usage: vault seal [-w] FILE [OUT]\n       vault open FILE [OUT]\n       vault show FILE\n"

.Lfail:                                 # rax -errno about (rbx)
    mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    mov %eax, %ebx
    call forget
    mov %ebx, %eax
    LEAVE
    ret
.Ldone:
    call forget
    xor %eax, %eax
    LEAVE
    ret

seal:
    mov (%rbx), %rdi
    call slurp
    test %rax, %rax
    js .Lfail
    mov %rax, %rbp
    mov %rdx, %r12
    lea outname(%rip), %rdi             # default name
    mov $500, %esi
    STR %rdx, "%s.vault"
    mov (%rbx), %rcx
    call sprintf
    call out_name
    STR %rdi, "New password: "
    lea pass1(%rip), %rsi
    mov $128, %edx
    call getpass
    cmp $8, %rax
    jl 8f
    STR %rdi, "Repeat: "
    lea pass2(%rip), %rsi
    mov $128, %edx
    call getpass
    test %rax, %rax
    js 7f
    lea pass1(%rip), %rdi
    lea pass2(%rip), %rsi
    call streq
    jne 7f
    movabs $MAGIC, %rax
    mov %rax, header+V_MAGIC(%rip)
    movl $ITERATIONS, header+V_ITER(%rip)
    lea header+V_SALT(%rip), %rdi       # fresh salt and nonce every time
    mov $V_NONCE+12-V_SALT, %esi
    SYS RANDOM
    call derive
    call crypt
    lea header+V_TAG(%rip), %rdi
    call authenticate
    lea outname(%rip), %rdi             # header, then the data
    mov $O_WRITE|O_CREATE|O_TRUNC|O_PRIVATE, %esi
    SYS OPEN
    test %rax, %rax
    js 6f
    mov %eax, %r13d
    mov %eax, %edi
    lea header(%rip), %rsi
    mov $V_DATA, %edx
    call write_all
    test %rax, %rax
    js 5f
    mov %r13d, %edi
    mov %rbp, %rsi
    mov %r12, %rdx
    call write_all
    test %rax, %rax
    js 5f
    mov %r13d, %edi
    SYS CLOSE
    lea outname(%rip), %rsi
    PRINTF "sealed %s\n"
    cmpb $0, f_wipe(%rip)
    je .Ldone
    mov (%rbx), %rdi
    call wipe_file
    test %rax, %rax
    js .Lfail
    jmp .Ldone
5:  push %rax                           # disk full: leave no half file
    push %rax
    lea outname(%rip), %rdi
    SYS UNLINK
    pop %rax
    pop %rax
6:  lea outname(%rip), %rcx
    mov %rcx, (%rbx)
    jmp .Lfail
7:  DIE "vault: the passwords do not match\n"
8:  DIE "vault: use at least 8 characters\n"

unseal:
    mov (%rbx), %rdi
    call slurp
    test %rax, %rax
    js .Lfail
    mov %rdx, %r12
    sub $V_DATA, %r12
    jb 8f
    mov %rax, %rsi
    lea V_DATA(%rax), %rbp
    lea header(%rip), %rdi
    mov $V_DATA, %ecx
    rep movsb
    movabs $MAGIC, %rax
    cmp %rax, header+V_MAGIC(%rip)
    jne 8f
    mov header+V_ITER(%rip), %eax       # a forged count must not hang us
    dec %eax
    cmp $MAX_ITER, %eax
    jae 8f
    test %r15d, %r15d
    jnz 2f
    lea outname(%rip), %rdi
    mov (%rbx), %rsi
    mov $500, %edx
    call strlcpy
    cmp $7, %rax
    jb 1f
    lea outname-6(%rip), %rcx
    add %rax, %rcx
    cmpl $0x7561762e, (%rcx)            # ".vault"
    jne 1f
    cmpw $0x746c, 4(%rcx)
    jne 1f
    movb $0, (%rcx)
    jmp 11f
1:  cmpq $0, 8(%rbx)                    # no name to derive one from
    je .Lusage
11: call out_name
2:  STR %rdi, "Password: "
    lea pass1(%rip), %rsi
    mov $128, %edx
    call getpass
    test %rax, %rax
    js 7f
    call derive
    lea tag(%rip), %rdi
    call authenticate
    lea tag(%rip), %rdi
    lea header+V_TAG(%rip), %rsi
    mov $32, %edx
    call memcmp_ct
    test %eax, %eax
    jnz 7f
    call crypt
    test %r15d, %r15d
    jz 3f
    mov %rbp, %rsi
    mov %r12, %rdx
    call out
    jmp .Ldone
3:  lea outname(%rip), %rdi
    mov %rbp, %rsi
    mov %r12, %rdx
    mov $O_PRIVATE, %ecx
    call write_file
    test %rax, %rax
    js 4f
    lea outname(%rip), %rsi
    PRINTF "opened %s\n"
    jmp .Ldone
4:  lea outname(%rip), %rcx
    mov %rcx, (%rbx)
    jmp .Lfail
7:  DIE "vault: wrong password, or the file was changed\n"
8:  mov (%rbx), %rsi
    DIE "vault: %s: not a vault file\n"

# out_name(): take the name from the command line if there is one; an existing
# file is never overwritten
out_name:
    mov 8(%rbx), %rsi
    test %rsi, %rsi
    jz 1f
    cmpq $0, 16(%rbx)
    jne .Lusage
    lea outname(%rip), %rdi
    mov $500, %edx
    call strlcpy
1:  sub $DE_SIZEOF, %rsp
    lea outname(%rip), %rdi
    mov %rsp, %rsi
    SYS STAT
    add $DE_SIZEOF, %rsp
    cmp $-ENOENT, %rax
    jne 2f
    ret
2:  lea outname(%rip), %rsi
    DIE "vault: %s exists already\n"

derive:                                 # password -> cipher and MAC keys
    lea pass1(%rip), %rdi
    call strlen
    mov %rax, %rsi
    lea pass1(%rip), %rdi
    lea header+V_SALT(%rip), %rdx
    mov header+V_ITER(%rip), %ecx
    lea keys(%rip), %r8
    mov $64, %r9d
    jmp pbkdf2

crypt:                                  # rbp data, r12 length, in place
    lea cipher(%rip), %rdi
    lea keys(%rip), %rsi
    lea header+V_NONCE(%rip), %rdx
    call chacha20_init
    lea cipher(%rip), %rdi
    mov %rbp, %rsi
    mov %r12, %rdx
    jmp chacha20_xor

authenticate:                           # rdi: where the tag goes
    push %rdi
    lea mac(%rip), %rdi
    lea keys+32(%rip), %rsi
    mov $32, %edx
    call hmac_init
    lea mac(%rip), %rdi
    lea header(%rip), %rsi
    mov $V_TAG, %edx
    call hmac_update
    lea mac(%rip), %rdi
    mov %rbp, %rsi
    mov %r12, %rdx
    call hmac_update
    lea mac(%rip), %rdi
    pop %rsi
    jmp hmac_final

forget:                                 # secrets do not outlive their use
    lea pass1(%rip), %rdi
    call 1f
    lea pass2(%rip), %rdi
    call 1f
    lea keys(%rip), %rdi
    mov $64/8, %ecx
    jmp 2f
1:  mov $128/8, %ecx
2:  xor %eax, %eax
    rep stosq
    ret
