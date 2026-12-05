# Политика безопасности `install_scripts`

## Проверка целостности скриптов перед запуском

Перед выполнением скачанных скриптов рекомендуется проверить контрольные
суммы из файла `SHA256SUMS` (особенно при установке через `curl | sh`):

```bash
git clone https://github.com/normahubcc/install_scripts.git
cd install_scripts
sha256sum -c SHA256SUMS
```

Для производства и CI используйте тегированные релизы вместо плавающих
веток и передавайте ключ через файл с правами `0600` (`--api-key-file`) или
переменную окружения `NORMAHUB_API_KEY` (экспортируемую без сохранения строки
с секретом в истории оболочки).

## Модель хранения секретов

- **Claude Code:** ключ сохраняется в `env.ANTHROPIC_AUTH_TOKEN` файла
  `~/.claude/settings.json` с правами `0600` (`umask 077` и NTFS ACL на
  Windows).
- **Codex CLI:** по умолчанию используется ссылка на переменную окружения
  `env_key = "NORMAHUB_API_KEY"`; запись ключа внутрь `config.toml`
  включается только явным флагом `--inline-key` (`-InlineKey`).
- **OpenCode:** по умолчанию используется ссылка `"{env:NORMAHUB_API_KEY}"`;
  запись ключа в `opencode.json` включается только с `--inline-key`.
- Все резервные копии создаются в `<config_dir>/.normahub-backups/` с
  правами `0600`.

## Сообщить об уязвимости

Не публикуйте секреты и PoC в публичных Issues. Используйте приватные
каналы связи с командой NormaHub через [normahub.cc](https://normahub.cc)
или GitHub Security Advisories репозитория.
