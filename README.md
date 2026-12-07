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

Автономные POSIX `sh` и PowerShell-установщики для подключения `7`
AI-ассистентов и IDE к единому шлюзу [Norma](https://normahub.cc)
(`https://api.normahub.cc`), плюс read-only диагностика сети и конфигов.

## Быстрый старт за 3 шага

### Шаг 1. Получите API-ключ

Выпустите ключ в [личном кабинете Norma](https://normahub.cc/dashboard).

> [!NOTE]
> **Ключ не нужно вставлять в саму команду.** Установщик сам запросит его со
> скрытым вводом при запуске (либо автоматически прочитает из переменной
> окружения `NORMAHUB_API_KEY`).

### Шаг 2. Выберите свою ОС и запустите 1 команду

#### Linux / macOS

Запустите готовую однострочную команду для нужного инструмента:

| Клиент | Команда установки |
| --- | --- |
| **Claude Code** | `curl -fsSL https://raw.githubusercontent.com/normahubcc/install_scripts/master/install_claude.sh \| sh` |
| **OpenAI Codex CLI** | `curl -fsSL https://raw.githubusercontent.com/normahubcc/install_scripts/master/install_codex.sh \| sh` |
| **OpenCode** | `curl -fsSL https://raw.githubusercontent.com/normahubcc/install_scripts/master/install_opencode.sh \| sh` |
| **Continue** | `curl -fsSL https://raw.githubusercontent.com/normahubcc/install_scripts/master/install_continue.sh \| sh` |
| **Roo Code** | `curl -fsSL https://raw.githubusercontent.com/normahubcc/install_scripts/master/install_roo.sh \| sh` |
| **Cline** | `curl -fsSL https://raw.githubusercontent.com/normahubcc/install_scripts/master/install_cline.sh \| sh` |
| **Cursor** | `curl -fsSL https://raw.githubusercontent.com/normahubcc/install_scripts/master/install_cursor.sh \| sh` |
| **CLI-тройка** (`claude`, `codex`, `opencode`) | `curl -fsSL https://raw.githubusercontent.com/normahubcc/install_scripts/master/install.sh \| sh` |
| **Все IDE** (`continue`, `roo`, `cline`, `cursor`) | `curl -fsSL https://raw.githubusercontent.com/normahubcc/install_scripts/master/install.sh \| sh -s -- --tool ide` |
| **Все 7 клиентов сразу** | `curl -fsSL https://raw.githubusercontent.com/normahubcc/install_scripts/master/install.sh \| sh -s -- --tool everything` |

> [!TIP]
> Чтобы сначала увидеть план без записи файлов и сетевых запросов, добавьте
> флаг `--dry-run`:

```bash
curl -fsSL https://raw.githubusercontent.com/normahubcc/install_scripts/master/install.sh | sh -s -- --dry-run --tool claude
```

#### Windows (10/11, PowerShell 5.1+ или pwsh 7+)

1. Скачайте скрипты: нажмите **Code -> Download ZIP** на GitHub и распакуйте
   архив **или** выполните `git clone`:

   ```powershell
   git clone https://github.com/normahubcc/install_scripts.git
   cd install_scripts
   ```

2. Самый простой способ — двойной клик в Проводнике по нужному `.bat`-файлу:
   `install_claude.bat`, `install_codex.bat`, `install_opencode.bat`,
   `install_continue.bat`, `install_roo.bat`, `install_cline.bat` или
   `install_cursor.bat` (обёртки сами запускают PowerShell с обходом
   `ExecutionPolicy`).
3. Альтернатива для терминала PowerShell:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\install.ps1 -Tool claude
   powershell -ExecutionPolicy Bypass -File .\install.ps1 -Tool all
   powershell -ExecutionPolicy Bypass -File .\install.ps1 -Tool ide
   powershell -ExecutionPolicy Bypass -File .\install.ps1 -Tool everything
   ```

### Шаг 3. Завершите подключение и проверьте работу

- **Claude Code:** настройки (`~/.claude/settings.json`, права `0600`) и
  онбординг прописываются автоматически — просто перезапустите `claude`.
- **Codex CLI, OpenCode, Continue:** по умолчанию конфиги используют
  переменную среды `NORMAHUB_API_KEY`. Если не хотите добавлять её в оболочку,
  передайте флаг `--inline-key` (`-InlineKey` на Windows), чтобы записать ключ
  напрямую в защищённый файл (`chmod 0600` / user-only NTFS ACL):

  ```bash
  # Вариант A: задать переменную среды (добавьте в ~/.zshrc или ~/.bashrc)
  export NORMAHUB_API_KEY="ваш_ключ"

  # Вариант B: сохранить ключ сразу в конфиг (без env-переменной)
  curl -fsSL https://raw.githubusercontent.com/normahubcc/install_scripts/master/install_codex.sh | sh -s -- --inline-key
  ```

  ```powershell
  # Windows: задать переменную среды (после этого откройте новый терминал)
  setx NORMAHUB_API_KEY "ваш_ключ"
  ```

- **Roo Code, Cline, Cursor:** готовые профили сохраняются в
  `~/.normahub/profiles/` (на Windows — `%USERPROFILE%\.normahub\profiles\`;
  для Cline при запуске с `--inline-key` / `-InlineKey` также обновляется
  `~/.cline/data/globalState.json`). Откройте настройки расширения и импортируйте
  профиль, а в **Cursor** укажите базовый URL `https://api.normahub.cc/v1` и
  свой ключ в *Settings -> Models*.

Проверка подключения, TLS, каталога моделей и локальных конфигов в 1 команду:

```bash
# Linux / macOS без клонирования репозитория
curl -fsSL https://raw.githubusercontent.com/normahubcc/install_scripts/master/doctor.sh | sh

# Из локальной папки репозитория
./doctor.sh              # Linux / macOS
check_normahub.bat       # Windows
```

### Безопасная установка с проверкой SHA256SUMS

Если не хотите запускать скрипты напрямую через `curl | sh`, проверьте
контрольные суммы перед установкой ([SECURITY.md](SECURITY.md)):

```bash
git clone https://github.com/normahubcc/install_scripts.git
cd install_scripts
sha256sum -c SHA256SUMS
./install.sh --dry-run --tool everything
./install.sh --tool everything
```

---

## Поддерживаемые клиенты (`7`)

| `--tool` | Клиент | Куда пишется конфиг / профиль |
| --- | --- | --- |
| `claude` | Claude Code | `~/.claude/settings.json` (`ANTHROPIC_AUTH_TOKEN`) |
| `codex` | OpenAI Codex | `~/.codex/config.toml` (`env_key`, опц. `0600`) |
| `opencode` | OpenCode | `~/.config/opencode/opencode.jsonc` (`{env:...}`) |
| `continue` | Continue | `~/.continue/config.yaml` (`secrets`, опц. `0600`) |
| `roo` | Roo Code | `~/.normahub/profiles/roo-code-settings.json` |
| `cline` | Cline | `~/.normahub/profiles/cline-openai-compatible.json` |
| `cursor` | Cursor | `~/.normahub/profiles/cursor-normahub.json` |

Групповые цели: `all` (CLI-тройка: `claude`, `codex`, `opencode`), `ide`
(`continue`, `roo`, `cline`, `cursor`), `everything` (все `7` клиентов).

> [!TIP]
> **Используете VS Code?** Для нативного подключения в Copilot Chat и Agent Mode
> без ручной правки JSON поставьте официальное расширение
> [normahub-vscode-extension](https://github.com/normahubcc/normahub-vscode-extension).

---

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

Проверяет прокси, DNS, TLS/SSL, `/health`, каталог `/api/v1/public/models`,
ключ на `/v1/models` (`401`/`402`/`403`/`429`) и локальные конфиги всех
клиентов (включая типовую ошибку `/v1` в Claude/OpenCode/Continue/Cline):

```bash
./doctor.sh                      # или ./check_normahub.sh
./doctor.sh --json               # машиночитаемый отчёт без секретов
check_normahub.bat               # Windows (-Json / -Help)
```

---

## Полезные флаги, обновление моделей и откат

- `--dry-run` (`-DryRun`) — показать план и пути без сетевых вызовов и записи.
- `--model <id>` (`-Model <id>`) — зафиксировать модель для одного клиента.
- `--inline-key` (`-InlineKey`) — записать ключ в конфиг (`chmod 0600` / user
  NTFS ACL) вместо переменной окружения; для Cline при наличии обновляет также
  `~/.cline/data/globalState.json`.
- `--sync-models` (`-SyncModels`) — обновить списки моделей из живого каталога
  без повторного ввода ключа.
- `--api-key-file <path>` / `--api-key-stdin` — передача ключа в CI без истории
  команд и утечки в `ps`.
- `--uninstall` / `--restore` — удаление блоков Norma с автоматическим
  бэкапом и откатом последней сохранённой версии.

> [!NOTE]
> **Правило слэша `/v1` и безопасность среды**
>
> - **Claude Code** и `normahub-anthropic` в **OpenCode** используют
>   `https://api.normahub.cc` (**без** `/v1`).
> - **Codex**, **OpenAI-compatible OpenCode**, **Continue**, **Roo Code**,
>   **Cline** и **Cursor** используют `https://api.normahub.cc/v1` (**с** `/v1`).
> - Cursor не поддерживает безопасный импорт секретов из проекта — поэтому
>   установщик создаёт только справочный манифест `cursor-normahub.json`.

---

## Закреплённый релиз и проверка SHA-256

Для воспроизводимой установки без отслеживания `master` используйте тег
[`v1.0.0`](https://github.com/normahubcc/install_scripts/releases/tag/v1.0.0)
и сверяйте контрольные суммы скриптов перед запуском:

```bash
TAG=v1.0.0
curl -fsSLO "https://github.com/normahubcc/install_scripts/releases/download/${TAG}/SHA256SUMS"
curl -fsSLO "https://raw.githubusercontent.com/normahubcc/install_scripts/${TAG}/install.sh"
grep "install.sh" SHA256SUMS | sha256sum -c -
sh install.sh
```

---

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

---

## Другие open-source инструменты Norma

- **[mcpsheriff](https://github.com/normahubcc/mcpsheriff)** — офлайн-аудитор безопасности MCP-серверов, IDE-конфигов (`Claude Code`, `Cursor`, `Zed`, `Cline`, `Windsurf`), скиллов и хуков (`pip install mcpsheriff && mcpsheriff scan`).
- **[1C Copilot](https://github.com/normahubcc/1c-bsl-ai-copilot)** — 18 локальных офлайн MCP-инструментов и AI-помощник для 1С:Предприятие / BSL / 1C:EDT с клиентским DLP (`npx -y @normahub/1c-copilot-mcp@2.0.0`).
