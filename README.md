# NormaHub Setup Scripts

[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg?style=flat-square)](LICENSE)
[![Docs](https://img.shields.io/badge/docs-normahub.cc%2Fdocs-6366f1.svg?style=flat-square)](https://normahub.cc/docs)

Официальные автономные установщики и диагностика для подключения
**Claude Code**, **OpenAI Codex CLI** и **OpenCode** к шлюзу
[NormaHub](https://normahub.cc) (`https://api.normahub.cc`).

- Полная документация API: [normahub.cc/docs](https://normahub.cc/docs)
- Политика безопасности и проверка `SHA256SUMS`:
  [SECURITY.md](SECURITY.md)

---

## Быстрый старт

Получите API-ключ в [личном кабинете NormaHub](https://normahub.cc/dashboard).

### Linux / macOS (через `curl | sh` или локально)

```bash
BASE="https://raw.githubusercontent.com/normahubcc/install_scripts/master"

# Единый мастер (интерактивно выберет инструмент и считает ключ через /dev/tty)
curl -fsSL "$BASE/install.sh" | sh

# Или для конкретного инструмента:
curl -fsSL "$BASE/install_claude.sh" | sh
curl -fsSL "$BASE/install_codex.sh" | sh
curl -fsSL "$BASE/install_opencode.sh" | sh
```

Рекомендуемый способ с проверкой `SHA256SUMS`:

```bash
git clone https://github.com/normahubcc/install_scripts.git
cd install_scripts
sha256sum -c SHA256SUMS
./install.sh --dry-run
./install.sh
```

### Windows (PowerShell 5.1+ / pwsh 7+)

```powershell
# Нативный скрипт напрямую
.\install.ps1 -Tool all
.\install.ps1 -Tool claude
```

```cmd
REM Или через .bat-обёртки (вызывают install.ps1 -File без Invoke-Expression)
install_claude.bat
install_codex.bat
install_opencode.bat
```

---

## Флаги и сценарии использования

Все Unix-установщики (`install.sh`, `install_claude.sh`, `install_codex.sh`,
`install_opencode.sh`) и `install.ps1` поддерживают единый набор флагов:

- `--dry-run` (`-DryRun`) — показать пути и план изменений без сети и записи.
- `--model <id>` (`-Model <id>`) — зафиксировать конкретную модель (для одного
  инструмента).
- `--inline-key` (`-InlineKey`) — записать ключ прямо в конфиг Codex / OpenCode
  (права `0600`) вместо ссылки на `NORMAHUB_API_KEY`.
- `--sync-models` (`-SyncModels`) — обновить каталоги и устаревшие дефолтные
  модели без повторного ввода ключа.
- `--skip-verify` (`-SkipVerify`) — пропустить онлайн-проверку ключа через
  `GET /v1/models`.
- `--api-key-file <path>` (`-ApiKeyFile <path>`) — прочитать ключ из файла без
  сохранения в истории команд и без утечки в `ps`.
- `--api-key-stdin` — строго читать ключ из `stdin` (для CI/CD на Linux/macOS).
- `--uninstall` (`-Uninstall`) — аккуратно убрать секции NormaHub из конфигов.
- `--restore` (`-Restore`) — откатить последний сохранённый бэкап.

> [!NOTE] История оболочки (`bash` / `zsh`)
> Команда вида `NORMAHUB_API_KEY=секрет ./install.sh` **сохраняется** в
> истории команд оболочки. Для безопасной автоматизации используйте
> `read -rs NORMAHUB_API_KEY` + `export NORMAHUB_API_KEY`, интерактивный ввод
> без эха или `--api-key-file`.

---

## Диагностика (`doctor.sh` / `check_normahub.sh` / `doctor.ps1`)

Проверяет прокси, DNS, TCP/TLS (`ssl_verify_result`), `/health`, живой каталог
`/api/v1/public/models`, авторизацию ключа (`401`/`402`/`403`/`429`/`5xx`) и
типовые ошибки локальных конфигов (например, лишний `/v1` в Anthropic URL).

```bash
./doctor.sh                      # или ./check_normahub.sh
./doctor.sh --json               # отчёт без секретов для диагностики
check_normahub.bat               # Windows (поддерживает -Json и -Help)
```

---

## Что именно настраивается

### Claude Code

- Файлы: `~/.claude/settings.json` (`CLAUDE_CONFIG_DIR`),
  `~/.claude/cache/gateway-models.json` и `~/.claude.json`
  (`"hasCompletedOnboarding": true`).
- `ANTHROPIC_BASE_URL` задаётся **без** `/v1` (`https://api.normahub.cc`).
- Автоматически выбираются актуальные флагманы из живого каталога с `/v1/messages`
  для `model`, `ANTHROPIC_DEFAULT_OPUS_MODEL`, `ANTHROPIC_DEFAULT_SONNET_MODEL`
  и `ANTHROPIC_DEFAULT_HAIKU_MODEL` (устаревшая `ANTHROPIC_DEFAULT_FABLE_MODEL`
  очищается).

### OpenAI Codex CLI

- Файлы: `~/.codex/config.toml` и `~/.codex/normahub-models.json`
  (`CODEX_HOME`).
- Включаются только не-Claude текстовые модели с поддержкой `/v1/responses`;
  `input_modalities` заполняется строго по `capabilities.vision`.
- По умолчанию пишется `env_key = "NORMAHUB_API_KEY"` (с `--inline-key` —
  `experimental_bearer_token` с правами `0600`).
- Секции `# BEGIN NORMAHUB CODEX ...` обновляются атомарно и валидируются
  перед записью (включая pure-Python TOML-проверку при Python ниже `3.11`).

### OpenCode

- Файл: `$OPENCODE_CONFIG_DIR/opencode.json` (или `opencode.jsonc`, или
  `$XDG_CONFIG_HOME/opencode/opencode.json`).
- Используется официальная вложенная схема `provider.<name>.options`:

```json
{
  "$schema": "https://opencode.ai/config.json",
  "provider": {
    "normahub": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "NormaHub (OpenAI)",
      "options": {
        "baseURL": "https://api.normahub.cc/v1",
        "apiKey": "{env:NORMAHUB_API_KEY}"
      }
    },
    "normahub-anthropic": {
      "npm": "@ai-sdk/anthropic",
      "name": "NormaHub (Claude)",
      "options": {
        "baseURL": "https://api.normahub.cc",
        "apiKey": "{env:NORMAHUB_API_KEY}",
        "headers": {
          "Authorization": "Bearer {env:NORMAHUB_API_KEY}"
        }
      }
    }
  }
}
```

---

## Разработка и проверки

Корневые `install*.sh`, `doctor.sh`, `check_normahub.sh` и `SHA256SUMS`
генерируются детерминированно из `src/unix/` через `scripts/build.py`:

```bash
python3 scripts/build.py --check
shellcheck --severity=style -s sh src/unix/common.sh src/unix/doctor.sh \
  install.sh install_claude.sh install_codex.sh install_opencode.sh \
  doctor.sh check_normahub.sh tests/run.sh tests/bin/curl
ruff check src/unix/configure.py scripts/build.py tests/test_configure.py
python3 -m unittest discover -s tests -p 'test_*.py' -v
sh tests/run.sh
bash tests/run.sh
busybox sh tests/run.sh
sha256sum -c SHA256SUMS
```

## Лицензия

Проект распространяется по лицензии [MIT](LICENSE).
