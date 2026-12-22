"""Tests for ~/.local/bin/ai-quota-collect (loaded by path; stdlib unittest only)."""

import hashlib
import importlib.machinery
import importlib.util
import json
import os
import sqlite3
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest import mock

COLLECTOR = Path.home() / ".local/bin/ai-quota-collect"
loader = importlib.machinery.SourceFileLoader("ai_quota_collect", str(COLLECTOR))
spec = importlib.util.spec_from_loader(loader.name, loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)

GO_PAYLOAD = {
    "usage": {
        "rolling": {"status": "ok", "percent": 12.5, "resetsAt": "2026-12-14T19:30:20.000Z"},
        "weekly": {"status": "ok", "percent": 40, "resetsAt": "2026-12-21T00:00:00.000Z"},
        "monthly": {"status": "limited", "percent": 100, "resetsAt": "2027-01-08T21:15:14.000Z"},
    }
}

GO_PR_SHAPE = {
    "plan": "Go Plus",
    "windows": [
        {"name": "5-hour limit", "status": "ok", "usagePercent": 70, "resetInSec": 8100},
        {"name": "Weekly limit", "status": "ok", "usagePercent": 61, "resetInSec": 200000},
        {"name": "Monthly limit", "status": "ok", "usagePercent": 37, "resetInSec": 1000000},
    ],
}


def iso_epoch(text):
    return datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp()


class GoPayloadTests(unittest.TestCase):
    def test_spike_shape_maps_to_labeled_windows(self):
        result = mod.parse_go_payload(GO_PAYLOAD, now=0.0)
        self.assertEqual(result["status"], "ok")
        by_id = {w["id"]: w for w in result["windows"]}
        self.assertEqual(sorted(by_id), ["5h", "monthly", "weekly"])
        self.assertEqual(by_id["5h"]["used_percent"], 12.5)
        self.assertEqual(by_id["5h"]["reset_at"], iso_epoch("2026-12-14T19:30:20.000Z"))
        self.assertEqual(by_id["5h"]["limit_window_seconds"], 18000)
        self.assertEqual(by_id["weekly"]["used_percent"], 40.0)
        self.assertEqual(by_id["monthly"]["used_percent"], 100.0)

    def test_pr_windows_shape_maps_by_name_and_reset_in_sec(self):
        result = mod.parse_go_payload(GO_PR_SHAPE, now=1000.0)
        self.assertEqual(result["plan"], "Go Plus")
        by_id = {w["id"]: w for w in result["windows"]}
        self.assertEqual(by_id["5h"]["used_percent"], 70.0)
        self.assertEqual(by_id["5h"]["reset_at"], 1000.0 + 8100)
        self.assertEqual(by_id["weekly"]["reset_at"], 1000.0 + 200000)

    def test_http_401_is_unavailable_not_zero(self):
        result = mod.fetch_go("fake-token", http_get=lambda url, tok: (401, {}))
        self.assertEqual(result["status"], "unavailable")
        self.assertEqual(result["error"], "http_401")
        self.assertEqual(result["windows"], [])

    def test_no_token_never_calls_http(self):
        def boom(url, tok):
            raise AssertionError("http must not be called without a token")

        result = mod.fetch_go(None, http_get=boom)
        self.assertEqual(result["status"], "unavailable")
        self.assertEqual(result["error"], "no-credential")


class CredentialSourceTests(unittest.TestCase):
    def make_db(self, rows):
        tmp = tempfile.TemporaryDirectory()
        db = Path(tmp.name) / "opencode.db"
        con = sqlite3.connect(db)
        con.execute(
            "CREATE TABLE credential (id TEXT, integration_id TEXT, label TEXT,"
            " value TEXT, connector_id TEXT, method_id TEXT, active INTEGER,"
            " time_created INTEGER, time_updated INTEGER)"
        )
        for integ, active, value in rows:
            con.execute(
                "INSERT INTO credential VALUES ('x', ?, 'lbl', ?, NULL, NULL, ?, 0, 0)",
                (integ, value, active),
            )
        con.commit()
        con.close()
        self.addCleanup(tmp.cleanup)
        return db

    def test_go_token_from_env_wins(self):
        db = self.make_db([("opencode-go", 1, json.dumps({"key": "db-key-000000", "type": "key"}))])
        token = mod.load_go_token(env={"OPENCODE_API_KEY": "env-key-111111"}, db_path=db)
        self.assertEqual(token, "env-key-111111")

    def test_go_token_from_active_sqlite_credential(self):
        db = self.make_db([
            ("opencode-go", 0, json.dumps({"key": "inactive-key-222", "type": "key"})),
            ("opencode-go", 1, json.dumps({"key": "active-key-333333", "type": "key"})),
        ])
        self.assertEqual(mod.load_go_token(env={}, db_path=db), "active-key-333333")

    def test_go_token_missing_everywhere_is_none(self):
        db = self.make_db([])
        self.assertIsNone(mod.load_go_token(env={}, db_path=db))


class CacheTests(unittest.TestCase):
    def test_merge_keeps_last_good_windows_as_stale_on_failure(self):
        old = {
            "fetched_at": 100.0,
            "providers": {
                "go": {
                    "status": "ok", "plan": "Go", "error": None, "fetched_at": 100.0,
                    "windows": [{"id": "weekly", "used_percent": 40.0,
                                 "reset_at": 2000.0, "limit_window_seconds": 604800}],
                }
            },
        }
        new = {
            "go": {"status": "unavailable", "plan": None, "windows": [],
                   "fetched_at": 500.0, "error": "http_403"}
        }
        merged = mod.merge_results(old, new, now=500.0)
        go = merged["providers"]["go"]
        self.assertEqual(go["status"], "stale")
        self.assertEqual(go["windows"][0]["used_percent"], 40.0)
        self.assertEqual(go["error"], "http_403")

    def test_merge_drops_expired_last_good(self):
        old = {
            "fetched_at": 100.0,
            "providers": {
                "go": {
                    "status": "ok", "plan": "Go", "error": None, "fetched_at": 100.0,
                    "windows": [{"id": "weekly", "used_percent": 40.0,
                                 "reset_at": 400.0, "limit_window_seconds": 604800}],
                }
            },
        }
        new = {
            "go": {"status": "unavailable", "plan": None, "windows": [],
                   "fetched_at": 500.0, "error": "http_403"}
        }
        merged = mod.merge_results(old, new, now=500.0)
        self.assertEqual(merged["providers"]["go"]["status"], "unavailable")
        self.assertEqual(merged["providers"]["go"]["windows"], [])

    def test_cache_write_never_contains_token(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp) / "ai-quota.json"
            result = mod.fetch_go("SECRETTOKENVALUE123", http_get=lambda url, tok: (200, GO_PAYLOAD))
            mod.write_cache(cache, {"go": result}, now=123.0)
            text = cache.read_text()
            self.assertNotIn("SECRETTOKENVALUE123", text)
            data = json.loads(text)
            self.assertEqual(data["providers"]["go"]["status"], "ok")


def _fake_jwt(claims):
    import base64

    def enc(obj):
        raw = json.dumps(obj).encode()
        return base64.urlsafe_b64encode(raw).decode().rstrip("=")

    return f"{enc({'alg': 'none'})}.{enc(claims)}.sig"


WHAM_PAYLOAD = {
    "plan_type": "plus",
    "rate_limit": {
        "allowed": True,
        "limit_reached": False,
        "primary_window": {
            "used_percent": 12,
            "limit_window_seconds": 18000,
            "reset_after_seconds": 3600,
        },
        "secondary_window": {
            "used_percent": "28",
            "limit_window_seconds": 604800,
            "reset_at": 1790500000,
        },
    },
}

WHAM_OLD_SHAPE = {
    "plan_type": "plus",
    "five_hour": {"percent_left": 75, "reset_at": 1790000000},
    "weekly": {"percent_left": 90, "reset_at": 1790500000},
}

MUSE_PAYLOAD = {
    "allowance": {
        "tier": "PRODUCT_TIER_2",
        "window": {"usedPercent": 33, "resetsAtMs": 1790000000000, "windowDurationMins": 300},
        "weekly": {"usedPercent": 12, "resetsAtMs": 1790500000000},
    }
}


class GptPayloadTests(unittest.TestCase):
    def test_current_shape_labels_by_duration_and_string_percent(self):
        result = mod.parse_wham_payload(WHAM_PAYLOAD, now=1000.0)
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["plan"], "plus")
        by_id = {w["id"]: w for w in result["windows"]}
        self.assertEqual(by_id["5h"]["used_percent"], 12.0)
        self.assertEqual(by_id["5h"]["reset_at"], 1000.0 + 3600)
        self.assertEqual(by_id["weekly"]["used_percent"], 28.0)
        self.assertEqual(by_id["weekly"]["reset_at"], 1790500000.0)

    def test_old_percent_left_shape_inverts(self):
        result = mod.parse_wham_payload(WHAM_OLD_SHAPE, now=0.0)
        by_id = {w["id"]: w for w in result["windows"]}
        self.assertEqual(by_id["5h"]["used_percent"], 25.0)
        self.assertEqual(by_id["weekly"]["used_percent"], 10.0)

    def test_fetch_401_is_unavailable(self):
        cred = {"access_token": "tok-111111", "account_id": "acct-1", "expires_ms": None}
        result = mod.fetch_gpt(cred, http_get=lambda url, tok, headers=None: (401, {}), now=1000.0)
        self.assertEqual(result["status"], "unavailable")
        self.assertEqual(result["error"], "http_401")

    def test_fetch_sends_account_and_originator_headers(self):
        seen = {}

        def fake(url, tok, headers=None):
            seen["url"] = url
            seen["headers"] = headers or {}
            return 200, WHAM_PAYLOAD

        cred = {"access_token": "tok-222222", "account_id": "acct-9", "expires_ms": None}
        result = mod.fetch_gpt(cred, http_get=fake, now=1000.0)
        self.assertEqual(result["status"], "ok")
        self.assertEqual(seen["headers"].get("ChatGPT-Account-Id"), "acct-9")
        self.assertIn("codex_cli_rs", seen["headers"].get("Originator", ""))

    def test_expired_credential_never_calls_http(self):
        def boom(url, tok, headers=None):
            raise AssertionError("http must not be called with expired credential")

        cred = {"access_token": "tok-333333", "account_id": None, "expires_ms": 999_000}
        result = mod.fetch_gpt(cred, http_get=boom, now=1000.0)
        self.assertEqual(result["error"], "expired")

    def test_no_credential(self):
        result = mod.fetch_gpt(None, http_get=lambda *a, **k: (200, WHAM_PAYLOAD), now=0.0)
        self.assertEqual(result["error"], "no-credential")


class GptCredentialTests(unittest.TestCase):
    def make_db(self, rows):
        tmp = tempfile.TemporaryDirectory()
        db = Path(tmp.name) / "opencode.db"
        con = sqlite3.connect(db)
        con.execute(
            "CREATE TABLE credential (id TEXT, integration_id TEXT, label TEXT,"
            " value TEXT, connector_id TEXT, method_id TEXT, active INTEGER,"
            " time_created INTEGER, time_updated INTEGER)"
        )
        for integ, active, value in rows:
            con.execute(
                "INSERT INTO credential VALUES ('x', ?, 'lbl', ?, NULL, NULL, ?, 0, 0)",
                (integ, value, active),
            )
        con.commit()
        con.close()
        self.addCleanup(tmp.cleanup)
        return db

    def test_env_auth_content_wins(self):
        db = self.make_db([])
        env = {
            "OPENCODE_AUTH_CONTENT": json.dumps(
                {"openai": {"access": "env-tok-444444", "accountId": "acct-env", "expires": 9999999999999}}
            )
        }
        cred = mod.load_gpt_credential(env=env, db_path=db)
        self.assertEqual(cred["access_token"], "env-tok-444444")
        self.assertEqual(cred["account_id"], "acct-env")
        self.assertEqual(cred["expires_ms"], 9999999999999)

    def test_sqlite_active_oauth_credential(self):
        value = json.dumps({
            "access": "db-tok-555555", "expires": 9999999999999, "type": "oauth",
            "metadata": {"accountID": "acct-db"},
        })
        db = self.make_db([("openai", 1, value)])
        cred = mod.load_gpt_credential(env={}, db_path=db)
        self.assertEqual(cred["access_token"], "db-tok-555555")
        self.assertEqual(cred["account_id"], "acct-db")

    def test_jwt_claims_supply_account_and_expiry(self):
        token = _fake_jwt({
            "exp": 1893456000,
            "https://api.openai.com/auth": {"chatgpt_account_id": "acct-jwt"},
        })
        value = json.dumps({"access": token, "type": "oauth", "metadata": {}})
        db = self.make_db([("openai", 1, value)])
        cred = mod.load_gpt_credential(env={}, db_path=db)
        self.assertEqual(cred["account_id"], "acct-jwt")
        self.assertEqual(cred["expires_ms"], 1893456000 * 1000)

    def test_codex_auth_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            codex_path = Path(tmp) / "auth.json"
            codex_path.write_text(json.dumps({
                "tokens": {"access_token": "codex-tok-666666", "account_id": "acct-codex"}
            }))
            cred = mod.load_gpt_credential(env={}, db_path=Path(tmp) / "none.db", codex_path=codex_path)
            self.assertEqual(cred["access_token"], "codex-tok-666666")
            self.assertEqual(cred["account_id"], "acct-codex")


class MuseTests(unittest.TestCase):
    def test_no_cli_is_web_only_without_spawning(self):
        def boom():
            raise AssertionError("muse must not be spawned when absent")

        result = mod.fetch_muse(
            which=lambda name: None,
            sessions_dir=Path("/nonexistent-muse-sessions"),
            runner=boom,
        )
        self.assertEqual(result["status"], "unavailable")
        self.assertEqual(result["error"], "web-only-no-cli")

    def test_payload_parses_session_and_weekly(self):
        result = mod.parse_muse_payload(MUSE_PAYLOAD, now=0.0)
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["plan"], "PRODUCT_TIER_2")
        by_id = {w["id"]: w for w in result["windows"]}
        self.assertEqual(by_id["5h"]["used_percent"], 33.0)
        self.assertEqual(by_id["5h"]["reset_at"], 1790000000.0)
        self.assertEqual(by_id["weekly"]["used_percent"], 12.0)

    def test_fetch_with_cli_present(self):
        with tempfile.TemporaryDirectory() as tmp:
            sessions = Path(tmp) / "sessions"
            sessions.mkdir()
            result = mod.fetch_muse(
                which=lambda name: "/usr/bin/muse",
                sessions_dir=sessions,
                runner=lambda: (0, json.dumps(MUSE_PAYLOAD)),
            )
            self.assertEqual(result["status"], "ok")
            self.assertEqual(result["windows"][0]["id"], "5h")

    def test_fetch_cli_failure_is_unavailable(self):
        with tempfile.TemporaryDirectory() as tmp:
            sessions = Path(tmp) / "sessions"
            sessions.mkdir()
            result = mod.fetch_muse(
                which=lambda name: "/usr/bin/muse",
                sessions_dir=sessions,
                runner=lambda: (1, "nope"),
            )
            self.assertEqual(result["status"], "unavailable")
            self.assertEqual(result["error"], "cli-failed")


class MergeRobustnessTests(unittest.TestCase):
    def test_merge_tolerates_non_numeric_reset_at(self):
        old = {
            "fetched_at": 100.0,
            "providers": {
                "go": {
                    "status": "ok", "plan": "Go", "error": None, "fetched_at": 100.0,
                    "windows": [{"id": "weekly", "used_percent": 40.0,
                                 "reset_at": "bogus", "limit_window_seconds": 604800}],
                }
            },
        }
        new = {
            "go": {"status": "unavailable", "plan": None, "windows": [],
                   "fetched_at": 500.0, "error": "http_403"}
        }
        merged = mod.merge_results(old, new, now=500.0)  # must not raise
        self.assertEqual(merged["providers"]["go"]["status"], "unavailable")
        self.assertEqual(merged["providers"]["go"]["windows"], [])


class GptCandidateTests(unittest.TestCase):
    def make_db(self, rows):
        tmp = tempfile.TemporaryDirectory()
        db = Path(tmp.name) / "opencode.db"
        con = sqlite3.connect(db)
        con.execute(
            "CREATE TABLE credential (id TEXT, integration_id TEXT, label TEXT,"
            " value TEXT, connector_id TEXT, method_id TEXT, active INTEGER,"
            " time_created INTEGER, time_updated INTEGER)"
        )
        for integ, active, value in rows:
            con.execute(
                "INSERT INTO credential VALUES ('x', ?, 'lbl', ?, NULL, NULL, ?, 0, 0)",
                (integ, value, active),
            )
        con.commit()
        con.close()
        self.addCleanup(tmp.cleanup)
        return db

    def test_expired_env_credential_falls_through_to_db(self):
        value = json.dumps({
            "access": "db-tok-777777", "expires": 9999999999999, "type": "oauth",
            "metadata": {"accountID": "acct-db"},
        })
        db = self.make_db([("openai", 1, value)])
        env = {
            "OPENCODE_AUTH_CONTENT": json.dumps(
                {"openai": {"access": "env-tok-888888", "accountId": "acct-env", "expires": 1000}}
            )
        }
        cred = mod.load_gpt_credential(env=env, db_path=db)
        self.assertEqual(cred["access_token"], "db-tok-777777")


class MuseEnvTests(unittest.TestCase):
    def test_muse_env_scrubs_credential_variables(self):
        import os
        from unittest import mock

        with mock.patch.dict(os.environ, {
            "OPENCODE_API_KEY": "leak-me-not",
            "OPENCODE_AUTH_CONTENT": "{}",
            "CHATGPT_ACCESS_TOKEN": "leak-me-not-either",
            "MUSE2API_ADMIN_KEY": "leak-muse2api-key",
            "HOME": "/home/test",
        }):
            env = mod._muse_env()
        self.assertNotIn("OPENCODE_API_KEY", env)
        self.assertNotIn("OPENCODE_AUTH_CONTENT", env)
        self.assertNotIn("CHATGPT_ACCESS_TOKEN", env)
        self.assertNotIn("MUSE2API_ADMIN_KEY", env)
        self.assertEqual(env.get("HOME"), "/home/test")
        self.assertEqual(env.get("MUSE_NO_AUTO_UPDATE"), "1")


class Muse2ApiTests(unittest.TestCase):
    def accounts_payload(self, checked_at, pct=14.0):
        reset = (datetime.now(timezone.utc).timestamp() + 3 * 86400)
        reset_text = datetime.fromtimestamp(reset, timezone.utc).strftime("%b %d")
        return {
            "data": [
                {
                    "id": "acc-1",
                    "status": "invalid",
                    "meta": {"quota": {
                        "checked_at": checked_at,
                        "fetched_at": checked_at,
                        "plan": "Free plan",
                        "weekly_used_pct": pct,
                        "resets_at": reset_text,
                        "extra_left": "6B tokens left",
                        "found": True,
                        "source": "browser",
                    }},
                },
                {"id": "acc-2", "status": "active", "meta": {}},
            ]
        }

    def test_parse_accounts_picks_found_snapshot(self):
        import time as _time

        now = _time.time()
        result = mod.parse_muse2api_accounts(
            self.accounts_payload(now - 600)["data"], now=now
        )
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["plan"], "Free plan")
        self.assertEqual(result["windows"][0]["id"], "weekly")
        self.assertEqual(result["windows"][0]["used_percent"], 14.0)
        self.assertIsNotNone(result["windows"][0]["reset_at"])

    def test_aged_snapshot_is_stale_not_fresh(self):
        import time as _time

        now = _time.time()
        result = mod.parse_muse2api_accounts(
            self.accounts_payload(now - 90000)["data"], now=now
        )
        self.assertEqual(result["status"], "stale")

    def test_no_snapshot_is_unavailable(self):
        result = mod.parse_muse2api_accounts([{"id": "a", "meta": {}}], now=0.0)
        self.assertEqual(result["status"], "unavailable")
        self.assertEqual(result["error"], "no-quota-snapshot")

    def test_admin_key_from_env_file_with_fallback(self):
        with tempfile.TemporaryDirectory() as tmp:
            env_file = Path(tmp) / ".env"
            env_file.write_text("OTHER=1\nMUSE2API_API_KEY=xxxxxxxxxxxxxb\n")
            self.assertEqual(mod.load_muse2api_admin_key(env_file), "xxxxxxxxxxxxxb")
            env_file.write_text('MUSE2API_ADMIN_KEY="admin-key-654321"\nMUSE2API_API_KEY=xxxxxxxxxxxxxb\n')
            self.assertEqual(mod.load_muse2api_admin_key(env_file), "admin-key-654321")
            self.assertIsNone(mod.load_muse2api_admin_key(Path(tmp) / "missing.env"))

    def test_fetch_muse2api_http_401(self):
        result = mod.fetch_muse_muse2api(
            http_get=lambda url, tok, headers=None: (401, {}),
            admin_key="xxxxxxxxxxxa",
            base_url="http://127.0.0.1:18610",
        )
        self.assertEqual(result["status"], "unavailable")
        self.assertEqual(result["error"], "http_401")

    def test_stale_snapshot_triggers_instance_quota_refresh(self):
        import time as _time

        now = _time.time()
        aged = self.accounts_payload(now - 90000, pct=14.0)
        fresh_quota = {
            "checked_at": now - 60,
            "fetched_at": now - 60,
            "plan": "Free plan",
            "weekly_used_pct": 22.0,
            "resets_at": "Dec 20",
            "found": True,
        }
        quota_url = "http://127.0.0.1:18610/admin/accounts/acc-2/quota"
        quota_calls = []

        def fake(url, tok, headers=None):
            if url.endswith("/admin/accounts"):
                return 200, aged
            if "/quota" in url:
                quota_calls.append(url)
                if url == quota_url:
                    return 200, {"account_id": "acc-2", "quota": fresh_quota}
                return 404, {}
            return 404, {}

        result = mod.fetch_muse_muse2api(
            http_get=fake,
            admin_key="xxxxxxxxxxxa",
            base_url="http://127.0.0.1:18610",
            now=now,
        )
        self.assertEqual(quota_calls, [quota_url])
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["windows"][0]["used_percent"], 22.0)

    def test_fetch_muse_prefers_muse2api(self):
        import time as _time

        payload = self.accounts_payload(_time.time() - 60)
        payload["data"][0]["status"] = "active"

        def fake(url, tok, headers=None):
            if url.endswith("/admin/accounts"):
                return 200, payload
            return 404, {}

        result = mod.fetch_muse(
            which=lambda name: None,
            sessions_dir=Path("/nonexistent-muse-sessions"),
            runner=lambda: (1, ""),
            muse2api_admin_key="xxxxxxxxxxxa",
            muse2api_http_get=fake,
        )
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["windows"][0]["used_percent"], 14.0)

    def quota_account(self, account_id, status, checked_at, pct=14.0, enabled=None):
        reset = datetime.now(timezone.utc).timestamp() + 3 * 86400
        account = {
            "id": account_id,
            "status": status,
            "meta": {"quota": {
                "checked_at": checked_at,
                "fetched_at": checked_at,
                "plan": "Free plan",
                "weekly_used_pct": pct,
                "resets_at": reset,
                "found": True,
            }},
        }
        if enabled is not None:
            account["enabled"] = enabled
        return account

    def test_mixed_fallback_requests_only_active_account(self):
        import time as _time

        now = _time.time()
        accounts = [
            self.quota_account("acc-invalid", "invalid", now - 90000),
            {"id": "acc-active", "status": "active", "meta": {}},
        ]
        fresh_quota = {
            "checked_at": now - 60,
            "fetched_at": now - 60,
            "plan": "Free plan",
            "weekly_used_pct": 22.0,
            "resets_at": "Dec 20",
            "found": True,
        }
        quota_calls = []

        def fake(url, tok, headers=None):
            if url.endswith("/admin/accounts"):
                return 200, {"data": accounts}
            quota_calls.append(url)
            if url.endswith("/admin/accounts/acc-active/quota"):
                return 200, {"account_id": "acc-active", "quota": fresh_quota}
            return 404, {}

        result = mod.fetch_muse_muse2api(
            http_get=fake,
            admin_key="xxxxxxxxxxxa",
            base_url="http://127.0.0.1:18610",
            now=now,
        )
        self.assertEqual(
            quota_calls,
            ["http://127.0.0.1:18610/admin/accounts/acc-active/quota"],
        )
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["windows"][0]["used_percent"], 22.0)

    def test_eligible_without_snapshot_never_returns_ineligible_fresh(self):
        import time as _time

        now = _time.time()
        accounts = [
            self.quota_account("acc-invalid", "invalid", now - 600),
            {"id": "acc-active", "status": "active", "meta": {}},
        ]
        fresh_quota = {
            "checked_at": now - 60,
            "fetched_at": now - 60,
            "plan": "Free plan",
            "weekly_used_pct": 22.0,
            "resets_at": "Dec 20",
            "found": True,
        }
        active_url = "http://127.0.0.1:18610/admin/accounts/acc-active/quota"

        for label, live_ok in (("live-fails", False), ("live-succeeds", True)):
            with self.subTest(label):
                quota_calls = []

                def fake(url, tok, headers=None):
                    if url.endswith("/admin/accounts"):
                        return 200, {"data": accounts}
                    quota_calls.append(url)
                    if live_ok and url == active_url:
                        return 200, {"account_id": "acc-active", "quota": fresh_quota}
                    return 401, {}

                result = mod.fetch_muse_muse2api(
                    http_get=fake,
                    admin_key="xxxxxxxxxxxa",
                    base_url="http://127.0.0.1:18610",
                    now=now,
                )
                self.assertEqual(quota_calls, [active_url])
                if live_ok:
                    self.assertEqual(result["status"], "ok")
                    self.assertEqual(result["windows"][0]["used_percent"], 22.0)
                else:
                    self.assertEqual(result["status"], "stale")
                    self.assertEqual(result["error"], "no-eligible-snapshot")
                    self.assertEqual(result["windows"][0]["used_percent"], 14.0)

    def test_disabled_rows_never_requested_and_stale_fallback_kept(self):
        import time as _time

        now = _time.time()
        accounts = [
            self.quota_account(
                "acc-off", "active", now - 90000, pct=14.0, enabled=False
            ),
            self.quota_account(
                "acc-off-status", "disabled", now - 90000, pct=18.0, enabled=True
            ),
            {"id": "acc-active", "status": "active", "meta": {}},
        ]
        quota_calls = []

        def fake(url, tok, headers=None):
            if url.endswith("/admin/accounts"):
                return 200, {"data": accounts}
            quota_calls.append(url)
            return 401, {}

        result = mod.fetch_muse_muse2api(
            http_get=fake,
            admin_key="xxxxxxxxxxxa",
            base_url="http://127.0.0.1:18610",
            now=now,
        )
        self.assertEqual(
            quota_calls,
            ["http://127.0.0.1:18610/admin/accounts/acc-active/quota"],
        )
        self.assertEqual(result["status"], "stale")
        self.assertEqual(result["windows"][0]["id"], "weekly")

    def test_all_disabled_and_all_invalid_snapshots_are_stale_without_calls(self):
        import time as _time

        now = _time.time()
        all_disabled = [
            self.quota_account(
                "acc-off", "active", now - 600, pct=14.0, enabled=False
            ),
        ]
        all_invalid = [
            self.quota_account("acc-invalid-1", "invalid", now - 600, pct=14.0),
            self.quota_account("acc-invalid-2", "invalid", now - 90000, pct=20.0),
        ]
        for label, accounts in (
            ("all-disabled", all_disabled),
            ("all-invalid", all_invalid),
        ):
            with self.subTest(label):
                quota_calls = []

                def fake(url, tok, headers=None):
                    if url.endswith("/admin/accounts"):
                        return 200, {"data": accounts}
                    quota_calls.append(url)
                    return 404, {}

                result = mod.fetch_muse_muse2api(
                    http_get=fake,
                    admin_key="xxxxxxxxxxxa",
                    base_url="http://127.0.0.1:18610",
                    now=now,
                )
                self.assertEqual(quota_calls, [])
                self.assertEqual(result["status"], "stale")


class Muse2ApiFixTests(unittest.TestCase):
    def test_reset_day_rolls_to_next_year(self):
        checked = datetime(2026, 12, 30, tzinfo=timezone.utc).timestamp()
        result = mod._parse_reset_day("Jan 5", now=checked, checked_at=checked)
        expected = datetime(2027, 1, 5, tzinfo=timezone.utc).timestamp()
        self.assertEqual(result, expected)

    def test_bridge_error_preserved_when_cli_absent(self):
        result = mod.fetch_muse(
            which=lambda name: None,
            sessions_dir=Path("/nonexistent-muse-sessions"),
            runner=lambda: (1, ""),
            muse2api_admin_key="xxxxxxxxxxxa",
            muse2api_http_get=lambda url, tok, headers=None: (401, {}),
        )
        self.assertEqual(result["status"], "unavailable")
        self.assertEqual(result["error"], "http_401")

    def test_admin_key_from_env_before_file(self):
        key = mod.load_muse2api_admin_key(
            Path("/nonexistent-muse2api.env"),
            env={"MUSE2API_ADMIN_KEY": "env-key-999999"},
        )
        self.assertEqual(key, "env-key-999999")


class GptAccountsTests(unittest.TestCase):
    def make_db(self, rows):
        tmp = tempfile.TemporaryDirectory()
        db = Path(tmp.name) / "opencode.db"
        con = sqlite3.connect(db)
        con.execute(
            "CREATE TABLE credential (id TEXT, integration_id TEXT, label TEXT,"
            " value TEXT, connector_id TEXT, method_id TEXT, active INTEGER,"
            " time_created INTEGER, time_updated INTEGER)"
        )
        for integ, label, active, value in rows:
            con.execute(
                "INSERT INTO credential VALUES ('x', ?, ?, ?, NULL, NULL, ?, 0, 0)",
                (integ, label, value, active),
            )
        con.commit()
        con.close()
        self.addCleanup(tmp.cleanup)
        return db

    def wham(self, weekly_used):
        return {
            "plan_type": "plus",
            "rate_limit": {
                "primary_window": {"used_percent": 10, "limit_window_seconds": 18000, "reset_at": 1790000000},
                "secondary_window": {"used_percent": weekly_used, "limit_window_seconds": 604800, "reset_at": 1790500000},
            },
        }

    def test_loader_returns_every_sqlite_account_active_first(self):
        db = self.make_db([
            ("openai", "oldacct", 0, json.dumps({"access": "tok-old-111111", "expires": 1000, "metadata": {"accountID": "a-old"}})),
            ("openai", "mainacct", 1, json.dumps({"access": "tok-main-222222", "expires": 9999999999999, "metadata": {"accountID": "a-main"}})),
        ])
        with mock.patch.object(mod, "AUTH_JSON_CANDIDATES", ()):
            creds = mod.load_gpt_credentials(
                env={}, db_path=db, codex_path=db.parent / "no-codex.json"
            )
        self.assertEqual([c["access_token"] for c in creds], ["tok-main-222222", "tok-old-111111"])
        self.assertEqual([c.get("label") for c in creds], ["mainacct", "oldacct"])

    def test_loader_dedupes_same_token_across_sources(self):
        db = self.make_db([
            ("openai", "mainacct", 1, json.dumps({"access": "tok-same-333333", "expires": 9999999999999, "metadata": {"accountID": "a-main"}})),
        ])
        env = {"OPENCODE_AUTH_CONTENT": json.dumps({"openai": {"access": "tok-same-333333", "accountId": "a-main", "expires": 9999999999999}})}
        with mock.patch.object(mod, "AUTH_JSON_CANDIDATES", ()):
            creds = mod.load_gpt_credentials(
                env=env, db_path=db, codex_path=db.parent / "no-codex.json"
            )
        self.assertEqual(len(creds), 1)
        self.assertEqual(creds[0]["source"], "opencode")
        self.assertEqual(creds[0]["label"], "mainacct")

    def test_fetch_accounts_primary_is_tightest_and_all_listed(self):
        creds = [
            {"access_token": "tok-a-111111111", "account_id": "a1", "expires_ms": None, "label": "acct-a"},
            {"access_token": "tok-b-222222222", "account_id": "a2", "expires_ms": None, "label": "acct-b"},
        ]
        payloads = {"tok-a-111111111": (200, self.wham(30)), "tok-b-222222222": (200, self.wham(80))}
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: payloads[tok], now=1000.0
        )
        self.assertEqual(result["status"], "ok")
        self.assertEqual([a["label"] for a in result["accounts"]], ["acct-a", "acct-b"])
        weekly = [w for w in result["windows"] if w["id"] == "weekly"][0]
        self.assertEqual(weekly["used_percent"], 80.0)

    def test_fetch_accounts_mixed_ok_and_401(self):
        creds = [
            {"access_token": "tok-bad-33333333", "account_id": "a1", "expires_ms": None, "label": "acct-a"},
            {"access_token": "tok-good-4444444", "account_id": "a2", "expires_ms": None, "label": "acct-b"},
        ]

        def fake(url, tok, headers=None):
            return (401, {}) if tok.startswith("tok-bad") else (200, self.wham(25))

        result = mod.fetch_gpt_accounts(creds, http_get=fake, now=1000.0)
        self.assertEqual(result["status"], "ok")
        by_label = {a["label"]: a for a in result["accounts"]}
        self.assertEqual(by_label["acct-a"]["status"], "unavailable")
        self.assertEqual(by_label["acct-a"]["error"], "http_401")
        self.assertEqual(by_label["acct-b"]["status"], "ok")

    def test_fetch_accounts_all_fail_preserves_errors(self):
        creds = [{"access_token": "tok-x-555555555", "account_id": None, "expires_ms": None, "label": "acct-x"}]
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (401, {}), now=1000.0
        )
        self.assertEqual(result["status"], "unavailable")
        self.assertEqual(result["accounts"][0]["error"], "http_401")


class GptActiveAccountTests(unittest.TestCase):
    """The openai credential marked active in OpenCode must surface as an
    `active` flag on that account's cache rows (and nowhere else)."""

    def make_db(self, rows):
        tmp = tempfile.TemporaryDirectory()
        db = Path(tmp.name) / "opencode.db"
        con = sqlite3.connect(db)
        con.execute(
            "CREATE TABLE credential (id TEXT, integration_id TEXT, label TEXT,"
            " value TEXT, connector_id TEXT, method_id TEXT, active INTEGER,"
            " time_created INTEGER, time_updated INTEGER)"
        )
        for row_id, label, active, value in rows:
            con.execute(
                "INSERT INTO credential VALUES (?, 'openai', ?, ?, NULL, NULL, ?, 0, 0)",
                (row_id, label, value, active),
            )
        con.commit()
        con.close()
        self.addCleanup(tmp.cleanup)
        return db

    def wham(self, weekly_used=30):
        return {
            "plan_type": "plus",
            "rate_limit": {
                "primary_window": {"used_percent": 10, "limit_window_seconds": 18000, "reset_at": 1790000000},
                "secondary_window": {"used_percent": weekly_used, "limit_window_seconds": 604800, "reset_at": 1790500000},
            },
        }

    def ok_fake(self, url, tok, headers=None):
        return 200, self.wham()

    def load(self, db, env=None):
        with mock.patch.object(mod, "AUTH_JSON_CANDIDATES", ()):
            return mod.load_gpt_credentials(
                env=env or {}, db_path=db, codex_path=db.parent / "no-codex.json"
            )

    def test_loader_marks_only_active_sqlite_credential(self):
        db = self.make_db([
            ("c-old", "oldacct", 0, json.dumps({"access": "tok-old-111111", "expires": 9999999999999, "metadata": {"accountID": "a-old"}})),
            ("c-main", "mainacct", 1, json.dumps({"access": "tok-main-222222", "expires": 9999999999999, "metadata": {"accountID": "a-main"}})),
        ])
        by_token = {c["access_token"]: c for c in self.load(db)}
        self.assertIs(by_token["tok-main-222222"]["active_in_opencode"], True)
        self.assertIs(by_token["tok-old-111111"]["active_in_opencode"], False)

    def test_loader_same_token_active_wins_over_env_copy(self):
        db = self.make_db([
            ("c-main", "mainacct", 1, json.dumps({"access": "tok-same-333333", "expires": 9999999999999, "metadata": {"accountID": "a-main"}})),
        ])
        env = {"OPENCODE_AUTH_CONTENT": json.dumps({"openai": {"access": "tok-same-333333", "accountId": "a-main", "expires": 9999999999999}})}
        creds = self.load(db, env=env)
        self.assertEqual(len(creds), 1)
        self.assertIs(creds[0]["active_in_opencode"], True)

    def test_loader_survives_credential_table_without_active_column(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        db = Path(tmp.name) / "opencode.db"
        con = sqlite3.connect(db)
        con.execute(
            "CREATE TABLE credential (id TEXT, integration_id TEXT, label TEXT, value TEXT)"
        )
        con.execute(
            "INSERT INTO credential VALUES ('c1', 'openai', 'mainacct', ?)",
            (json.dumps({"access": "tok-main-222222", "expires": 9999999999999, "metadata": {"accountID": "a-main"}}),),
        )
        con.commit()
        con.close()
        with mock.patch.object(mod, "AUTH_JSON_CANDIDATES", ()):
            creds, ok = mod.load_gpt_credentials_with_status(
                env={}, db_path=db, codex_path=db.parent / "no-codex.json"
            )
        self.assertTrue(ok)
        self.assertEqual(len(creds), 1)
        self.assertIs(creds[0]["active_in_opencode"], False)

    def two_creds(self, alpha_active):
        return [
            {"access_token": "tok-alpha-111111", "account_id": "acct-alpha",
             "expires_ms": None, "label": "OpenAI (Shared)", "source": "opencode",
             "active_in_opencode": alpha_active},
            {"access_token": "tok-beta-222222", "account_id": "acct-beta",
             "expires_ms": None, "label": "OpenAI (Shared 2)", "source": "opencode",
             "active_in_opencode": not alpha_active},
        ]

    def test_fetch_marks_active_on_accounts_and_discovered(self):
        result = mod.fetch_gpt_accounts(
            self.two_creds(alpha_active=True), http_get=self.ok_fake, now=1000.0
        )
        by_label = {a["label"]: a for a in result["accounts"]}
        self.assertIs(by_label["OpenAI (Shared)"]["active"], True)
        self.assertIs(by_label["OpenAI (Shared 2)"]["active"], False)
        discovered = {d["label"]: d for d in result["discovered"]}
        self.assertIs(discovered["OpenAI (Shared)"]["active"], True)
        self.assertIs(discovered["OpenAI (Shared 2)"]["active"], False)
        self.assertEqual(
            sum(1 for a in result["accounts"] if a.get("active") is True), 1
        )

    def test_fetch_defaults_active_false_without_flags(self):
        creds = [
            {"access_token": "tok-a-111111111", "account_id": "a1", "expires_ms": None, "label": "acct-a"},
        ]
        result = mod.fetch_gpt_accounts(creds, http_get=self.ok_fake, now=1000.0)
        self.assertIs(result["accounts"][0]["active"], False)
        self.assertIs(result["discovered"][0]["active"], False)

    def test_fetch_multi_connection_same_account_group_active(self):
        creds = [
            {"access_token": "tok-one-111111111", "account_id": "acct-x", "user_id": "user-x",
             "expires_ms": None, "label": "OpenAI (Shared)", "source": "opencode",
             "active_in_opencode": False},
            {"access_token": "tok-two-222222222", "account_id": "acct-x", "user_id": "user-x",
             "expires_ms": None, "label": "OpenAI (Shared)", "source": "opencode",
             "active_in_opencode": True},
        ]
        result = mod.fetch_gpt_accounts(creds, http_get=self.ok_fake, now=1000.0)
        self.assertEqual(len(result["accounts"]), 1)
        self.assertIs(result["accounts"][0]["active"], True)
        self.assertEqual(len(result["discovered"]), 1)
        self.assertIs(result["discovered"][0]["active"], True)

    def test_active_untracked_account_discovered_not_fetched(self):
        creds = self.two_creds(alpha_active=True)
        beta_key = mod._gpt_identity_key(creds[1], 1)
        calls = []

        def fake(url, tok, headers=None):
            calls.append(tok)
            return 200, self.wham()

        result = mod.fetch_gpt_accounts(
            creds, http_get=fake, now=1000.0, tracking={beta_key}
        )
        self.assertEqual(calls, ["tok-beta-222222"])
        self.assertEqual([a["label"] for a in result["accounts"]], ["OpenAI (Shared 2)"])
        self.assertIs(result["accounts"][0]["active"], False)
        discovered = {d["label"]: d for d in result["discovered"]}
        self.assertIs(discovered["OpenAI (Shared)"]["active"], True)
        self.assertIs(discovered["OpenAI (Shared 2)"]["active"], False)

    def test_merge_fresh_inactive_replaces_stale_active_marker(self):
        creds = self.two_creds(alpha_active=False)
        alpha_key = mod._gpt_identity_key(creds[0], 0)
        beta_key = mod._gpt_identity_key(creds[1], 1)
        new_gpt = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (401, {}), now=2000.0,
            tracking={alpha_key, beta_key},
        )
        old = {
            "fetched_at": 100.0,
            "providers": {"gpt": {
                "status": "ok", "plan": "plus",
                "windows": [{"id": "weekly", "used_percent": 10.0,
                             "reset_at": 9999.0, "limit_window_seconds": 604800}],
                "fetched_at": 100.0, "error": None,
                "accounts": [
                    {"key": alpha_key, "label": "OpenAI (Shared)", "status": "ok",
                     "plan": "plus", "error": None, "fetched_at": 100.0, "active": True,
                     "windows": [{"id": "weekly", "used_percent": 44.0,
                                  "reset_at": 9999.0, "limit_window_seconds": 604800}]},
                ],
                "discovered": [
                    {"key": alpha_key, "label": "OpenAI (Shared)",
                     "source": "opencode", "active": True},
                ],
                "discovery_ok": True,
            }},
        }
        merged = mod.merge_results(old, {"gpt": new_gpt}, now=2000.0)
        gpt = merged["providers"]["gpt"]
        by_key = {a["key"]: a for a in gpt["accounts"]}
        self.assertIs(by_key[alpha_key]["active"], False)
        discovered = {d["key"]: d for d in gpt["discovered"]}
        self.assertIs(discovered[alpha_key]["active"], False)


class GptAccountDedupeTests(unittest.TestCase):
    def wham(self, weekly_used):
        return {
            "plan_type": "plus",
            "rate_limit": {
                "primary_window": {"used_percent": 10, "limit_window_seconds": 18000, "reset_at": 1790000000},
                "secondary_window": {"used_percent": weekly_used, "limit_window_seconds": 604800, "reset_at": 1790500000},
            },
        }

    def test_same_bracket_label_does_not_collapse_distinct_identities(self):
        creds = [
            {"access_token": "tok-expired-111111", "account_id": None, "expires_ms": 1000, "label": "OpenAI (user)"},
            {"access_token": "tok-ok-3333333333", "account_id": "acct-uuid-1", "expires_ms": None, "label": "OpenAI (user) 2"},
        ]

        def fake(url, tok, headers=None):
            return 200, self.wham(30)

        result = mod.fetch_gpt_accounts(creds, http_get=fake, now=1000.0)
        self.assertEqual(len(result["accounts"]), 2)
        self.assertEqual(
            [a["label"] for a in result["accounts"]],
            ["OpenAI (user)", "OpenAI (user) 2"],
        )
        self.assertEqual(
            [a["status"] for a in result["accounts"]], ["unavailable", "ok"]
        )
        self.assertNotEqual(
            result["accounts"][0]["key"], result["accounts"][1]["key"]
        )

    def test_same_account_credentials_collapse_to_working_one(self):
        creds = [
            {"access_token": "tok-expired-111111", "account_id": "acct-x", "expires_ms": 1000, "label": "OpenAI (user)"},
            {"access_token": "tok-rejected-22222", "account_id": "acct-x", "expires_ms": None, "label": "OpenAI (user)"},
            {"access_token": "tok-ok-3333333333", "account_id": "acct-x", "expires_ms": None, "label": "OpenAI (user) 2"},
        ]

        def fake(url, tok, headers=None):
            if tok.startswith("tok-rejected"):
                return 401, {}
            return 200, self.wham(30)

        result = mod.fetch_gpt_accounts(creds, http_get=fake, now=1000.0)
        self.assertEqual(result["status"], "ok")
        self.assertEqual(len(result["accounts"]), 1)
        only = result["accounts"][0]
        self.assertEqual(only["status"], "ok")
        self.assertEqual(only["label"], "OpenAI (user)")


class GptIdentityTests(unittest.TestCase):
    def make_db(self, rows):
        tmp = tempfile.TemporaryDirectory()
        db = Path(tmp.name) / "opencode.db"
        con = sqlite3.connect(db)
        con.execute(
            "CREATE TABLE credential (id TEXT, integration_id TEXT, label TEXT,"
            " value TEXT, connector_id TEXT, method_id TEXT, active INTEGER,"
            " time_created INTEGER, time_updated INTEGER)"
        )
        for cid, label, value in rows:
            con.execute(
                "INSERT INTO credential VALUES (?, 'openai', ?, ?, NULL, NULL, 1, 0, 0)",
                (cid, label, value),
            )
        con.commit()
        con.close()
        self.addCleanup(tmp.cleanup)
        return db

    def wham(self, weekly_used):
        return {
            "plan_type": "plus",
            "rate_limit": {
                "primary_window": {"used_percent": 10, "limit_window_seconds": 18000, "reset_at": 1790000000},
                "secondary_window": {"used_percent": weekly_used, "limit_window_seconds": 604800, "reset_at": 1790500000},
            },
        }

    def test_confirmed_duplicate_keeps_first_label_with_numeric_suffix(self):
        creds = [
            {"access_token": "tok-first-111111", "account_id": "acct-shared", "user_id": "user-shared",
             "connection_id": "conn-1", "expires_ms": None, "label": "OpenAI (Shared 2)"},
            {"access_token": "tok-second-222222", "account_id": "acct-shared", "user_id": "user-shared",
             "connection_id": "conn-2", "expires_ms": None, "label": "OpenAI (Shared)"},
        ]
        calls = []

        def fake(url, tok, headers=None):
            calls.append(tok)
            return 200, self.wham(30)

        result = mod.fetch_gpt_accounts(creds, http_get=fake, now=1000.0)
        self.assertEqual(len(result["accounts"]), 1)
        self.assertEqual(result["accounts"][0]["label"], "OpenAI (Shared 2)")
        self.assertEqual(calls, ["tok-first-111111"])

    def test_shared_and_shared_2_distinct_identities_remain_two_accounts(self):
        creds = [
            {"access_token": "tok-a-11111111", "account_id": "acct-a", "user_id": "user-a",
             "connection_id": "conn-a", "expires_ms": None, "label": "OpenAI (Shared)"},
            {"access_token": "tok-b-22222222", "account_id": "acct-b", "user_id": "user-b",
             "connection_id": "conn-b", "expires_ms": None, "label": "OpenAI (Shared 2)"},
        ]
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)), now=1000.0
        )
        self.assertEqual(
            [a["label"] for a in result["accounts"]],
            ["OpenAI (Shared)", "OpenAI (Shared 2)"],
        )
        self.assertNotEqual(
            result["accounts"][0]["key"], result["accounts"][1]["key"]
        )

    def test_same_workspace_different_users_remain_two_accounts(self):
        creds = [
            {"access_token": "tok-u1-111111", "account_id": "acct-ws", "user_id": "user-1",
             "connection_id": "conn-1", "expires_ms": None, "label": "OpenAI (Shared)"},
            {"access_token": "tok-u2-222222", "account_id": "acct-ws", "user_id": "user-2",
             "connection_id": "conn-2", "expires_ms": None, "label": "OpenAI (Shared)"},
        ]
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)), now=1000.0
        )
        self.assertEqual(len(result["accounts"]), 2)
        self.assertEqual(
            [a["label"] for a in result["accounts"]],
            ["OpenAI (Shared)", "OpenAI (Shared)"],
        )
        self.assertNotEqual(
            result["accounts"][0]["key"], result["accounts"][1]["key"]
        )

    def test_same_display_name_different_users_without_accounts_remain_separate(self):
        creds = [
            {"access_token": "tok-u1-111111", "account_id": None, "user_id": "user-1",
             "expires_ms": None, "label": "OpenAI (Shared)"},
            {"access_token": "tok-u2-222222", "account_id": None, "user_id": "user-2",
             "expires_ms": None, "label": "OpenAI (Shared)"},
        ]
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)), now=1000.0
        )
        self.assertEqual(len(result["accounts"]), 2)
        self.assertNotEqual(
            result["accounts"][0]["key"], result["accounts"][1]["key"]
        )

    def test_ambiguous_identity_not_merged_by_name_or_matching_quota(self):
        creds = [
            {"access_token": "tok-amb-111111", "account_id": None, "expires_ms": None,
             "label": "OpenAI (Shared)"},
            {"access_token": "tok-amb-222222", "account_id": None, "expires_ms": None,
             "label": "OpenAI (Shared)"},
        ]
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)), now=1000.0
        )
        self.assertEqual(len(result["accounts"]), 2)
        self.assertNotEqual(
            result["accounts"][0]["key"], result["accounts"][1]["key"]
        )

    def test_conflicting_connection_ids_do_not_merge(self):
        creds = [
            {"access_token": "tok-c1-111111", "account_id": "acct-a",
             "connection_id": "conn-shared", "expires_ms": None, "label": "OpenAI (Shared)"},
            {"access_token": "tok-c2-222222", "account_id": "acct-b",
             "connection_id": "conn-shared", "expires_ms": None, "label": "OpenAI (Shared)"},
        ]
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)), now=1000.0
        )
        self.assertEqual(len(result["accounts"]), 2)
        self.assertNotEqual(
            result["accounts"][0]["key"], result["accounts"][1]["key"]
        )

    def test_same_workspace_without_users_distinct_connections_stay_separate(self):
        creds = [
            {"access_token": "tok-c1-111111", "account_id": "acct-ws",
             "connection_id": "conn-1", "expires_ms": None, "label": "OpenAI (Shared)"},
            {"access_token": "tok-c2-222222", "account_id": "acct-ws",
             "connection_id": "conn-2", "expires_ms": None, "label": "OpenAI (Shared)"},
        ]
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)), now=1000.0
        )
        self.assertEqual(len(result["accounts"]), 2)
        keys = [a["key"] for a in result["accounts"]]
        self.assertNotEqual(keys[0], keys[1])
        for secret in ("acct-ws", "conn-1", "conn-2"):
            self.assertNotIn(secret, keys[0])
            self.assertNotIn(secret, keys[1])

    def test_account_only_real_source_uses_opaque_key(self):
        creds = [{
            "access_token": "tok-source-111111", "account_id": "acct-real-123",
            "expires_ms": None, "label": "OpenAI (Shared)", "source": "opencode",
        }]
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)), now=1000.0
        )
        key = result["accounts"][0]["key"]
        self.assertTrue(key.startswith("id:"))
        self.assertNotIn("acct-real-123", key)

    def test_account_only_sourced_credentials_without_users_stay_separate(self):
        creds = [
            {"access_token": "tok-src-u1-111111", "account_id": "acct-ws",
             "expires_ms": None, "label": "OpenAI (Shared)", "source": "opencode"},
            {"access_token": "tok-src-u2-222222", "account_id": "acct-ws",
             "expires_ms": None, "label": "OpenAI (Shared)", "source": "opencode"},
        ]
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)), now=1000.0
        )
        self.assertEqual(len(result["accounts"]), 2)
        keys = [a["key"] for a in result["accounts"]]
        self.assertNotEqual(keys[0], keys[1])
        for secret in (
            "acct-ws", "tok-src-u1-111111", "tok-src-u2-222222",
        ):
            self.assertNotIn(secret, keys[0])
            self.assertNotIn(secret, keys[1])

    def test_conflicting_entry_and_token_account_metadata_stay_separate(self):
        conflict_token = _fake_jwt({
            "https://api.openai.com/auth": {
                "chatgpt_account_id": "acct-token",
                "chatgpt_user_id": "user-1",
            }
        })
        clean_token = _fake_jwt({
            "https://api.openai.com/auth": {
                "chatgpt_account_id": "acct-entry",
                "chatgpt_user_id": "user-1",
            }
        })
        db = self.make_db([
            ("conn-conflict", "Shared", json.dumps({
                "access": conflict_token, "expires": 9999999999999, "type": "oauth",
                "metadata": {"accountID": "acct-entry"},
            })),
            ("conn-clean", "Shared", json.dumps({
                "access": clean_token, "expires": 9999999999999, "type": "oauth",
                "metadata": {"accountID": "acct-entry"},
            })),
        ])
        with mock.patch.object(mod, "AUTH_JSON_CANDIDATES", ()):
            creds = mod.load_gpt_credentials(
                env={}, db_path=db, codex_path=db.parent / "no-codex.json"
            )
        self.assertEqual(len(creds), 2)
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)), now=1000.0
        )
        self.assertEqual(len(result["accounts"]), 2)
        self.assertNotEqual(
            result["accounts"][0]["key"], result["accounts"][1]["key"]
        )

    def test_missing_account_uses_stable_connection_id_across_token_rotation(self):
        keys = []
        for token, label in (
            ("tok-rotate-111111", "OpenAI (Shared)"),
            ("tok-rotate-222222", "OpenAI (Renamed)"),
        ):
            creds = [{
                "access_token": token, "account_id": None,
                "connection_id": "conn-stable-123", "expires_ms": None, "label": label,
            }]
            result = mod.fetch_gpt_accounts(
                creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)),
                now=1000.0,
            )
            self.assertEqual(len(result["accounts"]), 1)
            key = result["accounts"][0]["key"]
            self.assertNotIn("conn-stable-123", key)
            keys.append(key)
        self.assertEqual(keys[0], keys[1])

    def test_renamed_account_keeps_identity_and_pill_preference(self):
        def fetch(label, token, prefs=None):
            creds = [{
                "access_token": token, "account_id": "acct-rename",
                "user_id": "user-rename", "connection_id": "conn-rename",
                "expires_ms": None, "label": label,
            }]
            return mod.fetch_gpt_accounts(
                creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)),
                now=1000.0, prefs=prefs,
            )

        first = fetch("OpenAI (Shared 2)", "tok-rename-111111")
        key = first["accounts"][0]["key"]
        second = fetch("OpenAI (Personal)", "tok-rename-222222", prefs={key: False})
        self.assertEqual(second["accounts"][0]["key"], key)
        self.assertEqual(second["accounts"][0]["label"], "OpenAI (Personal)")
        self.assertFalse(second["accounts"][0]["pill"])

    def test_expired_duplicate_retains_working_reading_and_first_label(self):
        creds = [
            {"access_token": "tok-expired-111111", "account_id": "acct-ws",
             "user_id": "user-1", "connection_id": "conn-expired",
             "expires_ms": 1000, "label": "OpenAI (Shared 2)"},
            {"access_token": "tok-working-222222", "account_id": "acct-ws",
             "user_id": "user-1", "connection_id": "conn-working",
             "expires_ms": None, "label": "OpenAI (Shared)"},
        ]

        def fake(url, tok, headers=None):
            if tok.startswith("tok-working"):
                return 200, self.wham(42)
            return 401, {}

        result = mod.fetch_gpt_accounts(creds, http_get=fake, now=1000.0)
        self.assertEqual(len(result["accounts"]), 1)
        only = result["accounts"][0]
        self.assertEqual(only["status"], "ok")
        self.assertEqual(only["label"], "OpenAI (Shared 2)")
        weekly = [w for w in only["windows"] if w["id"] == "weekly"][0]
        self.assertEqual(weekly["used_percent"], 42.0)

    def test_loader_preserves_source_and_identity_metadata(self):
        token = _fake_jwt({
            "https://api.openai.com/auth": {
                "chatgpt_account_id": "acct-meta",
                "chatgpt_user_id": "user-1",
            }
        })
        db = self.make_db([
            ("conn-row-1", "Shared", json.dumps({
                "access": token, "expires": 9999999999999, "type": "oauth",
                "metadata": {"accountID": "acct-meta"},
            })),
        ])
        with mock.patch.object(mod, "AUTH_JSON_CANDIDATES", ()):
            creds = mod.load_gpt_credentials(
                env={}, db_path=db, codex_path=db.parent / "no-codex.json"
            )
        self.assertEqual(len(creds), 1)
        cred = creds[0]
        self.assertEqual(cred["connection_id"], "conn-row-1")
        self.assertEqual(cred["source"], "opencode")
        self.assertEqual(cred["user_id"], "user-1")
        self.assertEqual(cred["account_id"], "acct-meta")

    def test_loader_uses_membership_claim_when_user_id_absent(self):
        token = _fake_jwt({
            "https://api.openai.com/auth": {
                "chatgpt_account_id": "acct-m",
                "chatgpt_account_user_id": "user-membership-1",
            }
        })
        db = self.make_db([
            ("conn-row-2", "Shared", json.dumps({
                "access": token, "expires": 9999999999999, "type": "oauth",
                "metadata": {"accountID": "acct-m"},
            })),
        ])
        with mock.patch.object(mod, "AUTH_JSON_CANDIDATES", ()):
            creds = mod.load_gpt_credentials(
                env={}, db_path=db, codex_path=db.parent / "no-codex.json"
            )
        self.assertEqual(len(creds), 1)
        self.assertEqual(creds[0]["user_id"], "user-membership-1")

    def test_same_user_without_account_or_connection_stays_separate(self):
        creds = [
            {"access_token": "tok-user-1-111111", "account_id": None,
             "user_id": "user-shared", "expires_ms": None,
             "label": "OpenAI (Shared)", "source": "env"},
            {"access_token": "tok-user-2-222222", "account_id": None,
             "user_id": "user-shared", "expires_ms": None,
             "label": "OpenAI (Shared)", "source": "env"},
        ]
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)), now=1000.0
        )
        self.assertEqual(len(result["accounts"]), 2)
        keys = [a["key"] for a in result["accounts"]]
        self.assertNotEqual(keys[0], keys[1])

    def test_cache_does_not_leak_tokens_or_raw_identity(self):
        creds = [{
            "access_token": "SECRETTOKENVALUE123456",
            "account_id": "acct-secret-123",
            "user_id": "user-secret-456",
            "connection_id": "conn-secret-789",
            "expires_ms": None,
            "label": "Shared",
        }]
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)),
            now=1000.0,
        )
        key = result["accounts"][0]["key"]
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp) / "ai-quota.json"
            mod.write_cache(cache, {"gpt": result}, now=1000.0)
            text = cache.read_text()
        for secret in (
            "SECRETTOKENVALUE123456", "acct-secret-123",
            "user-secret-456", "conn-secret-789",
        ):
            self.assertNotIn(secret, text)
            self.assertNotIn(secret, key)


class GptPillPrefsTests(unittest.TestCase):
    def wham(self, weekly_used):
        return {
            "plan_type": "plus",
            "rate_limit": {
                "primary_window": {"used_percent": 10, "limit_window_seconds": 18000, "reset_at": 1790000000},
                "secondary_window": {"used_percent": weekly_used, "limit_window_seconds": 604800, "reset_at": 1790500000},
            },
        }

    def creds(self):
        return [
            {"access_token": "tok-a-111111111", "account_id": "a1", "expires_ms": None, "label": "acct-a"},
            {"access_token": "tok-b-222222222", "account_id": "a2", "expires_ms": None, "label": "acct-b"},
        ]

    def fake(self, url, tok, headers=None):
        return 200, self.wham(30 if tok.startswith("tok-a") else 80)

    def test_disabled_account_excluded_from_primary(self):
        result = mod.fetch_gpt_accounts(
            self.creds(), http_get=self.fake, now=1000.0, prefs={"acct:a2": False}
        )
        self.assertEqual(result["status"], "ok")
        weekly = [w for w in result["windows"] if w["id"] == "weekly"][0]
        self.assertEqual(weekly["used_percent"], 30.0)
        by_key = {a["key"]: a for a in result["accounts"]}
        self.assertTrue(by_key["acct:a1"]["pill"])
        self.assertFalse(by_key["acct:a2"]["pill"])

    def test_all_disabled_hides_primary_windows_but_keeps_accounts(self):
        result = mod.fetch_gpt_accounts(
            self.creds(), http_get=self.fake, now=1000.0,
            prefs={"acct:a1": False, "acct:a2": False},
        )
        self.assertEqual(result["windows"], [])
        self.assertEqual(len(result["accounts"]), 2)

    def test_load_prefs_missing_file_is_empty(self):
        self.assertEqual(mod._load_gpt_prefs(Path("/nonexistent-dir-ai-quota/prefs.json")), {})


class TrackingContractTests(unittest.TestCase):
    def wham(self, weekly_used):
        return {
            "plan_type": "plus",
            "rate_limit": {
                "primary_window": {"used_percent": 10, "limit_window_seconds": 18000, "reset_at": 1790000000},
                "secondary_window": {"used_percent": weekly_used, "limit_window_seconds": 604800, "reset_at": 1790500000},
            },
        }

    def creds(self):
        return [
            {"access_token": "tok-alpha-111111", "account_id": "acct-alpha",
             "expires_ms": None, "label": "OpenAI (Shared)", "source": "opencode"},
            {"access_token": "tok-beta-222222", "account_id": "acct-beta",
             "expires_ms": None, "label": "OpenAI (Shared 2)", "source": "opencode"},
        ]

    def keys(self, creds):
        return {
            c["account_id"]: mod._gpt_identity_key(c, i)
            for i, c in enumerate(creds)
        }

    def make_credential_db(self, path, rows):
        con = sqlite3.connect(path)
        con.execute(
            "CREATE TABLE credential (id TEXT, integration_id TEXT, label TEXT,"
            " value TEXT, connector_id TEXT, method_id TEXT, active INTEGER,"
            " time_created INTEGER, time_updated INTEGER)"
        )
        for row_id, label, active, value in rows:
            con.execute(
                "INSERT INTO credential VALUES (?, 'openai', ?, ?, NULL, NULL, ?, 0, 0)",
                (row_id, label, value, active),
            )
        con.commit()
        con.close()

    def test_discovery_lists_all_but_fetches_only_tracked(self):
        creds = self.creds()
        keys = self.keys(creds)
        calls = []

        def fake(url, tok, headers=None):
            calls.append(tok)
            return 200, self.wham(30)

        result = mod.fetch_gpt_accounts(
            creds, http_get=fake, now=1000.0, tracking={keys["acct-alpha"]}
        )
        self.assertEqual(calls, ["tok-alpha-111111"])
        self.assertEqual([a["key"] for a in result["accounts"]], [keys["acct-alpha"]])
        self.assertTrue(result["discovery_ok"])
        self.assertEqual(
            sorted(d["key"] for d in result["discovered"]),
            sorted(keys.values()),
        )
        by_label = {d["label"]: d for d in result["discovered"]}
        self.assertEqual(by_label["OpenAI (Shared)"]["source"], "opencode")
        self.assertEqual(by_label["OpenAI (Shared 2)"]["source"], "opencode")
        for entry in result["discovered"]:
            self.assertEqual(set(entry), {"key", "label", "source", "active"})
        text = json.dumps(result["discovered"])
        for secret in (
            "tok-alpha-111111", "tok-beta-222222", "acct-alpha", "acct-beta",
        ):
            self.assertNotIn(secret, text)

    def test_discovery_prefers_opencode_label_and_source_on_overlap(self):
        creds = [
            {"access_token": "tok-env-3333333", "account_id": "acct-x",
             "user_id": "user-x", "expires_ms": None, "label": "env-label", "source": "env"},
            {"access_token": "tok-oc-44444444", "account_id": "acct-x",
             "user_id": "user-x", "expires_ms": None, "label": "OpenAI (Shared 2)", "source": "opencode"},
        ]
        result = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (200, self.wham(30)), now=1000.0
        )
        self.assertEqual(len(result["discovered"]), 1)
        self.assertEqual(result["discovered"][0]["label"], "OpenAI (Shared 2)")
        self.assertEqual(result["discovered"][0]["source"], "opencode")
        self.assertEqual(result["accounts"][0]["label"], "OpenAI (Shared 2)")

    def test_explicit_empty_tracking_suppresses_http_and_keeps_discovery(self):
        def boom(*args, **kwargs):
            raise AssertionError("http must not run for empty tracked set")

        result = mod.fetch_gpt_accounts(
            self.creds(), http_get=boom, now=1000.0, tracking=set(), discovery_ok=False
        )
        self.assertEqual(result["accounts"], [])
        self.assertEqual(result["windows"], [])
        self.assertEqual(result["status"], "unavailable")
        self.assertFalse(result["discovery_ok"])
        self.assertEqual(len(result["discovered"]), 2)

    def test_removed_account_never_requested_or_restored(self):
        creds = self.creds()
        keys = self.keys(creds)
        calls = []

        def fake(url, tok, headers=None):
            calls.append(tok)
            return 200, self.wham(30)

        result = mod.fetch_gpt_accounts(
            [creds[1]], http_get=fake, now=1000.0,
            tracking={keys["acct-alpha"], keys["acct-beta"]},
        )
        self.assertEqual(calls, ["tok-beta-222222"])
        self.assertEqual([a["key"] for a in result["accounts"]], [keys["acct-beta"]])
        self.assertEqual([d["key"] for d in result["discovered"]], [keys["acct-beta"]])

    def test_stale_reuses_only_matching_tracked_key(self):
        creds = self.creds()
        keys = self.keys(creds)
        new_gpt = mod.fetch_gpt_accounts(
            creds, http_get=lambda url, tok, headers=None: (401, {}), now=2000.0,
            tracking={keys["acct-alpha"]},
        )
        old = {
            "fetched_at": 100.0,
            "providers": {
                "gpt": {
                    "status": "ok",
                    "plan": "old-plan",
                    "windows": [{"id": "weekly", "used_percent": 88.0,
                                 "reset_at": 9999.0, "limit_window_seconds": 604800}],
                    "fetched_at": 100.0,
                    "error": None,
                    "accounts": [
                        {"key": keys["acct-alpha"], "label": "OpenAI (Shared)",
                         "status": "ok", "plan": "plus", "error": None, "fetched_at": 100.0,
                         "windows": [{"id": "weekly", "used_percent": 44.0,
                                      "reset_at": 9999.0, "limit_window_seconds": 604800}]},
                        {"key": keys["acct-beta"], "label": "OpenAI (Shared 2)",
                         "status": "ok", "plan": "plus", "error": None, "fetched_at": 100.0,
                         "windows": [{"id": "weekly", "used_percent": 99.0,
                                      "reset_at": 9999.0, "limit_window_seconds": 604800}]},
                    ],
                    "discovered": [
                        {"key": keys["acct-beta"], "label": "OpenAI (Shared 2)",
                         "source": "opencode"}
                    ],
                    "discovery_ok": True,
                }
            },
        }
        merged = mod.merge_results(old, {"gpt": new_gpt}, now=2000.0)
        gpt = merged["providers"]["gpt"]
        self.assertEqual([a["key"] for a in gpt["accounts"]], [keys["acct-alpha"]])
        only = gpt["accounts"][0]
        self.assertEqual(only["status"], "stale")
        self.assertEqual(only["windows"][0]["used_percent"], 44.0)
        self.assertEqual(gpt["status"], "stale")
        weekly = [w for w in gpt["windows"] if w["id"] == "weekly"][0]
        self.assertEqual(weekly["used_percent"], 44.0)
        self.assertTrue(gpt["discovery_ok"])
        self.assertEqual(len(gpt["discovered"]), 2)

    def test_unreadable_opencode_db_is_not_successful_empty_discovery(self):
        from unittest import mock

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bad = root / "opencode.db"
            bad.write_text("not a sqlite database")
            with mock.patch.object(mod, "HOME", root), \
                 mock.patch.object(mod, "AUTH_JSON_CANDIDATES", ()):
                codex_path = root / "no-codex.json"
                creds, ok = mod.load_gpt_credentials_with_status(
                    env={}, db_path=bad, codex_path=codex_path
                )
                self.assertFalse(ok)
                self.assertEqual(creds, [])
                good = root / "empty.db"
                con = sqlite3.connect(good)
                con.execute(
                    "CREATE TABLE credential (id TEXT, integration_id TEXT, label TEXT,"
                    " value TEXT, connector_id TEXT, method_id TEXT, active INTEGER,"
                    " time_created INTEGER, time_updated INTEGER)"
                )
                con.commit()
                con.close()
                creds, ok = mod.load_gpt_credentials_with_status(
                    env={}, db_path=good, codex_path=codex_path
                )
                self.assertTrue(ok)
                self.assertEqual(creds, [])

    def test_legacy_bool_pill_migration_is_unambiguous_and_stable_keys_win(self):
        cred = {"access_token": "tok-legacy-111111", "account_id": "acct-legacy",
                "expires_ms": None, "label": "OpenAI (Shared)", "source": "opencode"}
        key = mod._gpt_identity_key(cred, 0)
        tok_key = "tok:" + hashlib.sha256(cred["access_token"].encode()).hexdigest()
        self.assertTrue(key.startswith("id:"))

        def pill(prefs):
            result = mod.fetch_gpt_accounts(
                [cred],
                http_get=lambda url, tok, headers=None: (200, self.wham(30)),
                now=1000.0, prefs=prefs, tracking={key},
            )
            return result["accounts"][0]["pill"]

        self.assertFalse(pill({"acct:acct-legacy": False}))
        self.assertFalse(pill({tok_key: False}))
        self.assertFalse(pill({"acct:acct-legacy": False, tok_key: False}))
        self.assertTrue(pill({key: True, "acct:acct-legacy": False}))
        self.assertTrue(pill({"acct:acct-legacy": False, tok_key: True}))

    def test_discovery_failure_retains_tracked_inventory_and_windows(self):
        creds = self.creds()
        keys = self.keys(creds)
        alpha, beta = keys["acct-alpha"], keys["acct-beta"]
        old = {
            "fetched_at": 100.0,
            "providers": {
                "gpt": {
                    "status": "ok",
                    "plan": "plus",
                    "windows": [{"id": "weekly", "used_percent": 50.0,
                                 "reset_at": 9999.0, "limit_window_seconds": 604800}],
                    "fetched_at": 100.0,
                    "error": None,
                    "accounts": [
                        {"key": alpha, "label": "OpenAI (Shared)", "status": "ok",
                         "plan": "plus", "error": None, "fetched_at": 100.0,
                         "windows": [{"id": "weekly", "used_percent": 44.0,
                                      "reset_at": 9999.0, "limit_window_seconds": 604800}]},
                        {"key": beta, "label": "OpenAI (Shared 2)", "status": "ok",
                         "plan": "plus", "error": None, "fetched_at": 100.0,
                         "windows": [{"id": "weekly", "used_percent": 99.0,
                                      "reset_at": 9999.0, "limit_window_seconds": 604800}]},
                    ],
                    "discovered": [
                        {"key": alpha, "label": "OpenAI (Shared)", "source": "opencode"},
                        {"key": beta, "label": "OpenAI (Shared 2)", "source": "opencode"},
                    ],
                    "discovery_ok": True,
                }
            },
        }

        def boom(*args, **kwargs):
            raise AssertionError("discovery failure must not add GPT requests")

        failed = mod.fetch_gpt_accounts(
            [], http_get=boom, now=2000.0,
            tracking={alpha, beta}, discovery_ok=False,
        )
        self.assertEqual(failed["accounts"], [])
        merged = mod.merge_results(
            old, {"gpt": failed}, now=2000.0, gpt_tracked={alpha, beta}
        )
        gpt = merged["providers"]["gpt"]
        self.assertFalse(gpt["discovery_ok"])
        self.assertEqual(
            sorted(d["key"] for d in gpt["discovered"]), sorted([alpha, beta])
        )
        self.assertEqual([a["key"] for a in gpt["accounts"]], [alpha, beta])
        by_key = {a["key"]: a for a in gpt["accounts"]}
        self.assertEqual(by_key[alpha]["windows"][0]["used_percent"], 44.0)
        self.assertEqual(by_key[beta]["windows"][0]["used_percent"], 99.0)
        self.assertEqual(by_key[alpha]["status"], "stale")

        failed_one = mod.fetch_gpt_accounts(
            [], http_get=boom, now=2000.0,
            tracking={alpha}, discovery_ok=False,
        )
        merged_one = mod.merge_results(
            old, {"gpt": failed_one}, now=2000.0, gpt_tracked={alpha}
        )
        gpt_one = merged_one["providers"]["gpt"]
        self.assertEqual([a["key"] for a in gpt_one["accounts"]], [alpha])
        self.assertEqual(
            sorted(d["key"] for d in gpt_one["discovered"]), sorted([alpha, beta])
        )

        removed = mod.fetch_gpt_accounts(
            [creds[1]],
            http_get=lambda url, tok, headers=None: (200, self.wham(30)),
            now=3000.0, tracking={alpha, beta}, discovery_ok=True,
        )
        merged_ok = mod.merge_results(
            old, {"gpt": removed}, now=3000.0, gpt_tracked={alpha, beta}
        )
        gpt_ok = merged_ok["providers"]["gpt"]
        self.assertTrue(gpt_ok["discovery_ok"])
        self.assertEqual([a["key"] for a in gpt_ok["accounts"]], [beta])
        self.assertEqual([d["key"] for d in gpt_ok["discovered"]], [beta])

    def test_unexpected_gpt_collect_failure_keeps_cache_shape_and_old_data(self):
        from unittest import mock

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cache = root / ".cache/ai-quota.json"
            cache.parent.mkdir(parents=True)
            lock = root / ".cache/ai-quota.lock"
            prefs_path = root / "ai-quota-prefs.json"
            old_gpt = {
                "status": "ok", "plan": "plus", "windows": [],
                "fetched_at": 100.0, "error": None,
                "accounts": [{"key": "keep-me", "label": "Keep", "status": "ok",
                              "plan": "plus", "error": None,
                              "windows": [{"id": "weekly", "used_percent": 55.0,
                                           "reset_at": 2100000000.0,
                                           "limit_window_seconds": 604800}],
                              "fetched_at": 100.0, "pill": True}],
                "discovered": [{"key": "keep-me", "label": "Keep", "source": "opencode"}],
                "discovery_ok": True,
            }
            cache.write_text(json.dumps({
                "version": 1, "fetched_at": 100.0, "providers": {"gpt": old_gpt}
            }))
            prefs_path.write_text(json.dumps({
                "tracking_version": 1, "tracked_accounts": {"keep-me": True},
                "account_aliases": {}, "gpt_accounts": {}, "providers": {},
            }))

            def boom(*args, **kwargs):
                raise RuntimeError("collector exploded")

            with mock.patch.object(mod, "CACHE_PATH", cache), \
                 mock.patch.object(mod, "LOCK_PATH", lock), \
                 mock.patch.object(mod, "GPT_PREFS_PATH", prefs_path), \
                 mock.patch.object(mod, "_collect_gpt", boom), \
                 mock.patch.object(mod, "load_go_token", lambda: None), \
                 mock.patch.object(mod, "fetch_go", lambda tok: mod._unavailable("http_401", 2000.0)), \
                 mock.patch.object(mod, "load_muse2api_admin_key", lambda: None), \
                 mock.patch.object(mod, "fetch_muse",
                                   lambda **kw: mod._unavailable("web-only-no-cli", 2000.0)):
                self.assertEqual(mod.main(["--force"]), 0)
            saved = json.loads(cache.read_text())["providers"]["gpt"]
            self.assertEqual(saved["accounts"][0]["key"], "keep-me")
            self.assertEqual(saved["accounts"][0]["windows"][0]["used_percent"], 55.0)
            self.assertEqual(saved["discovered"][0]["key"], "keep-me")
            self.assertFalse(saved["discovery_ok"])
            self.assertEqual(saved["error"], "error")

    def test_malformed_prefs_fail_closed_preserving_cache_and_prefs(self):
        from unittest import mock

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cache = root / ".cache/ai-quota.json"
            cache.parent.mkdir(parents=True)
            lock = root / ".cache/ai-quota.lock"
            prefs_path = root / "ai-quota-prefs.json"
            old_gpt = {
                "status": "ok", "plan": "plus",
                "windows": [{"id": "weekly", "used_percent": 50.0,
                             "reset_at": 9999.0, "limit_window_seconds": 604800}],
                "fetched_at": 100.0, "error": None,
                "accounts": [{"key": "keep-me", "label": "Keep", "status": "ok",
                              "plan": "plus", "windows": [], "fetched_at": 100.0,
                              "error": None, "pill": True}],
                "discovered": [{"key": "keep-me", "label": "Keep", "source": "opencode"}],
                "discovery_ok": True,
            }
            calls = []

            def boom(*args, **kwargs):
                calls.append("gpt")
                raise AssertionError("gpt fetch must not run on malformed prefs")

            for bad_prefs in (
                '{"tracking_version":1,"tracked_accounts":',
                '{"tracking_version":1,"tracked_accounts":[]}',
            ):
                cache.write_text(json.dumps({
                    "version": 1, "fetched_at": 100.0, "providers": {"gpt": old_gpt}
                }))
                prefs_path.write_text(bad_prefs)
                with mock.patch.object(mod, "CACHE_PATH", cache), \
                     mock.patch.object(mod, "LOCK_PATH", lock), \
                     mock.patch.object(mod, "GPT_PREFS_PATH", prefs_path), \
                     mock.patch.object(mod, "load_gpt_credentials_with_status", boom), \
                     mock.patch.object(mod, "fetch_gpt_accounts", boom), \
                     mock.patch.object(mod, "load_go_token", lambda: None), \
                     mock.patch.object(mod, "fetch_go", lambda tok: mod._unavailable("http_401", 2000.0)), \
                     mock.patch.object(mod, "load_muse2api_admin_key", lambda: None), \
                     mock.patch.object(mod, "fetch_muse",
                                       lambda **kw: mod._unavailable("web-only-no-cli", 2000.0)):
                    rc = mod.main(["--force"])
                self.assertEqual(rc, 0)
                self.assertEqual(calls, [])
                self.assertEqual(prefs_path.read_text(), bad_prefs)
                saved = json.loads(cache.read_text())["providers"]["gpt"]
                self.assertEqual(saved, old_gpt)

    def test_invalid_utf8_prefs_keep_go_muse_and_preserve_gpt_cache(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cache = root / ".cache/ai-quota.json"
            cache.parent.mkdir(parents=True)
            lock = root / ".cache/ai-quota.lock"
            prefs_path = root / "ai-quota-prefs.json"
            old_gpt = {
                "status": "ok", "plan": "plus",
                "windows": [{"id": "weekly", "used_percent": 50.0,
                             "reset_at": 9999.0, "limit_window_seconds": 604800}],
                "fetched_at": 100.0, "error": None,
                "accounts": [{"key": "keep-me", "label": "Keep", "status": "ok",
                              "plan": "plus", "windows": [], "fetched_at": 100.0,
                              "error": None, "pill": True}],
                "discovered": [{"key": "keep-me", "label": "Keep", "source": "opencode"}],
                "discovery_ok": True,
            }
            cache.write_text(json.dumps({
                "version": 1, "fetched_at": 100.0, "providers": {"gpt": old_gpt}
            }))
            bad_bytes = b'{"gpt_accounts": {"keep-me": false}}\xff\xfe'
            prefs_path.write_bytes(bad_bytes)
            calls = []

            def fake_go(token):
                calls.append("go")
                return mod.parse_go_payload(GO_PAYLOAD, now=2000.0)

            def fake_muse(**kwargs):
                calls.append("muse")
                return {"status": "ok", "plan": "PRO", "windows": [],
                        "fetched_at": 2000.0, "error": None}

            def boom(*args, **kwargs):
                raise AssertionError("gpt fetch must not run on invalid preferences")

            with mock.patch.object(mod, "CACHE_PATH", cache), \
                 mock.patch.object(mod, "LOCK_PATH", lock), \
                 mock.patch.object(mod, "GPT_PREFS_PATH", prefs_path), \
                 mock.patch.object(mod, "load_gpt_credentials_with_status", boom), \
                 mock.patch.object(mod, "fetch_gpt_accounts", boom), \
                 mock.patch.object(mod, "load_go_token", lambda: None), \
                 mock.patch.object(mod, "fetch_go", fake_go), \
                 mock.patch.object(mod, "load_muse2api_admin_key", lambda: None), \
                 mock.patch.object(mod, "fetch_muse", fake_muse):
                self.assertEqual(mod.main(["--force"]), 0)
            self.assertEqual(sorted(calls), ["go", "muse"])
            self.assertEqual(prefs_path.read_bytes(), bad_bytes)
            saved = json.loads(cache.read_text())["providers"]
            self.assertEqual(saved["gpt"], old_gpt)
            self.assertEqual(saved["go"]["status"], "ok")
            self.assertEqual(saved["muse"]["status"], "ok")

    def test_corrupt_credential_row_fails_discovery(self):
        for index, bad_value in enumerate(("not-json", json.dumps(["not", "dict"]))):
            with tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                db = root / "opencode.db"
                self.make_credential_db(db, [
                    ("conn-good", "OpenAI (Shared)", 1, json.dumps({
                        "access": "tok-good-111111", "expires": 9999999999999,
                        "type": "oauth", "metadata": {"accountID": "acct-good"},
                    })),
                    (f"conn-bad-{index}", "OpenAI (Broken)", 0, bad_value),
                ])
                with mock.patch.object(mod, "AUTH_JSON_CANDIDATES", ()):
                    creds, ok = mod.load_gpt_credentials_with_status(
                        env={}, db_path=db, codex_path=root / "no-codex.json"
                    )
                self.assertFalse(ok)
                result = mod.fetch_gpt_accounts(
                    creds,
                    http_get=lambda url, tok, headers=None: (200, self.wham(30)),
                    now=1000.0,
                    discovery_ok=ok,
                )
                self.assertFalse(result["discovery_ok"])

    def test_main_migrates_once_then_filters_and_discovers(self):
        from unittest import mock

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            db = root / "opencode.db"
            self.make_credential_db(db, [
                ("conn-1", "OpenAI (Shared)", 1, json.dumps({
                    "access": "tok-one-111111", "expires": 9999999999999, "type": "oauth",
                    "metadata": {"accountID": "acct-one"},
                })),
                ("conn-2", "OpenAI (Shared 2)", 0, json.dumps({
                    "access": "tok-two-222222", "expires": 9999999999999, "type": "oauth",
                    "metadata": {"accountID": "acct-two"},
                })),
            ])
            cache = root / ".cache/ai-quota.json"
            lock = root / ".cache/ai-quota.lock"
            prefs_path = root / "ai-quota-prefs.json"
            legacy_prefs = json.dumps({
                "gpt_accounts": {"label:openai (shared)": False},
                "providers": {"go": False},
            })
            prefs_path.write_text(legacy_prefs)
            calls = []

            def fake_http(url, tok, headers=None):
                calls.append(tok)
                return 200, self.wham(30)

            with mock.patch.dict(os.environ, {"HOME": str(root)}, clear=True), \
                 mock.patch.object(mod, "HOME", root), \
                 mock.patch.object(mod, "DB_PATH", db), \
                 mock.patch.object(mod, "AUTH_JSON_CANDIDATES", ()), \
                 mock.patch.object(mod, "CACHE_PATH", cache), \
                 mock.patch.object(mod, "LOCK_PATH", lock), \
                 mock.patch.object(mod, "GPT_PREFS_PATH", prefs_path), \
                 mock.patch.object(mod, "load_go_token", lambda: None), \
                 mock.patch.object(mod, "fetch_go", lambda tok: mod._unavailable("http_401", 2000.0)), \
                 mock.patch.object(mod, "load_muse2api_admin_key", lambda: None), \
                 mock.patch.object(mod, "fetch_muse",
                                   lambda **kw: mod._unavailable("web-only-no-cli", 2000.0)), \
                 mock.patch.object(mod, "_http_get_json", fake_http):
                self.assertEqual(mod.main(["--force"]), 0)
                saved = json.loads(cache.read_text())["providers"]["gpt"]
                self.assertTrue(saved["discovery_ok"])
                self.assertEqual(len(saved["discovered"]), 2)
                self.assertEqual(len(saved["accounts"]), 2)
                self.assertEqual(sorted(calls), ["tok-one-111111", "tok-two-222222"])
                self.assertEqual(prefs_path.read_text(), legacy_prefs)
                first_key = saved["accounts"][0]["key"]
                prefs_path.write_text(json.dumps({
                    "tracking_version": 1,
                    "tracked_accounts": {first_key: True},
                    "account_aliases": {},
                    "gpt_accounts": {},
                    "providers": {},
                }))
                calls.clear()
                self.assertEqual(mod.main(["--force"]), 0)
                saved = json.loads(cache.read_text())["providers"]["gpt"]
                self.assertEqual([a["key"] for a in saved["accounts"]], [first_key])
                self.assertEqual(len(saved["discovered"]), 2)
                self.assertEqual(len(calls), 1)
                prefs_path.write_text(json.dumps({
                    "tracking_version": 1,
                    "tracked_accounts": {},
                    "account_aliases": {},
                    "gpt_accounts": {},
                    "providers": {},
                }))
                calls.clear()
                self.assertEqual(mod.main(["--force"]), 0)
                saved = json.loads(cache.read_text())["providers"]["gpt"]
                self.assertEqual(saved["accounts"], [])
                self.assertEqual(saved["windows"], [])
                self.assertEqual(len(saved["discovered"]), 2)
                self.assertEqual(calls, [])


class ProgressiveMainTests(unittest.TestCase):
    def old_provider(self, plan):
        return {
            "status": "ok", "plan": plan, "error": None, "fetched_at": 100.0,
            "windows": [{"id": "weekly", "used_percent": 10.0,
                         "reset_at": 150.0, "limit_window_seconds": 604800}],
        }

    def new_gpt(self):
        windows = [{"id": "weekly", "used_percent": 12.0,
                    "reset_at": 2100000000.0, "limit_window_seconds": 604800}]
        return {
            "status": "ok", "plan": "plus-new", "windows": windows,
            "fetched_at": 2000.0, "error": None,
            "accounts": [{
                "key": "keep-gpt", "label": "Keep", "status": "ok",
                "plan": "plus-new", "error": None, "fetched_at": 2000.0,
                "pill": True, "windows": windows,
            }],
            "discovered": [{"key": "keep-gpt", "label": "Keep",
                            "source": "opencode", "active": False}],
            "discovery_ok": True,
        }

    def new_muse(self):
        return {
            "status": "ok", "plan": "MUSE-NEW", "fetched_at": 2000.0,
            "error": None,
            "windows": [{"id": "weekly", "used_percent": 22.0,
                         "reset_at": 2100000000.0,
                         "limit_window_seconds": 604800}],
        }

    def fixtures(self, tmp):
        root = Path(tmp)
        cache = root / ".cache/ai-quota.json"
        cache.parent.mkdir(parents=True)
        lock = root / ".cache/ai-quota.lock"
        prefs_path = root / "ai-quota-prefs.json"
        old_gpt = self.new_gpt()
        old_gpt["plan"] = "plus-old"
        old_gpt["fetched_at"] = 100.0
        old_gpt["accounts"][0]["plan"] = "plus-old"
        old_gpt["accounts"][0]["fetched_at"] = 100.0
        old_gpt["accounts"][0]["windows"] = self.old_provider("plus-old")["windows"]
        old_gpt["windows"] = self.old_provider("plus-old")["windows"]
        old_go = self.old_provider("OLD-GO")
        old_muse = self.old_provider("OLD-MUSE")
        cache.write_text(json.dumps({
            "version": 1, "fetched_at": 100.0,
            "providers": {"gpt": old_gpt, "go": old_go, "muse": old_muse},
        }))
        return root, cache, lock, prefs_path, old_gpt, old_go, old_muse

    def test_main_publishes_each_provider_progressively(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, cache, lock, prefs_path, old_gpt, old_go, old_muse = (
                self.fixtures(tmp)
            )
            prefs_path.write_text(json.dumps({
                "tracking_version": 1, "tracked_accounts": {"keep-gpt": True},
                "account_aliases": {}, "gpt_accounts": {}, "providers": {},
            }))
            events = []
            observed = {}
            new_gpt = self.new_gpt()
            new_go = mod.parse_go_payload(GO_PR_SHAPE, now=2000.0)
            new_muse = self.new_muse()
            real_write = mod.write_cache

            def fake_write(path, providers, now):
                events.append("write")
                real_write(path, providers, now)

            def fake_gpt(prefs, old_cache, now):
                events.append("gpt")
                observed["gpt_start"] = json.loads(cache.read_text())["providers"]
                return new_gpt

            def fake_go(token):
                events.append("go")
                observed["go_start"] = json.loads(cache.read_text())["providers"]
                return new_go

            def fake_muse(**kwargs):
                events.append("muse")
                observed["muse_start"] = json.loads(cache.read_text())["providers"]
                return new_muse

            with mock.patch.object(mod, "CACHE_PATH", cache), \
                 mock.patch.object(mod, "LOCK_PATH", lock), \
                 mock.patch.object(mod, "GPT_PREFS_PATH", prefs_path), \
                 mock.patch.object(mod, "write_cache", fake_write), \
                 mock.patch.object(mod, "_collect_gpt", fake_gpt), \
                 mock.patch.object(mod, "load_go_token", lambda: "go-token"), \
                 mock.patch.object(mod, "fetch_go", fake_go), \
                 mock.patch.object(mod, "load_muse2api_admin_key", lambda: "muse-key"), \
                 mock.patch.object(mod, "fetch_muse", fake_muse):
                self.assertEqual(mod.main(["--force"]), 0)

            self.assertEqual(
                events,
                ["gpt", "write", "go", "write", "muse", "write"],
            )
            self.assertEqual(observed["gpt_start"]["gpt"], old_gpt)
            self.assertEqual(observed["gpt_start"]["go"], old_go)
            self.assertEqual(observed["gpt_start"]["muse"], old_muse)
            self.assertEqual(observed["go_start"]["gpt"], new_gpt)
            self.assertEqual(observed["go_start"]["go"], old_go)
            self.assertEqual(observed["go_start"]["muse"], old_muse)
            self.assertEqual(observed["muse_start"]["gpt"], new_gpt)
            self.assertEqual(observed["muse_start"]["go"]["plan"], "Go Plus")
            self.assertEqual(observed["muse_start"]["muse"], old_muse)
            final = json.loads(cache.read_text())["providers"]
            self.assertEqual(final["gpt"], new_gpt)
            self.assertEqual(final["go"]["plan"], "Go Plus")
            self.assertEqual(final["muse"], new_muse)

    def test_malformed_prefs_preserve_gpt_during_progressive_writes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, cache, lock, prefs_path, old_gpt, old_go, old_muse = (
                self.fixtures(tmp)
            )
            bad_prefs = '{"tracking_version":1,"tracked_accounts":'
            prefs_path.write_text(bad_prefs)
            events = []
            written_gpt = []
            new_go = mod.parse_go_payload(GO_PR_SHAPE, now=2000.0)
            new_muse = self.new_muse()
            real_write = mod.write_cache

            def fake_write(path, providers, now):
                events.append("write")
                written_gpt.append(providers.get("gpt"))
                real_write(path, providers, now)

            def fake_go(token):
                events.append("go")
                return new_go

            def fake_muse(**kwargs):
                events.append("muse")
                return new_muse

            def boom(*args, **kwargs):
                raise AssertionError("gpt fetch must not run on malformed prefs")

            with mock.patch.object(mod, "CACHE_PATH", cache), \
                 mock.patch.object(mod, "LOCK_PATH", lock), \
                 mock.patch.object(mod, "GPT_PREFS_PATH", prefs_path), \
                 mock.patch.object(mod, "write_cache", fake_write), \
                 mock.patch.object(mod, "load_gpt_credentials_with_status", boom), \
                 mock.patch.object(mod, "fetch_gpt_accounts", boom), \
                 mock.patch.object(mod, "load_go_token", lambda: "go-token"), \
                 mock.patch.object(mod, "fetch_go", fake_go), \
                 mock.patch.object(mod, "load_muse2api_admin_key", lambda: "muse-key"), \
                 mock.patch.object(mod, "fetch_muse", fake_muse):
                self.assertEqual(mod.main(["--force"]), 0)

            self.assertEqual(events, ["go", "write", "muse", "write"])
            self.assertEqual(len(written_gpt), 2)
            for saved_gpt in written_gpt:
                self.assertEqual(saved_gpt, old_gpt)
            self.assertEqual(prefs_path.read_text(), bad_prefs)
            final = json.loads(cache.read_text())["providers"]
            self.assertEqual(final["gpt"], old_gpt)
            self.assertEqual(final["go"]["plan"], "Go Plus")
            self.assertEqual(final["muse"], new_muse)


if __name__ == "__main__":
    unittest.main()
