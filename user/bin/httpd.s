# httpd [-p PORT] [DIR] - static web server (default: port 80, /srv)
# After binding the port the server gives up root.  Every request runs in its
# own process that can only read files.
.include "user.inc"

.set MAXCHILD, 8
.set NOBODY, 65534

BSS fds, 16
BSS peer, 16
BSS addr, 32
BSS buf, 8192
BSS path, 1024
BSS head, 512
BSS info, DE_SIZEOF
BSS line, 1024
BSS root, 512

FN main
    ENTER
    mov %rsi, %rbx
    cmp $3, %rdi
    jne 1f
    mov 8(%rbx), %rdi
    STR %rsi, "-c"
    call streq
    je .Lrequest
1:  add $8, %rbx
    mov $80, %r12d
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 2f
    STR %rsi, "-p"
    call streq
    jne 2f
    mov 8(%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    call parse_port
    jc 9f
    mov %eax, %r12d
    add $16, %rbx
2:  mov (%rbx), %rdi
    test %rdi, %rdi
    jnz 21f
    STR %rdi, "/srv"
21: mov %rdi, %rbp
    SYS CHDIR
    test %rax, %rax
    js 8f
    mov %r12d, %edi
    SYS LISTEN
    STR %rbp, "httpd"
    test %rax, %rax
    js 8f
    mov %eax, %r13d
    call eff_uid
    test %eax, %eax
    jnz 3f
    mov $NOBODY, %edi
    SYS SETUID
    test %rax, %rax
    js 8f
3:  mov $CAP_NET|CAP_SPAWN|CAP_READ, %edi
    SYS PLEDGE
    lea root(%rip), %rdi
    mov $512, %esi
    SYS GETCWD
    lea root(%rip), %rsi
    mov %r12d, %edx
    PRINTF "httpd: serving %s on port %u, ^C stops\n"
    xor %r14d, %r14d                    # requests in progress
4:  mov %r13d, %edi
    lea peer(%rip), %rsi
    mov $1000, %edx
    SYS ACCEPT
    test %rax, %rax
    js 6f
    mov %eax, %r15d
    lea addr(%rip), %rdi
    mov $32, %esi
    STR %rdx, "%i"
    mov peer(%rip), %ecx
    call sprintf
    mov %r15d, fds(%rip)
    mov %r15d, fds+4(%rip)
    movl $1, fds+8(%rip)                # its log goes to our output
    pushq $0
    lea addr(%rip), %rax
    push %rax
    STR %rax, "-c"
    push %rax
    STR %rax, "httpd"
    push %rax
    mov %rsp, %rsi
    STR %rdi, "/bin/httpd"
    lea fds(%rip), %rdx
    xor %r10d, %r10d
    mov $CAP_READ|CAP_NET, %r8d
    SYS SPAWN
    add $32, %rsp
    test %rax, %rax
    js 5f
    inc %r14d
5:  mov %r15d, %edi
    SYS CLOSE
6:  cmp $-EINTR, %rax
    je 7f
61: test %r14d, %r14d                   # collect finished ones; wait for one
    jz 4b                               # when too many are running
    mov $-1, %rdi
    xor %esi, %esi
    xor %edx, %edx
    cmp $MAXCHILD, %r14d
    setb %dl
    SYS WAIT
    test %rax, %rax
    jle 4b
    dec %r14d
    jmp 61b
7:  xor %eax, %eax
    LEAVE
    ret
8:  mov %rbp, %rdi
    mov %rax, %rsi
    call perr
    LEAVE
    ret
9:  DIE "usage: httpd [-p PORT] [DIR]\n"

# httpd -c ADDRESS: one request on standard input
.Lrequest:
    mov 16(%rbx), %rax                  # peer address, for the log
    mov %rax, peer_name(%rip)
    xor %r12d, %r12d
    SYS UPTIME
    lea 10000(%rax), %r13               # the whole header within 10 s
1:  xor %edi, %edi
    lea buf(%rip), %rsi
    add %r12, %rsi
    mov $8191, %edx
    sub %r12, %rdx
    jz .Lbadreq
    mov $5000, %r10d
    xor %r8d, %r8d
    SYS RECVFROM
    test %rax, %rax
    jle .Lquit
    add %rax, %r12
    lea buf(%rip), %rdi
    movb $0, (%rdi,%r12)
    call header_done
    je 2f
    SYS UPTIME
    cmp %r13, %rax
    jb 1b
.Lquit:
    xor %eax, %eax
    LEAVE
    ret

2:  mov $CAP_READ, %edi                 # nothing below needs the network
    SYS PLEDGE
    xor %ebp, %ebp                      # HEAD: no body
    lea buf(%rip), %rsi
    cmpl $0x20544547, (%rsi)            # "GET "
    lea 4(%rsi), %rdi
    je 3f
    cmpl $0x44414548, (%rsi)            # "HEAD"
    jne .Lbadmethod
    cmpb $' ', 4(%rsi)
    jne .Lbadmethod
    lea 5(%rsi), %rdi
    inc %ebp
3:  cmpb $'/', (%rdi)
    jne .Lbadreq
    lea path(%rip), %rsi                # "." + decoded path
    movb $'.', (%rsi)
    mov $1, %ecx
4:  mov (%rdi), %al
    inc %rdi
    cmp $32, %al
    jbe 6f
    cmp $'?', %al
    je 6f
    cmp $'%', %al
    jne 5f
    push %rcx
    push %rsi
    push %rdi
    sub $8, %rsp
    mov %rdi, %rsi
    mov %rsp, %rdi
    mov $1, %edx
    call hex_decode
    pop %rax
    pop %rdi
    pop %rsi
    pop %rcx
    jc .Lbadreq
    add $2, %rdi
    cmp $32, %al
    jb .Lbadreq
5:  cmp $500, %ecx
    jae .Lbadreq
    cmp $'.', %al                       # no component may start with a dot:
    jne 51f                             # neither ".." nor hidden files
    cmpb $'/', -1(%rsi,%rcx)
    je .Lnotfound
51: mov %al, (%rsi,%rcx)
    inc %ecx
    jmp 4b
6:  movb $0, (%rsi,%rcx)

    lea path(%rip), %rdi
    lea info(%rip), %rsi
    SYS STAT
    test %rax, %rax
    js .Lnotfound
    cmpw $T_DIR, info+DE_TYPE(%rip)
    jne 7f
    lea path(%rip), %rdi                # directory: must end in a slash so
    call strlen                         # that relative links work
    lea path(%rip), %rdi
    cmpb $'/', -1(%rdi,%rax)
    jne .Lredirect
    lea (%rdi,%rax), %r14
    mov %r14, %rdi
    STR %rsi, "index.html"
    mov $16, %edx
    call strlcpy
    lea path(%rip), %rdi
    lea info(%rip), %rsi
    SYS STAT
    test %rax, %rax
    jns 7f
    movb $0, (%r14)
    jmp .Llisting
7:  lea path(%rip), %rdi
    xor %esi, %esi
    SYS OPEN
    test %rax, %rax
    js .Lnotfound
    mov %eax, %r12d
    mov $200, %edi
    mov info+DE_SIZE(%rip), %rsi
    call mime
    mov %rax, %rdx
    call reply
    test %ebp, %ebp
    jnz .Lquit
    mov info+DE_SIZE(%rip), %r13        # exactly the announced length
8:  test %r13, %r13
    jz .Lquit
    mov %r12d, %edi
    lea big(%rip), %rsi
    mov $65536, %edx
    cmp %rdx, %r13
    cmovb %r13, %rdx
    SYS READ
    test %rax, %rax
    jle .Lquit
    sub %rax, %r13
    mov %rax, %rdx
    lea big(%rip), %rsi
    call out
    jmp 8b
BSS big, 65536

.Lbadreq:
    mov $400, %edi
    jmp 1f
.Lnotfound:
    mov $404, %edi
    jmp 1f
.Lbadmethod:
    xor %ebp, %ebp
    mov $405, %edi
1:  mov %edi, %r12d
    lea path(%rip), %rdi
    mov $64, %esi
    STR %rdx, "<h1>%u</h1>\n"
    mov %r12d, %ecx
    call sprintf
    mov %rax, %r13
    mov %r12d, %edi
    mov %rax, %rsi
    STR %rdx, "text/html"
    call reply
    test %ebp, %ebp
    jnz .Lquit
    lea path(%rip), %rsi
    mov %r13, %rdx
    call out
    jmp .Lquit

.Lredirect:                             # path is "./dir"
    movw $'/', (%rdi,%rax)
    lea head(%rip), %rdi
    mov $512, %esi
    STR %rdx, "HTTP/1.0 301 Moved\r\nLocation: %s\r\nContent-Length: 0\r\n\r\n"
    lea path+1(%rip), %rcx
    call safe_uri
    jc .Lbadreq
    call sprintf
    lea head(%rip), %rsi
    mov %rax, %rdx
    call out
    mov $301, %edi
    call log
    jmp .Lquit
safe_uri:                               # rcx string -> CF when it has a
    mov %rcx, %rax                      # character that needs escaping
1:  mov (%rax), %r8b
    test %r8b, %r8b
    jz 2f
    inc %rax
    cmp $32, %r8b
    jbe 3f
    cmp $126, %r8b
    jbe 1b
3:  stc
2:  ret

.Llisting:
    mov $200, %edi
    mov $-1, %rsi
    STR %rdx, "text/html"
    call reply
    test %ebp, %ebp
    jnz .Lquit
    PRINT "<!DOCTYPE html><meta charset=utf-8><title>"
    lea path+1(%rip), %rdi
    call escape
    PRINT "</title><style>body{font:16px monospace;margin:2em}</style><h1>"
    lea path+1(%rip), %rdi
    call escape
    PRINT "</h1><pre><a href=\"../\">../</a>\n"
    xor %r12d, %r12d
1:  lea path(%rip), %rdi
    mov %r12, %rsi
    lea info(%rip), %rdx
    SYS READDIR
    test %rax, %rax
    jle 3f
    mov %rax, %r12
    cmpb $'.', info+DE_NAME(%rip)
    je 1b
    STR %r13, "\">"
    STR %r14, "</a>\n"
    cmpw $T_DIR, info+DE_TYPE(%rip)
    jne 2f
    STR %r13, "/\">"
    STR %r14, "/</a>\n"
2:  PRINT "<a href=\""
    call name
    mov %r13, %rdi
    call print
    call name
    mov %r14, %rdi
    call print
    jmp 1b
3:  PRINT "</pre>\n"
    jmp .Lquit
name:
    lea info+DE_NAME(%rip), %rdi
escape:                                 # rdi text, HTML and attribute safe
    push %rbx
    mov %rdi, %rbx
1:  movzbl (%rbx), %edi
    inc %rbx
    test %edi, %edi
    jz 9f
    cmp $'<', %edi
    je 2f
    cmp $'>', %edi
    je 2f
    cmp $'&', %edi
    je 2f
    cmp $'"', %edi
    je 2f
    cmp $'%', %edi
    je 2f
    call putc
    jmp 1b
2:  mov %edi, %esi
    PRINTF "&#%u;"
    jmp 1b
9:  pop %rbx
    ret

# reply(edi status, rsi length or -1, rdx type): header and log line
reply:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %edi, %r12d
    mov %rsi, %r13
    mov %rdx, %r14
    STR %r8, "OK"
    cmp $200, %edi
    je 1f
    STR %r8, "Error"
1:  mov %edi, %ecx
    lea head(%rip), %rdi
    mov $512, %esi
    mov %r14, %r9
    STR %rdx, "HTTP/1.0 %u %s\r\nContent-Type: %s\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n"
    call sprintf
    lea head(%rip), %rsi
    mov %rax, %rdx
    call out
    test %r13, %r13
    js 2f
    mov %r13, %rsi
    PRINTF "Content-Length: %u\r\n"
2:  PRINT "\r\n"
    mov %r12d, %edi
    call log
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

log:                                    # edi status
    mov %edi, %ecx
    lea buf(%rip), %rdx                 # first line of the request, cleaned
    xor %eax, %eax
1:  mov (%rdx,%rax), %sil
    cmp $32, %sil
    jb 3f
    cmp $126, %sil
    jbe 2f
    movb $'?', (%rdx,%rax)
2:  inc %eax
    cmp $200, %eax
    jb 1b
3:  movb $0, (%rdx,%rax)
    mov peer_name(%rip), %rsi
    STR %rdi, "%s \"%s\" %u\n"
    jmp eprintf
BSS peer_name, 8

header_done:                            # ZF when buf has an empty line
    lea buf(%rip), %rsi
1:  mov (%rsi), %al
    test %al, %al
    jz 3f
    inc %rsi
    cmp $10, %al
    jne 1b
    cmpb $10, (%rsi)
    je 2f
    cmpw $0x0a0d, (%rsi)
    jne 1b
2:  ret
3:  or $1, %al
    ret

mime:                                   # -> rax content type for "path"
    push %rbx
    push %rsi
    push %rdi
    lea path(%rip), %rdi
    call basename
    mov %rax, %rdi
    mov $'.', %esi
    xor %ebx, %ebx
1:  call strchr                         # last dot
    test %rax, %rax
    jz 2f
    mov %rax, %rbx
    lea 1(%rax), %rdi
    jmp 1b
2:  lea types(%rip), %r9
    test %rbx, %rbx
    jz 5f
3:  cmpb $0, (%r9)
    je 5f
    mov %r9, %rdi
    lea 1(%rbx), %rsi
    call streq
    je 6f
4:  call 7f                             # skip two strings
    call 7f
    jmp 3b
5:  STR %rax, "application/octet-stream"
    jmp 8f
6:  call 7f
    mov %r9, %rax
8:  pop %rdi
    pop %rsi
    pop %rbx
    ret
7:  cmpb $0, (%r9)
    lea 1(%r9), %r9
    jne 7b
    ret
.section .rodata
types:
    .asciz "html", "text/html; charset=utf-8", "txt", "text/plain; charset=utf-8"
    .asciz "s", "text/plain; charset=utf-8", "md", "text/plain; charset=utf-8"
    .asciz "css", "text/css", "js", "text/javascript", "json", "application/json"
    .asciz "svg", "image/svg+xml", "png", "image/png", "jpg", "image/jpeg"
    .asciz "gif", "image/gif", "ico", "image/x-icon", "wasm", "application/wasm", ""
