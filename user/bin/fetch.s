# fetch [-i] [-o FILE] URL - HTTP download; -i also shows the reply headers.
# Follows redirects, understands chunked replies and notices when a download
# ends too early.
.include "user.inc"

.set BUFSZ, 16384
.set URLSZ, 1024
.set MAXHOPS, 5

BSS buf, BUFSZ+8                        # header first, then body data
BSS pos, 8                              # unread part of buf
BSS end, 8
BSS url, URLSZ
BSS newurl, URLSZ
BSS host, 256
BSS port, 8
BSS path, 8                             # inside url, "" for the start page
BSS req, URLSZ+512
BSS f_head, 8
BSS outfd, 8
BSS sockfd, 8
BSS total, 8

FN main
    ENTER
    lea 8(%rsi), %rbx
    xor %r12d, %r12d                    # output file
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz usage
    STR %rsi, "-i"
    call streq
    jne 2f
    movb $1, f_head(%rip)
    add $8, %rbx
    jmp 1b
2:  mov (%rbx), %rdi
    STR %rsi, "-o"
    call streq
    jne 3f
    mov 8(%rbx), %r12
    test %r12, %r12
    jz usage
    add $16, %rbx
    jmp 1b
3:  cmpq $0, 8(%rbx)
    jne usage
    mov (%rbx), %rdi
    call strlen
    cmp $URLSZ-1, %rax
    jae usage
    lea url(%rip), %rdi
    mov (%rbx), %rsi
    mov $URLSZ, %edx
    call strlcpy
    mov $MAXHOPS+1, %r13d
4:  call parse_url
    call request                        # -> eax status; pos, end: body
    mov %eax, %r15d
    lea -301(%rax), %ecx                # 301 302 303 307 308
    cmp $7, %ecx
    ja 5f
    mov $0b11000111, %eax
    bt %ecx, %eax
    jnc 5f
    STR %rdi, "location"
    call field
    test %rax, %rax
    jz 5f
    dec %r13d
    jnz 41f
    DIE "fetch: too many redirections\n"
41: mov %rax, %rsi
    call redirect
    mov sockfd(%rip), %edi
    SYS CLOSE
    jmp 4b

5:  movl $1, outfd(%rip)
    test %r12, %r12
    jz 6f
    mov %r12, %rdi
    mov $O_WRITE|O_CREATE|O_TRUNC, %esi
    SYS OPEN
    test %rax, %rax
    js out_failed
    mov %eax, outfd(%rip)
6:  xor %ebx, %ebx                      # 1 when the body is not complete
    STR %rdi, "transfer-encoding"
    call field
    test %rax, %rax
    jz 7f
    mov %rax, %rdi
    STR %rsi, "chunked"
    call same_word
    jne 7f
    call chunks
    jmp 9f
7:  STR %rdi, "content-length"
    call field
    test %rax, %rax
    jz 8f
    mov %rax, %rdi
    call scan_num
    jc 8f
    mov %rax, %rdi
    mov %rax, %rbp
    call copy
    jnc 10f
    mov total(%rip), %rsi
    mov %rbp, %rdx
    STR %rdi, "fetch: the connection ended after %u of %u bytes\n"
    call eprintf
    inc %ebx
    jmp 10f
8:  mov $-1, %rdi                       # until the server closes
    call copy
    jmp 10f
9:  jnc 10f
    STR %rdi, "fetch: the reply ended too early or is damaged\n"
    call eprintf
    inc %ebx
10: test %r12, %r12
    jz 11f
    mov total(%rip), %rsi
    mov %r12, %rdx
    mov %r15d, %ecx
    PRINTF "%u bytes saved to %s (status %u)\n"
11: cmp $400, %r15d
    jb 12f
    mov %r15d, %esi
    STR %rdi, "fetch: server answered with status %u\n"
    call eprintf
    mov $1, %ebx
12: mov %ebx, %eax
    LEAVE
    ret
usage:
    DIE "usage: fetch [-i] [-o FILE] [http://]HOST[:PORT][/PATH]\n"
out_failed:                             # rax error, r12 file or 0
    test %r12, %r12
    jz 1f
    mov %r12, %rdi
    mov %rax, %rsi
    call perr
1:  mov $1, %edi
    SYS EXIT
net_failed:                             # rax error
    lea host(%rip), %rdi
    mov %rax, %rsi
    call perr
    mov $1, %edi
    SYS EXIT

# parse_url(): url -> host, port, path
parse_url:
    push %rbx
    lea url(%rip), %rdi
    movabs $0x2f2f3a7370747468, %rax    # "https://"
    cmp %rax, (%rdi)
    jne 1f
    mov %rdi, %rsi
    STR %rdi, "fetch: %s\nfetch: https needs TLS, which Monolith does not implement\n"
    call eprintf
    mov $1, %edi
    SYS EXIT
1:  movabs $0x002f2f3a70747468, %rax    # "http://"
    mov (%rdi), %rcx
    shl $8, %rcx
    shr $8, %rcx
    cmp %rax, %rcx
    jne 2f
    add $7, %rdi
2:  lea host(%rip), %rsi
    xor %ecx, %ecx
    movl $80, port(%rip)
3:  mov (%rdi), %al
    test %al, %al
    jz 5f
    cmp $'/', %al
    je 5f
    cmp $':', %al
    je 4f
    cmp $32, %al                        # nothing that could split the header
    jbe usage
    cmp $255, %ecx
    jae usage
    mov %al, (%rsi,%rcx)
    inc %ecx
    inc %rdi
    jmp 3b
4:  inc %rdi
    push %rcx
    call scan_num
    pop %rcx
    jc usage
    lea -1(%rax), %rdx
    cmp $65535, %rdx
    jae usage
    mov %eax, port(%rip)
    mov (%rdi), %al
    test %al, %al
    jz 5f
    cmp $'/', %al
    jne usage
5:  test %ecx, %ecx
    jz usage
    lea host(%rip), %rsi
    movb $0, (%rsi,%rcx)
    mov %rdi, path(%rip)
6:  mov (%rdi), %al
    test %al, %al
    jz 8f
    cmp $'#', %al                       # a fragment stays here
    je 7f
    inc %rdi
    cmp $32, %al
    ja 6b
    jmp usage
7:  movb $0, (%rdi)
8:  pop %rbx
    ret

# request() -> eax status code.  buf holds the header as text, pos..end the
# part of the body that came with it.
request:
    push %r12
    push %r13
    push %r14
    lea host(%rip), %rdi
    call host_or_die
    mov %eax, %edi
    mov port(%rip), %esi
    mov $8000, %edx
    SYS CONNECT
    test %rax, %rax
    js net_failed
    mov %eax, sockfd(%rip)
    mov path(%rip), %rcx
    STR %rax, "/"
    cmpb $0, (%rcx)
    cmove %rax, %rcx
    lea req(%rip), %rdi
    mov $URLSZ+512, %esi
    lea host(%rip), %r8
    mov port(%rip), %r9d
    STR %rdx, "GET %s HTTP/1.0\r\nHost: %s:%u\r\nUser-Agent: fetch\r\nConnection: close\r\n\r\n"
    cmp $80, %r9d
    jne 1f
    STR %rdx, "GET %s HTTP/1.0\r\nHost: %s\r\nUser-Agent: fetch\r\nConnection: close\r\n\r\n"
1:  call sprintf
    mov sockfd(%rip), %edi
    lea req(%rip), %rsi
    mov %rax, %rdx
    call write_all
    test %rax, %rax
    js net_failed

    xor %r13d, %r13d                    # bytes of the header so far
2:  lea buf(%rip), %rsi
    add %r13, %rsi
    mov $BUFSZ-1, %edx
    sub %r13, %rdx
    jz not_http
    call receive
    test %rax, %rax
    jz not_http
    add %rax, %r13
    lea buf(%rip), %rdi
    movb $0, (%rdi,%r13)
    mov %rdi, %rsi                      # look for the empty line
3:  mov (%rsi), %al
    test %al, %al
    jz 2b
    inc %rsi
    cmp $10, %al
    jne 3b
    cmpb $10, (%rsi)
    je 4f
    cmpw $0x0a0d, (%rsi)
    jne 3b
    inc %rsi
4:  mov %rsi, %r14                      # the newline of the empty line
    lea 1(%rsi), %rax
    mov %rax, pos(%rip)
    lea buf(%rip), %rcx
    add %r13, %rcx
    mov %rcx, end(%rip)
    cmpl $0x50545448, buf(%rip)         # "HTTP"
    jne not_http
    cmpb $0, f_head(%rip)
    je 5f
    lea buf(%rip), %rsi
    lea 1(%r14), %rdx
    sub %rsi, %rdx
    mov $2, %edi
    call write_all
5:  movb $0, (%r14)
    lea buf(%rip), %rdi
    mov $' ', %esi
    call strchr
    test %rax, %rax
    jz not_http
    lea 1(%rax), %rdi
    call scan_num
    jc not_http
    pop %r14
    pop %r13
    pop %r12
    ret
not_http:
    DIE "fetch: not a valid HTTP reply\n"

receive:                                # rsi buf, rdx size -> rax, 0 at end
    mov sockfd(%rip), %edi
    mov $15000, %r10d
    xor %r8d, %r8d
    SYS RECVFROM
    test %rax, %rax
    js net_failed
    ret

# field(rdi lower-case name) -> rax its value in the header, 0 if it is absent
field:
    push %rbx
    push %r12
    mov %rdi, %r12
    lea buf(%rip), %rbx
1:  mov (%rbx), %al                     # next line
    test %al, %al
    jz 4f
    inc %rbx
    cmp $10, %al
    jne 1b
    xor %ecx, %ecx
2:  mov (%r12,%rcx), %dl
    mov (%rbx,%rcx), %al
    test %dl, %dl
    jz 3f
    cmp $'A', %al
    jb 21f
    cmp $'Z', %al
    ja 21f
    or $0x20, %al
21: cmp %al, %dl
    jne 1b
    inc %ecx
    jmp 2b
3:  cmp $':', %al
    jne 1b
    lea 1(%rbx,%rcx), %rax
31: cmpb $' ', (%rax)
    jne 5f
    inc %rax
    jmp 31b
4:  xor %eax, %eax
5:  pop %r12
    pop %rbx
    ret

same_word:                              # rdi text, rsi lower-case word -> ZF
1:  mov (%rsi), %al
    test %al, %al
    jz 2f
    mov (%rdi), %cl
    or $0x20, %cl
    cmp %cl, %al
    jne 3f
    inc %rsi
    inc %rdi
    jmp 1b
2:  cmpb $' ', (%rdi)                   # end of the value
    ja 3f
    xor %eax, %eax
3:  ret

# redirect(rsi Location value): work out the new url
redirect:
    push %rbx
    mov %rsi, %rbx
    mov %rsi, %rax                      # the value ends with the line
1:  cmpb $32, (%rax)
    jbe 2f
    inc %rax
    jmp 1b
2:  movb $0, (%rax)
    lea newurl(%rip), %rdi
    mov $URLSZ, %esi
    mov %rbx, %rcx
    STR %rdx, "%s"
    cmpl $0x70747468, (%rbx)            # "http..."
    je 5f
    lea host(%rip), %rcx
    mov port(%rip), %r8d
    mov %rbx, %r9
    STR %rdx, "http://%s:%u%s"
    cmpb $'/', (%rbx)
    je 5f
    mov path(%rip), %rax                # relative: replace the last component
    mov %rax, %r10
3:  cmpb $0, (%rax)
    je 4f
    cmpb $'?', (%rax)
    je 4f
    cmpb $'/', (%rax)
    lea 1(%rax), %rax
    jne 3b
    mov %rax, %r10
    jmp 3b
4:  movb $0, (%r10)
    mov path(%rip), %r9
    STR %rdx, "http://%s:%u%s"
    cmpb $0, (%r9)
    jne 41f
    STR %r9, "/"
41: call sprintf
    lea newurl(%rip), %rdi
    add %rax, %rdi
    mov $URLSZ, %edx
    sub %rax, %rdx
    mov %rbx, %rsi
    call strlcpy
    jmp 6f
5:  call sprintf
6:  lea url(%rip), %rdi
    lea newurl(%rip), %rsi
    mov $URLSZ, %edx
    call strlcpy
    pop %rbx
    ret

more:                                   # make pos..end non-empty; CF at the
    mov pos(%rip), %rax                 # end of the stream
    cmp end(%rip), %rax
    jb 1f
    lea buf(%rip), %rsi
    mov %rsi, pos(%rip)
    mov $BUFSZ, %edx
    call receive
    lea buf(%rip), %rcx
    lea (%rcx,%rax), %rdx
    mov %rdx, end(%rip)
    cmp $1, %rax                        # CF when 0
    ret
1:  clc
    ret

# copy(rdi bytes) from the connection to the output; CF when it ends early
copy:
    push %rbx
    push %rbp
    mov %rdi, %rbx
1:  test %rbx, %rbx
    jz 3f
    call more
    jc 4f
    mov pos(%rip), %rsi
    mov end(%rip), %rdx
    sub %rsi, %rdx
    cmp %rbx, %rdx
    cmova %rbx, %rdx
    mov %rdx, %rbp
    mov outfd(%rip), %edi
    call write_all
    test %rax, %rax
    js out_failed
    add %rbp, pos(%rip)
    add %rbp, total(%rip)
    sub %rbp, %rbx
    jmp 1b
3:  clc
4:  pop %rbp
    pop %rbx
    ret

chunks:                                 # chunked transfer coding; CF on error
    push %rbx
1:  xor %ebx, %ebx                      # size in hexadecimal
2:  call get
    jc 9f
    mov %eax, %ecx
    sub $'0', %ecx
    cmp $9, %ecx
    jbe 3f
    or $0x20, %eax
    lea -'a'(%rax), %ecx
    cmp $5, %ecx
    ja 4f
    add $10, %ecx
3:  mov %rbx, %rdx
    shr $56, %rdx
    stc
    jnz 9f
    shl $4, %rbx
    or %rcx, %rbx
    jmp 2b
4:  call to_newline                     # extensions, carriage return
    jc 9f
    test %rbx, %rbx
    jz 9f                               # the last one (CF is clear)
    mov %rbx, %rdi
    call copy
    jc 9f
    call get                            # line end after the data
    jc 9f
    call to_newline
    jnc 1b
9:  pop %rbx
    ret
get:                                    # -> eax next byte, CF at the end
    call more
    jc 1f
    mov pos(%rip), %rcx
    movzbl (%rcx), %eax
    incq pos(%rip)
    clc
1:  ret
to_newline:                             # skip up to a newline, which may be
1:  mov pos(%rip), %rcx
    cmpb $10, -1(%rcx)                  # the byte that was just read
    je 2f
    call get
    jnc 1b
    ret
2:  clc
    ret
