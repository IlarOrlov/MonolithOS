"""Networking, first against well-behaved peers through QEMU's network, then on
a raw wire where the peer can do anything (see wire.py)."""
import contextlib
import hashlib
import http.client
import os
import random
import re
import socket
import struct
import threading
import time

import wire as W
from test_tools import everything
from vm import PROMPT, ROOT, machine
from web import web

HOST = "10.0.2.2"


def serve(handler):
    """A plain TCP server on the host: handler(connection) in a thread each."""
    listener = socket.create_server(("127.0.0.1", 0))

    def loop():
        while True:
            connection, _ = listener.accept()
            threading.Thread(target=handler, args=(connection,), daemon=True).start()
    threading.Thread(target=loop, daemon=True).start()
    return listener.getsockname()[1]


def test_transfers():
    """A megabyte each way arrives unchanged."""
    blob = os.urandom(1 << 20)
    digest = hashlib.sha256(blob).hexdigest()

    def sink(connection):
        total = hashlib.sha256()
        while data := connection.recv(65536):
            total.update(data)
        connection.sendall(total.hexdigest().encode() + b"\n")
        connection.close()
    with web(lambda h: h.reply(200, blob)) as port, machine() as v:
        v.cmd("sleep 1")
        v.check([
            (f"fetch -o b http://{HOST}:{port}/", "1048576 bytes saved to b (status 200)"), ("sha256 b", digest + "  b"),
            (f"cat b | nc {HOST} {serve(sink)}", digest), (f"nc {HOST} 1", f"{HOST}: connection refused"),
            ("nc -l 99", "nc: permission denied"), ("ping -c 2 " + HOST, re.compile("2 sent, 2 received, 0% lost")),
            ("ping -c 1 localhost", re.compile("1 received")), ("dns localhost 1.2.3.4", "localhost  127.0.0.1\n1.2.3.4  1.2.3.4"),
        ], 30)


def test_fetch():
    """Redirections, chunks, truncated and failed downloads."""
    def respond(h):
        path = h.path
        if path == "/moved":
            h.reply(302, b"moved", Location="/ok")
        elif path == "/loop":
            h.reply(302, Location="/loop")
        elif path == "/absolute":
            h.reply(301, Location=f"http://{HOST}:{port}/ok")
        elif path == "/dir/relative?x=1":
            h.reply(307, location="next")
        elif path == "/dir/next":
            h.reply(200, b"relative\n")
        elif path == "/tls":
            h.reply(301, Location="https://secure.example/x")
        elif path == "/chunks":
            h.reply(200, b"".join(b"%x\r\n%s\r\n" % (len(p), p) for p in (b"first ", b"x" * 5000, b" last\n")) + b"0\r\n\r\n",
                    False, Transfer_Encoding="chunked")
        elif path == "/badchunks":
            h.reply(200, b"ffffffffffffffffff\r\nabc", False, Transfer_Encoding="chunked")
        elif path == "/untilclose":
            h.reply(200, b"no length\n", False)
        elif path == "/short":
            h.reply(200, b"only this", False, Content_Length="100")
        elif path == "/echo":
            h.reply(200, f"{h.requestline}|{h.headers['Host']}\n".encode())
        elif path == "/none":
            h.reply(404, b"not here\n")
        elif path == "/empty":
            h.reply(200)
        else:
            h.reply(200, b"fine\n")
    with web(respond) as port, machine() as v:
        v.cmd("sleep 1")
        url = f"http://{HOST}:{port}"
        v.check([(f"fetch {url}/{path}; echo $?", want) for path, want in (
            ("ok", "fine\n0"), ("moved", "fine\n0"), ("absolute", "fine\n0"), ("dir/relative?x=1", "relative\n0"), ("empty", "0"),
            ("loop", "fetch: too many redirections\n1"), ("untilclose", "no length\n0"), ("none", re.compile("^not here\n.*404\n1$")),
            ("short", re.compile("only this.*after 9 of 100 bytes\n1$")), ("badchunks", re.compile("damaged\n1$")),
            ("echo#fragment", f"GET /echo HTTP/1.0|{HOST}:{port}\n0"), ("tls", re.compile("secure.example/x\n.*TLS.*\n1$")))])
        v.check([(f"fetch {url}/chunks | wc -c; fetch {url}/chunks | tail -c 6", "5012\n last"),
                 (f"fetch -i {url}/ok 2>&1 | head -n 1", "HTTP/1.0 200 OK"), (f"fetch {HOST}:{port}", "fine"),
                 ("fetch http://x:99999/", re.compile("^usage"))])


def test_many_connections():
    """Hundreds of short connections in a row, none of them slow or lost."""
    with web(lambda h: h.reply(200, b"fine\n")) as port, machine() as v:
        v.put("t", f"for i in $(seq 700); fetch http://{HOST}:{port}/ > o 2> e || cat e; [ \"$(cat o)\" = fine ] || echo bad $i; end; echo finished")
        v.cmd("sleep 1")
        start = time.time()
        v.check([("sh t", "finished")], 40)
        assert time.time() - start < 25


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def test_web_server():
    """httpd: files, listings, no way out of /srv, many clients at once."""
    port = free_port()

    def get(path, method="GET", timeout=6):
        connection = http.client.HTTPConnection("127.0.0.1", port, timeout=timeout)
        try:
            connection.putrequest(method, path, skip_accept_encoding=True)
            connection.endheaders()
            reply = connection.getresponse()
            return reply.status, reply.read(), reply
        except OSError as e:
            return type(e).__name__, b"", None
    with machine("root", hostfwd=f",hostfwd=tcp:127.0.0.1:{port}-:80") as v:
        v.cmd('echo "<h1>hi</h1>" > /srv/index.html; mkdir /srv/d; echo secret > /srv/.hid; cp /bin/sh /srv/d/sh.bin; '
              'echo a > "/srv/d/x<b>.txt"; echo no > /srv/priv; chmod 600 /srv/priv; cat /bin/* > /srv/all')
        v.cmd("httpd > /tmp/log 2>&1 & sleep 1")
        assert get("/", timeout=1)[0] == "TimeoutError", "the firewall let a stranger in"
        v.cmd("fw allow tcp 80 from 10.0.2.0/24")
        assert get("/")[:2] == (200, b"<h1>hi</h1>\n")
        listing = get("/d/")[1].decode()
        assert '<a href="sh.bin">' in listing and "x<b>" not in listing, listing
        status, _, reply = get("/d")
        assert (status, reply.getheader("Location")) == (301, "/d/")
        with open(os.path.join(ROOT, "build", "bin", "sh"), "rb") as f:
            assert get("/d/sh.bin")[1] == f.read()
        for path in ("/../etc/passwd", "/%2e%2e/etc/passwd", "/d/../../etc/shadow", "/.hid", "/priv", "/none", "/d/%2e%2e/%2e%2e/etc/passwd"):
            assert get(path)[0] == 404, path
        assert get("/%00")[0] == 400 and get("/d/x%3Cb%3E.txt")[1] == b"a\n"
        assert get("/", "HEAD")[:2] == (200, b"") and get("/", "POST")[0] == 405
        slow = socket.create_connection(("127.0.0.1", port))        # blocks nobody else
        slow.send(b"GET / HT")
        start, want, results = time.time(), everything(), []
        clients = [threading.Thread(target=lambda: results.append(get("/all", timeout=20)[1] == want)) for _ in range(40)]
        for c in clients:
            c.start()
        while any(c.is_alive() for c in clients):
            v.pump(0.02)
        assert results == [True] * 40, results
        assert time.time() - start < 12
        slow.close()
        v.check([("ps | grep httpd | grep -v 65534 | wc -l", "0"), ("grep -c shadow /tmp/log", "1")])


def test_network_tools():
    """fw, scan, sniff and net."""
    def banner(connection):
        connection.sendall(b"SSH-2.0-TestServer\r\n")
        time.sleep(0.2)
        connection.close()
    port = serve(banner)
    with machine("root") as v:
        v.cmd("sleep 1")
        v.check([
            ("fw", re.compile("^default policy: drop, ")), ("fw allow tcp 80 from 10.0.2.0/24; fw deny any from 1.2.3.4; fw allow udp 53; fw | grep -c hits", "3"),
            ("fw allow tcp http", re.compile("^usage")), ("fw save; cat /etc/fw.rules", "rules saved: 3, applied at every boot\npolicy drop\n"
             "allow tcp 80 from 10.0.2.0/24\ndeny any from 1.2.3.4/32\nallow udp 53"),
            ("echo allow tcp x >> /etc/fw.rules; fw load; fw | grep -c hits", "fw: /etc/fw.rules line 5 is not valid, nothing was changed\n3"),
            ("fw flush; fw policy accept; fw", re.compile("^default policy: accept")), ("fw policy drop; fw load 2> /dev/null; echo $?", "1"),
            (f"scan -b {HOST} {port},1,2", re.compile(rf"{port} +SSH-2.0-TestServer\n1 open, 2 closed, 0 filtered")),
            (f"scan {HOST} 5-3", re.compile("^usage")), ("scan localhost 1-300", re.compile("0 open, 300 closed")),
            ("sniff -c 2 icmp > /tmp/s 2>&1 & sleep 1; ping -c 1 10.0.2.2 > /dev/null; sleep 1; grep -c ICMP /tmp/s", re.compile("(?m)^2$")),
            ("net down; ping -c 1 10.0.2.2; net set 10.0.2.77/24 10.0.2.2 10.0.2.3; net | grep address", re.compile("address   10.0.2.77/24$")),
            ("ping -c 1 10.0.2.2 | tail -n 1; net dhcp; net | grep address", re.compile("1 received[\\s\\S]*address   10.0.2.15/24$")),
        ])
        v.send("exit\n")
        v.login("alice", "alicepassword")
        denied = re.compile("not permitted|denied|only root|root")
        v.check([("fw flush", denied), ("net down", denied), ("sniff -c 1", denied), ("audit", denied), ("httpd", denied)])


@contextlib.contextmanager
def wired():
    """root on a machine whose network cable ends in this process."""
    wire = W.Wire()
    with machine("root", wire=wire) as v:
        v.cmd("net set 10.0.2.15/24 10.0.2.2 10.0.2.3; echo hello wire > /srv/hello")
        yield v, wire


def page(wire, path=b"/hello"):
    c = W.Conn(wire, 80)
    if not c.connect():
        return None
    c.send_all(b"GET " + path + b" HTTP/1.1\r\nHost: x\r\n\r\n")
    reply = c.recv_all()
    c.close()
    return reply


def stranger():
    return "%d.%d.%d.%d" % (random.randrange(1, 223), random.randrange(256), random.randrange(256), random.randrange(1, 255))


def test_flood():
    """A SYN flood from forged addresses does not stop the web server."""
    random.seed(1)
    with wired() as (v, wire):
        assert not wire.alive(1), "ping is answered without a rule"
        v.cmd("fw allow icmp; fw allow tcp 80")
        assert wire.alive()
        v.cmd("httpd > /dev/null 2> /tmp/log &")
        time.sleep(0.3)
        assert page(wire).endswith(b"hello wire\n")
        for i in range(6000):
            wire.send(W.tcp(random.randrange(1024, 65535), 80, random.getrandbits(32), 0, W.SYN, src=stranger()))
            if i % 200 == 199:
                time.sleep(0.002)
        while wire.segment(0.05):
            pass
        start = time.time()
        assert page(wire).endswith(b"hello wire\n") and time.time() - start < 1
        for _ in range(3000):       # forged third packets of a handshake open nothing
            wire.send(W.tcp(random.randrange(1024, 65535), 80, random.getrandbits(32), random.getrandbits(32), W.ACK, src=stranger()))
        time.sleep(0.2)
        wire.drain()
        assert v.cmd("wc -l /tmp/log") == "2 /tmp/log\n", v.log[-900:]
        for port in range(20, 60):  # a port scan meets silence, and is noticed
            wire.send(W.tcp(40000, port, 1, 0, W.SYN))
        for port in range(20, 60):
            wire.send(W.tcp(40000, port, 1, 0, W.FIN))
            wire.send(W.tcp(40000, port, 1, 0, 0))
            wire.send(W.udp(4000, port + 1000, b"x"))
        assert wire.segment(0.3) is None, "the scan was answered"
        v.check([("audit | grep -c scan", re.compile("^[1-9]"))])


def lossy(loss, seed):
    """Transfers in both directions while packets get lost, doubled and swapped."""
    random.seed(seed)
    with wired() as (v, wire):
        v.cmd("fw allow tcp 5000; cat /bin/* > /tmp/big")
        data, want = random.randbytes(200000), everything()
        v.send("nc -l 5000 > /tmp/in; sha256 /tmp/in\n")
        time.sleep(0.2)
        c = W.Conn(wire, 5000, loss=loss)
        assert c.connect()
        c.send_all(data, shuffle=loss > 0)
        c.close()
        v.expect(r"([0-9a-f]{64})  /tmp/in")
        assert v.match.group(1) == hashlib.sha256(data).hexdigest()
        v.expect(PROMPT)
        wire.drain()
        v.send("nc -l 5000 < /tmp/big\n")
        time.sleep(0.2)
        c = W.Conn(wire, 5000, loss=loss)
        assert c.connect()
        assert c.recv_all(50) == want
        c.close()
        v.expect(PROMPT)


def test_loss_0():
    """A perfect line."""
    lossy(0, 1)


def test_loss_5():
    """5 % loss."""
    lossy(0.05, 2)


def test_loss_20():
    """20 % loss."""
    lossy(0.2, 3)


def test_paused_reader():
    """A peer that stops reading for a while gets the rest later."""
    with wired() as (v, wire):
        v.cmd("fw allow tcp 5000; cat /bin/* > /tmp/big")
        v.send("nc -l 5000 < /tmp/big\n")
        time.sleep(0.2)
        c = W.Conn(wire, 5000)
        assert c.connect()
        got, end, probes = bytearray(), time.time() + 9, 0
        while time.time() < end:
            seg = wire.segment(1, port=c.sport)
            if seg and seg.data:
                if seg.seq == c.ack and len(got) < 3000 and len(seg.data) > 1:
                    got += seg.data
                    c.ack = (c.ack + len(seg.data)) & W.MASK
                else:
                    probes += 1
                wire.send(W.tcp(c.sport, 5000, c.seq, c.ack, W.ACK, window=0))
        assert 0 < probes < 60, probes
        start = time.time()
        c.emit(W.ACK)
        got += c.recv_all(20)
        c.close()
        assert bytes(got) == everything() and time.time() - start < 3
        v.expect(PROMPT)


def test_broken_frames():
    """Hundreds of thousands of damaged frames: the machine lives and serves."""
    random.seed(4)
    rnd = random.randrange
    kinds = [
        lambda: W.tcp(rnd(65536), random.choice([80, 5000, 0, 1]), random.getrandbits(32), random.getrandbits(32), rnd(64),
                      random.randbytes(random.choice([0, 1, 100, 1400])), rnd(65536), options=random.randbytes(4 * rnd(0, 11))),
        lambda: W.udp(rnd(65536), random.choice([5000, 68, 68, 53, 0]), random.randbytes(random.choice([0, 1, 3, 500, 1472]))),
        lambda: W.echo(1, 1, random.randbytes(random.choice([0, 1, 8, 1472]))),
        lambda: W.ether(struct.pack("!HHBBH", 1, 0x800, 6, 4, random.choice([1, 2, 3])) + random.randbytes(20), 0x806),
        lambda: W.ipv4(rnd(256), random.randbytes(rnd(0, 1480)), src=stranger()),
        lambda: random.randbytes(rnd(14, 1514))]
    with wired() as (v, wire):
        v.cmd("fw allow icmp; fw allow tcp 80; fw allow udp 5000; fw allow tcp 5000; fw allow udp 68; httpd > /dev/null 2> /tmp/log &")
        end = time.time() + 8
        while time.time() < end:
            for _ in range(100):
                f = bytearray(random.choice(kinds)())
                for _ in range(random.choice([0, 0, 1, 1, 2, 8])):
                    f[rnd(12 if random.random() < 0.9 else 0, min(len(f), 64))] = random.choice([0, 1, 255, 127, 128, rnd(256)])
                if random.random() < 0.1:
                    f = f[:rnd(14, len(f) + 1)]
                if random.random() < 0.5 and len(f) > 34 and f[12:14] == b"\x08\x00":       # repair the checksum
                    f[24:26] = b"\0\0"
                    f[24:26] = struct.pack("!H", W.csum(bytes(f[14:34])))
                wire.sock.sendto(bytes(f[:1514]), wire.peer)
            assert wire.alive(), "no answer to ping"
        assert page(wire).endswith(b"hello wire\n")


def mutate(data):
    data = bytearray(data)
    for _ in range(random.randrange(4)):
        if data:
            data[random.randrange(len(data))] = random.choice([0, 1, 0x3f, 0x40, 0xc0, 0xff, random.randrange(256)])
    if random.random() < 0.3:
        data = data[:random.randrange(len(data) + 1)]
    if random.random() < 0.2:
        data += random.randbytes(random.randrange(300))
    return bytes(data)


def answer_until_prompt(v, wire, answer, seconds):
    end = time.time() + seconds
    while time.time() < end:
        frame = wire.recv(0.02)
        if frame and frame[23] == 17:
            answer(W.Segment(frame))
        v.pump(0)
        if PROMPT.search(v.log[v.pos:]):
            break
    return v.expect(PROMPT, 5)


def record(name, kind, data, ttl=60):
    return name + struct.pack("!HHIH", kind, 1, ttl, len(data)) + data


def test_dns():
    """Addresses, aliases, errors, forged and hostile answers."""
    random.seed(5)
    with wired() as (v, wire):
        def good(seg):
            if seg.dport != 53:
                return
            q, name, records, code = seg.data, b"", [], 0x80
            at = 12
            while q[at]:
                name += q[at + 1:at + 1 + q[at]] + b"."
                at += q[at] + 1
            if name == b"plain.test.":
                records = [record(b"\xc0\x0c", 1, bytes([1, 2, 3, 4]))]
            elif name == b"alias.test.":
                records = [record(b"\xc0\x0c", 5, b"\x04real\xc0\x12"), record(b"\x04real\xc0\x12", 1, bytes([5, 6, 7, 8]))]
            elif name != b"empty.test.":
                code = 0x83
            forged = bytes([q[0] ^ 1]) + q[1:2] + b"\x81\x80" + q[4:6] + b"\0\1\0\0\0\0" + q[12:] + record(b"\xc0\x0c", 1, bytes([6, 6, 6, 6]))
            wire.send(W.udp(53, seg.sport, forged, src=seg.dst))                                    # wrong number
            wire.send(W.udp(53, seg.sport, q[:2] + forged[2:], src="10.0.2.99"))                    # wrong server
            wire.send(W.udp(53, seg.sport, q[:2] + bytes([0x81, code]) + q[4:6] + struct.pack("!H", len(records)) + b"\0" * 4 + q[12:]
                            + b"".join(records), src=seg.dst))
        for name, want in (("plain.test", "plain.test  1.2.3.4"), ("alias.test", "alias.test  5.6.7.8"), ("empty.test", "empty.test: no "),
                           ("nosuch.test", "nosuch.test: no such name")):
            v.send(f"dns {name}\n")
            v.expect("\n")
            out = answer_until_prompt(v, wire, good, 5)
            assert out.startswith(want) and "6.6.6.6" not in out, out

        def hostile(seg):
            if seg.dport != 53:
                return
            q = seg.data
            body = b"".join(random.choice([b"\xc0\x0c", b"\x03abc\0", b"\0", b"\x3f" + b"a" * 10, b"\xc0"])
                            + struct.pack("!HHIH", random.choice([1, 1, 5, 28]), 1, 60, random.choice([4, 4, 0, 16, 65535]))
                            + random.randbytes(4) for _ in range(random.randrange(4)))
            wire.send(W.udp(53, seg.sport, (q[:2] + bytes([0x81, random.choice([0x80, 0x80, 0x83])]) + q[4:6]
                            + struct.pack("!H", random.choice([0, 1, 2, 5, 65535])) + b"\0" * 4 + q[12:] + mutate(body))[:1400], src=seg.dst))
        for _ in range(8):
            v.send("dns " + " ".join(f"n{random.randrange(10**6)}.b" for _ in range(40)) + " > /dev/null 2>&1\n")
            v.expect("\n")
            answer_until_prompt(v, wire, hostile, 15)
        v.check([("audit | grep -c exception", "0"), ("echo alive", "alive")])


def test_dhcp():
    """Configuration by a server, also when its answers are damaged."""
    random.seed(6)
    with wired() as (v, wire):
        def answer(seg, spoil=lambda options: options, address="10.0.2.15"):
            if seg.dport != 67:
                return
            q = seg.data
            options = bytes([53, 1, 2 if q[242] == 1 else 5, 1, 4, 255, 255, 255, 0, 3, 4, 10, 0, 2, 2, 6, 4, 10, 0, 2, 3, 54, 4, 10, 0, 2, 2,
                             51, 4, 0, 0, 14, 16, 255])
            head = bytes([2, 1, 6, 0]) + q[4:8] + b"\0" * 8 + socket.inet_aton(address) + b"\0" * 216 + bytes.fromhex("63825363")
            wire.send(W.udp(67, 68, (head + options[:3] + spoil(options[3:]))[:1400], src=HOST, dst="255.255.255.255"))
        for address in ("10.0.2.15", "10.0.2.123"):
            v.send("net dhcp; net | grep address\n")
            v.expect("\n")
            out = answer_until_prompt(v, wire, lambda seg: answer(seg, address=address), 10)
            assert f"address   {address}/24" in out, out
        v.send("while true; net dhcp > /dev/null 2>&1; end\n")
        v.expect("\n")
        end = time.time() + 6
        while time.time() < end:
            frame = wire.recv(0.02)
            if frame and frame[23] == 17:
                answer(W.Segment(frame), mutate)
            v.pump(0)
        v.send("\x03")
        v.expect(PROMPT)
        v.check([("audit | grep -c exception", "0"), ("echo alive", "alive")])
