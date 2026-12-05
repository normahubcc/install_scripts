<picture>
  <source
    media="(prefers-color-scheme: dark)"
    srcset="docs/assets/hero-dark.svg"
  >
  <source
    media="(prefers-color-scheme: light)"
    srcset="docs/assets/hero-light.svg"
  >
  <img alt="NormaHub install_scripts" src="docs/assets/hero-light.svg">
</picture>

[![License: MIT](https://img.shields.io/badge/license-MIT-16a34a.svg?style=flat-square)](LICENSE)
[![Shell](https://img.shields.io/badge/shell-POSIX_sh_%2B_PS_5.1-7B48E8.svg?style=flat-square)](#быстрый-старт)
[![Docs](https://img.shields.io/badge/docs-normahub.cc%2Fdocs-7B48E8.svg?style=flat-square)](https://normahub.cc/docs)

Автономные POSIX `sh` и PowerShell-установщики для подключения AI-ассистентов
и IDE к единому шлюзу [NormaHub](https://normahub.cc) (`https://api.normahub.cc`),
плюс read-only диагностика сети, TLS и локальных конфигов.

## Поддерживаемые клиенты (`7`)

| `--tool` | Клиент | Куда пишется конфиг / профиль |
| --- | --- | --- |
| `claude` | Claude Code | `~/.claude/settings.json` (`ANTHROPIC_AUTH_TOKEN`) |
| `codex` | OpenAI Codex | `~/.codex/config.toml` (`env_key`, опц. `0600`) |
| `opencode` | OpenCode | `~/.config/opencode/opencode.json` (`{env:...}`) |
| `continue` | Continue | `~/.continue/config.yaml` (`secrets`, опц. `0600`) |
| `roo` | Roo Code | `~/.normahub/profiles/roo-code-settings.json` |
| `cline` | Cline | `~/.normahub/profiles/cline-openai-compatible.json` |
| `cursor` | Cursor | `~/.normahub/profiles/cursor-normahub.json` |

Групповые цели: `all` (CLI-тройка: `claude`, `codex`, `opencode`), `ide` (`continue`,
`roo`, `cline`, `cursor`), `everything` (все `7` клиентов).

> [!TIP]
> **Используете VS Code?** Для нативного подключения в Copilot Chat и Agent Mode
> без ручной правки JSON поставьте официальное расширение
> [normahub-vscode-extension](https://github.com/normahubcc/normahub-vscode-extension).

---

## Быстрый старт

Получите API-ключ в [личном кабинете](https://normahub.cc/dashboard).

### Linux / macOS (`curl | sh` или с проверкой `SHA256SUMS`)

```bash
BASE="https://raw.githubusercontent.com/normahubcc/install_scripts/master"

# CLI-тройка (Claude Code, Codex CLI, OpenCode)
curl -fsSL "$BASE/install.sh" | sh

# Только IDE-клиенты или конкретный инструмент:
curl -fsSL "$BASE/install.sh" | sh -s -- --tool ide
curl -fsSL "$BASE/install_continue.sh" | sh
curl -fsSL "$BASE/install_roo.sh" | sh
curl -fsSL "$BASE/install_cline.sh" | sh
```

Рекомендуемая установка с проверкой контрольных сумм ([SECURITY.md](SECURITY.md)):

```bash
git clone https://github.com/normahubcc/install_scripts.git
cd install_scripts
sha256sum -c SHA256SUMS
./install.sh --dry-run --tool everything
./install.sh --tool everything
```

### Windows (PowerShell 5.1+ / pwsh 7+)

```powershell
.\install.ps1 -Tool all
.\install.ps1 -Tool ide
.\install.ps1 -Tool everything
```

Доступны также `.bat`-обёртки (`install_claude.bat`, `install_codex.bat`,
`install_opencode.bat`, `install_continue.bat`, `install_roo.bat`,
`install_cline.bat`, `install_cursor.bat`, `check_normahub.bat`), запускающие
`install.ps1 -File` без `Invoke-Expression`.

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
  <img alt="NormaHub Doctor output" src="docs/assets/doctor-light.svg">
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

## Флаги управления и жизненный цикл

- `--dry-run` (`-DryRun`) — показать план и пути без сетевых вызовов и записи.
- `--model <id>` (`-Model <id>`) — зафиксировать модель для одного клиента.
- `--inline-key` (`-InlineKey`) — записать ключ в конфиг (`chmod 0600` / user
  NTFS ACL) вместо переменной окружения; для Cline при наличии обновляет также
  `~/.cline/data/globalState.json`.
- `--sync-models` (`-SyncModels`) — обновить списки моделей из живого каталога
  без повторного ввода ключа.
- `--api-key-file <path>` / `--api-key-stdin` — передача ключа в CI без истории
  команд и утечки в `ps`.
- `--uninstall` / `--restore` — удаление блоков NormaHub с автоматическим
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

[Лицензия MIT](LICENSE) · [Документация NormaHub](https://normahub.cc/docs)
