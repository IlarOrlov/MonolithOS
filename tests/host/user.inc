# Test builds only: user programs and libraries on the Linux host.  System
# calls go through host_sys in shim.s instead of the Monolith kernel.
.set ON_HOST, 1
.include "../../include/user.inc"
