"""Python unit & cross-platform static contract tests for install_scripts."""

from __future__ import annotations

import json
import os
import re
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "src" / "unix"))
sys.path.insert(0, str(ROOT / "scripts"))

import build  # noqa: E402
import configure  # noqa: E402


class TestConfigureUnit(unittest.TestCase):
    def test_jsonc_stripper_handles_comments_urls_and_trailing_commas(self) -> None:
        raw = """
        {
          // URL inside string must NOT be treated as a comment:
          "baseURL": "https://api.normahub.cc/v1",
          /* block comment with // and { } */
          "arr": [1, 2,],
          "nested": {"a": true,},
        }
        """
        parsed = json.loads(configure.strip_jsonc(raw))
        self.assertEqual(parsed["baseURL"], "https://api.normahub.cc/v1")
        self.assertEqual(parsed["arr"], [1, 2])
        self.assertEqual(parsed["nested"], {"a": True})

    def test_pure_python_toml_fallback_validator(self) -> None:
        valid = (
            'model = "gpt-6.2-sol"\n'
            'note = """\n'
            "[not.a.table]\n"
            '"""\n'
            'tags = [\n'
            '  "a[0]",\n'
            '  "]"\n'
            "]\n"
            "[model_providers.normahub]\n"
            'env_key = "NORMAHUB_API_KEY"\n'
        )
        configure.validate_toml_basic(valid)

        with self.assertRaises(configure.ConfigError):
            configure.validate_toml_basic('[model_providers.normahub]\nfoo = "a"\nfoo = "b"\n')

        with self.assertRaises(configure.ConfigError):
            configure.validate_toml_basic('broken = "unclosed\n')

        with self.assertRaises(configure.ConfigError):
            configure.validate_toml_basic('[unclosed_table\na = 1\n')

    def test_toml_strip_preserves_multiline_strings_and_cleans_subtables(self) -> None:
        sample = (
            '  model = "indented-old"\n'
            'user_note = """\n'
            "[model_providers.normahub]\n"
            'keep = true\n'
            '"""\n\n'
            '[model_providers.normahub] # inline comment\n'
            'name = "Old"\n'
            "[model_providers.normahub.http_headers]\n"
            'X-Test = "1"\n'
            "[other]\n"
            'x = 2\n'
        )
        cleaned = configure._strip_normahub_codex_toml(sample)
        self.assertIn('keep = true', cleaned)
        self.assertIn('[other]', cleaned)
        self.assertNotIn('indented-old', cleaned)
        self.assertNotIn('X-Test', cleaned)

    def test_special_characters_in_inline_key_roundtrip(self) -> None:
        catalog = json.loads((ROOT / "tests" / "fixtures" / "catalog.json").read_text())["models"]
        special_key = r'nr_hub_"\$&/'
        with tempfile.TemporaryDirectory() as tmp:
            old_codex = os.environ.get("CODEX_HOME")
            os.environ["CODEX_HOME"] = tmp
            try:
                configure.configure_codex(
                    action="install",
                    api_key=special_key,
                    items=catalog,
                    requested_model="",
                    inline_key=True,
                )
                import tomllib

                parsed = tomllib.loads((Path(tmp) / "config.toml").read_text())
                self.assertEqual(
                    parsed["model_providers"]["normahub"]["experimental_bearer_token"],
                    special_key,
                )
            finally:
                if old_codex is None:
                    os.environ.pop("CODEX_HOME", None)
                else:
                    os.environ["CODEX_HOME"] = old_codex

    def test_windows_scripts_security_and_feature_parity(self) -> None:
        install_ps1 = (ROOT / "install.ps1").read_text(encoding="utf-8")
        doctor_ps1 = (ROOT / "doctor.ps1").read_text(encoding="utf-8")

        # No PS 7-only operators or unsafe patterns; must support PS 5.1 TLS 1.2 + ACL + arrays.
        self.assertIn("SecurityProtocolType]::Tls12", install_ps1)
        self.assertIn("SecurityProtocolType]::Tls12", doctor_ps1)
        self.assertIn("ANTHROPIC_DEFAULT_HAIKU_MODEL", install_ps1)
        self.assertIn("hasCompletedOnboarding", install_ps1)
        self.assertIn(",$list.ToArray()", install_ps1)
        self.assertIn(r"^[\x21-\x7E]+\z", install_ps1)
        self.assertIn(r"^[\x21-\x7E]+\z", doctor_ps1)
        self.assertNotIn("Invoke-Expression", install_ps1)
        self.assertNotIn("Invoke-Expression", doctor_ps1)

        # OpenCode Anthropic provider must NOT append /v1.
        self.assertRegex(
            install_ps1,
            re.compile(r'\$AnthropicBaseUrl\s*=\s*"https://api\.normahub\.cc"'),
        )

        # Every .bat must wrap via -File with zero Invoke-Expression injection.
        for bat in ("install_claude.bat", "install_codex.bat", "install_opencode.bat", "check_normahub.bat"):
            content = (ROOT / bat).read_text(encoding="utf-8")
            self.assertNotIn("Invoke-Expression", content)
            self.assertIn("-File ", content)
            self.assertLess(len(content.splitlines()), 10)

    def test_build_script_check_is_clean(self) -> None:
        old_argv = sys.argv
        sys.argv = ["build.py", "--check"]
        try:
            rc = build.main()
        finally:
            sys.argv = old_argv
        self.assertEqual(rc, 0)


if __name__ == "__main__":
    unittest.main()
