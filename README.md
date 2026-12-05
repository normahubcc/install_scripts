<p align="center">
  <a href="https://normahub.cc">
    <img src="https://raw.githubusercontent.com/normahubcc/.github/main/docs/images/logo.png" alt="NormaHub" width="120" />
  </a>
</p>

# NormaHub Setup Scripts

[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg?style=flat-square)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Linux_|_macOS_|_Windows-blue.svg?style=flat-square)](#требования)
[![NormaHub API](https://img.shields.io/badge/API-normahub.cc-6366f1.svg?style=flat-square)](https://normahub.cc)

Скрипты быстрой настройки подключения AI-инструментов (Claude Code, Codex, OpenCode) к [NormaHub API](https://normahub.cc).

## Быстрый старт

Нужен API-ключ NormaHub. Получить его можно в [личном кабинете](https://normahub.cc).

### Linux/macOS

```bash
# Claude Code: только модели Claude
chmod +x install_claude.sh && ./install_claude.sh

# Codex: GPT, DeepSeek, Qwen и другие модели, кроме Claude
chmod +x install_codex.sh && ./install_codex.sh

# OpenCode: все доступные модели
chmod +x install_opencode.sh && ./install_opencode.sh
```

### Windows

```cmd
REM Claude Code: только модели Claude
install_claude.bat

REM Codex: GPT, DeepSeek, Qwen и другие модели, кроме Claude
install_codex.bat

REM OpenCode: все доступные модели
install_opencode.bat
```

Каждый скрипт запросит API-ключ скрытым вводом. После завершения перезапустите соответствующий AI-инструмент.

Ключ можно передать без интерактива через переменную окружения, а сначала — посмотреть, что скрипт собирается изменить:

```bash
# ничего не пишет, не ходит в сеть и не требует ключа
./install_claude.sh --dry-run

NORMAHUB_API_KEY=ваш-ключ ./install_claude.sh
```

`--help` печатает справку. Неизвестные аргументы отклоняются с кодом возврата 2 и ничего не меняют.

### Диагностика сети и шлюза NormaHub

Перед настройкой или при проверке качества сетевого соединения запустите экспресс-диагностику (DNS-резолвинг, TCP-коннект, TLS handshake, доступность API и проверка баланса):

```bash
# Linux / macOS
chmod +x check_normahub.sh && ./check_normahub.sh

# ключ для проверки авторизации и баланса — через переменную окружения
NORMAHUB_API_KEY=ваш-ключ ./check_normahub.sh

# Windows (Command Prompt / PowerShell)
check_normahub.bat [ВАШ_API_КЛЮЧ]
```

Передать ключ аргументом (`./check_normahub.sh ВАШ_КЛЮЧ`) по-прежнему можно, но скрипт
предупредит: аргументы видны в списке процессов и в истории команд оболочки. Для самой
проверки ключ отправляется в `curl` через stdin и в списке процессов не появляется.

## Что выбрать

| Инструмент | Модели | Платформы |
| --- | --- | --- |
| Claude Code | Только Claude | Linux, macOS, Windows |
| Codex | Все модели, кроме Claude | Linux, macOS, Windows |
| OpenCode | Все доступные модели | Linux, macOS, Windows |

## Требования

### Linux/macOS

- `curl`
- `python3`
- Установленный целевой AI-инструмент
- `bash` и `shellcheck` — только для локального запуска проверок (см. «Проверки»)

### Windows

- PowerShell 5.0 или выше
- Установленный целевой AI-инструмент

## Подробности

### Как работает установка

Каждый скрипт:

1. Запрашивает API-ключ без отображения в терминале (или берёт его из `NORMAHUB_API_KEY`).
2. Загружает каталог моделей с NormaHub API.
3. Отбирает модели, совместимые с выбранным инструментом.
4. Записывает URL API, ключ, модель по умолчанию и каталог моделей в конфигурацию.
5. Ограничивает права доступа к конфигурационным файлам на Linux/macOS.
6. Пишет конфигурацию атомарно: файл создаётся рядом и подменяется целиком, поэтому
   сбой, Ctrl-C или заполненный диск не оставят обрезанный `settings.json`.

С `--dry-run` шаги 1–5 не выполняются: скрипт только печатает целевые пути и выходит.

### Файлы конфигурации

- Claude Code: `~/.claude/settings.json`
- Codex: `~/.codex/config.toml`
- OpenCode: `~/.config/opencode/opencode.json`

Пути можно изменить переменными окружения:

- Claude Code: `CLAUDE_CONFIG_DIR`
- Codex: `CODEX_HOME`
- OpenCode: `OPENCODE_CONFIG_DIR`

### Что настраивается

#### Claude Code

```json
{
  "env": {
    "ANTHROPIC_BASE_URL": "https://api.normahub.cc",
    "ANTHROPIC_AUTH_TOKEN": "ваш-ключ",
    "CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY": "1",
    "CLAUDE_CODE_DISABLE_1M_CONTEXT": "1"
  },
  "model": "claude-opus-4-6"
}
```

#### Codex

```toml
model = "модель-по-умолчанию"
model_provider = "normahub"
model_catalog_json = "/путь/к/каталогу.json"

[model_providers.normahub]
name = "NormaHub"
base_url = "https://api.normahub.cc/v1"
wire_api = "responses"
experimental_bearer_token = "ваш-ключ"
```

#### OpenCode

```json
{
  "$schema": "https://opencode.ai/config.json",
  "model": "normahub/модель-по-умолчанию",
  "provider": {
    "normahub": {
      "npm": "@ai-sdk/openai-compatible",
      "apiKey": "ваш-ключ",
      "baseURL": "https://api.normahub.cc/v1"
    },
    "normahub-anthropic": {
      "npm": "@ai-sdk/anthropic",
      "apiKey": "ваш-ключ",
      "baseURL": "https://api.normahub.cc/v1"
    }
  }
}
```

### Безопасность

- API-ключ хранится локально в конфигурационном файле с правами `600`.
- Ввод ключа скрыт в терминале, а после Ctrl-C или ошибки ввод терминала восстанавливается.
- Ключ можно не вводить интерактивно: `NORMAHUB_API_KEY` читается без эха и без истории команд.
- Скрипты учитывают существующую конфигурацию перед обновлением и отказываются перезаписывать
  повреждённый JSON/TOML.
- Скрипты не требуют root и пишут только в каталог конфигурации инструмента (путь задаётся
  `CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `OPENCODE_CONFIG_DIR`). Права существующего каталога не меняются.
- Загрузка каталога идёт только по HTTPS (`--proto '=https' --proto-redir '=https'`) с таймаутами;
  JSON от прокси-заглушки или captive portal отклоняется с понятной ошибкой, а не трейсбеком.
- Windows-версии используют PowerShell `SecureString`; путь к `.bat` передаётся в PowerShell через
  переменную окружения, поэтому кавычка или апостроф в пути не ломают запуск.

### Устранение неполадок

**`curl is required` или `python3 is required`**

Установите недостающую утилиту через пакетный менеджер системы.

**`failed to download` моделей**

Проверьте подключение к интернету и доступность `https://api.normahub.cc`.

**`API key cannot be empty`**

Повторите запуск и введите API-ключ. При вводе символы не отображаются.

**`could not read the API key from stdin`**

Скрипт запущен без терминала и без ключа. Задайте `NORMAHUB_API_KEY` или запустите его
интерактивно; поддерживается и передача ключа через stdin (`echo "$KEY" | ./install_claude.sh`).

**`failed to download` и следом `invalid model catalog`**

Ответ не является JSON — обычно это captive portal, VPN-заглушка или блокировка на стороне
провайдера. Проверьте `./check_normahub.sh`.

**Конфигурация не применяется**

Полностью перезапустите инструмент и проверьте права доступа к конфигурационному файлу.

## Проверки

```bash
shellcheck --severity=style -s sh *.sh tests/run.sh tests/bin/curl
bash -n install_claude.sh    # и остальные скрипты
sh -n install_claude.sh
sh tests/run.sh              # офлайн-тесты: без сети, без root, во временном HOME
```

`tests/run.sh` подменяет `curl` (`tests/bin/curl`) и каталог моделей
(`tests/fixtures/catalog.json`), поэтому работает без доступа к `api.normahub.cc` и без
настоящего ключа. CI (`.github/workflows/ci.yml`) выполняет shellcheck, `bash -n`/`sh -n`
и этот набор тестов.

## Поддержка

- NormaHub: [normahub.cc](https://normahub.cc)
- Issues: [GitHub Issues](../../issues)

## Лицензия

Скрипты предоставляются «как есть» для автоматизации настройки AI-инструментов с NormaHub.
