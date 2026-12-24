"""The far end of the virtual machine's network cable.

Frames travel in UDP datagrams between QEMU and this process, so a test can
send what no ordinary program would: forged addresses, damaged headers, lost
and reordered segments."""
import random
import socket
import struct
import time

GUEST_MAC = bytes.fromhex("525400123456")
MAC = bytes.fromhex("0200000000aa")
GUEST = "10.0.2.15"
HOST = "10.0.2.2"
FIN, SYN, RST, PSH, ACK = 1, 2, 4, 8, 16
MASK = 0xffffffff


def csum(data):
    if len(data) & 1:
        data += b"\0"
    total = sum(struct.unpack(f"!{len(data) // 2}H", data))
    while total >> 16:
        total = (total & 0xffff) + (total >> 16)
    return ~total & 0xffff


def ether(payload, kind=0x0800, dst=GUEST_MAC, src=MAC):
    return dst + src + struct.pack("!H", kind) + payload


def ipv4(proto, payload, src=HOST, dst=GUEST, ident=1, ttl=64, frag=0):
    head = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(payload), ident, frag, ttl, proto, 0,
                       socket.inet_aton(src), socket.inet_aton(dst))
    return ether(head[:10] + struct.pack("!H", csum(head)) + head[12:] + payload)


def with_sum(proto, segment, at, src, dst):
    pseudo = socket.inet_aton(src) + socket.inet_aton(dst) + struct.pack("!BBH", 0, proto, len(segment))
    return segment[:at] + struct.pack("!H", csum(pseudo + segment)) + segment[at + 2:]


def tcp(sport, dport, seq, ack, flags, data=b"", window=65535, src=HOST, dst=GUEST, options=b""):
    seg = struct.pack("!HHIIBBHHH", sport, dport, seq & MASK, ack & MASK, (20 + len(options)) << 2,
                      flags, window, 0, 0) + options + data
    return ipv4(6, with_sum(6, seg, 16, src, dst), src, dst)


def udp(sport, dport, data, src=HOST, dst=GUEST):
    seg = struct.pack("!HHHH", sport, dport, 8 + len(data), 0) + data
    return ipv4(17, with_sum(17, seg, 6, src, dst), src, dst)


def echo(ident, seq, data=b"monolith", src=HOST):
    msg = struct.pack("!BBHHH", 8, 0, 0, ident, seq) + data
    return ipv4(1, msg[:2] + struct.pack("!H", csum(msg)) + msg[4:], src)


class Segment:
    """A received TCP segment or UDP datagram."""

    def __repr__(self):
        return f"{self.src}:{self.sport} > {self.dst}:{self.dport} proto {self.proto} " \
               f"flags {getattr(self, 'flags', 0):#x} {len(self.data)} bytes"

    def __init__(self, frame):
        self.frame = frame
        self.proto = frame[23]
        size = struct.unpack("!H", frame[16:18])[0]
        self.src = socket.inet_ntoa(frame[26:30])
        self.dst = socket.inet_ntoa(frame[30:34])
        body = frame[34:14 + size]
        self.sport, self.dport = struct.unpack("!HH", body[:4])
        if self.proto == 6:
            self.seq, self.ack, offset, self.flags, self.window = struct.unpack("!IIBBH", body[4:16])
            self.data = body[(offset >> 4) * 4:]
        else:
            self.data = body[8:]


class Wire:
    def __init__(self):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 1 << 22)
        self.sock.bind(("127.0.0.1", 0))
        probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        probe.bind(("127.0.0.1", 0))
        self.peer = probe.getsockname()
        probe.close()
        here = "127.0.0.1:%d" % self.sock.getsockname()[1]
        self.qemu = ["-netdev", "socket,id=n0,udp=%s,localaddr=127.0.0.1:%d" % (here, self.peer[1]),
                     "-device", "e1000,netdev=n0"]

    def send(self, frame):
        self.sock.sendto(frame.ljust(60, b"\0"), self.peer)

    def recv(self, timeout=1.0):
        """The next frame that is not ARP; ARP requests are answered here."""
        end = time.time() + timeout
        while True:
            left = end - time.time()
            if left < 0:
                return None
            self.sock.settimeout(max(left, 0.0001))
            try:
                frame = self.sock.recv(4096)
            except (TimeoutError, socket.timeout, BlockingIOError):
                return None
            if frame[12:14] == b"\x08\x06":
                if frame[20:22] == b"\0\x01" and frame[38:42] != socket.inet_aton(GUEST):
                    self.send(ether(frame[14:20] + b"\0\x02" + MAC + frame[38:42] + frame[22:32], 0x0806))
                continue
            if frame[12:14] == b"\x08\x00":
                return frame

    def segment(self, timeout=1.0, proto=6, port=None):
        end = time.time() + timeout
        while time.time() < end:
            frame = self.recv(end - time.time())
            if frame and frame[23] == proto:
                seg = Segment(frame)
                if port is None or seg.dport == port:
                    return seg
        return None

    def drain(self):
        while self.recv(0.02):
            pass

    def alive(self, timeout=5.0):
        """Does the guest still answer pings?"""
        ident = random.getrandbits(16)
        end = time.time() + timeout
        while time.time() < end:
            self.send(echo(ident, 1))
            until = time.time() + 0.5
            while time.time() < until:
                frame = self.recv(0.2)
                if frame and frame[23] == 1 and frame[34] == 0 and frame[38:40] == struct.pack("!H", ident):
                    return True
        return False


class Conn:
    """Just enough TCP for one connection, over a link that loses packets."""

    def __init__(self, wire, port, loss=0.0, sport=None, src=HOST):
        self.wire, self.port, self.loss, self.src = wire, port, loss, src
        self.sport = sport or random.randrange(20000, 60000)
        self.seq = random.getrandbits(32)
        self.ack = 0
        self.eof = False
        self.early = {}

    def emit(self, flags, data=b"", seq=None, sure=False):
        if sure or random.random() >= self.loss:
            self.wire.send(tcp(self.sport, self.port, self.seq if seq is None else seq, self.ack,
                               flags, data, src=self.src))

    def connect(self, tries=8):
        for _ in range(tries):
            self.emit(SYN)
            seg = self.wire.segment(0.5, port=self.sport)
            if seg and seg.flags & RST:
                return False
            if seg and seg.flags & SYN and seg.ack == (self.seq + 1) & MASK:
                self.seq = seg.ack
                self.ack = (seg.seq + 1) & MASK
                self.emit(ACK)
                return True
        return False

    def send_all(self, data, timeout=30, shuffle=False):
        """Send with a fixed window; resend whatever is not acknowledged."""
        base, end, done, window = self.seq, time.time() + timeout, 0, 8 * 1460
        while done < len(data):
            assert time.time() < end, f"stalled at {done} of {len(data)}"
            burst = list(range(done, min(done + window, len(data)), 1460))
            if shuffle:
                random.shuffle(burst)
                burst += random.sample(burst, len(burst) // 3)
            for at in burst:
                self.emit(ACK | PSH, data[at:at + 1460], (base + at) & MASK)
            while True:
                seg = self.wire.segment(0.02, port=self.sport)
                if not seg:
                    break
                assert not seg.flags & RST, "connection reset"
                done = max(done, (seg.ack - base) & MASK if (seg.ack - base) & MASK <= len(data) else 0)
                window = min(max(seg.window, 1), 8 * 1460)
                if done >= burst[-1] + 1460 or done == len(data):
                    break
        self.seq = (base + len(data)) & MASK

    def recv_all(self, timeout=30):
        """Read until the guest closes its side."""
        got, end = bytearray(), time.time() + timeout
        while not self.eof:
            seg = self.wire.segment(min(20, max(end - time.time(), 0)), port=self.sport)
            assert seg, f"silence after {len(got)} bytes"
            if random.random() < self.loss:
                continue
            assert not seg.flags & RST, "connection reset"
            self.early[seg.seq] = (seg.data, seg.flags)
            while self.ack in self.early:
                data, flags = self.early.pop(self.ack)
                got += data
                self.ack = (self.ack + len(data)) & MASK
                if flags & FIN:
                    self.ack = (self.ack + 1) & MASK
                    self.eof = True
                elif not data:
                    break
            if seg.data or seg.flags & (SYN | FIN):
                self.emit(ACK, sure=self.eof)
        return bytes(got)

    def close(self):
        self.emit(FIN | ACK, sure=True)
        self.seq = (self.seq + 1) & MASK
