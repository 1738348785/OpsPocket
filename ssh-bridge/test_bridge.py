"""Unit tests for OpsPocket ssh-bridge security and protocol helpers."""

import unittest
from unittest.mock import MagicMock

try:
    import bridge_server
    HAS_BRIDGE_DEPS = True
except ImportError:
    HAS_BRIDGE_DEPS = False


@unittest.skipUnless(HAS_BRIDGE_DEPS, "Requires aiohttp and paramiko installed")
class BridgeServerSecurityTest(unittest.TestCase):
    def test_check_token_header_only_and_rejects_empty(self) -> None:
        req_ok = MagicMock()
        req_ok.headers = {"X-Bridge-Token": bridge_server.BRIDGE_TOKEN}
        req_ok.query = {}
        req_ok.remote = "127.0.0.1"
        self.assertTrue(bridge_server.check_token(req_ok))

        req_query = MagicMock()
        req_query.headers = {}
        req_query.query = {"token": bridge_server.BRIDGE_TOKEN}
        req_query.remote = "127.0.0.1"
        self.assertFalse(bridge_server.check_token(req_query))

        req_empty = MagicMock()
        req_empty.headers = {"X-Bridge-Token": ""}
        req_empty.query = {}
        req_empty.remote = "127.0.0.1"
        self.assertFalse(bridge_server.check_token(req_empty))

    def test_validate_ssh_target_blocks_disallowed_port_and_metadata(self) -> None:
        with self.assertRaises(ValueError):
            bridge_server.validate_ssh_target("127.0.0.1", 3306)
        with self.assertRaises(ValueError):
            bridge_server.validate_ssh_target("169.254.169.254", 22)
        bridge_server.validate_ssh_target("127.0.0.1", 22)


if __name__ == "__main__":
    unittest.main()
