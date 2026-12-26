import unittest
from unittest.mock import patch
from probe import query, verify


class ProbeTests(unittest.TestCase):
    def test_dual_stack(self):
        inventory = {"one": ["192.0.2.1", "2001:db8::1"], "two": ["2001:db8::2"]}
        rows = [dict(family="A", answers=[("192.0.2.1", 2)]),
                dict(family="AAAA", answers=[("2001:db8::1", 2)])]
        verify(rows, inventory, "one", False)
        for bad in [[("2001:db8::2", 2)], [("2001:db8::3", 1)], []]:
            rows[1]["answers"] = bad
            with self.assertRaises(ValueError):
                verify(rows, inventory, "one", False)
        verify(rows, inventory, "one", True)

    @patch("probe.subprocess.check_output")
    def test_dns_status(self, dig):
        dig.return_value = ";; status: NOERROR,\nexample.org. 3 IN A 192.0.2.1\n"
        self.assertEqual(query("::1", "example.org", "A", False)["answers"], [("192.0.2.1", 3)])
        for raw in [";; status: SERVFAIL,", ";; status: NOERROR,\n;; flags: qr tc;"]:
            dig.return_value = raw
            with self.assertRaises(ValueError):
                query("::1", "example.org", "AAAA", True)
