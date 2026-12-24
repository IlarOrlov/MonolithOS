# user - account management.  Runs set-uid root and checks the real user.
.include "user.inc"

.set MINPASS, 8

BSS pass1, 128
BSS pass2, 128
BSS name, 64
BSS salt, 16
BSS hash, 32
BSS hexsalt, 40
BSS hexhash, 72
BSS record, 256
BSS tmp_path, 64
BSS home, 64
BSS caller, 8

FN main
    push %rbx
    push %r12
    push %r13
    mov %rdi, %r12
    mov %rsi, %rbx
    call real_uid
    mov %eax, caller(%rip)
    cmp $2, %r12
    jb .Lusage
    mov 16(%rbx), %r13                  # optional name
    mov 8(%rbx), %rbx
    .macro CMD word, label
    mov %rbx, %rdi
    STR %rsi, "\word"
    call streq
    je \label
    .endm
    CMD whoami, .Lwhoami
    CMD list, .Llist
    CMD passwd, .Lpasswd
    CMD add, .Ladd
    CMD del, .Ldel
    CMD setup, .Lsetup
.Lusage:
    DIE "usage: user list | whoami | passwd [NAME] | add NAME | del NAME\n"

need_root:
    cmpl $0, caller(%rip)
    jne 1f
    ret
1:  DIE "user: only root may do that (try su)\n"

.Lwhoami:
    mov caller(%rip), %edi
    call user_by_uid
    mov %rax, %rsi
    mov caller(%rip), %edx
    PRINTF "%s (uid %u)\n"
    jmp .Lok

.Llist:
    lea passwd_path(%rip), %rdi
    call slurp
    test %rax, %rax
    js .Lio
    mov %rax, %rsi
    jmp out_rest
out_rest:
    call out
.Lok:
    xor %eax, %eax
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lio:
    mov %rax, %rsi
    lea passwd_path(%rip), %rdi
    call perr
    jmp exit1
exit1:
    mov $1, %edi
    SYS EXIT

.Lpasswd:
    mov caller(%rip), %edi
    call user_by_uid
    mov %rax, %rsi
    lea name(%rip), %rdi
    mov $64, %edx
    call strlcpy
    test %r13, %r13
    jz 1f
    lea name(%rip), %rdi                # somebody else's: root only
    mov %r13, %rsi
    call streq
    je 1f
    call need_root
    call take_name
    call must_exist
1:  cmpl $0, caller(%rip)
    je 2f
    STR %rdi, "Current password: "
    lea pass1(%rip), %rsi
    mov $128, %edx
    call getpass
    lea name(%rip), %rdi
    lea pass1(%rip), %rsi
    call auth_check
    test %eax, %eax
    jz 2f
    mov $2000, %edi
    SYS SLEEP
    DIE "user: wrong password\n"
2:  call ask_password
    call store_password
    STR %rdi, "user: password changed for %s"
    lea name(%rip), %rsi
    call audit_user
    PRINT "Password changed.\n"
    jmp .Lok

.Ladd:
    call need_root
    call take_name
    lea name(%rip), %rdi
    call user_by_name
    cmp $-1, %eax
    jne 8f
    call ask_password
    call create_user
    jmp .Lok
8:  DIE "user: that name exists already\n"

.Ldel:
    call need_root
    call take_name
    call must_exist
    lea name(%rip), %rdi
    STR %rsi, "root"
    call streq
    je 8f
    lea shadow_path(%rip), %rdi
    xor %esi, %esi
    mov $O_PRIVATE, %edx
    call replace_entry
    lea passwd_path(%rip), %rdi
    xor %esi, %esi
    xor %edx, %edx
    call replace_entry
    STR %rdi, "user: removed %s"
    lea name(%rip), %rsi
    call audit_user
    lea name(%rip), %rsi
    PRINTF "Account removed; files in /home/%s were kept.\n"
    jmp .Lok
8:  DIE "user: root cannot be removed\n"

# First boot.  init starts this until /etc/shadow exists.
.Lsetup:
    call need_root
    lea shadow_path(%rip), %rdi
    sub $DE_SIZEOF, %rsp
    mov %rsp, %rsi
    SYS STAT
    add $DE_SIZEOF, %rsp
    test %rax, %rax
    jz 8f
    PRINT "\nFirst boot: there are no default passwords on Monolith.\nChoose one for the administrator account \"root\".\n\n"
    movl $0x746f6f72, name(%rip)
    movb $0, name+4(%rip)
    call ask_password
    lea record(%rip), %rdi
    mov $256, %esi
    STR %rdx, "root:0:/root\n"
    call sprintf
    lea passwd_path(%rip), %rdi
    lea record(%rip), %rsi
    xor %edx, %edx
    call replace_entry
    call store_password
1:  PRINT "\nEveryday account name (empty to skip): "
    xor %edi, %edi
    call rd_open
    lea name(%rip), %rdi
    mov $64, %esi
    call getline
    test %rax, %rax
    jle 2f
    lea name(%rip), %rdi
    call valid_name
    jc 11f
    lea name(%rip), %rdi
    STR %rsi, "root"
    call streq
    je 11f
    call ask_password
    call create_user
2:  PRINT "\nSetup complete.\n"
    jmp .Lok
11: PRINT "Use 1 to 16 characters: a-z 0-9 _ -\n"
    jmp 1b
8:  DIE "user: setup has already been done\n"

take_name:                              # r13 -> name, validated
    test %r13, %r13
    jz .Lusage
    mov %r13, %rdi
    call valid_name
    jc 1f
    lea name(%rip), %rdi
    mov %r13, %rsi
    mov $64, %edx
    jmp strlcpy
1:  DIE "user: names are 1 to 16 characters: a-z 0-9 _ -\n"

must_exist:
    lea name(%rip), %rdi
    call user_by_name
    cmp $-1, %eax
    je 1f
    ret
1:  DIE "user: no such account\n"

# ask_password(): prompt twice until both agree; result in pass1
ask_password:
1:  lea name(%rip), %rsi
    PRINTF "New password for %s"
    STR %rdi, ": "
    lea pass1(%rip), %rsi
    mov $128, %edx
    call getpass
    test %rax, %rax
    js 8f
    cmp $MINPASS, %rax
    jb 7f
    STR %rdi, "Repeat password: "
    lea pass2(%rip), %rsi
    mov $128, %edx
    call getpass
    test %rax, %rax
    js 8f
    lea pass1(%rip), %rdi
    lea pass2(%rip), %rsi
    call streq
    jne 6f
    ret
6:  PRINT "The passwords differ, try again.\n"
    jmp 1b
7:  PRINT "At least 8 characters, please.\n"
    jmp 1b
8:  DIE "\nCancelled.\n"

# create_user(): name + pass1 -> account with the next free uid and a home
create_user:
    push %rbx
    push %r12
    lea passwd_path(%rip), %rdi
    call slurp
    test %rax, %rax
    js .Lio
    mov %rax, %r12
    mov $999, %ebx                      # highest uid so far
1:  mov %r12, %rdi
    mov $':', %esi
    call strchr
    test %rax, %rax
    jz 3f
    lea 1(%rax), %rdi
    call scan_num
    jc 2f
    cmp %ebx, %eax
    cmova %eax, %ebx
2:  mov $10, %esi
    call strchr
    test %rax, %rax
    jz 3f
    lea 1(%rax), %r12
    jmp 1b
3:  inc %ebx
    lea home(%rip), %rdi
    mov $64, %esi
    STR %rdx, "/home/%s"
    lea name(%rip), %rcx
    call sprintf
    lea record(%rip), %rdi
    mov $256, %esi
    STR %rdx, "%s:%u:%s\n"
    lea name(%rip), %rcx
    mov %ebx, %r8d
    lea home(%rip), %r9
    call sprintf
    lea home(%rip), %rdi                # private home directory first
    SYS MKDIR
    lea home(%rip), %rdi
    mov $0700, %esi
    SYS CHMOD
    lea home(%rip), %rdi
    mov %ebx, %esi
    SYS CHOWN
    lea passwd_path(%rip), %rdi
    lea record(%rip), %rsi
    xor %edx, %edx
    call replace_entry
    call store_password
    STR %rdi, "user: added %s"
    lea name(%rip), %rsi
    call audit_user
    lea name(%rip), %rsi
    mov %ebx, %edx
    PRINTF "Account %s created with uid %u.\n"
    pop %r12
    pop %rbx
    ret

# store_password(): hash pass1 for name and update /etc/shadow
store_password:
    push %rbx
    push %r12
    lea salt(%rip), %rdi
    mov $16, %esi
    SYS RANDOM
    SYS UPTIME                          # aim for about half a second of work
    mov %rax, %r12
    mov $20000, %ebx
    call hash_pass
    SYS UPTIME
    sub %r12, %rax
    lea 1(%rax), %rcx
    mov $20000*500, %eax
    xor %edx, %edx
    div %rcx
    mov $100000, %ecx                   # the limits are also in lib/auth.s
    cmp %rcx, %rax
    cmovb %rcx, %rax
    mov $2000000, %ecx
    cmp %rcx, %rax
    cmova %rcx, %rax
    mov %rax, %rbx
    call hash_pass
    lea hexsalt(%rip), %rdi
    lea salt(%rip), %rsi
    mov $16, %edx
    call hex_encode
    lea hexhash(%rip), %rdi
    lea hash(%rip), %rsi
    mov $32, %edx
    call hex_encode
    sub $8, %rsp
    lea hexhash(%rip), %rax             # name:iterations:salt:hash
    push %rax
    lea hexsalt(%rip), %rax
    push %rax
    push %rbx
    lea name(%rip), %rax
    push %rax
    lea record(%rip), %rdi
    mov $256, %esi
    STR %rdx, "%s:%u:%s:%s\n"
    mov %rsp, %rcx
    call vfmt
    add $40, %rsp
    lea pass1(%rip), %rdi
    xor %eax, %eax
    mov $32, %ecx
    rep stosq
    lea shadow_path(%rip), %rdi
    lea record(%rip), %rsi
    mov $O_PRIVATE, %edx
    call replace_entry
    pop %r12
    pop %rbx
    ret
hash_pass:                              # rbx iterations
    lea pass1(%rip), %rdi
    call strlen
    mov %rax, %rsi
    lea pass1(%rip), %rdi
    lea salt(%rip), %rdx
    mov %rbx, %rcx
    lea hash(%rip), %r8
    mov $32, %r9d
    jmp pbkdf2

# replace_entry(rdi path, rsi new line or 0, edx open flags): rewrite a table
# without the entry for "name", then rename it into place.
replace_entry:
    ENTER
    mov %rdi, %rbx
    mov %rsi, %rbp
    mov %edx, %r15d
    call slurp
    test %rax, %rax
    jns 1f
    STR %rax, ""
    xor %edx, %edx
1:  mov %rax, %r12                      # old text
    lea 512(%rdx), %rdi
    SYS ALLOC
    test %rax, %rax
    js 8f
    mov %rax, %r13                      # new text
    mov %rax, %r14
2:  cmpb $0, (%r12)
    je 5f
    lea name(%rip), %rdi                # does this line start with name: ?
    mov %r12, %rsi
3:  mov (%rdi), %al
    test %al, %al
    jz 31f
    cmp (%rsi), %al
    jne 32f
    inc %rdi
    inc %rsi
    jmp 3b
31: cmpb $':', (%rsi)
32: sete %cl
4:  mov (%r12), %al
    test %al, %al
    jz 2b
    inc %r12
    test %cl, %cl
    jnz 41f
    mov %al, (%r14)
    inc %r14
41: cmp $10, %al
    jne 4b
    jmp 2b
5:  test %rbp, %rbp
    jz 6f
    mov %r14, %rdi
    mov %rbp, %rsi
    mov $256, %edx
    call strlcpy
    add %rax, %r14
6:  lea tmp_path(%rip), %rdi
    mov $64, %esi
    STR %rdx, "%s.new"
    mov %rbx, %rcx
    call sprintf
    lea tmp_path(%rip), %rdi
    SYS UNLINK
    lea tmp_path(%rip), %rdi
    mov %r13, %rsi
    mov %r14, %rdx
    sub %r13, %rdx
    mov %r15d, %ecx
    call write_file
    test %rax, %rax
    js 8f
    lea tmp_path(%rip), %rdi
    mov %rbx, %rsi
    SYS RENAME
    test %rax, %rax
    js 8f
    LEAVE
    ret
8:  mov %rbx, %rdi
    mov %rax, %rsi
    call perr
    jmp exit1
