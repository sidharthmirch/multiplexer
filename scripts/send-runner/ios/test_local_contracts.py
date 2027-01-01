import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from local_contracts import APP, contracts, localize


class LocalTests(unittest.TestCase):
    def test_preserves_every_case(self):
        suite = contracts(18091, 18092)
        for path in APP.glob("*.test.contract"):
            source = suite[path.name]
            self.assertEqual(source.count('test "'), path.read_text().count('test "'))
            for host in ("matrix.org", '"example.org"', "multiplexer.invalid"):
                self.assertNotIn(host, source)
        self.assertIn('type "server" "http://127.0.0.1:18091"', suite["app.test.contract"])
        self.assertIn('type "server" "http://127.0.0.1:18092"', suite["app.test.contract"])

    def test_unreviewed_network_cases_are_rejected(self):
        with TemporaryDirectory() as d, patch("local_contracts.APP", Path(d)):
            (Path(d)/"app.test.contract").write_text((APP/"app.test.contract").read_text())
            for action in ('tap "sign-in"', 'type "server" "https://other.invalid"'):
                (Path(d)/"new.test.contract").write_text(action)
                with self.subTest(action=action), self.assertRaises(ValueError):
                    contracts(18810, 18811)

    def test_fail_closed(self):
        with self.assertRaises(ValueError):
            localize("changed auth suite", 18091, 18092)
        with self.assertRaises(ValueError):
            contracts(18091, 18091)
