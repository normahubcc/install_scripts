<p align="right"><a href="./README.md">English</a> · <strong>Русский</strong></p>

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
[![Shell](https://img.shields.io/badge/shell-POSIX_sh_%2B_PS_5.1-7B48E8.svg?style=flat-square)](#быстрый-старт-за-3-шага)
[![Docs](https://img.shields.io/badge/docs-normahub.cc%2Fdocs-7B48E8.svg?style=flat-square)](https://normahub.cc/docs)

Автономные POSIX `sh` и PowerShell-установщики для подключения 7 AI-ассистентов и IDE к шлюзу [Norma](https://normahub.cc) (`https://api.normahub.cc`), а также read-only диагностика сети и локальных конфигов.

## Быстрый старт за 3 шага

### Шаг 1. Получите API-ключ

Выпустите ключ в [личном кабинете Norma](https://normahub.cc/dashboard). Вставлять ключ в команду скачивания не нужно: установщик запросит его со скрытым вводом или прочитает переменную окружения `NORMAHUB_API_KEY`.

### Шаг 2. Запустите установщик под вашу ОС

#### Linux и macOS

| Клиент | Команда установки |
| --- | --- |
| **Claude Code** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_claude.sh \| sh` |
| **OpenAI Codex CLI** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_codex.sh \| sh` |
| **OpenCode** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_opencode.sh \| sh` |
| **Continue** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_continue.sh \| sh` |
| **Roo Code** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_roo.sh \| sh` |
| **Cline** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_cline.sh \| sh` |
| **Cursor** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_cursor.sh \| sh` |
| **CLI-тройка** (`claude`, `codex`, `opencode`) | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install.sh \| sh` |
| **Все IDE** (`continue`, `roo`, `cline`, `cursor`) | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install.sh \| sh -s -- --tool ide` |
| **Все 7 клиентов сразу** | `curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install.sh \| sh -s -- --tool everything` |

Чтобы заранее увидеть план без записи файлов и сетевых запросов, добавьте флаг `--dry-run`:

```bash
curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install.sh | sh -s -- --dry-run --tool claude
```

#### Windows 10/11 (PowerShell 5.1+ или pwsh 7+)

Клонируйте репозиторий или скачайте ZIP, после чего запустите нужный `.bat`-файл (`install_claude.bat`, `install_codex.bat`, `install_opencode.bat`, `install_continue.bat`, `install_roo.bat`, `install_cline.bat`, `install_cursor.bat`) или вызовите `install.ps1`:

```powershell
git clone https://github.com/normahub/install_scripts.git
cd install_scripts
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Tool claude
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Tool everything
```

### Шаг 3. Проверьте подключение

- Claude Code записывает `~/.claude/settings.json` с правами `0600`; после установки перезапустите `claude`.
- Codex CLI, OpenCode и Continue по умолчанию читают переменную окружения `NORMAHUB_API_KEY`. Флаг `--inline-key` (`-InlineKey` на Windows) сохраняет ключ напрямую в файл с правами `0600` (или user-only NTFS ACL):

```bash
export NORMAHUB_API_KEY="ваш_ключ"

# Либо сохранить ключ сразу в защищённый конфиг:
curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/install_codex.sh | sh -s -- --inline-key
```

- Roo Code, Cline и Cursor сохраняют профили в `~/.normahub/profiles/` (на Windows в `%USERPROFILE%\.normahub\profiles\`). Для Cline при запуске с `--inline-key` также обновляется `~/.cline/data/globalState.json`. В Cursor укажите базовый URL `https://api.normahub.cc/v1` и ключ в разделе **Settings > Models**.

Проверка DNS, TLS, каталога моделей и локальных конфигов выполняется одной read-only командой:

```bash
curl -fsSL https://raw.githubusercontent.com/normahub/install_scripts/master/doctor.sh | sh
```

### Закреплённый релиз и проверка SHA-256

Для воспроизводимой установки без отслеживания `master` используйте тег [`v1.0.0`](https://github.com/normahub/install_scripts/releases/tag/v1.0.0) и сверяйте контрольные суммы перед запуском ([SECURITY.md](SECURITY.md)):

```bash
TAG=v1.0.0
curl -fsSLO "https://github.com/normahub/install_scripts/releases/download/${TAG}/SHA256SUMS"
curl -fsSLO "https://raw.githubusercontent.com/normahub/install_scripts/${TAG}/install.sh"
grep "install.sh" SHA256SUMS | sha256sum -c -
sh install.sh --dry-run --tool everything
```

## Поддерживаемые клиенты (7)

| `--tool` | Клиент | Куда пишется конфиг или профиль |
| --- | --- | --- |
| `claude` | Claude Code | `~/.claude/settings.json` (`ANTHROPIC_AUTH_TOKEN`) |
| `codex` | OpenAI Codex | `~/.codex/config.toml` (`env_key`, опционально `0600`) |
| `opencode` | OpenCode | `~/.config/opencode/opencode.jsonc` (`{env:...}`) |
| `continue` | Continue | `~/.continue/config.yaml` (`secrets`, опционально `0600`) |
| `roo` | Roo Code | `~/.normahub/profiles/roo-code-settings.json` |
| `cline` | Cline | `~/.normahub/profiles/cline-openai-compatible.json` |
| `cursor` | Cursor | `~/.normahub/profiles/cursor-normahub.json` |

Для нативной интеграции с VS Code и Cursor через системное хранилище `SecretStorage` доступно расширение [normahub-vscode-extension](https://github.com/normahub/normahub-vscode-extension).

## Диагностика (`doctor.sh` / `doctor.ps1`)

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

Утилита проверяет прокси, DNS, TLS/SSL, `/health`, каталог `/api/v1/public/models`, ключ на `/v1/models` (`401`/`402`/`403`/`429`) и частые ошибки вроде лишнего `/v1` в Claude/OpenCode:

```bash
./doctor.sh              # или ./check_normahub.sh
./doctor.sh --json       # машиночитаемый отчёт без секретов
check_normahub.bat       # Windows (-Json / -Help)
```

## Флаги и безопасность

- `--dry-run` (`-DryRun`): выводит план и пути без сетевых вызовов и записи на диск.
- `--model <id>` (`-Model <id>`): фиксирует модель для выбранного клиента.
- `--inline-key` (`-InlineKey`): сохраняет ключ в конфиг с правами `0600` (или user ACL) вместо переменной среды.
- `--sync-models` (`-SyncModels`): обновляет список моделей без повторного ввода ключа.
- `--api-key-file <path>` / `--api-key-stdin`: передача ключа в CI без попадания в историю команд и `ps`.
- `--uninstall` / `--restore`: удаление блоков Norma и откат сохранённой резервной копии.

Правило слэша `/v1`: Claude Code и профиль `normahub-anthropic` в OpenCode используют `https://api.normahub.cc` без `/v1`. Codex, OpenAI-совместимый профиль OpenCode, Continue, Roo Code, Cline и Cursor используют `https://api.normahub.cc/v1`. Поскольку Cursor не поддерживает безопасный импорт секретов из файла проекта, установщик создаёт только справочный манифест `cursor-normahub.json`.

## Разработка и проверки

```bash
python3 scripts/build.py --check
sha256sum -c SHA256SUMS
shellcheck --severity=style -s sh src/unix/common.sh src/unix/doctor.sh \
  install*.sh doctor.sh check_normahub.sh tests/run.sh tests/bin/curl
ruff check src/unix/configure.py scripts/build.py tests/test_configure.py
python3 -m unittest discover -s tests -p 'test_*.py' -v
sh tests/run.sh && bash tests/run.sh && busybox sh tests/run.sh
```

[Лицензия MIT](LICENSE) · [Документация Norma](https://normahub.cc/docs)

## Другие open-source инструменты Norma

- [`mcpsheriff`](https://github.com/normahub/mcpsheriff): офлайн-аудитор безопасности MCP-серверов, IDE-конфигов (`Claude Code`, `Cursor`, `Zed`, `Cline`, `Windsurf`), скиллов и хуков (`uvx mcpsheriff scan`).
- [`1c-bsl-ai-copilot`](https://github.com/normahub/1c-bsl-ai-copilot): 18 локальных офлайн MCP-инструментов и AI-помощник для 1С:Предприятие, BSL и 1C:EDT с клиентским DLP (`npx -y @normahub/1c-copilot-mcp@2.0.0`).
