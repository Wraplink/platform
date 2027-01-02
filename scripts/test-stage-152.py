"""Offline tests of the validation driver, never contacts an API."""
from copy import deepcopy
from importlib.util import module_from_spec, spec_from_file_location
import json
from pathlib import Path
import unittest
from contextlib import redirect_stdout
from io import StringIO

here = Path(__file__).parent
spec = spec_from_file_location("stage", here/"validate-node-lifecycle.py")
stage = module_from_spec(spec)
spec.loader.exec_module(stage)
cfg = json.loads((here/"stage-152.example.json").read_text())


class Fixture(stage.Lab):
    def __init__(self):
        self.pairs = cfg["pairs"]
        self.active = {k:a for k,(a,b) in self.pairs.items()}
        self.off = set()
        self.writes = []

    def status(self, kind, node, enabled=None):
        self.writes.append((node[0],enabled))
        if enabled:
            self.off.remove(node[0])
        else:
            self.off.add(node[0])
            self.active[kind] = next(n for n in self.pairs[kind] if n != node)

    def ready(self, kind, node, enabled):
        return (node[0] not in self.off) == enabled

    def serving(self, kind, node):
        return self.ready(kind,node,True) and (kind == "dns" or self.active[kind] == node)

    def blocked(self, kind, node):
        return not self.serving(kind,node)


class Tests(unittest.TestCase):
    def test_roundtrip(self):
        f = Fixture()
        with redirect_stdout(StringIO()):
            f.run()
        self.assertEqual(len(f.writes),28)
        self.assertFalse(f.off)
        self.assertEqual(f.active,{k:a for k,(a,b) in f.pairs.items()})

    def test_cleanup(self):
        f = Fixture()
        def fail(*args):
            raise RuntimeError("fixture failure")
        f.blocked = fail
        with self.assertRaises(RuntimeError):
            f.exercise("dns", *f.pairs["dns"])
        self.assertFalse(f.off)
        self.assertEqual(f.writes,[("dns-a",False),("dns-a",True)])

    def test_preflight(self):
        f = Fixture()
        f.off.add("socks5-b")
        with self.assertRaises(ValueError):
            f.run()
        self.assertFalse(f.writes)

    def test_scope(self):
        stage.validate(cfg)
        for ip in ("127.0.0.1","10.0.0.5","example.test","198.18.0.10"):
            bad = deepcopy(cfg)
            bad["api"] = ip
            with self.assertRaises(ValueError):
                stage.validate(bad)


if __name__ == "__main__":
    unittest.main()
