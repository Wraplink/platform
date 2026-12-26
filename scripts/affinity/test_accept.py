import os
from pathlib import Path
import socket
import subprocess
import threading
import unittest

SCRIPT = Path(__file__).with_name("accept.sh")


class AcceptanceTests(unittest.TestCase):
    def test_udp_payload(self):
        for family, host in [(socket.AF_INET, "127.0.0.1"), (socket.AF_INET6, "::1")]:
            with self.subTest(host=host), socket.socket(family, socket.SOCK_DGRAM) as server:
                try:
                    server.bind((host, 0))
                except OSError:
                    if family == socket.AF_INET6:
                        self.skipTest("IPv6 loopback unavailable")
                    raise
                server.settimeout(5)

                def echo():
                    data, client = server.recvfrom(128)
                    server.sendto(data, client)

                thread = threading.Thread(target=echo, daemon=True)
                thread.start()
                env = dict(os.environ, ECHO_IP=host, ECHO_PORT=str(server.getsockname()[1]),
                           ISP="lab", REGION="local")
                subprocess.run(["bash", SCRIPT, "udp"], env=env, timeout=8, check=True)
                thread.join(1)

    def test_no_implicit_live_target(self):
        for scenario in ("gaming", "developer", "proxy", "health", "bad"):
            result = subprocess.run(["bash", SCRIPT, scenario], capture_output=True,
                                    env={"PATH": os.environ["PATH"], "ISP": "lab", "REGION": "lab"})
            self.assertNotEqual(result.returncode, 0)
