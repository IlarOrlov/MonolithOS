# User guide

`help` on the machine covers every command: `help -l` lists them, `help NAME` explains one, `help WORD` searches. This guide shows how the parts work together.

## First start

`make run` opens the console in a window. The first boot asks for a password for `root` and for the name and password of your own account. Passwords need at least 8 characters. After that you get a login prompt; every wrong attempt makes it wait longer.

| | |
|---|---|
| `exit` or `^D` | log out |
| `su`, `su NAME` | open a shell as root or as another user |
| `user add NAME` | create an account (root) |
| `user passwd` | change your password |
| `power off`, `power reboot` | switch off, restart |

There is no way to recover a forgotten root password from inside the system.

The keyboard layout is US. With `make run-serial` the console is your terminal, so you have your own layout, scrolling and copy and paste.

## Files

| | |
|---|---|
| `/bin` | programs; part of the kernel, nobody can change them |
| `/etc` | `passwd`, `shadow`, and if you create them `fw.rules` and `rc` |
| `/home/NAME`, `/root` | home directories |
| `/srv` | what the web server shows |
| `/tmp` | everybody may write here |
| `/lost+found` | files that lost their name in a crash |

`ls -l` shows permissions for the owner and for everybody else; there are no groups. `chmod 600 FILE` keeps others out. To delete a file you need write permission on its directory, and you must own the file or the directory, or be root.

```
find / -type f -perm -002                 files that everybody may change
find . -name '*.s' -newer hello           sources that changed after the program was built
ps | tee list | wc -l                     count, and keep the list in a file
```

Data goes to the disk at once. When the power fails, at most what was written in the last second is lost, and the next start repairs the rest. Without an IDE disk that carries a Monolith volume the system works from a 16 MB RAM disk, and files are gone after switching off. `mono` shows which one is in use.

## The shell

```
echo "I am $USER"; ls *.s; wc -l < notes     variables, patterns, redirection
ps | grep httpd; sort names > sorted          pipes
asm x.s && ./x || echo failed                 only if it worked, only if not
httpd -p 8000 &                               in the background; "wait" waits for it
today=$(date); echo "$today"                  output as text
trace ls 2>&1 | more                          errors and output together

for f in *.s; echo "== $f"; asm $f; end
if [ -f notes ]; cat notes; else; echo none; end
n=3; while [ $n -gt 0 ]; echo $n; n=$(calc $n - 1); end
```

A new line does the same as `;`. The value of a variable is never split into words or searched for patterns, so file names with blanks are safe without quotes. A script is a text file: run it as `sh FILE ARGS`, or as `./FILE` after `chmod 755 FILE`. `$1` to `$9` are its arguments.

| Key | |
|---|---|
| Tab | complete a command or file name; twice lists the possibilities |
| Up, Down (`^P`, `^N`) | earlier commands |
| Home, End (`^A`, `^E`) | start and end of the line |
| `^W`, `^U`, `^K` | delete the word before the cursor, everything before it, everything after it |
| `^L` | clear the screen |
| `^C` | stop the running program |

A command that starts with a blank is not kept in the history.

## Network

The network is configured by DHCP at boot. `net` shows the result, and `net set 192.168.1.5/24 192.168.1.1 1.1.1.1` sets an address by hand (root).

**Get files in and out.** In QEMU your computer is `10.0.2.2`:

```
your computer   python3 -m http.server 8000
Monolith        fetch -o notes http://10.0.2.2:8000/notes

your computer   nc -l 9000 > result
Monolith        nc 10.0.2.2 9000 < result
```

**Run a web server.** `make run` forwards port 8080 of your computer to port 80 of Monolith; if 8080 is taken, use `make run WEB_PORT=9000`. As root:

```
echo "<h1>Hello from Monolith</h1>" > /srv/index.html
fw allow tcp 80
httpd &
```

Then open <http://localhost:8080>.

**Firewall.** Replies to your own connections pass and everything else is dropped until you allow it. The first rule that matches decides.

```
fw                                        rules and how often they matched
fw allow tcp 22 from 10.0.2.0/24
fw allow icmp                             answer ping
fw save                                   load these rules at every boot
```

**Start-up script.** If `/etc/rc` exists, belongs to root and cannot be changed by others, it runs at boot in place of the DHCP client. Start with `net dhcp` if you still want it:

```
net dhcp
httpd >> /srv.log &
```

What these programs print is no longer shown once somebody logs in, which is why the example writes it to a file.

## Security tools

```
scan 10.0.2.2                    open ports; -b shows what they answer
sniff tcp port 80                watch packets (root); -x shows the contents
audit                            logins, refused calls, crashes, port scans (root)

vault seal -w plan               encrypt to plan.vault, wipe the original
vault show plan.vault            read it without writing it to the disk

fim init /etc /home/alice        record the state of these files
fim check                        what has changed since?

sandbox cat notes                may only read files
sandbox -c none ./unknown        may not open anything
sandbox -c read,net fetch ...    may read and use the network, but not write

sectest                          49 checks, most of them attacks on this system
```

Only scan and capture where you are allowed to.

## Writing programs

`edit hello.s` opens the editor. `^B` builds the file and puts the cursor on the first error; `^R` builds and runs it. On the command line:

```
asm -e > hello.s       an example to start from
asm hello.s            makes ./hello
asm -l hello.s         also lists addresses and machine code
dis hello              back to assembly, with labels, strings and system call names
trace ./hello          every system call with arguments and result
dbg ./hello            step by step, with breakpoints
diff old.s hello.s     what has changed
elf hello              segments and protections
```

See [Programming](programming.md) for an example with `dbg`, system calls and conventions.

![dis, trace and ps](tools.png)

![dbg finds out which instruction changes a variable](dbg.png)
