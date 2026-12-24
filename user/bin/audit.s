# audit - security event log: logins, faults, denied calls, firewall, scans
.include "user.inc"
FN main
    mov $1, %edi
    call show_log
    test %rax, %rax
    jns 1f
    DIE "audit: only root can read the security log (try su)\n"
1:  ret
