"""The command language."""
import functools
import hashlib
import http.server
import os
import random
import re
import tempfile
import threading
import time

from vm import PROMPT, machine


def test_shell_words():
    """Quotes, variables, patterns, pipes, redirection."""
    with machine(net=False) as v:
        v.check([
            ("echo a  b   c", "a b c"), ("echo 'a  b' \"c  d\"", "a  b c  d"), ("echo a\\ \\ b", "a  b"),
            ("X=5; echo $X ${X}y '$X' \"$X\" \\$X", "5 5y $X 5 $X"), ("echo [$NOTSET]", "[]"),
            ("X='a  b'; echo $X; echo [$X]", "a  b\n[a  b]"), ("true; echo $?; false; echo $?", "0\n1"),
            ("true && echo y || echo n; false && echo y || echo n", "y\nn"), ("! true || echo n", "n"),
            ("echo one > f; echo two >> f; cat < f; cat f | wc -l", "one\ntwo\n2"),
            ("nosuch 2> e; echo $?; cat e", "127\nsh: nosuch: command not found"),
            ("cat < nosuch; echo $?", "nosuch: no such file or directory\n1"),
            ("[ x -lt 2 ] 2> /dev/null; cd /nosuch 2> /dev/null; echo $?", "1"),
            ("false | true; echo $?; true | false; echo $?; ! true | false; echo $?", "0\n1\n0"),
            ("X=1; set | grep X; set > s; grep X s; history | grep -c nosuch", "X=1\nX=1\n4"),
            ("history | true; history | nosuch; echo $?", "sh: nosuch: command not found\n127"),
            ("sh -c 'false; exit'; echo $?; sh -c 'exit 3'; echo $?", "1\n3"),
            ("cat nosuch > o 2> e; cat e; cat o", "nosuch: no such file or directory"),
            ("ls /nosuch 2>&1 | wc -l; ls /nosuch > o 2>&1; cat o; [ x -lt 2 ] 2>&1 | wc -l", "1\n/nosuch: no such file or directory\n1"),
            ("ls /nosuch 2>&1 > o | wc -l; wc -c < o; sh -c 'echo x; ls /no' 2>&1 >> o | cat; cat o", "1\n0\n/no: no such file or directory\nx"),
            ("[ x -lt 2 ] 2>&1 > o | wc -l; ls /nosuch 2> e > o; cat e", "1\n/nosuch: no such file or directory"),
            ("ls /nosuch 2> /dev/null; echo $?", "1"), ("echo x > /dev/null; cat < /dev/null | wc -c", "0"),
            ("echo b > f2; echo f* 'f*'; echo nosuch*", "f f2 f*\nnosuch*"),
            ("mkdir d1 d2; mkdir d1; echo x > d1/z; echo x > d2/z; echo d?/z */z /*/passwd ./d*/; rm -r d*; echo d*",
             "d1: already exists\nd1/z d2/z d1/z d2/z /etc/passwd ./d1/ ./d2/\nd*"), ("echo x # comment", "x"),
            ("echo a; echo b & sleep 1", re.compile(r"^a\n[\s\S]*b")),
            ("for i in 1 2; echo $i > j$i & end; sleep 1; cat j1 j2; rm j1 j2", re.compile(r"\n1\n2$|\n1\n2\n\[")),
            ("sh -c 'echo in; echo b | cat; trace echo x' > j 2>&1 & sleep 1; cat j", re.compile(r"in\nb\n(\[trace \d+\] ttymode.*\n)?x\n\[trace")), ("echo 'open", "sh: syntax error"),
            ("| echo", "sh: syntax error"), ("echo a >", "sh: syntax error"), ("echo a | | cat", "sh: syntax error"),
            ("echo $((", "sh: syntax error"), ("cd /etc; pwd; cd -; cd; pwd", "/etc\n/home/alice\n/home/alice"),
            ("cd /nosuch", "/nosuch: no such file or directory"), ("cd /etc/../bin/./..; pwd", "/"),
        ])


def test_shell_programs():
    """Conditions, loops, command substitution, scripts, arguments."""
    with machine(net=False) as v:
        v.put("args", 'echo "$#:$1:$2" $(echo $2)')
        v.put("count", "N=0\nwhile [ $N -lt 3 ]\n  if [ $N = 1 ]\n    echo one\n  else\n    echo $N\n  end\n"
                       "  N=$(calc $N + 1)\nend\nexit 7")
        v.check([
            ("echo $(echo hi)", "hi"), ('echo "a $(echo "b;c") d"', "a b;c d"), ("echo $(seq 3)", "1 2 3"),
            ('echo "$(seq 3)"', "1\n2\n3"), ("echo $(echo $(echo deep))", "deep"), ("echo '$(echo no)'", "$(echo no)"),
            ("Y=5; echo $(echo $Y; echo ${Y}x)", "5 5x"), ("X=$(false); echo $?", "1"), ("echo $(echo a", "sh: syntax error"),
            ("for i in a b; echo -$i-; end", "-a-\n-b-"), ("for i in $(seq 2); for j in x y; echo $i$j; end; end", "1x\n1y\n2x\n2y"),
            ("N=2; while [ $N -gt 0 ]; echo $N; N=$(calc $N - 1); end", "2\n1"),
            ("if [ a = b ]; echo no; else; echo yes; end", "yes"), ("if ! false; echo yes; end", "yes"),
            ("[ 10 -gt 9 ] && [ -3 -lt 2 ] && [ 2 -le 2 ] && [ a != b ] && echo ok", "ok"),
            ("[ -d /etc ] && [ -f /etc/passwd ] && [ ! -e /nope ] && [ -s /bin/sh ] && [ -n x ] && [ -z '' ] && echo ok", "ok"),
            ("[ x -lt 2 ]", "sh: test: cannot understand that (see: help test)"), ("[ a", "sh: test: cannot understand that (see: help test)"),
            ('sh args "a b" c', "2:a b:c c"), ("sh count; echo $?", "0\none\n2\n7"), ("chmod 755 count; ./count; echo $?", "0\none\n2\n7"),
            ('echo "V=7" > vars; . ./vars; echo $V', "7"), ('sh -c "echo \\$1 \\$#" -- p q', "p 2"),
            ("for i in 1 2; echo $i; end | wc -l", 'sh: only a new line or ";" may follow "end"'),
            ("seq 5 -2 1; seq 0", "5\n3\n1"), ("X=$(cat /bin/sh | hexdump); echo $?", re.compile("too long")),
            ("for i in $(seq 1000); X=$i; end; echo $X", "1000"), ("for i in $(seq 3000); X=$i; end", 'sh: too many words after "in"'),
            ("echo $(seq 200)", "echo: argument list too long"),
            ("echo done", "done"),
        ])


def test_shell_interactive():
    """Editing, history, completion, ^C and ^D."""
    with machine(net=False) as v:
        def typed(keys):
            v.send(keys + "\n")
            v.expect("\n")
            return v.expect(PROMPT)
        assert typed("echo wrld\x1b[D\x1b[D\x1b[Do") == "world\n"
        assert typed("echo two") == "two\n"
        assert typed("\x1b[A\x1b[A") == "world\n"
        assert "root:0:" in typed("strin\t/etc/pas\t| head -n 1")
        for command in ("cat", "sleep 50", "sleep 50 | cat", "cat | sleep 50", "X=$(sleep 50)", "while true; end",
                        "while true; X=5; end", "while true; X=$(seq 3); end", "while sleep 50; end; echo no",
                        "for i in $(seq 900); for j in $(seq 900); X=$i$j; end; end", "while true; sleep 50; end; echo no"):
            v.send(command + "\n")
            v.expect("\n")
            time.sleep(0.2)
            v.send("\x03")
            assert "no" not in v.expect(PROMPT, 3), command
        v.send("echo ready; cat\n")
        v.expect("\nready\n")
        v.send("back\n")
        v.expect("back\nback\n")
        v.send("\x04")
        v.expect(PROMPT, 3)
        v.send("exit\n")
        v.expect("monolith login: ")


WORDS = ["echo", "a", "$X", "${X}", "${", "$(", "$(echo b)", ")", '"', "'", "\\", "|", "||", "&&", "&", ";", "\n", "\n",
         "if", "else", "end", "while false", "for i in a b", "for", "in", "<", ">", ">>", "2>", "/dev/null", "#", "*", "?",
         "~", "[", "]", "=", "X=1", "!", "true", "false", "$?", "$#", "$1", "$9", "\t", " ", " ", "x" * 300, "cd /",
         "set", "unset X", "test", "-n"]


def test_typing_ahead():
    """What is typed while a program runs is there afterwards, unless ^C ends it."""
    with machine(net=False) as v:
        v.send("sleep 1\n")
        v.expect(r"\n")
        v.send("echo one; echo tw")
        v.expect(r"\$ echo one; echo tw$")
        assert v.cmd("o").split() == ["one", "two"]
        v.send("sleep 9\n")
        v.expect(r"\n")
        v.send("echo pasted\nexit\necho half a li")
        v.settle()
        v.send("\x03")
        assert v.expect(PROMPT, 5) == "^C\n"
        v.check([("echo still here", "still here")])


def test_paste():
    """Long text arrives complete, even when nobody reads it for a while."""
    rnd = random.Random(1)
    lines = ["".join(rnd.choice("abc def%$(),#0123") for _ in range(rnd.choice([5, 30, 70, 505]))) for _ in range(300)]
    text = "\n".join(lines) + "\n"
    with machine(net=False) as v:
        v.send("sleep 2; cat > big\n" + text + "\x04")
        v.expect(PROMPT, 30)
        v.check([("sha256 big", hashlib.sha256(text.encode()).hexdigest() + "  big")])
        v.send("sleep 100\n")
        time.sleep(6)
        v.send(text[:15000])        # ^C gets past what nobody wants
        start = time.time()
        v.send("\x03")
        v.expect(PROMPT)
        assert time.time() - start < 3, "^C had to wait"
        v.settle()
        v.check([("echo alive", "alive")])


def nonsense(seed):
    """Whatever a script contains, the shell reads it to the end and survives."""
    rnd, count = random.Random(seed), 100

    class Handler(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *_):
            pass

    with tempfile.TemporaryDirectory(prefix="monolith-") as folder:
        for i in range(count):
            text = "".join(rnd.choice(WORDS) + rnd.choice(["", " ", " "]) for _ in range(rnd.randrange(1, 60))) \
                if i % 5 else rnd.randbytes(rnd.randrange(1, 600)).decode("latin-1")
            with open(os.path.join(folder, f"s{i}"), "w", encoding="latin-1") as f:
                f.write(text)
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Handler, directory=folder))
        threading.Thread(target=server.serve_forever, daemon=True).start()
        with machine() as v:
            url = "http://10.0.2.2:%d" % server.server_address[1]
            v.cmd("sleep 1; mkdir t; cd t")
            v.cmd(f"for i in $(seq 0 {count - 1}); fetch -o s$i {url}/s$i 2> /dev/null; end", 30)
            v.check([("ls | wc -l", str(count))])
            for i in range(count):
                v.cmd(f"sh s{i} < /dev/null > /tmp/o 2> /tmp/e", 6)
            v.check([("ps | grep -c sh", "1")])
        server.shutdown()


def test_shell_nonsense_1():
    """A hundred random scripts."""
    nonsense(1)


def test_shell_nonsense_2():
    """A hundred others."""
    nonsense(2)
