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


def _loads_toml(text: str) -> dict[str, object]:
    try:
        import tomllib
    except ModuleNotFoundError:
        import tomli as tomllib  # type: ignore[import-not-found,no-redef]
    return tomllib.loads(text)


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
                parsed = _loads_toml((Path(tmp) / "config.toml").read_text())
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

        # No PS 7-only operators or unsafe patterns; must support PS 5.1 TLS 1.2 + SID ACL + PS 7 HTTP errors.
        self.assertIn("SecurityProtocolType]::Tls12", install_ps1)
        self.assertIn("SecurityProtocolType]::Tls12", doctor_ps1)
        self.assertIn("S-1-5-18", install_ps1)
        self.assertNotIn("NT AUTHORITY\\SYSTEM", install_ps1)
        self.assertIn('PSObject.Properties["Response"]', install_ps1)
        self.assertIn('PSObject.Properties["Response"]', doctor_ps1)
        self.assertIn('-ErrorAction Stop', doctor_ps1)
        self.assertIn('-isnot [bool]', install_ps1)
        self.assertIn("Get-CodexNormaHubBearer", install_ps1)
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
        for bat in (
            "install_claude.bat",
            "install_codex.bat",
            "install_opencode.bat",
            "install_continue.bat",
            "install_roo.bat",
            "install_cline.bat",
            "install_cursor.bat",
            "check_normahub.bat",
        ):
            content = (ROOT / bat).read_text(encoding="utf-8")
            self.assertNotIn("Invoke-Expression", content)
            self.assertIn("-File ", content)
            self.assertLess(len(content.splitlines()), 10)

    def test_install_uninstall_restore_preserves_original_config(self) -> None:
        catalog = json.loads((ROOT / "tests" / "fixtures" / "catalog.json").read_text())["models"]
        with tempfile.TemporaryDirectory() as tmp:
            old_env = {k: os.environ.get(k) for k in ("HOME", "CLAUDE_CONFIG_DIR", "CODEX_HOME", "OPENCODE_CONFIG_DIR")}
            home = Path(tmp)
            os.environ["HOME"] = tmp
            os.environ.pop("CLAUDE_CONFIG_DIR", None)
            os.environ.pop("CODEX_HOME", None)
            os.environ.pop("OPENCODE_CONFIG_DIR", None)
            try:
                (home / ".claude").mkdir()
                (home / ".codex").mkdir()
                orig_claude = '{"env":{"CUSTOM":"stay"},"model":"my-orig"}\n'
                orig_codex = 'model = "o3-orig"\nmodel_provider = "custom"\n'
                (home / ".claude" / "settings.json").write_text(orig_claude, encoding="utf-8")
                (home / ".codex" / "config.toml").write_text(orig_codex, encoding="utf-8")

                # Double install within same second + uninstall + restore
                configure.configure_claude("install", "nr_hub_k1", catalog, "")
                configure.configure_codex("install", "nr_hub_k1", catalog, "", False)
                configure.configure_claude("install", "nr_hub_k1", catalog, "claude-opus-5-5")
                configure.configure_codex("install", "nr_hub_k1", catalog, "gpt-6-astra", False)

                configure.configure_claude("uninstall", "", catalog, "")
                configure.configure_codex("uninstall", "", catalog, "", False)

                # First restore steps back to install #1; second restore brings back exact pre-install.
                configure.configure_claude("restore", "", catalog, "")
                configure.configure_codex("restore", "", catalog, "", False)
                configure.configure_claude("restore", "", catalog, "")
                configure.configure_codex("restore", "", catalog, "", False)

                self.assertEqual((home / ".claude" / "settings.json").read_text(encoding="utf-8"), orig_claude)
                self.assertEqual((home / ".codex" / "config.toml").read_text(encoding="utf-8"), orig_codex)
                self.assertNotIn("api.normahub.cc", (home / ".claude" / "settings.json").read_text())
                self.assertNotIn("model_providers.normahub", (home / ".codex" / "config.toml").read_text())
            finally:
                for k, v in old_env.items():
                    if v is None:
                        os.environ.pop(k, None)
                    else:
                        os.environ[k] = v

    def test_uninstall_non_destructive_for_third_party_configs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            old_home = os.environ.get("HOME")
            os.environ["HOME"] = tmp
            try:
                home = Path(tmp)
                (home / ".claude").mkdir()
                (home / ".codex").mkdir()
                third_claude = '{"env":{"ANTHROPIC_BASE_URL":"https://api.other-proxy.example","ANTHROPIC_AUTH_TOKEN":"sk-other"},"model":"claude-sonnet-4"}\n'
                third_codex = 'model = "o3"\nmodel_provider = "azure"\n[model_providers.azure]\nname = "Azure"\n'
                (home / ".claude" / "settings.json").write_text(third_claude, encoding="utf-8")
                (home / ".codex" / "config.toml").write_text(third_codex, encoding="utf-8")

                configure.configure_claude("uninstall", "", [], "")
                configure.configure_codex("uninstall", "", [], "", False)

                self.assertEqual((home / ".claude" / "settings.json").read_text(), third_claude)
                self.assertEqual((home / ".codex" / "config.toml").read_text(), third_codex)
                self.assertFalse((home / ".claude" / ".normahub-backups").exists())
                self.assertFalse((home / ".codex" / ".normahub-backups").exists())
            finally:
                if old_home is None:
                    os.environ.pop("HOME", None)
                else:
                    os.environ["HOME"] = old_home

    def test_codex_sync_models_preserves_key_without_double_escape_or_theft(self) -> None:
        catalog = json.loads((ROOT / "tests" / "fixtures" / "catalog.json").read_text())["models"]
        special_key = r'nr_hub_"\$&/'
        with tempfile.TemporaryDirectory() as tmp:
            old_codex = os.environ.get("CODEX_HOME")
            os.environ["CODEX_HOME"] = tmp
            try:
                decoy = (
                    'note = """\nexperimental_bearer_token = "DECOY"\n"""\n'
                    '[model_providers.other]\nexperimental_bearer_token = "OTHER_SECRET"\n'
                )
                (Path(tmp) / "config.toml").write_text(decoy, encoding="utf-8")
                configure.configure_codex("install", special_key, catalog, "", True)
                configure.configure_codex("sync-models", "", catalog, "", False)
                configure.configure_codex("sync-models", "", catalog, "", False)
                cfg_text = (Path(tmp) / "config.toml").read_text(encoding="utf-8")
                parsed = _loads_toml(cfg_text)
                self.assertEqual(parsed["model_providers"]["normahub"]["experimental_bearer_token"], special_key)
                self.assertEqual(parsed["model_providers"]["other"]["experimental_bearer_token"], "OTHER_SECRET")

                # Re-install with env_key; sync-models must NOT steal [model_providers.other] token.
                configure.configure_codex("install", "nr_hub_env", catalog, "", False)
                configure.configure_codex("sync-models", "", catalog, "", False)
                parsed2 = _loads_toml((Path(tmp) / "config.toml").read_text(encoding="utf-8"))
                self.assertEqual(parsed2["model_providers"]["normahub"]["env_key"], "NORMAHUB_API_KEY")
                self.assertNotIn("experimental_bearer_token", parsed2["model_providers"]["normahub"])
            finally:
                if old_codex is None:
                    os.environ.pop("CODEX_HOME", None)
                else:
                    os.environ["CODEX_HOME"] = old_codex

    def test_toml_torture_and_basic_fallback_validator(self) -> None:
        torture = (
            'items = [\n'
            '  "model=gpt-4",\n'
            '  """\n'
            'multiline # inside array\n'
            '"""]\n'
            'lit = \'\'\'can\'t # wait\'\'\'\n'
            'basic = """foo " # bar"""\n'
            'model_providers.normahub.name = "OldDotted"\n'
            '[model_providers]\n'
            'normahub = { name = "InlineOld", nested = { x = 1 } }\n'
            'other = { name = "KeepOther" }\n'
            '[projects."/tmp/a/#b"]\n'
            'ok = true\n'
            '[[mcp_servers]]\n'
            'name = "first"\n'
            '[[mcp_servers]]\n'
            'name = "second"\n'
            '# BEGIN NORMAHUB CODEX PROVIDER\n'
            '[model_providers.normahub]\n'
            'name = "CorruptMissingEnd"\n'
            '[user_after_missing_end]\n'
            'keep_me = 1\n'
        )
        configure.validate_toml_basic(torture)
        cleaned = configure._strip_normahub_codex_toml(torture)
        configure.validate_toml_basic(cleaned)
        parsed = _loads_toml(cleaned)
        self.assertEqual(parsed["items"][0], "model=gpt-4")
        self.assertIn("KeepOther", parsed["model_providers"]["other"]["name"])
        self.assertNotIn("normahub", parsed["model_providers"])
        self.assertEqual(len(parsed["mcp_servers"]), 2)
        self.assertEqual(parsed["user_after_missing_end"]["keep_me"], 1)

    def test_pick_best_model_prefers_semver_over_release_date(self) -> None:
        models = [
            {"id": "claude-sonnet-4-20250514"},
            {"id": "claude-sonnet-4-6"},
            {"id": "gpt-5-20250807"},
            {"id": "gpt-5.2"},
        ]
        self.assertEqual(configure.pick_best_model(models, ("claude-sonnet-",)), "claude-sonnet-4-6")
        self.assertEqual(configure.pick_best_model(models, ("gpt-",)), "gpt-5.2")

    def test_bom_corrupt_dir_and_atomicity_guards(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            old_env = {k: os.environ.get(k) for k in ("HOME", "NH_ACTION", "NH_TOOL", "NH_CATALOG_FILE", "NH_KEY_FILE")}
            os.environ["HOME"] = tmp
            try:
                (home / ".claude").mkdir()
                # UTF-8 BOM must parse cleanly
                (home / ".claude" / "settings.json").write_bytes(
                    "\ufeff{\"env\":{\"KEEP\":\"bom\"}}\n".encode("utf-8")
                )
                loaded = configure.load_json_object(home / ".claude" / "settings.json")
                self.assertEqual(loaded["env"]["KEEP"], "bom")

                # Directory where file expected -> ConfigError
                bad_dir = home / ".claude" / "dir.json"
                bad_dir.mkdir()
                with self.assertRaises(configure.ConfigError):
                    configure.read_text_safe(bad_dir, "test")

                # Non-UTF-8 bytes -> ConfigError
                bad_bytes = home / ".claude" / "bad.json"
                bad_bytes.write_bytes(b"\xff\xfe\xfd")
                with self.assertRaises(configure.ConfigError):
                    configure.read_text_safe(bad_bytes, "bad")

                # Preflight rejects tool=all on Claude-only catalog BEFORE writing Claude
                cat_file = home / "claude-only.json"
                cat_file.write_text('{"models":[{"id":"claude-sonnet-5-5","endpoints":["/v1/messages"]}]}\n')
                kf = home / "k.txt"
                kf.write_text("nr_hub_abc\n")
                os.environ["NH_ACTION"] = "install"
                os.environ["NH_TOOL"] = "all"
                os.environ["NH_CATALOG_FILE"] = str(cat_file)
                os.environ["NH_KEY_FILE"] = str(kf)
                with self.assertRaises(configure.ConfigError):
                    configure.main()
                still = json.loads((home / ".claude" / "settings.json").read_text(encoding="utf-8-sig"))
                self.assertNotIn("ANTHROPIC_BASE_URL", still["env"])
            finally:
                for k, v in old_env.items():
                    if v is None:
                        os.environ.pop(k, None)
                    else:
                        os.environ[k] = v

    @unittest.skipIf(os.name == "nt", "POSIX symlink/chmod semantics only")
    def test_symlink_containment_and_chmod_hardening(self) -> None:
        with tempfile.TemporaryDirectory() as tmp1, tempfile.TemporaryDirectory() as tmp2:
            outside = Path(tmp2) / "outside.json"
            outside.write_text("{}\n", encoding="utf-8")
            home = Path(tmp1)
            (home / ".claude").mkdir()
            evil_link = home / ".claude" / "settings.json"
            evil_link.symlink_to(outside)
            with self.assertRaises(configure.ConfigError):
                configure.resolve_target(evil_link, allowed_roots=(home.resolve(),))

            # Identical file content still tightens loose 0644 permissions to 0600
            plain = home / ".claude" / "plain.json"
            plain.write_text('{"a": 1}\n', encoding="utf-8")
            os.chmod(plain, 0o644)
            changed = configure.write_with_backup(
                plain, '{"a": 1}\n', home / ".claude" / ".normahub-backups", "plain.json"
            )
            self.assertFalse(changed)
            self.assertEqual(os.stat(plain).st_mode & 0o777, 0o600)

    def test_ide_targets_continue_roo_cline_cursor_lifecycle(self) -> None:
        catalog = json.loads((ROOT / "tests" / "fixtures" / "catalog.json").read_text())["models"]
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            env_keys = ("HOME", "CONTINUE_GLOBAL_DIR", "NORMAHUB_PROFILES_DIR", "CLINE_DIR")
            old_env = {k: os.environ.get(k) for k in env_keys}
            os.environ["HOME"] = tmp
            os.environ.pop("CONTINUE_GLOBAL_DIR", None)
            os.environ.pop("NORMAHUB_PROFILES_DIR", None)
            os.environ.pop("CLINE_DIR", None)
            try:
                (home / ".continue").mkdir()
                orig_yaml = (
                    "name: User Config\n"
                    "schema: v1\n"
                    "models:\n"
                    "  - name: Local Ollama\n"
                    "    provider: ollama\n"
                    "    model: qwen2.5-coder\n"
                )
                (home / ".continue" / "config.yaml").write_text(orig_yaml, encoding="utf-8")
                (home / ".cline" / "data").mkdir(parents=True)
                orig_gs = '{"customSetting": "keep-me"}\n'
                (home / ".cline" / "data" / "globalState.json").write_text(orig_gs, encoding="utf-8")

                # Install IDE tools with inline special key & sync-models preservation
                special_key = 'nr_hub_yaml_"\\line'
                configure.configure_continue("install", special_key, catalog, "", True)
                configure.configure_roo("install", special_key, catalog, "", False)
                configure.configure_cline("install", special_key, catalog, "", True)
                configure.configure_cursor("install", catalog, "")

                cont_txt = (home / ".continue" / "config.yaml").read_text(encoding="utf-8")
                self.assertIn("Local Ollama", cont_txt)
                self.assertIn("model: gpt-6.2-sol", cont_txt)
                self.assertNotIn("claude-opus-5-5", cont_txt)
                self.assertEqual(configure._extract_continue_inline_key(cont_txt), special_key)

                # Sync-models preserves inline key without api_key passed
                configure.configure_continue("sync-models", "", catalog, "", False)
                cont_sync = (home / ".continue" / "config.yaml").read_text(encoding="utf-8")
                self.assertEqual(configure._extract_continue_inline_key(cont_sync), special_key)

                roo_data = json.loads((home / ".normahub/profiles/roo-code-settings.json").read_text())
                nh_roo = roo_data["providerProfiles"]["apiConfigs"]["NormaHub"]
                self.assertEqual(nh_roo["openAiBaseUrl"], "https://api.normahub.cc/v1")
                self.assertEqual(nh_roo["openAiModelId"], "gpt-6.2-sol")
                self.assertEqual(nh_roo["openAiApiKey"], "${NORMAHUB_API_KEY}")

                gs = json.loads((home / ".cline/data/globalState.json").read_text())
                self.assertEqual(gs["customSetting"], "keep-me")
                self.assertEqual(gs["openAiApiKey"], special_key)
                self.assertEqual(gs["openAiBaseUrl"], "https://api.normahub.cc/v1")

                cur = json.loads((home / ".normahub/profiles/cursor-normahub.json").read_text())
                self.assertEqual(cur["overrideOpenAIBaseUrl"], "https://api.normahub.cc/v1")
                self.assertNotIn(special_key, json.dumps(cur))

                # Uninstall & restore
                configure.configure_continue("uninstall", "", [], "", False)
                configure.configure_roo("uninstall", "", [], "", False)
                configure.configure_cline("uninstall", "", [], "", False)
                configure.configure_cursor("uninstall", [], "")

                self.assertNotIn("api.normahub.cc", (home / ".continue/config.yaml").read_text())
                self.assertIn("Local Ollama", (home / ".continue/config.yaml").read_text())
                self.assertFalse((home / ".normahub/profiles/roo-code-settings.json").exists())
                self.assertFalse((home / ".normahub/profiles/cursor-normahub.json").exists())
                self.assertEqual(
                    json.loads((home / ".cline/data/globalState.json").read_text()),
                    {"customSetting": "keep-me"},
                )

                configure.configure_continue("restore", "", [], "", False)
                configure.configure_cline("restore", "", [], "", False)
                self.assertEqual((home / ".continue/config.yaml").read_text(encoding="utf-8"), orig_yaml)
                self.assertEqual((home / ".cline/data/globalState.json").read_text(encoding="utf-8"), orig_gs)
            finally:
                for k, v in old_env.items():
                    if v is None:
                        os.environ.pop(k, None)
                    else:
                        os.environ[k] = v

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
