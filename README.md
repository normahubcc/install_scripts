<p align="right"><strong>English</strong> · <a href="./README.ru.md">Русский</a></p>

<picture>
  <source
    media="(prefers-color-scheme: dark)"
    srcset="docs/assets/hero-dark.svg"
  >
  <source
    media="(prefers-color-scheme: light)"
    srcset="docs/assets/hero-light.svg"
  >
  <img alt="Norma install_scripts" src="docs/assets/hero-light.svg">
</picture>

[![License: MIT](https://img.shields.io/badge/license-MIT-16a34a.svg?style=flat-square)](LICENSE)
[![Shell](https://img.shields.io/badge/shell-POSIX_sh_%2B_PS_5.1-7B48E8.svg?style=flat-square)](#quick-start)
[![Docs](https://img.shields.io/badge/docs-normahub.cc%2Fdocs-7B48E8.svg?style=flat-square)](https://normahub.cc/docs)

Zero-dependency POSIX `sh` and Windows PowerShell installers that configure 7 AI coding tools and IDE clients for [Norma API](https://normahub.cc) (`https://api.normahub.cc`), paired with read-only config and TLS diagnostics.

## Quick Start

### 1. Create an API key

Generate a key in the [Norma dashboard](https://normahub.cc/dashboard). You do not need to put your key into the download command: each installer prompts with hidden input or reads `NORMAHUB_API_KEY` from the environment.

### 2. Install for your OS

#### Linux and macOS

Run the single-client script or group target you need:

| Client | Install command |
| --- | --- |
| **Claude Code** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_claude.sh \| sh` |
| **OpenAI Codex CLI** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_codex.sh \| sh` |
| **OpenCode** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_opencode.sh \| sh` |
| **Continue** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_continue.sh \| sh` |
| **Roo Code** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_roo.sh \| sh` |
| **Cline** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_cline.sh \| sh` |
| **Cursor** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_cursor.sh \| sh` |
| **CLI trio** (`claude`, `codex`, `opencode`) | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install.sh \| sh` |
| **All IDE profiles** (`continue`, `roo`, `cline`, `cursor`) | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install.sh \| sh -s -- --tool ide` |
| **All 7 clients** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install.sh \| sh -s -- --tool everything` |

Preview file paths and planned changes without writing files or making network calls using `--dry-run`:

```bash
curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install.sh | sh -s -- --dry-run --tool claude
```

#### Windows 10/11 (PowerShell 5.1+ or pwsh 7+)

Clone the repository or download the archive, then run the matching `.bat` wrapper (`install_claude.bat`, `install_codex.bat`, `install_opencode.bat`, `install_continue.bat`, `install_roo.bat`, `install_cline.bat`, `install_cursor.bat`) or invoke `install.ps1` directly:

```powershell
git clone https://github.com/normahub/install_scripts.git
cd install_scripts
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Tool claude
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Tool everything
```

### 3. Finish setup and verify

- Claude Code writes `~/.claude/settings.json` with `0600` permissions; restart `claude` after setup.
- Codex CLI, OpenCode, and Continue default to reading `NORMAHUB_API_KEY` from the environment. Pass `--inline-key` (`-InlineKey` on Windows) to store the token directly inside a `0600` or user-only NTFS ACL config file instead:

```bash
export NORMAHUB_API_KEY="your_api_key"

# Or store inline in the protected config file:
curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_codex.sh | sh -s -- --inline-key
```

- Roo Code, Cline, and Cursor write ready-to-import profiles to `~/.normahub/profiles/` (`%USERPROFILE%\.normahub\profiles\` on Windows). For Cline with `--inline-key` / `-InlineKey`, `~/.cline/data/globalState.json` is also updated. In Cursor, set base URL `https://api.normahub.cc/v1` and your API key under **Settings > Models**.

Verify TLS, proxy behavior, model catalog reachability, and local config hygiene with one read-only command:

```bash
curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/doctor.sh | sh
```

### Checksum verification and pinned release

Instead of piping `master` directly, you can clone or fetch tag [`v1.0.0`](https://github.com/normahub/install_scripts/releases/tag/v1.0.0) and verify `SHA256SUMS` before running ([SECURITY.md](SECURITY.md)):

```bash
TAG=v1.0.0
curl -fsSLO "https://github.com/normahub/install_scripts/releases/download/${TAG}/SHA256SUMS"
curl -fsSLO "https://raw.githubusercontent.com/normahub/install_scripts/${TAG}/install.sh"
grep "install.sh" SHA256SUMS | sha256sum -c -
sh install.sh --dry-run --tool everything
```

## Supported Clients (7)

| `--tool` | Client | Written config or profile path |
| --- | --- | --- |
| `claude` | Claude Code | `~/.claude/settings.json` (`ANTHROPIC_AUTH_TOKEN`) |
| `codex` | OpenAI Codex | `~/.codex/config.toml` (`env_key`, optional `0600`) |
| `opencode` | OpenCode | `~/.config/opencode/opencode.jsonc` (`{env:...}`) |
| `continue` | Continue | `~/.continue/config.yaml` (`secrets`, optional `0600`) |
| `roo` | Roo Code | `~/.normahub/profiles/roo-code-settings.json` |
| `cline` | Cline | `~/.normahub/profiles/cline-openai-compatible.json` |
| `cursor` | Cursor | `~/.normahub/profiles/cursor-normahub.json` |

For native VS Code and Cursor `BYOK` integration stored in OS `SecretStorage`, see [normahub-vscode-extension](https://github.com/normahub/normahub-vscode-extension).

## Diagnostics (`doctor.sh` / `doctor.ps1`)

<picture>
  <source
    media="(prefers-color-scheme: dark)"
    srcset="docs/assets/doctor-dark.svg"
  >
  <source
    media="(prefers-color-scheme: light)"
    srcset="docs/assets/doctor-light.svg"
  >
  <img alt="Norma Doctor output" src="docs/assets/doctor-light.svg">
</picture>

The doctor script checks DNS resolution, TLS/SSL handshakes, proxy settings, `/health`, `/api/v1/public/models`, authenticated `/v1/models` responses (`401`/`402`/`403`/`429`), and common misconfigurations such as adding `/v1` to Claude Code endpoints:

```bash
./doctor.sh              # or ./check_normahub.sh
./doctor.sh --json       # machine-readable output without secrets
check_normahub.bat       # Windows (-Json / -Help)
```

## CLI Flags and Security Model

- `--dry-run` (`-DryRun`): prints target paths and actions without network calls or disk writes.
- `--model <id>` (`-Model <id>`): pins the default model for a client.
- `--inline-key` (`-InlineKey`): stores the key in a `0600` config or user-scoped Windows ACL instead of an env var.
- `--sync-models` (`-SyncModels`): refreshes client model lists from the catalog without re-entering a key.
- `--api-key-file <path>` / `--api-key-stdin`: passes keys safely in CI without exposing secrets in shell history or `ps`.
- `--uninstall` / `--restore`: removes Norma config blocks or restores the latest backup.

Endpoint path rule: Claude Code and `normahub-anthropic` in OpenCode require `https://api.normahub.cc` without `/v1`, while Codex, OpenAI-compatible OpenCode, Continue, Roo Code, Cline, and Cursor use `https://api.normahub.cc/v1`. Because Cursor does not support safe project-level secret imports, the installer writes only the non-secret reference file `cursor-normahub.json`.

## Local Development and Checks

```bash
python3 scripts/build.py --check
sha256sum -c SHA256SUMS
shellcheck --severity=style -s sh src/unix/common.sh src/unix/doctor.sh \
  install*.sh doctor.sh check_normahub.sh tests/run.sh tests/bin/curl
ruff check src/unix/configure.py scripts/build.py tests/test_configure.py
python3 -m unittest discover -s tests -p 'test_*.py' -v
sh tests/run.sh && bash tests/run.sh && busybox sh tests/run.sh
```

[MIT License](LICENSE) · [Norma Docs](https://normahub.cc/docs)

## Related Norma Open-Source Tools

- [`mcpsheriff`](https://github.com/normahub/mcpsheriff): zero-LLM offline security auditor for MCP servers, IDE configs (`Claude Code`, `Cursor`, `Zed`, `Cline`, `Windsurf`), AI skills, and hooks (`uvx mcpsheriff scan`).
- [`1c-bsl-ai-copilot`](https://github.com/normahub/1c-bsl-ai-copilot): 18 offline MCP tools and AI assistant for 1C:Enterprise, BSL, and 1C:EDT with client-side DLP (`npx -y @normahub/1c-copilot-mcp@2.0.0`).
