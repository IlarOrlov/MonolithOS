# Networking: Intel e1000 driver, Ethernet, ARP, IPv4, ICMP, UDP, TCP,
# a stateful default-deny firewall and packet capture.
#
# Packets are processed with interrupts masked, either in the NIC interrupt
# or while draining the loopback queue, so no locking is needed.
# Convention inside this file: %rbx = socket.
.include "defs.inc"

.set NSOCK, 128
.set ROOT_SOCKS, 16                     # of them only for programs of root
.set RXRING, 16384
.set S_STATE, 0
.set S_LPORT, 4                         # u16, host order
.set S_RPORT, 6
.set S_RIP, 8                           # network order
.set S_MAC, 12
.set S_PEERFIN, 18
.set S_OWNED, 20
.set S_UNA, 24
.set S_NXT, 28
.set S_RCV, 32
.set S_WND, 36
.set S_RXR, 40
.set S_RXW, 44
.set S_ERR, 48
.set S_RETRY, 52
.set S_TIMER, 56
.set S_RXBUF, 64
.set S_MAX, 72                          # highest sequence number ever sent
.set S_CWND, 76                         # bytes allowed in flight
.set S_ADV, 80
.set S_DUP, 84                          # acknowledgements without progress
.set S_PARENT, 88                       # listener this one is queued on
.set S_SRTT, 96                         # round trip in ticks, times 8; 0: unknown
.set S_RTVAR, 100                       # its deviation, times 4
.set S_RTSEQ, 104                       # the answer to this byte is timed
.set S_RTT0, 108                        # since this tick + 1; 0: nothing timed
.set S_ROOT, 112                        # opened by root, or accepted for root
.set S_SIZEOF, 120
.set MSS, 1460
.set HALFOPEN, 16                       # per listener: unfinished handshakes,
.set BACKLOG, 48                        # and everything waiting for accept()
.set COOKIE_AGE, 64*HZ

.set SS_FREE, 0
.set SS_UDP, 1
.set SS_SYNSENT, 2
.set SS_LISTEN, 3
.set SS_SYNRCVD, 4
.set SS_ESTAB, 5
.set SS_FINWAIT, 6
.set SS_CLOSED, 7

.set TH_FIN, 1
.set TH_SYN, 2
.set TH_RST, 4
.set TH_PSH, 8
.set TH_ACK, 16

.set NRX, 32
.set NTX, 16
.set NLOOP, 32
.set CAPSZ, 65536
.set NRULE, 16

ZERO socks, NSOCK*S_SIZEOF
ZERO sock_rx, NSOCK*RXRING
ZERO nic_mmio, 8
ZERO nic_mac, 8
ZERO rx_ring, NRX*16
ZERO tx_ring, NTX*16
ZERO rx_bufs, NRX*2048
ZERO tx_bufs, NTX*2048
ZERO rx_idx, 8
ZERO tx_idx, 8
ZERO loop_bufs, NLOOP*2048
ZERO loop_len, NLOOP*4
ZERO loop_r, 8
ZERO loop_w, 8
ZERO net_ip, 4
ZERO net_mask, 4
ZERO net_gw, 4
ZERO net_dns, 4
ZERO net_gen, 4
ZERO net_rx, 4
ZERO net_tx, 4
ZERO net_ipid, 8
ZERO arp_tab, 16*16                     # {ip u32, pad u32, mac 6, valid u8}
ZERO arp_next, 8
ZERO arp_want, 8                        # address with a request in flight
ZERO in_src, 8                          # source address of current packet
ZERO in_mac, 8
ZERO in_local, 8
ZERO ping_seq, 8
ZERO ping_done, 8
ZERO ping_t0, 8
ZERO ping_rtt, 8
ZERO cap_ring, CAPSZ
ZERO cap_r, 8
ZERO cap_w, 8
ZERO cap_until, 8
ZERO fw_rules, NRULE*FR_SIZEOF
ZERO fw_count, 8
ZERO fw_policy, 8                       # 0 drop, 1 accept
ZERO fw_drops, 8
ZERO cookie_state, 64                   # keyed ChaCha20, see conn_hash
ZERO cookie_out, 64
ZERO port_next, 8                       # connections made so far
ZERO cookie_until, 8                    # last time one of them can come back
ZERO scan_src, 8
ZERO scan_hits, 8
ZERO scan_start, 8
ZERO scan_quiet, 8                      # no further report before this tick

# --- e1000 -------------------------------------------------------------------

FN net_init
    push %rbx
    push %r12
    push %r13
    lea pci_table(%rip), %rbx
    mov pci_count(%rip), %r12
1:  test %r12, %r12
    jz 8f
    mov 4(%rbx), %eax
    cmp $0x100e8086, %eax               # 82540EM
    je 2f
    cmp $0x100f8086, %eax               # 82545EM
    je 2f
    cmp $0x10d38086, %eax               # 82574L
    je 2f
    add $16, %rbx
    dec %r12
    jmp 1b
2:  mov (%rbx), %r13d
    lea 4(%r13), %edi                   # memory space + bus master
    call pci_read
    mov %eax, %esi
    or $6, %esi
    and $~0x400, %esi
    lea 4(%r13), %edi
    call pci_write
    lea 0x10(%r13), %edi
    call pci_read
    test $1, %al
    jnz 8f
    and $~15, %eax
    jz 8f
    mov %eax, %edi
    call mmio_map
    mov %rax, nic_mmio(%rip)
    mov %rax, %r12
    movl $0xffffffff, 0xd8(%r12)
    orl $0x04000000, (%r12)             # device reset
    mov $200000, %ecx
3:  in $0x80, %al
    testl $0x04000000, (%r12)
    jz 4f
    dec %ecx
    jnz 3b
4:  mov $2000, %ecx
41: in $0x80, %al
    dec %ecx
    jnz 41b
    movl $0xffffffff, 0xd8(%r12)
    mov 0xc0(%r12), %eax
    orl $0x40, (%r12)                   # set link up
    mov 0x5400(%r12), %eax
    mov %eax, nic_mac(%rip)
    mov 0x5404(%r12), %eax
    mov %ax, nic_mac+4(%rip)
    xor %ecx, %ecx
5:  movl $0, 0x5200(%r12,%rcx,4)        # multicast filter
    inc %ecx
    cmp $128, %ecx
    jb 5b

    movabs $KBASE, %rdx
    lea rx_ring(%rip), %rdi
    lea rx_bufs(%rip), %rax
    sub %rdx, %rax
    mov $NRX, %ecx
6:  mov %rax, (%rdi)
    add $2048, %rax
    add $16, %rdi
    dec %ecx
    jnz 6b
    lea rx_ring(%rip), %rax
    sub %rdx, %rax
    mov %eax, 0x2800(%r12)
    movl $0, 0x2804(%r12)
    movl $NRX*16, 0x2808(%r12)
    movl $0, 0x2810(%r12)
    movl $NRX-1, 0x2818(%r12)
    lea tx_ring(%rip), %rdi
    lea tx_bufs(%rip), %rax
    sub %rdx, %rax
    mov $NTX, %ecx
7:  mov %rax, (%rdi)
    movb $1, 12(%rdi)                   # descriptor done
    add $2048, %rax
    add $16, %rdi
    dec %ecx
    jnz 7b
    lea tx_ring(%rip), %rax
    sub %rdx, %rax
    mov %eax, 0x3800(%r12)
    movl $0, 0x3804(%r12)
    movl $NTX*16, 0x3808(%r12)
    movl $0, 0x3810(%r12)
    movl $0, 0x3818(%r12)
    movl $0x0060200a, 0x410(%r12)       # inter-packet gap
    movl $0x0004010a, 0x400(%r12)       # transmit enable, pad short packets
    movl $0x04008002, 0x100(%r12)       # receive enable, broadcast, strip CRC
    movl $0xd4, 0xd0(%r12)              # interrupts: rx, overrun, link
    mov 12(%rbx), %eax
    mov %eax, nic_irq(%rip)
    orl $SF_NET, cpu_flags(%rip)
    mov %eax, %esi
    KLOG "net: e1000 ready on irq %u\n"
    jmp 9f
8:  KLOG "net: no supported adapter, loopback only\n"
9:  pop %r13
    pop %r12
    pop %rbx
    ret

FN nic_interrupt
    mov nic_mmio(%rip), %rax
    mov 0xc0(%rax), %ecx                # reading ICR acknowledges
nic_poll:
    push %rbx
    cmpq $0, nic_mmio(%rip)
    je 9f
1:  mov rx_idx(%rip), %ebx
    mov %ebx, %eax
    shl $4, %eax
    lea rx_ring(%rip), %rcx
    add %rax, %rcx
    testb $1, 12(%rcx)
    jz 9f
    movzwl 8(%rcx), %esi
    mov %ebx, %edi
    shl $11, %edi
    lea rx_bufs(%rip), %rax
    add %rax, %rdi
    cmp $2048, %esi
    ja 2f
    xor %edx, %edx
    push %rcx
    call net_input
    pop %rcx
2:  movb $0, 12(%rcx)
    mov nic_mmio(%rip), %rax
    mov %ebx, 0x2818(%rax)
    inc %ebx
    and $NRX-1, %ebx
    mov %rbx, rx_idx(%rip)
    jmp 1b
9:  pop %rbx
    ret

# tx_frame() -> rdi current transmit buffer
tx_frame:
    mov tx_idx(%rip), %rdi
    shl $11, %rdi
    push %rax
    lea tx_bufs(%rip), %rax
    add %rax, %rdi
    pop %rax
    ret

# net_send(esi length): transmit the frame in the current buffer.  Frames
# addressed to ourselves are queued on the loopback ring.
net_send:
    push %rbx
    push %r12
    mov %esi, %r12d
    call tx_frame
    mov %rdi, %rbx
    incl net_tx(%rip)
    call capture
    mov (%rbx), %eax
    cmp nic_mac(%rip), %eax
    jne 1f
    mov 4(%rbx), %ax
    cmp nic_mac+4(%rip), %ax
    jne 1f
    mov loop_w(%rip), %rax
    mov %rax, %rcx
    sub loop_r(%rip), %rcx
    cmp $NLOOP, %rcx
    jae 9f                              # full: behaves like packet loss
    and $NLOOP-1, %eax
    lea loop_len(%rip), %rcx
    mov %r12d, (%rcx,%rax,4)
    shl $11, %rax
    lea loop_bufs(%rip), %rdi
    add %rax, %rdi
    mov %rbx, %rsi
    mov %r12d, %ecx
    rep movsb
    incq loop_w(%rip)
    jmp 9f
1:  mov nic_mmio(%rip), %rdx
    test %rdx, %rdx
    jz 9f
    mov tx_idx(%rip), %eax
    mov %eax, %ebx
    shl $4, %eax
    lea tx_ring(%rip), %rcx
    add %rax, %rcx
    mov %r12w, 8(%rcx)
    movb $0x0b, 11(%rcx)                # EOP | IFCS | RS
    movb $0, 12(%rcx)
    inc %ebx
    and $NTX-1, %ebx
    mov %rbx, tx_idx(%rip)
    mov %ebx, 0x3818(%rdx)
    shl $4, %ebx                        # wait until the next slot is free
    lea tx_ring(%rip), %rcx
    add %rbx, %rcx
    mov $1000000, %eax
2:  testb $1, 12(%rcx)
    jnz 9f
    pause
    dec %eax
    jnz 2b
9:  pop %r12
    pop %rbx
    ret

# net_loopback() -> eax non-zero when packets were processed
FN net_loopback
    mov loop_r(%rip), %rax
    cmp loop_w(%rip), %rax
    jne 1f
    xor %eax, %eax
    ret
1:  push %rbx
2:  mov loop_r(%rip), %rax
    cmp loop_w(%rip), %rax
    je 3f
    and $NLOOP-1, %eax
    lea loop_len(%rip), %rcx
    mov (%rcx,%rax,4), %esi
    shl $11, %rax
    lea loop_bufs(%rip), %rdi
    add %rax, %rdi
    mov $1, %edx
    call net_input
    incq loop_r(%rip)
    jmp 2b
3:  mov $1, %eax
    pop %rbx
    ret

# --- packet capture ----------------------------------------------------------

# capture(rdi frame, esi length): copy to the ring while somebody listens
capture:
    mov ticks(%rip), %rax
    cmp cap_until(%rip), %rax
    jae 9f
    mov %esi, %ecx
    add $4, %ecx
    mov cap_w(%rip), %rax
    mov %rax, %rdx
    sub cap_r(%rip), %rdx
    add %rcx, %rdx
    cmp $CAPSZ, %rdx
    ja 9f
    push %rdi
    push %rsi
    lea cap_ring(%rip), %r8
    mov %esi, %edx
    mov $4, %ecx
1:  movzwl %ax, %r9d                    # ring is 64 KiB
    mov %dl, (%r8,%r9)
    shr $8, %edx
    inc %rax
    dec %ecx
    jnz 1b
    mov %esi, %ecx
2:  mov (%rdi), %dl
    movzwl %ax, %r9d
    mov %dl, (%r8,%r9)
    inc %rdi
    inc %rax
    dec %ecx
    jnz 2b
    mov %rax, cap_w(%rip)
    lea cap_ring(%rip), %rdi
    call wakeup
    pop %rsi
    pop %rdi
9:  ret

# sys_sniff(rdi user buf, rsi size, edx timeout ms) -> frame length
FN sys_sniff
    push %rbx
    push %r12
    push %r13
    sub $2048, %rsp
    mov %rdi, %rbx
    mov %rsi, %r12
    call ms_to_ticks
    mov %rax, %r13
    mov ticks(%rip), %rax
    cmp cap_until(%rip), %rax           # stale ring from an earlier capture?
    jb 1f
    mov cap_w(%rip), %rcx
    mov %rcx, cap_r(%rip)
1:  lea 200(%rax,%r13), %rax
    mov %rax, cap_until(%rip)
    mov cap_r(%rip), %rax
    cmp cap_w(%rip), %rax
    jne 2f
    lea cap_ring(%rip), %rdi
    mov %r13, %rsi
    call sleep_on
    test %rax, %rax
    jnz 9f
    mov cap_r(%rip), %rax
2:  lea cap_ring(%rip), %r8
    xor %edx, %edx
    mov $4, %ecx
3:  movzwl %ax, %r9d
    movzbl (%r8,%r9), %esi
    or %esi, %edx
    ror $8, %edx
    inc %rax
    dec %ecx
    jnz 3b
    mov %edx, %ecx
    cmp $2048, %ecx
    ja 8f
    mov %rsp, %rdi
4:  test %ecx, %ecx
    jz 5f
    movzwl %ax, %r9d
    mov (%r8,%r9), %sil
    mov %sil, (%rdi)
    inc %rdi
    inc %rax
    dec %ecx
    jmp 4b
5:  mov %rax, cap_r(%rip)
    mov %edx, %edx
    cmp %r12, %rdx
    cmova %r12, %rdx
    mov %rdx, %r13
    mov %rbx, %rdi
    mov %rsp, %rsi
    call copy_to_user
    test %rax, %rax
    jnz 9f
    mov %r13, %rax
    jmp 9f
8:  mov cap_w(%rip), %rcx
    mov %rcx, cap_r(%rip)
    mov $-EIO, %rax
9:  add $2048, %rsp
    pop %r13
    pop %r12
    pop %rbx
    ret

ms_to_ticks:                            # edx ms -> rax ticks, at least 1
    mov %edx, %eax
    cmp $3600000, %eax
    jbe 1f
    mov $3600000, %eax
1:  xor %edx, %edx
    mov $1000/HZ, %ecx
    div %ecx
    inc %eax
    ret

# --- receive path ------------------------------------------------------------

# net_input(rdi frame, esi length, edx from loopback)
net_input:
    push %rbx
    push %rbp
    push %r12
    push %r13
    mov %rdi, %rbx
    mov %esi, %r12d
    mov %edx, in_local(%rip)
    cmp $42, %r12d
    jb .Lin_out
    incl net_rx(%rip)
    test %edx, %edx
    jnz 1f
    call capture
1:
    mov (%rbx), %eax                    # ours or broadcast
    cmp $0xffffffff, %eax
    je 2f
    cmp nic_mac(%rip), %eax
    jne .Lin_out
    mov 4(%rbx), %ax
    cmp nic_mac+4(%rip), %ax
    jne .Lin_out
2:  mov 6(%rbx), %eax
    mov %eax, in_mac(%rip)
    mov 10(%rbx), %ax
    mov %ax, in_mac+4(%rip)
    movzwl 12(%rbx), %eax
    cmp $0x0608, %eax
    je arp_input
    cmp $0x0008, %eax
    jne .Lin_out

    lea 14(%rbx), %rbp                  # IPv4
    movzbl (%rbp), %eax
    mov %eax, %ecx
    shr $4, %ecx
    cmp $4, %ecx
    jne .Lin_out
    and $15, %eax
    shl $2, %eax
    mov %eax, %r13d                     # header length
    cmp $20, %eax
    jb .Lin_out
    movzwl 2(%rbp), %ecx
    rol $8, %cx                         # total length
    cmp %eax, %ecx
    jb .Lin_out
    lea -14(%r12), %edx
    cmp %edx, %ecx
    ja .Lin_out
    mov %ecx, %r12d
    testw $0xff3f, 6(%rbp)              # fragments are not accepted
    jnz .Lin_out
    mov %rbp, %rdi
    mov %r13d, %esi
    xor %edx, %edx
    call csum
    test %ax, %ax
    jnz .Lin_out
    mov 12(%rbp), %eax
    mov %eax, in_src(%rip)
    mov 16(%rbp), %edx
    cmpl $0, in_local(%rip)
    jne 4f
    cmp $127, %al                       # martians: loopback or our own
    je .Lin_out                         # address arriving from the wire
    mov net_ip(%rip), %ecx
    test %ecx, %ecx
    jz 4f                               # unconfigured: DHCP in progress
    cmp %ecx, %eax
    je .Lin_out
    cmp %ecx, %edx
    je 4f
    cmp $0xffffffff, %edx
    je 4f
    mov net_mask(%rip), %esi            # subnet broadcast
    not %esi
    or %ecx, %esi
    cmp %esi, %edx
    jne .Lin_out
4:  mov %r13d, %eax
    lea (%rbp,%rax), %rsi               # rsi payload, edx length, rbp header
    mov %r12d, %edx
    sub %r13d, %edx
    movzbl 9(%rbp), %eax
    cmp $6, %eax
    je tcp_input
    cmp $17, %eax
    je udp_input
    cmp $1, %eax
    je icmp_input
.Lin_out:
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

# csum(rdi data, esi length, edx initial sum) -> ax complemented, ready to
# store; summing little-endian words is byte-order neutral.
csum:
    mov %edx, %eax
1:  cmp $2, %esi
    jb 2f
    movzwl (%rdi), %ecx
    add %rcx, %rax
    add $2, %rdi
    sub $2, %esi
    jmp 1b
2:  test %esi, %esi
    jz 3f
    movzbl (%rdi), %ecx
    add %rcx, %rax
3:  mov %rax, %rcx
    shr $16, %rcx
    jz 4f
    movzwl %ax, %eax
    add %rcx, %rax
    jmp 3b
4:  not %eax
    movzwl %ax, %eax
    ret

# pseudo(edi ip a, esi ip b, edx protocol, ecx length) -> edx partial sum
pseudo:
    movzwl %di, %eax
    shr $16, %edi
    add %edi, %eax
    movzwl %si, %edi
    add %edi, %eax
    shr $16, %esi
    add %esi, %eax
    shl $8, %edx
    add %eax, %edx
    rol $8, %cx
    movzwl %cx, %ecx
    add %ecx, %edx
    ret

# Verify a transport checksum: rbp ip header, rsi segment, edx length.
# ZF set when valid.  Preserves rsi and edx.
l4_check:
    push %rsi
    push %rdx
    mov 12(%rbp), %edi
    mov %edx, %ecx
    movzbl 9(%rbp), %edx
    push %rsi
    mov 16(%rbp), %esi
    call pseudo
    pop %rdi
    mov (%rsp), %esi
    call csum
    pop %rdx
    pop %rsi
    test %ax, %ax
    ret

# --- ARP ---------------------------------------------------------------------

arp_input:                              # rbx frame
    cmpl $0x00080100, 14(%rbx)
    jne .Lin_out
    cmpw $0x0406, 18(%rbx)
    jne .Lin_out
    movzwl 20(%rbx), %eax
    cmp $0x0100, %eax                   # request for us: answer
    jne 1f
    mov 38(%rbx), %eax
    test %eax, %eax
    jz .Lin_out
    cmp net_ip(%rip), %eax
    jne .Lin_out
    mov $0x0200, %edi
    mov 28(%rbx), %esi
    lea 22(%rbx), %rdx
    call arp_send
    jmp .Lin_out
1:  cmp $0x0200, %eax                   # only replies we asked for count,
    jne .Lin_out                        # which defeats gratuitous poisoning
    mov 28(%rbx), %eax
    test %eax, %eax
    jz .Lin_out
    cmp arp_want(%rip), %eax
    jne .Lin_out
    movl $0, arp_want(%rip)
    mov arp_next(%rip), %ecx
    incl arp_next(%rip)
    and $15, %ecx
    shl $4, %ecx
    lea arp_tab(%rip), %rdx
    add %rcx, %rdx
    mov %eax, (%rdx)
    mov 22(%rbx), %eax
    mov %eax, 8(%rdx)
    mov 26(%rbx), %ax
    mov %ax, 12(%rdx)
    movb $1, 14(%rdx)
    lea arp_tab(%rip), %rdi
    call wakeup
    jmp .Lin_out

# arp_send(edi opcode net order, esi target ip, rdx target mac or 0)
arp_send:
    mov %edi, %r8d
    call tx_frame
    test %rdx, %rdx
    jnz 1f
    movl $0xffffffff, (%rdi)
    movw $0xffff, 4(%rdi)
    movl $0, 32(%rdi)
    movw $0, 36(%rdi)
    jmp 2f
1:  mov (%rdx), %eax
    mov 4(%rdx), %cx
    mov %eax, (%rdi)
    mov %cx, 4(%rdi)
    mov %eax, 32(%rdi)
    mov %cx, 36(%rdi)
2:  mov nic_mac(%rip), %eax
    mov nic_mac+4(%rip), %cx
    mov %eax, 6(%rdi)
    mov %cx, 10(%rdi)
    mov %eax, 22(%rdi)
    mov %cx, 26(%rdi)
    movw $0x0608, 12(%rdi)
    movl $0x00080100, 14(%rdi)
    movw $0x0406, 18(%rdi)
    mov %r8w, 20(%rdi)
    mov net_ip(%rip), %eax
    mov %eax, 28(%rdi)
    mov %esi, 38(%rdi)
    mov $42, %esi
    jmp net_send

# resolve(edi destination ip, rsi mac output) -> 0 / -errno; may sleep
resolve:
    push %rbx
    push %rbp
    push %r12
    mov %edi, %ebx
    mov %rsi, %r12
    cmp $127, %bl
    je .Lres_self
    cmp $0xffffffff, %ebx
    je .Lres_bcast
    mov net_ip(%rip), %eax
    test %eax, %eax
    jz .Lres_down
    cmp %eax, %ebx
    je .Lres_self
    cmpq $0, nic_mmio(%rip)
    je .Lres_down
    xor %ebx, %eax                      # off-link goes to the gateway
    test net_mask(%rip), %eax
    jz 1f
    mov net_gw(%rip), %ebx
    test %ebx, %ebx
    jz .Lres_unreach
1:  mov $4, %ebp
2:  lea arp_tab(%rip), %rdx
    mov $16, %ecx
3:  cmpb $0, 14(%rdx)
    je 4f
    cmp %ebx, (%rdx)
    je 5f
4:  add $16, %rdx
    dec %ecx
    jnz 3b
    dec %ebp
    jz .Lres_unreach
    mov %ebx, arp_want(%rip)
    mov $0x0100, %edi
    mov %ebx, %esi
    xor %edx, %edx
    call arp_send
    lea arp_tab(%rip), %rdi
    mov $HZ/2, %esi
    call sleep_on
    cmp $-EINTR, %rax
    je 9f
    jmp 2b
5:  mov 8(%rdx), %eax
    mov %eax, (%r12)
    mov 12(%rdx), %ax
    mov %ax, 4(%r12)
    jmp 8f
.Lres_self:
    mov nic_mac(%rip), %eax
    mov %eax, (%r12)
    mov nic_mac+4(%rip), %ax
    mov %ax, 4(%r12)
    jmp 8f
.Lres_bcast:
    movl $-1, (%r12)
    movw $-1, 4(%r12)
8:  xor %eax, %eax
9:  pop %r12
    pop %rbp
    pop %rbx
    ret
.Lres_down:
    mov $-ENETDOWN, %rax
    jmp 9b
.Lres_unreach:
    mov $-EHOSTUNREACH, %rax
    jmp 9b

# our_ip(esi peer) -> eax source address to use
our_ip:
    mov net_ip(%rip), %eax
    cmp $127, %sil
    jne 1f
    mov %esi, %eax
1:  ret

# ip_send(rdi mac, esi destination ip, edx protocol, ecx payload length)
# The payload is already at offset 34 of the current transmit buffer.
ip_send:
    mov %rdi, %r8
    mov %ecx, %r9d
    call tx_frame
    mov (%r8), %eax
    mov %eax, (%rdi)
    mov 4(%r8), %ax
    mov %ax, 4(%rdi)
    mov nic_mac(%rip), %eax
    mov %eax, 6(%rdi)
    mov nic_mac+4(%rip), %ax
    mov %ax, 10(%rdi)
    movw $0x0008, 12(%rdi)
    movw $0x0045, 14(%rdi)
    lea 20(%r9), %eax
    rol $8, %ax
    mov %ax, 16(%rdi)
    incl net_ipid(%rip)
    mov net_ipid(%rip), %eax
    mov %ax, 18(%rdi)
    movw $0x0040, 20(%rdi)              # don't fragment
    movb $64, 22(%rdi)
    mov %dl, 23(%rdi)
    movw $0, 24(%rdi)
    call our_ip
    mov %eax, 26(%rdi)
    mov %esi, 30(%rdi)
    push %rdi
    add $14, %rdi
    mov $20, %esi
    xor %edx, %edx
    call csum
    pop %rdi
    mov %ax, 24(%rdi)
    lea 34(%r9), %esi
    jmp net_send

# --- firewall ----------------------------------------------------------------

# fw_check(edi protocol, esi destination port, edx source ip) -> eax allow
fw_check:
    cmpl $0, in_local(%rip)
    jne 7f
    lea fw_rules(%rip), %rax
    mov fw_count(%rip), %ecx
1:  test %ecx, %ecx
    jz 5f
    movzbl FR_PROTO(%rax), %r8d
    test %r8d, %r8d
    jz 2f
    cmp %edi, %r8d
    jne 4f
2:  movzwl FR_PORT(%rax), %r8d
    test %r8d, %r8d
    jz 3f
    cmp %esi, %r8d
    jne 4f
3:  mov FR_IP(%rax), %r8d
    xor %edx, %r8d
    test FR_MASK(%rax), %r8d
    jnz 4f
    incl FR_HITS(%rax)
    cmpb $1, FR_ACTION(%rax)
    je 7f
    jmp fw_drop
4:  add $FR_SIZEOF, %rax
    dec %ecx
    jmp 1b
5:  cmpb $0, fw_policy(%rip)
    je fw_drop
7:  mov $1, %eax
    ret

# fw_drop(edi protocol, esi port, edx source): count it, and report a source
# that hits ten closed doors within three seconds.  Returns eax = 0.
fw_drop:
    incq fw_drops(%rip)
    mov ticks(%rip), %rax
    mov %rax, %rcx
    sub scan_start(%rip), %rcx
    cmp $3*HZ, %rcx
    ja 1f
    cmp scan_src(%rip), %edx
    je 2f
1:  mov %rax, scan_start(%rip)
    mov %edx, scan_src(%rip)
    movl $0, scan_hits(%rip)
2:  incl scan_hits(%rip)
    cmpl $10, scan_hits(%rip)
    jne 3f
    mov ticks(%rip), %rax               # one a second: forged addresses must not
    cmp scan_quiet(%rip), %rax          # push everything else out of the log
    jb 3f
    add $HZ, %rax
    mov %rax, scan_quiet(%rip)
    xchg %rdx, %rsi
    AUDIT "ids: port scan suspected from %i (last port %u)\n"
3:  xor %eax, %eax
    ret

# sys_fw(edi op, rsi user pointer or value)
FN sys_fw
    push %rbx
    sub $32, %rsp
    mov %rsi, %rbx
    cmp $4, %edi
    ja 8f
    je 4f
    cmp $1, %edi
    jb 0f
    je 1f
    cmp $3, %edi
    je 3f
    mov fw_count(%rip), %eax            # 2: append rule
    cmp $NRULE, %eax
    jae 7f
    mov %rsp, %rdi
    mov $FR_SIZEOF, %edx
    call copy_from_user
    test %rax, %rax
    jnz 9f
    movzbl (%rsp), %eax
    dec %eax
    cmp $1, %eax
    ja 8f
    movl $0, FR_HITS(%rsp)
    mov fw_count(%rip), %eax
    shl $4, %eax
    lea fw_rules(%rip), %rdi
    add %rax, %rdi
    mov %rsp, %rsi
    mov $FR_SIZEOF, %ecx
    rep movsb
    incl fw_count(%rip)
    AUDIT "fw: rule added\n"
    xor %eax, %eax
    jmp 9f
0:  mov fw_policy(%rip), %rax           # 0: {policy, rules, drops}
    mov %rax, (%rsp)
    mov fw_count(%rip), %rax
    mov %rax, 8(%rsp)
    mov fw_drops(%rip), %rax
    mov %rax, 16(%rsp)
    mov %rbx, %rdi
    mov %rsp, %rsi
    mov $24, %edx
    call copy_to_user
    jmp 9f
1:  and $1, %ebx                        # 1: default policy
    mov %rbx, fw_policy(%rip)
    mov %ebx, %esi
    AUDIT "fw: default policy set to %u\n"
    xor %eax, %eax
    jmp 9f
3:  movq $0, fw_count(%rip)             # 3: flush
    AUDIT "fw: rules flushed\n"
    xor %eax, %eax
    jmp 9f
4:                                      # 4: read rule; index in the record
    mov %rsp, %rdi
    mov $4, %edx
    call copy_from_user
    test %rax, %rax
    jnz 9f
    mov (%rsp), %eax
    cmp fw_count(%rip), %eax
    jae 8f
    shl $4, %eax
    lea fw_rules(%rip), %rsi
    add %rax, %rsi
    mov %rbx, %rdi
    mov $FR_SIZEOF, %edx
    call copy_to_user
    jmp 9f
7:  mov $-ENOSPC, %rax
    jmp 9f
8:  mov $-EINVAL, %rax
9:  add $32, %rsp
    pop %rbx
    ret

# --- ICMP --------------------------------------------------------------------

icmp_input:                             # rsi message, edx length
    cmp $8, %edx
    jb .Lin_out
    cmp $1480, %edx
    ja .Lin_out
    mov %rsi, %r12
    mov %edx, %r13d
    mov %rsi, %rdi
    mov %edx, %esi
    xor %edx, %edx
    call csum
    test %ax, %ax
    jnz .Lin_out
    movzbl (%r12), %eax
    cmp $8, %eax
    je 1f
    test %eax, %eax
    jnz .Lin_out
    mov 4(%r12), %eax                   # echo reply: id and sequence
    cmp ping_seq(%rip), %eax
    jne .Lin_out
    call clock_us
    sub ping_t0(%rip), %rax
    jns 11f
    xor %eax, %eax
11: mov %rax, ping_rtt(%rip)
    movl $1, ping_done(%rip)
    lea ping_done(%rip), %rdi
    call wakeup
    jmp .Lin_out
1:  mov $1, %edi                        # echo request
    xor %esi, %esi
    mov in_src(%rip), %edx
    call fw_check
    test %eax, %eax
    jz .Lin_out
    call tx_frame
    add $34, %rdi
    mov %rdi, %r8
    mov %r12, %rsi
    mov %r13d, %ecx
    rep movsb
    movb $0, (%r8)
    movw $0, 2(%r8)
    mov %r8, %rdi
    mov %r13d, %esi
    xor %edx, %edx
    push %r8
    call csum
    pop %r8
    mov %ax, 2(%r8)
    lea in_mac(%rip), %rdi
    mov in_src(%rip), %esi
    mov $1, %edx
    mov %r13d, %ecx
    call ip_send
    jmp .Lin_out

# sys_ping(edi ip, esi timeout ms) -> round trip in microseconds / -errno
FN sys_ping
    push %rbx
    push %r12
    sub $8, %rsp
    mov %edi, %ebx
    mov %esi, %edx
    call ms_to_ticks
    mov %rax, %r12
    mov %ebx, %edi
    mov %rsp, %rsi
    call resolve
    test %rax, %rax
    js 9f
    call rng_u64
    mov %eax, ping_seq(%rip)
    movl $0, ping_done(%rip)
    call tx_frame
    movq $8, 34(%rdi)
    mov ping_seq(%rip), %eax
    mov %eax, 38(%rdi)
    lea 42(%rdi), %rcx
    mov $48, %edx
1:  movb $0x4d, -1(%rcx,%rdx)
    dec %edx
    jnz 1b
    push %rdi
    add $34, %rdi
    mov $56, %esi
    xor %edx, %edx
    call csum
    pop %rdi
    mov %ax, 36(%rdi)
    call clock_us
    mov %rax, ping_t0(%rip)
    mov %rsp, %rdi
    mov %ebx, %esi
    mov $1, %edx
    mov $56, %ecx
    call ip_send
2:  cmpl $0, ping_done(%rip)
    jne 3f
    lea ping_done(%rip), %rdi
    mov %r12, %rsi
    call sleep_on
    test %rax, %rax
    jz 2b
    jmp 9f
3:  mov ping_rtt(%rip), %rax
9:  add $8, %rsp
    pop %r12
    pop %rbx
    ret

# --- sockets -----------------------------------------------------------------

# sock_new(edi for root?) -> rbx initialised socket, 0 when none is free
sock_mine:                              # the same for the current program
    CUR %rax
    xor %edi, %edi
    cmpl $0, T_EUID(%rax)
    sete %dil
sock_new:
    lea socks(%rip), %rbx
    xor %ecx, %ecx
    test %edi, %edi
    jnz 1f
    add $ROOT_SOCKS*S_SIZEOF, %rbx
    mov $ROOT_SOCKS, %ecx
1:  cmpl $SS_FREE, S_STATE(%rbx)
    je 2f
    add $S_SIZEOF, %rbx
    inc %ecx
    cmp $NSOCK, %ecx
    jb 1b
    xor %ebx, %ebx
    ret
2:  mov %ecx, %edx
    push %rdi
    mov %rbx, %rdi
    xor %eax, %eax
    mov $S_SIZEOF/8, %ecx
    rep stosq
    pop %rdi
    mov %edi, S_ROOT(%rbx)
    mov %rdx, %rax
    shl $14, %rax                       # RXRING
    lea sock_rx(%rip), %rcx
    add %rcx, %rax
    mov %rax, S_RXBUF(%rbx)
    movl $1, S_OWNED(%rbx)
    ret

# port_used(esi port, r8d state) -> ZF clear when a socket in that state (0:
# in any state) is bound to it
port_used:
    lea socks(%rip), %rdx
    mov $NSOCK, %ecx
1:  mov S_STATE(%rdx), %eax
    test %eax, %eax
    jz 2f
    test %r8d, %r8d
    jz 11f
    cmp %eax, %r8d
    jne 2f
11: cmp %si, S_LPORT(%rdx)
    je 3f
2:  add $S_SIZEOF, %rdx
    dec %ecx
    jnz 1b
    ret                                 # ZF set by dec
3:  or $1, %ecx
    ret

# bind(edi requested port or 0, r8d SS_UDP or SS_LISTEN) -> sets S_LPORT;
# rax 0 / -errno.  A named port conflicts with a server of the same kind only.
bind:
    mov %edi, %esi
    test %esi, %esi
    jnz 2f
    xor %r8d, %r8d
1:  call rng_u64                        # random ephemeral port
    mov %eax, %esi
    and $16383, %esi
    add $49152, %esi
    xor %r8d, %r8d                      # rng_u64 may have used it
    call port_used
    jnz 1b
    jmp 3f
2:  mov $-EINVAL, %rax
    cmp $65535, %esi
    ja 9f
    cmp $1024, %esi
    jae 21f
    CUR %rdx
    mov $-EACCES, %rax
    cmpl $0, T_EUID(%rdx)
    jne 9f
21: mov $-EADDRINUSE, %rax
    push %rax
    call port_used
    pop %rax
    jnz 9f
3:  mov %si, S_LPORT(%rbx)
    xor %eax, %eax
9:  ret

# sock_fd(): wrap rbx in a descriptor -> fd / -errno
sock_fd:
    mov $FT_SOCK, %edi
    call file_new
    test %rax, %rax
    jz 1f
    mov %rbx, F_PTR(%rax)
    mov %rax, %rdi
    jmp fd_install
1:  movl $SS_FREE, S_STATE(%rbx)
    mov $-EMFILE, %rax
    ret

# fd_sock(edi fd) -> rbx socket, ZF set on failure
fd_sock:
    call fd_get
    test %rax, %rax
    jz 1f
    cmpl $FT_SOCK, F_TYPE(%rax)
    jne 2f
    mov F_PTR(%rax), %rbx
    test %rbx, %rbx
1:  ret
2:  xor %eax, %eax
    ret

# ring_put(rsi kernel data, ecx length): caller checked the space
ring_put:
    mov S_RXW(%rbx), %eax
    add %ecx, S_RXW(%rbx)
    and $RXRING-1, %eax
    mov $RXRING, %edx                   # room before the end of the ring
    sub %eax, %edx
    mov %eax, %edi
    add S_RXBUF(%rbx), %rdi
    cmp %edx, %ecx
    jbe 1f
    sub %edx, %ecx
    xchg %ecx, %edx
    rep movsb
    mov S_RXBUF(%rbx), %rdi
    mov %edx, %ecx
1:  rep movsb
    ret

# ring_get(rdi user buffer, rdx length) -> 0 / -EFAULT; does not consume
ring_get:
    push %r12
    push %r13
    mov S_RXR(%rbx), %esi
    and $RXRING-1, %esi
    mov $RXRING, %ecx
    sub %esi, %ecx
    add S_RXBUF(%rbx), %rsi
    xor %r12d, %r12d
    cmp %rcx, %rdx
    jbe 1f
    mov %rdx, %r12
    sub %rcx, %r12
    mov %rcx, %rdx
1:  lea (%rdi,%rdx), %r13
    call copy_to_user
    test %rax, %rax
    jnz 2f
    test %r12, %r12
    jz 2f
    mov %r13, %rdi
    mov S_RXBUF(%rbx), %rsi
    mov %r12, %rdx
    call copy_to_user
2:  pop %r13
    pop %r12
    ret

# --- UDP ---------------------------------------------------------------------

udp_input:                              # rsi datagram, edx length
    cmp $8, %edx
    jb .Lin_out
    movzwl 4(%rsi), %eax
    rol $8, %ax
    cmp %edx, %eax
    ja .Lin_out
    cmp $8, %eax
    jb .Lin_out
    mov %eax, %edx
    cmpw $0, 6(%rsi)
    je 1f
    call l4_check
    jnz .Lin_out
1:  mov %rsi, %r12
    mov %edx, %r13d
    movzwl 2(%rsi), %ecx
    rol $8, %cx                         # destination port
    movzwl (%rsi), %edx
    rol $8, %dx                         # source port
    lea socks(%rip), %rbx
    mov $NSOCK, %eax
2:  cmpl $SS_UDP, S_STATE(%rbx)
    jne 3f
    cmp %cx, S_LPORT(%rbx)
    je 4f
3:  add $S_SIZEOF, %rbx
    dec %eax
    jnz 2b
    xor %ebx, %ebx
    jmp 5f
4:  mov S_RIP(%rbx), %eax               # reply from whoever we last wrote to
    cmp $0xffffffff, %eax
    je 6f
    cmp in_src(%rip), %eax
    jne 5f
    cmp S_RPORT(%rbx), %dx
    je 6f
5:  mov $17, %edi
    mov %ecx, %esi
    push %rdx
    mov in_src(%rip), %edx
    call fw_check
    pop %rdx
    test %eax, %eax
    jz .Lin_out
    test %rbx, %rbx
    jz .Lin_out
6:  lea -8(%r13), %ecx                  # queue {len, port, ip} + data
    mov S_RXW(%rbx), %eax
    sub S_RXR(%rbx), %eax
    lea 8(%rax,%rcx), %eax
    cmp $RXRING, %eax
    ja .Lin_out
    sub $8, %rsp
    mov %cx, (%rsp)
    mov %dx, 2(%rsp)
    mov in_src(%rip), %eax
    mov %eax, 4(%rsp)
    mov %rsp, %rsi
    mov $8, %ecx
    call ring_put
    add $8, %rsp
    lea 8(%r12), %rsi
    lea -8(%r13), %ecx
    call ring_put
    mov %rbx, %rdi
    call wakeup
    jmp .Lin_out

FN sys_udp_open                         # edi port or 0
    push %rbx
    push %rdi
    call sock_mine
    pop %rdi
    mov $-EMFILE, %rax
    test %rbx, %rbx
    jz 9f
    mov $SS_UDP, %r8d
    call bind
    test %rax, %rax
    jnz 9f
    movl $SS_UDP, S_STATE(%rbx)
    call sock_fd
9:  pop %rbx
    ret

# sys_sendto(edi fd, rsi buf, rdx len, ecx ip, r8d port)
FN sys_sendto
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    mov %rsi, %rbp
    mov %rdx, %r12
    mov %ecx, %r13d
    mov %r8d, %r14d
    call fd_sock
    jz 8f
    cmpl $SS_UDP, S_STATE(%rbx)
    jne 8f
    cmp $1472, %r12
    ja 8f
    mov %r13d, %edi
    lea S_MAC(%rbx), %rsi
    call resolve
    test %rax, %rax
    js 9f
    mov %r13d, S_RIP(%rbx)
    mov %r14w, S_RPORT(%rbx)
    call tx_frame
    push %rdi
    add $42, %rdi
    mov %rbp, %rsi
    mov %r12, %rdx
    call copy_from_user
    pop %rdi
    test %rax, %rax
    jnz 9f
    mov S_LPORT(%rbx), %ax
    rol $8, %ax
    mov %ax, 34(%rdi)
    mov %r14d, %eax
    rol $8, %ax
    mov %ax, 36(%rdi)
    lea 8(%r12), %ecx
    mov %ecx, %eax
    rol $8, %ax
    mov %ax, 38(%rdi)
    movw $0, 40(%rdi)
    push %rdi
    mov %r13d, %esi
    call our_ip
    mov %eax, %edi
    mov $17, %edx
    call pseudo
    mov (%rsp), %rdi
    add $34, %rdi
    lea 8(%r12), %esi
    call csum
    pop %rdi
    test %ax, %ax
    jnz 1f
    not %eax
1:  mov %ax, 40(%rdi)
    lea S_MAC(%rbx), %rdi
    mov %r13d, %esi
    mov $17, %edx
    lea 8(%r12), %ecx
    call ip_send
    mov %r12, %rax
    jmp 9f
8:  mov $-EINVAL, %rax
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

# sys_recvfrom(edi fd, rsi buf, rdx len, ecx timeout ms, r8 user {ip, port}).
# On a TCP connection this is read() with a time limit.
FN sys_recvfrom
    ENTER
    sub $16, %rsp
    mov %rsi, %rbp
    mov %rdx, %r12
    mov %r8, %r13
    mov %ecx, %r14d
    call fd_sock
    jz 8f
    mov %r14d, %edx
    call ms_to_ticks
    mov %rax, %r14
    cmpl $SS_UDP, S_STATE(%rbx)
    je 1f
    mov %rbx, %rdi                      # TCP: read() with a time limit
    mov %rbp, %rsi
    mov %r12, %rdx
    mov %rax, %rcx
    call tcp_read
    jmp 9f
1:  mov S_RXR(%rbx), %eax
    cmp S_RXW(%rbx), %eax
    jne 2f
    mov %rbx, %rdi
    mov %r14, %rsi
    call sleep_on
    test %rax, %rax
    jz 1b
    jmp 9f
2:  mov S_RXBUF(%rbx), %rsi             # header
    xor %ecx, %ecx
3:  mov %eax, %edx
    and $RXRING-1, %edx
    mov (%rsi,%rdx), %dl
    mov %dl, (%rsp,%rcx)
    inc %eax
    inc %ecx
    cmp $8, %ecx
    jb 3b
    mov %eax, S_RXR(%rbx)
    movzwl (%rsp), %r15d
    mov %r15, %rdx
    cmp %r12, %rdx
    cmova %r12, %rdx
    mov %rdx, %r12
    mov %rbp, %rdi
    call ring_get
    add %r15d, S_RXR(%rbx)
    test %rax, %rax
    jnz 9f
    test %r13, %r13
    jz 4f
    mov 4(%rsp), %eax
    mov %eax, 8(%rsp)
    movzwl 2(%rsp), %eax
    mov %eax, 12(%rsp)
    mov %r13, %rdi
    lea 8(%rsp), %rsi
    mov $8, %edx
    call copy_to_user
    test %rax, %rax
    jnz 9f
4:  mov %r12, %rax
    jmp 9f
8:  mov $-EINVAL, %rax
9:  add $16, %rsp
    LEAVE
    ret

# --- TCP ---------------------------------------------------------------------

# tcp_emit(esi flags, edx sequence, rdi user data or 0, ecx length) for socket
# rbx -> 0, or -EFAULT when the data cannot be read (nothing is sent)
tcp_emit:
    push %rbp
    push %r12
    push %r13
    mov %esi, %ebp
    mov %edx, %r12d
    mov %ecx, %r13d
    mov %rdi, %rsi
    call tx_frame
    push %rdi
    xor %edx, %edx                      # option bytes
    test $TH_SYN, %ebp
    jz 1f
    movl $0xb4050402, 54(%rdi)          # MSS 1460
    mov $4, %edx
1:  test %r13d, %r13d                   # data never comes with a SYN
    jz 12f
    add $54, %rdi
    mov %r13d, %edx
    call copy_from_user
    test %rax, %rax
    jnz 13f
    xor %edx, %edx
12: pop %rdi
    mov S_LPORT(%rbx), %ax
    rol $8, %ax
    mov %ax, 34(%rdi)
    mov S_RPORT(%rbx), %ax
    rol $8, %ax
    mov %ax, 36(%rdi)
    bswap %r12d
    mov %r12d, 38(%rdi)
    xor %eax, %eax
    test $TH_ACK, %ebp
    jz 2f
    mov S_RCV(%rbx), %eax
    bswap %eax
2:  mov %eax, 42(%rdi)
    lea 20(%rdx), %eax
    shl $2, %eax                        # data offset in the high nibble
    mov %al, 46(%rdi)
    mov %ebp, %eax
    mov %al, 47(%rdi)
    mov $RXRING, %eax                   # advertise the free ring space
    sub S_RXW(%rbx), %eax
    add S_RXR(%rbx), %eax
    mov %eax, S_ADV(%rbx)
    rol $8, %ax
    mov %ax, 48(%rdi)
    movl $0, 50(%rdi)
    lea 20(%r13,%rdx), %r13d            # segment length
    push %rdi
    mov S_RIP(%rbx), %esi
    call our_ip
    mov %eax, %edi
    mov $6, %edx
    mov %r13d, %ecx
    call pseudo
    mov (%rsp), %rdi
    add $34, %rdi
    mov %r13d, %esi
    call csum
    pop %rdi
    mov %ax, 50(%rdi)
    lea S_MAC(%rbx), %rdi
    mov S_RIP(%rbx), %esi
    mov $6, %edx
    mov %r13d, %ecx
    call ip_send
    xor %eax, %eax
11: pop %r13
    pop %r12
    pop %rbp
    ret
13: pop %rdi
    jmp 11b

tcp_ack:                                # bare ACK
    mov $TH_ACK, %esi
    mov S_NXT(%rbx), %edx
    xor %edi, %edi
    xor %ecx, %ecx
    jmp tcp_emit

sock_wake:
    mov %rbx, %rdi
    jmp wakeup

# Segment processing.  rsi segment, edx length, rbp ip header.
tcp_input:
    cmp $20, %edx
    jb .Lin_out
    call l4_check
    jnz .Lin_out
    mov %rsi, %r12
    movzbl 12(%rsi), %eax
    shr $4, %eax
    shl $2, %eax
    cmp $20, %eax
    jb .Lin_out
    cmp %edx, %eax
    ja .Lin_out
    mov %edx, %r13d
    sub %eax, %r13d                     # payload length
    lea (%rsi,%rax), %rbp               # payload
    movzwl 2(%rsi), %ecx
    rol $8, %cx
    movzwl (%rsi), %edx
    rol $8, %dx
    mov in_src(%rip), %edi
    lea socks(%rip), %rbx               # connected socket first
    mov $NSOCK, %eax
1:  cmpl $SS_SYNSENT, S_STATE(%rbx)
    jb 2f
    cmpl $SS_LISTEN, S_STATE(%rbx)
    je 2f
    cmp %cx, S_LPORT(%rbx)
    jne 2f
    cmp %dx, S_RPORT(%rbx)
    jne 2f
    cmp %edi, S_RIP(%rbx)
    je .Ltcp_found
2:  add $S_SIZEOF, %rbx
    dec %eax
    jnz 1b
    movzbl 13(%r12), %eax               # new connections: bare SYN only
    and $TH_SYN|TH_ACK|TH_RST|TH_FIN, %eax
    cmp $TH_ACK, %eax
    je .Lcookie_back
    cmp $TH_SYN, %eax
    jne .Lin_out
    push %rcx
    push %rdx
    mov %ecx, %esi
    mov %edi, %edx
    mov $6, %edi
    call fw_check
    pop %rdx
    pop %rcx
    test %eax, %eax
    jz .Lin_out
    lea socks(%rip), %rbx
    mov $NSOCK, %eax
3:  cmpl $SS_LISTEN, S_STATE(%rbx)
    jne 4f
    cmp %cx, S_LPORT(%rbx)
    je 5f
4:  add $S_SIZEOF, %rbx
    dec %eax
    jnz 3b
    # Allowed through the firewall but nobody listens: refuse with RST,
    # built on a scratch socket record.
    lea rst_sock(%rip), %rbx
    call .Ladopt
    mov $TH_RST|TH_ACK, %esi
    xor %edx, %edx
    xor %edi, %edi
    xor %ecx, %ecx
    call tcp_emit
    jmp .Lin_out
5:  push %rcx                           # one socket per peer, queued on the
    push %rdx                           # listener until accept() takes it
    mov %rbx, %rbp
    call queue_len
    xor %ebx, %ebx
    cmp $HALFOPEN, %r8d
    jae 8f
    cmp $BACKLOG, %edx
    jae 8f
    push %rdi
    mov S_ROOT(%rbp), %edi
    call sock_new
    pop %rdi
8:  pop %rdx
    pop %rcx
    test %rbx, %rbx
    jz .Lcookie_send
    mov %rbp, S_PARENT(%rbx)
    call .Ladopt
    call rng_u64
    mov %eax, S_UNA(%rbx)
    lea 1(%rax), %ecx
    mov %ecx, S_NXT(%rbx)
    mov %ecx, S_MAX(%rbx)
    movl $SS_SYNRCVD, S_STATE(%rbx)
    movl $0, S_RETRY(%rbx)
    mov ticks(%rip), %rcx
    add $HZ, %rcx
    mov %rcx, S_TIMER(%rbx)
    mov $TH_SYN|TH_ACK, %esi
    mov %eax, %edx
    xor %edi, %edi
    xor %ecx, %ecx
    call tcp_emit
    jmp .Lin_out

# The queue is full, perhaps of forged requests.  Answer without remembering
# anything: our sequence number is a keyed hash of the connection, and a peer
# that returns it is genuine.
.Lcookie_send:
    lea rst_sock(%rip), %rbx
    call .Ladopt
    call cookie_slot
    mov 4(%r12), %esi
    bswap %esi
    mov in_src(%rip), %edi
    call conn_hash
    mov ticks(%rip), %rcx
    add $2*COOKIE_AGE, %rcx
    mov %rcx, cookie_until(%rip)
    mov %eax, %edx
    mov $TH_SYN|TH_ACK, %esi
    xor %edi, %edi
    xor %ecx, %ecx
    call tcp_emit
    jmp .Lin_out
.Lcookie_back:                          # the third part of such a handshake?
    mov ticks(%rip), %rax
    cmp cookie_until(%rip), %rax
    jae .Lin_out
    lea socks(%rip), %rbx
    mov $NSOCK, %eax
1:  cmpl $SS_LISTEN, S_STATE(%rbx)
    jne 2f
    cmp %cx, S_LPORT(%rbx)
    je 3f
2:  add $S_SIZEOF, %rbx
    dec %eax
    jnz 1b
    jmp .Lin_out
3:  mov 4(%r12), %esi
    bswap %esi
    dec %esi                            # their first sequence number
    mov in_src(%rip), %edi
    call cookie_slot
    push %rax
    call conn_hash
    mov 8(%r12), %r8d
    bswap %r8d
    dec %r8d
    cmp %eax, %r8d
    pop %rax
    je 4f
    dec %eax                            # or from the interval before
    call conn_hash
    cmp %eax, %r8d
    jne .Lin_out
4:  push %rcx
    push %rdx
    push %rbx
    push %rbp
    mov %rbx, %rbp
    call queue_len
    pop %rbp
    xor %ebx, %ebx
    cmp $BACKLOG, %edx
    jae 5f
    mov (%rsp), %rdi                    # the listener
    mov S_ROOT(%rdi), %edi
    call sock_new
5:  pop %rdi
    pop %rdx
    pop %rcx
    test %rbx, %rbx
    jz .Lin_out                         # full: the next segment tries again
    mov %rdi, S_PARENT(%rbx)
    call .Ladopt
    decl S_RCV(%rbx)                    # no SYN in this segment
    mov 8(%r12), %eax
    bswap %eax
    mov %eax, S_UNA(%rbx)
    mov %eax, S_NXT(%rbx)
    mov %eax, S_MAX(%rbx)
    movl $SS_ESTAB, S_STATE(%rbx)
    call wakeup
    jmp .Ltcp_found

# rtt_sample(rbx, esi start): Jacobson's estimator in scaled integers
rtt_sample:
    mov ticks(%rip), %eax
    inc %eax
    sub %esi, %eax
    movl $0, S_RTT0(%rbx)
    mov S_SRTT(%rbx), %edx
    test %edx, %edx
    jnz 1f
    lea 1(,%rax,8), %edx
    mov %edx, S_SRTT(%rbx)
    add %eax, %eax
    mov %eax, S_RTVAR(%rbx)
    ret
1:  shr $3, %edx
    sub %edx, %eax                      # error of the estimate
    add %eax, S_SRTT(%rbx)
    mov %eax, %edx
    neg %edx
    cmovs %eax, %edx
    mov S_RTVAR(%rbx), %eax
    shr $2, %eax
    sub %eax, %edx
    add %edx, S_RTVAR(%rbx)
    ret

queue_len:                              # rbp listener -> edx sockets queued on
    lea socks(%rip), %rax               # it, r8d of them half open
    mov $NSOCK, %ecx
    xor %edx, %edx
    xor %r8d, %r8d
1:  cmp %rbp, S_PARENT(%rax)
    jne 2f
    mov S_STATE(%rax), %edi
    test %edi, %edi                     # SS_FREE
    jz 2f
    inc %edx
    cmp $SS_SYNRCVD, %edi
    jne 2f
    inc %r8d
2:  add $S_SIZEOF, %rax
    dec %ecx
    jnz 1b
    ret
cookie_slot:                            # -> eax number of the current interval
    push %rdx
    push %rcx
    mov ticks(%rip), %rax
    xor %edx, %edx
    mov $COOKIE_AGE, %ecx
    div %rcx
    pop %rcx
    pop %rdx
    ret
# conn_hash(eax and esi any numbers, ecx our port, edx peer port, edi peer) ->
# eax that nobody without the key can predict; keeps everything else
conn_hash:
    push %rcx
    push %rdx
    push %rsi
    push %rdi
    push %r8
    push %rax
    mov %edi, %r8d
    lea cookie_state(%rip), %rdi
    cmpl $0, (%rdi)
    jne 2f
    push %r8
    push %rcx                           # first use: pick a key
    push %rdx
    push %rsi
    push %rbx
    sub $32, %rsp
    xor %ebx, %ebx
1:  call rng_u64
    mov %rax, (%rsp,%rbx,8)
    inc %ebx
    cmp $4, %ebx
    jb 1b
    lea cookie_state(%rip), %rdi
    mov %rsp, %rsi
    mov %rsp, %rdx
    call chacha20_init
    add $32, %rsp
    pop %rbx
    pop %rsi
    pop %rdx
    pop %rcx
    pop %r8
    lea cookie_state(%rip), %rdi
2:  pop %rax
    mov %eax, 48(%rdi)
    mov %r8d, 52(%rdi)
    shl $16, %ecx
    movzwl %dx, %edx
    or %edx, %ecx
    mov %ecx, 56(%rdi)
    mov %esi, 60(%rdi)
    lea cookie_out(%rip), %rsi
    call chacha20_block
    mov cookie_out(%rip), %eax
    pop %r8
    pop %rdi
    pop %rsi
    pop %rdx
    pop %rcx
    ret

.Ladopt:                                # take the peer from this segment
    mov %cx, S_LPORT(%rbx)
    mov %dx, S_RPORT(%rbx)
    mov in_src(%rip), %eax
    mov %eax, S_RIP(%rbx)
    mov in_mac(%rip), %eax
    mov %eax, S_MAC(%rbx)
    mov in_mac+4(%rip), %ax
    mov %ax, S_MAC+4(%rbx)
    mov 4(%r12), %eax
    bswap %eax
    inc %eax
    mov %eax, S_RCV(%rbx)
    movzwl 14(%r12), %eax
    rol $8, %ax
    mov %eax, S_WND(%rbx)
    ret

.Ltcp_found:
    movzbl 13(%r12), %ecx               # flags
    mov 8(%r12), %r8d
    bswap %r8d                          # acknowledgement
    mov 4(%r12), %r9d
    bswap %r9d                          # sequence
    mov S_STATE(%rbx), %eax
    cmp $SS_CLOSED, %eax
    je .Lin_out
    cmp $SS_SYNSENT, %eax
    jne 1f
    test $TH_ACK, %ecx
    jz .Lin_out
    cmp S_NXT(%rbx), %r8d
    je 10f
    test $TH_RST, %ecx                  # the peer remembers an older
    jnz .Lin_out                        # connection: make it forget
    mov $TH_RST, %esi
    mov %r8d, %edx
    xor %edi, %edi
    xor %ecx, %ecx
    call tcp_emit
    jmp .Lin_out
10:
    test $TH_RST, %ecx
    jz 11f
    movl $-ECONNREFUSED, S_ERR(%rbx)
    movl $SS_CLOSED, S_STATE(%rbx)
    call sock_wake
    jmp .Lin_out
11: test $TH_SYN, %ecx
    jz .Lin_out
    mov %r8d, S_UNA(%rbx)
    lea 1(%r9), %eax
    mov %eax, S_RCV(%rbx)
    movzwl 14(%r12), %eax
    rol $8, %ax
    mov %eax, S_WND(%rbx)
    movl $SS_ESTAB, S_STATE(%rbx)
    call tcp_ack
    call sock_wake
    jmp .Lin_out

1:  test $TH_RST, %ecx                  # exact sequence match only, so
    jz 2f                               # blind resets do not work
    cmp S_RCV(%rbx), %r9d
    jne .Lin_out
    cmp $SS_SYNRCVD, %eax
    jne 12f
    movl $SS_FREE, S_STATE(%rbx)
    jmp .Lin_out
12: movl $-ECONNRESET, S_ERR(%rbx)
    jmp .Ltcp_dead
2:  test $TH_SYN, %ecx                  # duplicate SYN: repeat our answer
    jz 21f
    cmp $SS_SYNRCVD, %eax
    jne 20f
    mov $TH_SYN|TH_ACK, %esi
    mov S_UNA(%rbx), %edx
    xor %edi, %edi
    xor %ecx, %ecx
    call tcp_emit
    jmp .Lin_out
20: call tcp_ack
    jmp .Lin_out
21: test $TH_ACK, %ecx
    jz .Lin_out
    cmp $SS_SYNRCVD, %eax
    jne 3f
    cmp S_NXT(%rbx), %r8d
    jne .Lin_out
    movl $SS_ESTAB, S_STATE(%rbx)
    push %rcx
    push %r8
    push %r9
    mov S_PARENT(%rbx), %rdi
    call wakeup
    pop %r9
    pop %r8
    pop %rcx
3:  movzwl 14(%r12), %eax
    rol $8, %ax
    mov S_WND(%rbx), %edx
    mov %eax, S_WND(%rbx)
    sub %eax, %edx                      # 0: the window did not move
    mov %r8d, %eax                      # una < ack <= max, modulo 2^32
    sub S_UNA(%rbx), %eax
    js 4f
    jz .Ltcp_dup
    movl $0, S_DUP(%rbx)
    mov S_MAX(%rbx), %edx
    sub %r8d, %edx
    js .Lin_out
    mov %r8d, S_UNA(%rbx)
    movl $0, S_RETRY(%rbx)
    mov S_RTT0(%rbx), %esi
    test %esi, %esi
    jz 30f
    mov %r8d, %eax
    sub S_RTSEQ(%rbx), %eax
    js 30f
    call rtt_sample
30:
    mov S_NXT(%rbx), %edx               # late answer to something we were
    sub %r8d, %edx                      # about to send again
    jns 31f
    mov %r8d, S_NXT(%rbx)
31: mov S_CWND(%rbx), %eax              # slow start, up to 16 segments
    cmp $16*MSS, %eax
    jae 4f
    add $MSS, %eax
    mov %eax, S_CWND(%rbx)
    jmp 4f
.Ltcp_dup:                              # three answers in a row that ask for
    or %r13d, %edx                      # the same byte: it was lost, repeat it
    jnz 4f                              # without waiting for the timeout
    test $TH_FIN, %ecx
    jnz 4f
    cmpl $SS_ESTAB, S_STATE(%rbx)
    jne 4f
    cmp S_MAX(%rbx), %r8d
    je 4f                               # nothing is in flight
    incl S_DUP(%rbx)
    cmpl $3, S_DUP(%rbx)
    jne 4f
    mov %r8d, S_NXT(%rbx)
    movl $0, S_RTT0(%rbx)
    mov S_CWND(%rbx), %eax
    shr $1, %eax
    cmp $2*MSS, %eax
    jae 32f
    mov $2*MSS, %eax
32: mov %eax, S_CWND(%rbx)
4:  push %rcx
    push %r9
    call sock_wake
    pop %r9
    pop %rcx
    and $TH_FIN, %ecx
    mov %r13d, %eax
    or %ecx, %eax
    jz .Ltcp_fincheck                   # nothing to acknowledge
    mov S_RCV(%rbx), %eax
    sub %r9d, %eax                      # bytes we already have
    js .Ltcp_reack                      # gap: ask again
    cmp %r13d, %eax
    ja .Ltcp_reack
    cmpb $0, S_PEERFIN(%rbx)
    jne .Ltcp_reack
    mov %eax, %edx
    add %rdx, %rbp
    sub %edx, %r13d
    cmpl $0, S_OWNED(%rbx)
    jne 5f
    add %r13d, S_RCV(%rbx)              # reader is gone: discard
    jmp 6f
5:  mov $RXRING, %eax
    sub S_RXW(%rbx), %eax
    add S_RXR(%rbx), %eax
    cmp %eax, %r13d
    jbe 51f
    mov %eax, %r13d
    xor %ecx, %ecx                      # truncated: FIN not reached yet
51: push %rcx
    mov %rbp, %rsi
    mov %r13d, %ecx
    call ring_put
    pop %rcx
    add %r13d, S_RCV(%rbx)
6:  test %ecx, %ecx
    jz 7f
    incl S_RCV(%rbx)
    movb $1, S_PEERFIN(%rbx)
7:  call sock_wake
.Ltcp_reack:
    call tcp_ack
.Ltcp_fincheck:
    cmpl $SS_FINWAIT, S_STATE(%rbx)
    jne .Lin_out
    cmpb $0, S_PEERFIN(%rbx)
    je .Lin_out
    mov S_UNA(%rbx), %eax
    cmp S_NXT(%rbx), %eax
    jne .Lin_out
.Ltcp_dead:                             # finished or reset
    movl $SS_CLOSED, S_STATE(%rbx)
    call sock_wake
    cmpq $0, S_PARENT(%rbx)             # nobody will ever accept it
    jne 1f
    cmpl $0, S_OWNED(%rbx)
    jne .Lin_out
1:  movl $SS_FREE, S_STATE(%rbx)
    jmp .Lin_out

ZERO rst_sock, S_SIZEOF

# net_tick(): every 100 ms - retransmission for sockets nobody waits on
FN net_tick
    push %rbx
    push %rbp
    call nic_poll
    lea socks(%rip), %rbx
    mov $NSOCK, %ebp
1:  mov S_STATE(%rbx), %eax
    cmp $SS_FINWAIT, %eax
    je 2f
    cmp $SS_SYNRCVD, %eax
    jne 5f
2:  mov ticks(%rip), %rcx
    cmp S_TIMER(%rbx), %rcx
    jb 5f
    add $HZ, %rcx
    mov %rcx, S_TIMER(%rbx)
    cmp $SS_FINWAIT, %eax
    jne 21f
    cmpl $0, S_OWNED(%rbx)              # half closed and still being read:
    je 21f                              # the peer may take its time
    mov S_UNA(%rbx), %ecx
    cmp S_NXT(%rbx), %ecx
    je 5f
21: incl S_RETRY(%rbx)
    cmpl $5, S_RETRY(%rbx)
    ja 4f
    cmp $SS_SYNRCVD, %eax
    jne 3f
    mov $TH_SYN|TH_ACK, %esi
    mov S_UNA(%rbx), %edx
    jmp 31f
3:  mov S_UNA(%rbx), %eax
    cmp S_NXT(%rbx), %eax
    je 5f                               # FIN acknowledged, awaiting theirs
    mov $TH_FIN|TH_ACK, %esi
    mov S_NXT(%rbx), %edx
    dec %edx
31: xor %edi, %edi
    xor %ecx, %ecx
    call tcp_emit
    jmp 5f
4:  cmp $SS_SYNRCVD, %eax               # give up on this peer
    je 41f
    cmpl $0, S_OWNED(%rbx)
    je 41f
    movl $-ETIMEDOUT, S_ERR(%rbx)
    movl $SS_CLOSED, S_STATE(%rbx)
    call sock_wake
    jmp 5f
41: movl $SS_FREE, S_STATE(%rbx)
5:  add $S_SIZEOF, %rbx
    dec %ebp
    jnz 1b
    pop %rbp
    pop %rbx
    ret

# sys_connect(edi ip, esi port, edx timeout ms) -> fd
FN sys_connect
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    mov %edi, %ebp
    mov %esi, %r12d
    call ms_to_ticks
    add ticks(%rip), %rax
    mov %rax, %r13                      # deadline
    call sock_mine
    mov $-EMFILE, %rax
    test %rbx, %rbx
    jz 9f
    xor %eax, %eax                      # a port for this peer: from a secret
    xor %esi, %esi                      # start upwards, so that none returns
    xor %ecx, %ecx                      # soon (RFC 6056)
    movzwl %r12w, %edx
    mov %ebp, %edi
    call conn_hash
    mov %eax, %r14d
0:  incl port_next(%rip)
    mov port_next(%rip), %esi
    add %r14d, %esi
    and $16383, %esi
    add $49152, %esi
    xor %r8d, %r8d
    call port_used
    jnz 0b
    mov %si, S_LPORT(%rbx)
    movl $SS_CLOSED, S_STATE(%rbx)      # reserve while resolve() sleeps
    mov %ebp, %edi
    lea S_MAC(%rbx), %rsi
    call resolve
    test %rax, %rax
    js 7f
    mov %ebp, S_RIP(%rbx)
    mov %r12w, S_RPORT(%rbx)
    call clock_us                       # initial sequence number: a clock and
    shr $2, %rax                        # a hash (RFC 6528), always above the
    push %rax                           # one of an earlier connection
    mov $1, %eax
    xor %esi, %esi
    movzwl S_LPORT(%rbx), %ecx
    movzwl %r12w, %edx
    mov %ebp, %edi
    call conn_hash
    pop %rcx
    add %ecx, %eax
    mov %eax, S_UNA(%rbx)
    inc %eax
    mov %eax, S_NXT(%rbx)
    mov %eax, S_MAX(%rbx)
    movl $SS_SYNSENT, S_STATE(%rbx)
    mov $HZ, %r14d                      # retransmission interval
1:  mov $TH_SYN, %esi
    mov S_UNA(%rbx), %edx
    xor %edi, %edi
    xor %ecx, %ecx
    call tcp_emit
2:  mov S_STATE(%rbx), %eax
    cmp $SS_ESTAB, %eax
    je 4f
    cmp $SS_CLOSED, %eax
    je 3f
    mov %r13, %rsi                      # sleep until retry or deadline
    sub ticks(%rip), %rsi
    jle 5f
    cmp %r14, %rsi
    cmova %r14, %rsi
    mov %rbx, %rdi
    call sleep_on
    test %rax, %rax
    jz 2b
    cmp $-EINTR, %rax
    je 7f
    add %r14, %r14
    cmpl $SS_SYNSENT, S_STATE(%rbx)
    jne 2b
    cmp ticks(%rip), %r13
    jbe 5f
    jmp 1b
3:  movslq S_ERR(%rbx), %rax
    jmp 7f
4:  call sock_fd
    jmp 9f
5:  mov $-ETIMEDOUT, %rax
7:  movl $SS_FREE, S_STATE(%rbx)
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

FN sys_listen                           # edi port -> fd
    push %rbx
    push %rdi
    call sock_mine
    pop %rdi
    mov $-EMFILE, %rax
    test %rbx, %rbx
    jz 9f
    mov $-EINVAL, %rax
    test %edi, %edi
    jz 9f
    mov $SS_LISTEN, %r8d
    call bind
    test %rax, %rax
    jnz 9f
    movl $SS_LISTEN, S_STATE(%rbx)
    call sock_fd
9:  pop %rbx
    ret

# sys_accept(edi fd, rsi user {ip, port} or 0, edx timeout ms or 0) -> fd of
# the next connection
FN sys_accept
    push %rbx
    push %rbp
    push %r12
    push %r13
    sub $8, %rsp
    mov %rsi, %rbp
    mov %edx, %r13d
    call fd_sock
    jz 8f
    cmpl $SS_LISTEN, S_STATE(%rbx)
    jne 8f
    mov %rbx, %r12
    test %r13d, %r13d
    jz 1f
    mov %r13d, %edx
    call ms_to_ticks
    mov %rax, %r13
1:  lea socks(%rip), %rbx
    mov $NSOCK, %ecx
2:  cmpl $SS_ESTAB, S_STATE(%rbx)
    jne 3f
    cmp %r12, S_PARENT(%rbx)
    je 4f
3:  add $S_SIZEOF, %rbx
    dec %ecx
    jnz 2b
    mov %r12, %rdi
    mov %r13, %rsi
    call sleep_on
    test %rax, %rax
    jz 1b
    jmp 9f
4:  test %rbp, %rbp
    jz 5f
    mov S_RIP(%rbx), %eax
    mov %eax, (%rsp)
    movzwl S_RPORT(%rbx), %eax
    mov %eax, 4(%rsp)
    mov %rbp, %rdi
    mov %rsp, %rsi
    mov $8, %edx
    call copy_to_user
    test %rax, %rax
    jnz 9f
5:  movq $0, S_PARENT(%rbx)
    call sock_fd
    jmp 9f
8:  mov $-EINVAL, %rax
9:  add $8, %rsp
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

# tcp_read(rdi socket, rsi user buf, rdx len, rcx ticks or 0) -> bytes, 0 at
# the end of the stream
FN tcp_read
    push %rbx
    push %rbp
    push %r12
    push %r13
    mov %rdi, %rbx
    mov %rsi, %rbp
    mov %rdx, %r12
    mov %rcx, %r13
    cmpl $SS_ESTAB, S_STATE(%rbx)
    jb 8f
1:  mov S_RXW(%rbx), %eax
    sub S_RXR(%rbx), %eax
    jnz 2f
    cmpb $0, S_PEERFIN(%rbx)            # rax is 0 here
    jne 9f
    cmpl $SS_CLOSED, S_STATE(%rbx)
    je 7f
    mov %rbx, %rdi
    mov %r13, %rsi
    call sleep_on
    test %rax, %rax
    jz 1b
    jmp 9f
2:  cmp %rax, %r12
    cmova %rax, %r12
    mov %rbp, %rdi
    mov %r12, %rdx
    call ring_get
    test %rax, %rax
    jnz 9f
    add %r12d, S_RXR(%rbx)
    cmpl $4096, S_ADV(%rbx)             # reopen a window that ran low
    ja 3f
    cmpl $SS_ESTAB, S_STATE(%rbx)
    jne 3f
    call tcp_ack
3:  mov %r12, %rax
    jmp 9f
7:  movslq S_ERR(%rbx), %rax
    jmp 9f
8:  mov $-EINVAL, %rax
9:  pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

# tcp_write(rdi socket, rsi user buf, rdx len) -> bytes / -errno
# Returns once the peer has acknowledged everything, so the caller's buffer
# doubles as the retransmission queue.  Go-back-N with slow start.
.set MAXTRIES, 8                        # timeouts in a row without any answer
FN tcp_write
    ENTER
    sub $24, %rsp                       # 0 segment length, 8 timeouts so far
    mov %rdi, %rbx
    mov %rsi, %rbp
    mov %rdx, %r12
    cmpl $SS_ESTAB, S_STATE(%rbx)
    jne 7f
    mov S_NXT(%rbx), %r13d              # sequence number of buf[0]
    movl $10*MSS, S_CWND(%rbx)
    movl $0, S_DUP(%rbx)
1:  mov $HZ/2, %r15d                    # retransmission timeout
    mov S_SRTT(%rbx), %eax
    test %eax, %eax
    jz 11f
    shr $3, %eax
    add S_RTVAR(%rbx), %eax
    mov $HZ/5, %r15d
    cmp %r15d, %eax
    cmova %eax, %r15d
    mov $3*HZ, %eax
    cmp %eax, %r15d
    cmova %eax, %r15d
11: mov S_UNA(%rbx), %r14d              # progress marker
    movl $0, 8(%rsp)
2:  cmpl $SS_ESTAB, S_STATE(%rbx)
    jne 7f
    mov S_UNA(%rbx), %eax
    sub %r13d, %eax
    cmp %r12, %rax
    jae 8f                              # all of it has arrived
    mov S_NXT(%rbx), %edx
    mov %edx, %ecx
    sub %r13d, %edx                     # offset of the next byte to send
    sub S_UNA(%rbx), %ecx               # bytes in flight
    mov S_WND(%rbx), %esi
    cmp S_CWND(%rbx), %esi
    cmova S_CWND(%rbx), %esi
    sub %ecx, %esi                      # what the peer and the path allow
    jle 4f
    mov %r12, %rax
    sub %rdx, %rax                      # what is left
    jz 4f
    cmp $MSS, %rax
    jbe 21f
    mov $MSS, %eax
21: cmp %rsi, %rax
    jbe 3f
    test %ecx, %ecx                     # no small pieces while data is in
    jnz 4f                              # flight
    mov %esi, %eax
3:  lea (%rbp,%rdx), %rdi
    mov %eax, %ecx
    mov %eax, (%rsp)
    mov $TH_ACK|TH_PSH, %esi
    mov S_NXT(%rbx), %edx
    call tcp_emit
    test %rax, %rax
    jnz 6f
    mov (%rsp), %eax
    mov S_NXT(%rbx), %ecx
    add %ecx, %eax
    mov %eax, S_NXT(%rbx)
    cmp S_MAX(%rbx), %ecx               # time one new segment per round trip,
    jne 31f                             # never a repeated one
    cmpl $0, S_RTT0(%rbx)
    jne 31f
    mov %eax, S_RTSEQ(%rbx)
    mov ticks(%rip), %eax
    inc %eax
    mov %eax, S_RTT0(%rbx)
31: call .Lnew_max
    jmp 2b
4:  mov %rbx, %rdi
    mov %r15, %rsi
    call sleep_on
    test %rax, %rax
    jnz 5f
    cmp S_UNA(%rbx), %r14d
    jne 1b
    cmpl $0, S_WND(%rbx)                # a peer that keeps its window closed
    jne 2b                              # may do so as long as it answers
    movl $0, 8(%rsp)
    jmp 2b
5:  cmp $-EINTR, %rax
    je 9f
    incl 8(%rsp)
    cmpl $MAXTRIES, 8(%rsp)
    ja 51f
    add %r15d, %r15d
    mov $8*HZ, %eax
    cmp %eax, %r15d
    cmova %eax, %r15d
    mov S_UNA(%rbx), %eax               # lost: start over from there
    mov %eax, S_NXT(%rbx)
    movl $0, S_DUP(%rbx)
    movl $0, S_RTT0(%rbx)
    movl $MSS, S_CWND(%rbx)
    cmpl $0, S_WND(%rbx)
    jne 2b
    mov %eax, %edx                      # closed window: ask again with one
    mov %eax, %edi                      # byte that does not count as sent
    sub %r13d, %edi
    add %rbp, %rdi
    inc %eax
    mov %eax, %ecx
    sub S_MAX(%rbx), %ecx
    jle 52f
    mov %eax, S_MAX(%rbx)
52: mov $1, %ecx
    mov $TH_ACK|TH_PSH, %esi
    call tcp_emit
    test %rax, %rax
    jz 4b
    jmp 6f
51: movl $-ETIMEDOUT, S_ERR(%rbx)
    movl $SS_CLOSED, S_STATE(%rbx)
    jmp 7f
6:  mov %rax, (%rsp)                    # bad buffer: the stream has a hole
    mov $TH_RST|TH_ACK, %esi
    mov S_NXT(%rbx), %edx
    xor %edi, %edi
    xor %ecx, %ecx
    call tcp_emit
    movl $SS_CLOSED, S_STATE(%rbx)
    mov (%rsp), %rax
    jmp 9f
7:  movslq S_ERR(%rbx), %rax
    test %rax, %rax
    jnz 9f
    mov $-EPIPE, %rax
    jmp 9f
8:  mov %r12, %rax
9:  add $24, %rsp
    LEAVE
    ret
.Lnew_max:                              # S_MAX follows S_NXT upwards
    mov S_NXT(%rbx), %eax
    mov %eax, %ecx
    sub S_MAX(%rbx), %ecx
    jle 1f
    mov %eax, S_MAX(%rbx)
1:  ret

# tcp_fin(): our side is done; net_tick repeats the FIN until acknowledged
tcp_fin:
    movl $SS_FINWAIT, S_STATE(%rbx)
    movl $0, S_RETRY(%rbx)
    mov ticks(%rip), %rax
    add $HZ, %rax
    mov %rax, S_TIMER(%rbx)
    mov S_NXT(%rbx), %edx
    incl S_NXT(%rbx)
    push %rdx
    call .Lnew_max
    pop %rdx
    mov $TH_FIN|TH_ACK, %esi
    xor %edi, %edi
    xor %ecx, %ecx
    jmp tcp_emit

# sys_shutdown(edi fd): finish sending, keep receiving
FN sys_shutdown
    push %rbx
    call fd_sock
    mov $-EINVAL, %eax
    movslq %eax, %rax
    jz 9f
    cmpl $SS_ESTAB, S_STATE(%rbx)
    jne 9f
    call tcp_fin
    xor %eax, %eax
9:  pop %rbx
    ret

# sock_close(rdi socket): last descriptor is gone
FN sock_close
    push %rbx
    push %rbp
    push %r12
    mov %rdi, %rbx
    movl $0, S_OWNED(%rbx)
    mov S_RXW(%rbx), %eax               # unread data is dropped
    mov %eax, S_RXR(%rbx)
    mov S_STATE(%rbx), %eax
    cmp $SS_LISTEN, %eax
    je 2f
    cmp $SS_FINWAIT, %eax               # net_tick finishes the job
    je 9f
    cmp $SS_ESTAB, %eax
    jne 8f
    call tcp_fin
    jmp 9f
2:  mov %rbx, %rbp                      # refuse everybody still queued
    lea socks(%rip), %rbx
    mov $NSOCK, %r12d
3:  cmpl $SS_FREE, S_STATE(%rbx)
    je 4f
    cmp %rbp, S_PARENT(%rbx)
    jne 4f
    mov $TH_RST|TH_ACK, %esi
    mov S_NXT(%rbx), %edx
    xor %edi, %edi
    xor %ecx, %ecx
    call tcp_emit
    movl $SS_FREE, S_STATE(%rbx)
4:  add $S_SIZEOF, %rbx
    dec %r12d
    jnz 3b
    mov %rbp, %rbx
8:  movl $SS_FREE, S_STATE(%rbx)
9:  pop %r12
    pop %rbp
    pop %rbx
    ret

# sys_netcfg(edi 0 get / 1 set, rsi user record)
FN sys_netcfg
    push %rbx
    sub $32, %rsp
    mov %rsi, %rbx
    cmp $1, %edi
    je 1f
    mov net_ip(%rip), %eax
    mov %eax, NC_IP(%rsp)
    mov net_mask(%rip), %eax
    mov %eax, NC_MASK(%rsp)
    mov net_gw(%rip), %eax
    mov %eax, NC_GW(%rsp)
    mov net_dns(%rip), %eax
    mov %eax, NC_DNS(%rsp)
    mov nic_mac(%rip), %rax
    mov %rax, NC_MAC(%rsp)
    cmpq $0, nic_mmio(%rip)
    setne NC_UP(%rsp)
    mov net_gen(%rip), %al
    mov %al, NC_GEN(%rsp)
    mov net_rx(%rip), %eax
    mov %eax, NC_RX(%rsp)
    mov net_tx(%rip), %eax
    mov %eax, NC_TX(%rsp)
    mov %rbx, %rdi
    mov %rsp, %rsi
    mov $32, %edx
    call copy_to_user
    jmp 9f
1:  CUR %rax
    testl $CAP_ADMIN, T_CAPS(%rax)
    jz 8f
    mov %rsp, %rdi
    mov $16, %edx
    call copy_from_user
    test %rax, %rax
    jnz 9f
    mov NC_IP(%rsp), %eax
    mov %eax, net_ip(%rip)
    mov NC_MASK(%rsp), %eax
    mov %eax, net_mask(%rip)
    mov NC_GW(%rsp), %eax
    mov %eax, net_gw(%rip)
    mov NC_DNS(%rsp), %eax
    mov %eax, net_dns(%rip)
    lea arp_tab(%rip), %rdi
    xor %eax, %eax
    mov $32, %ecx
    rep stosq
    incl net_gen(%rip)
    AUDIT "net: interface reconfigured\n"
    xor %eax, %eax
    jmp 9f
8:  mov $-EPERM, %rax
9:  add $32, %rsp
    pop %rbx
    ret
