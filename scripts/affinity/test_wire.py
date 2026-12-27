"""Exercise dig parsing on isolated DNS sockets, without any external resolver."""
from contextlib import ExitStack
import shutil
import socket
import socketserver
import struct
import threading
import unittest
from probe import query, verify


def answer(packet):
    end = packet.index(b"\0", 12) + 5
    kind = packet[end-4:end-2]
    data = socket.inet_pton(socket.AF_INET, "192.0.2.1") if kind == b"\0\1" else socket.inet_pton(socket.AF_INET6, "2001:db8::1")
    return (packet[:2] + struct.pack("!5H", 0x8180, 1, 1, 0, 0) + packet[12:end]
            + b"\xc0\x0c" + kind + struct.pack("!HIH", 1, 5, len(data)) + data)


class Datagram(socketserver.DatagramRequestHandler):
    def handle(self):
        self.wfile.write(answer(self.rfile.read()))


class Stream(socketserver.StreamRequestHandler):
    def handle(self):
        size, = struct.unpack("!H", self.rfile.read(2))
        data = answer(self.rfile.read(size))
        self.wfile.write(struct.pack("!H", len(data)) + data)


@unittest.skipUnless(shutil.which("dig"), "install dnsutils")
class WireTests(unittest.TestCase):
    def test_loopback(self):
        with ExitStack() as stack:
            rows = []
            for host in ("127.0.0.1", "127.0.0.2"):
                for tcp, server, handler in [(True, socketserver.TCPServer, Stream),
                                             (False, socketserver.UDPServer, Datagram)]:
                    service = stack.enter_context(server((host, 0), handler))
                    threading.Thread(target=service.serve_forever, args=(0.02,), daemon=True).start()
                    stack.callback(service.shutdown)
                    for family in ("A", "AAAA"):
                        rows.append(query(host, "test.invalid", family, tcp, service.server_address[1]))
            verify(rows, {"a": ["192.0.2.1", "2001:db8::1"]}, "a", False)
