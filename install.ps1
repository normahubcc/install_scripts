<#
.SYNOPSIS
Configure Claude Code, Codex CLI, and OpenCode for the NormaHub gateway on Windows.

.DESCRIPTION
Compatible with Windows PowerShell 5.1+ and PowerShell 7+. Enforces TLS 1.2,
atomic temp-file writes, user-only NTFS ACLs, timestamped backups, live key
verification, and clean --Uninstall / --Restore support.
#>
[CmdletBinding()]
param(
    [ValidateSet("auto", "claude", "codex", "opencode", "all")]
    [string]$Tool = "auto",
    [string]$Model = "",
    [switch]$InlineKey,
    [switch]$SyncModels,
    [switch]$SkipVerify,
    [string]$ApiKeyFile = "",
    [switch]$DryRun,
    [switch]$Uninstall,
    [switch]$Restore,
    [Alias("h")]
    [switch]$Help
)

$ErrorActionPreference = "Stop"

$ApiUrl = "https://api.normahub.cc/api/v1/public/models"
$VerifyUrl = "https://api.normahub.cc/v1/models"
$AnthropicBaseUrl = "https://api.normahub.cc"
$OpenAiBaseUrl = "https://api.normahub.cc/v1"
$DocsUrl = "https://normahub.cc/docs"
$DashboardUrl = "https://normahub.cc/dashboard"

# Enforce TLS 1.2+ on Windows PowerShell 5.1.
[Net.ServicePointManager]::SecurityProtocol = (
    [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
)

function Show-Usage {
    @"
Usage: install.ps1 [-Tool auto|claude|codex|opencode|all] [OPTIONS]

Configures AI coding tools for the NormaHub gateway ($DocsUrl).

  -Tool NAME         target tool: claude, codex, opencode, or all (default: auto)
  -Model ID          pin a specific default model ID from the live catalog
  -InlineKey         store raw API key in Codex/OpenCode config (user-only ACL)
                     instead of env_key / {env:NORMAHUB_API_KEY}
  -SyncModels        refresh model catalogs without prompting for an API key
  -SkipVerify        skip live API key verification before writing configs
  -ApiKeyFile PATH   read the API key from a file without shell history
  -DryRun            print planned target paths and actions without writing
  -Uninstall         remove NormaHub entries while keeping other settings
  -Restore           restore the latest backup created by this installer
  -Help, -h          print this help and exit

API key lookup priority: -ApiKeyFile > `$env:NORMAHUB_API_KEY > masked Read-Host prompt.
"@
}

if ($Help) {
    Show-Usage
    exit 0
}

$Action = "install"
if ($Uninstall) { $Action = "uninstall" }
elseif ($Restore) { $Action = "restore" }
elseif ($SyncModels) { $Action = "sync-models" }

if ($Model -and ($Tool -eq "all" -or $Tool -eq "auto") -and -not $DryRun -and ($Action -eq "install" -or $Action -eq "sync-models")) {
    throw "-Model requires a specific -Tool (claude, codex, or opencode)."
}

function Get-ClaudePaths {
    $claudeDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME ".claude" }
    $claudeJson = if ($env:CLAUDE_CONFIG_DIR) { Join-Path $env:CLAUDE_CONFIG_DIR ".claude.json" } else { Join-Path $HOME ".claude.json" }
    return @{
        Dir = $claudeDir
        Settings = Join-Path $claudeDir "settings.json"
        Catalog = Join-Path (Join-Path $claudeDir "cache") "gateway-models.json"
        ClaudeJson = $claudeJson
        BackupDir = Join-Path $claudeDir ".normahub-backups"
    }
}

function Get-CodexPaths {
    $codexDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME ".codex" }
    return @{
        Dir = $codexDir
        Config = Join-Path $codexDir "config.toml"
        Catalog = Join-Path $codexDir "normahub-models.json"
        BackupDir = Join-Path $codexDir ".normahub-backups"
    }
}

function Get-OpenCodePaths {
    $ocDir = if ($env:OPENCODE_CONFIG_DIR) {
        $env:OPENCODE_CONFIG_DIR
    } elseif ($env:XDG_CONFIG_HOME) {
        Join-Path $env:XDG_CONFIG_HOME "opencode"
    } else {
        Join-Path (Join-Path $HOME ".config") "opencode"
    }
    $jsonPath = Join-Path $ocDir "opencode.json"
    $jsoncPath = Join-Path $ocDir "opencode.jsonc"
    $cfgPath = if ((Test-Path -LiteralPath $jsoncPath) -and -not (Test-Path -LiteralPath $jsonPath)) { $jsoncPath } else { $jsonPath }
    return @{
        Dir = $ocDir
        Config = $cfgPath
        ConfigName = [IO.Path]::GetFileName($cfgPath)
        BackupDir = Join-Path $ocDir ".normahub-backups"
    }
}

$ClaudePaths = Get-ClaudePaths
$CodexPaths = Get-CodexPaths
$OpenCodePaths = Get-OpenCodePaths

if ($DryRun) {
    $dryTool = if ($Tool -eq "auto") { "all" } else { $Tool }
    Write-Host "dry-run: action=$Action tool=$dryTool inline_key=$([bool]$InlineKey)"
    if ($dryTool -eq "claude" -or $dryTool -eq "all") {
        Write-Host "dry-run: would update Claude Code settings in $($ClaudePaths.Settings) and $($ClaudePaths.ClaudeJson)"
        Write-Host "dry-run: Claude catalog: $($ClaudePaths.Catalog)"
    }
    if ($dryTool -eq "codex" -or $dryTool -eq "all") {
        Write-Host "dry-run: would update Codex config in $($CodexPaths.Config) and $($CodexPaths.Catalog)"
    }
    if ($dryTool -eq "opencode" -or $dryTool -eq "all") {
        Write-Host "dry-run: would update OpenCode config in $($OpenCodePaths.Config)"
    }
    Write-Host "dry-run: no network request made, no file written"
    exit 0
}

function Read-NormaHubApiKey {
    if ($ApiKeyFile) {
        if (-not (Test-Path -LiteralPath $ApiKeyFile)) {
            throw "Cannot read API key file: $ApiKeyFile"
        }
        $line = (Get-Content -LiteralPath $ApiKeyFile -TotalCount 1 -Encoding UTF8)
        if ($null -eq $line) { return "" }
        return ([string]$line).TrimEnd("`r", "`n")
    }
    if ($env:NORMAHUB_API_KEY) {
        return ([string]$env:NORMAHUB_API_KEY).TrimEnd("`r", "`n")
    }
    $secureKey = Read-Host "NormaHub API key" -AsSecureString
    $keyPtr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureKey)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($keyPtr)
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($keyPtr)
    }
}

function Assert-ValidApiKey([string]$Key) {
    if ([string]::IsNullOrEmpty($Key)) {
        throw "API key cannot be empty."
    }
    if ($Key -notmatch '^[\x21-\x7E]+\z') {
        throw "API key contains whitespace or non-printable control characters."
    }
}

function Set-UserOnlyAcl([string]$Path) {
    try {
        $acl = Get-Acl -LiteralPath $Path
        $acl.SetAccessRuleProtection($true, $false)
        foreach ($rule in @($acl.Access)) {
            $acl.RemoveAccessRule($rule) | Out-Null
        }
        $user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        $userRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
            $user, "FullControl", "Allow"
        )
        $sysRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
            "NT AUTHORITY\SYSTEM", "FullControl", "Allow"
        )
        $acl.AddAccessRule($userRule)
        $acl.AddAccessRule($sysRule)
        Set-Acl -LiteralPath $Path -AclObject $acl
    } catch {
        # Best effort ACL hardening on non-NTFS / restricted hosts.
    }
}

function Write-AtomicText([string]$Path, [string]$Text, [switch]$ProtectAcl) {
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }
    $tmp = Join-Path $parent (".normahub-" + [Guid]::NewGuid().ToString("N") + ".tmp")
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    try {
        [IO.File]::WriteAllText($tmp, $Text, $utf8NoBom)
        if ($ProtectAcl) {
            Set-UserOnlyAcl $tmp
        }
        if (Test-Path -LiteralPath $Path) {
            [IO.File]::Replace($tmp, $Path, $null)
        } else {
            [IO.File]::Move($tmp, $Path)
        }
        if ($ProtectAcl) {
            Set-UserOnlyAcl $Path
        }
    } finally {
        if (Test-Path -LiteralPath $tmp) {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
    }
}

function Write-WithBackup([string]$Path, [string]$Text, [string]$BackupDir, [string]$BackupTag) {
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    if (Test-Path -LiteralPath $Path) {
        $existing = [IO.File]::ReadAllText($Path, $utf8NoBom)
        if ($existing -eq $Text) {
            return $false
        }
        if (-not (Test-Path -LiteralPath $BackupDir)) {
            New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
        }
        $ts = [DateTime]::UtcNow.ToString("yyyyMMddTHHmmssZ")
        $bak = Join-Path $BackupDir "$BackupTag.$ts.bak"
        Write-AtomicText -Path $bak -Text $existing -ProtectAcl
    }
    Write-AtomicText -Path $Path -Text $Text -ProtectAcl
    return $true
}

function Restore-LatestBackup([string]$BackupDir, [hashtable]$Mapping) {
    $restored = New-Object System.Collections.Generic.List[string]
    if (-not (Test-Path -LiteralPath $BackupDir)) {
        return ,$restored.ToArray()
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    foreach ($tag in $Mapping.Keys) {
        $dest = $Mapping[$tag]
        $candidates = @(Get-ChildItem -LiteralPath $BackupDir -Filter "$tag.*.bak" | Sort-Object Name)
        if ($candidates.Count -eq 0) { continue }
        $latest = $candidates[-1]
        $content = [IO.File]::ReadAllText($latest.FullName, $utf8NoBom)
        Write-AtomicText -Path $dest -Text $content -ProtectAcl
        $restored.Add("$dest <- $($latest.Name)") | Out-Null
    }
    return ,$restored.ToArray()
}

function ConvertTo-HashtableSafe($Value) {
    if ($Value -is [System.Collections.IDictionary]) {
        $result = @{}
        foreach ($k in $Value.Keys) {
            $result[$k] = ConvertTo-HashtableSafe $Value[$k]
        }
        return $result
    }
    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        $result = @{}
        foreach ($prop in $Value.PSObject.Properties) {
            $result[$prop.Name] = ConvertTo-HashtableSafe $prop.Value
        }
        return $result
    }
    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) {
        # Preserve empty and single-element arrays without PowerShell pipeline unwrapping.
        $list = New-Object System.Collections.Generic.List[object]
        foreach ($item in $Value) {
            $list.Add((ConvertTo-HashtableSafe $item)) | Out-Null
        }
        return ,$list.ToArray()
    }
    return $Value
}

function Remove-JsoncComments([string]$Raw) {
    $sb = New-Object System.Text.StringBuilder
    $i = 0
    $n = $Raw.Length
    $inString = $false
    while ($i -lt $n) {
        $ch = $Raw[$i]
        if ($inString) {
            [void]$sb.Append($ch)
            if ($ch -eq '\' -and ($i + 1) -lt $n) {
                [void]$sb.Append($Raw[$i + 1])
                $i += 2
                continue
            }
            if ($ch -eq '"') { $inString = $false }
            $i++
            continue
        }
        if ($ch -eq '"') {
            $inString = $true
            [void]$sb.Append($ch)
            $i++
        } elseif ($ch -eq '/' -and ($i + 1) -lt $n -and $Raw[$i + 1] -eq '/') {
            $i += 2
            while ($i -lt $n -and $Raw[$i] -ne "`n" -and $Raw[$i] -ne "`r") { $i++ }
        } elseif ($ch -eq '/' -and ($i + 1) -lt $n -and $Raw[$i + 1] -eq '*') {
            $i += 2
            while (($i + 1) -lt $n -and -not ($Raw[$i] -eq '*' -and $Raw[$i + 1] -eq '/')) { $i++ }
            if (($i + 1) -ge $n) { throw "Unterminated /* comment in JSONC config." }
            $i += 2
        } else {
            [void]$sb.Append($ch)
            $i++
        }
    }
    $noComments = $sb.ToString()
    $out = New-Object System.Text.StringBuilder
    $m = $noComments.Length
    $i = 0
    $inString = $false
    while ($i -lt $m) {
        $ch = $noComments[$i]
        if ($inString) {
            [void]$out.Append($ch)
            if ($ch -eq '\' -and ($i + 1) -lt $m) {
                [void]$out.Append($noComments[$i + 1])
                $i += 2
                continue
            }
            if ($ch -eq '"') { $inString = $false }
            $i++
            continue
        }
        if ($ch -eq '"') {
            $inString = $true
            [void]$out.Append($ch)
            $i++
            continue
        }
        if ($ch -eq ',') {
            $j = $i + 1
            while ($j -lt $m -and ($noComments[$j] -eq ' ' -or $noComments[$j] -eq "`t" -or $noComments[$j] -eq "`r" -or $noComments[$j] -eq "`n")) {
                $j++
            }
            if ($j -lt $m -and ($noComments[$j] -eq '}' -or $noComments[$j] -eq ']')) {
                $i++
                continue
            }
        }
        [void]$out.Append($ch)
        $i++
    }
    return $out.ToString()
}

function Load-JsonObject([string]$Path, [switch]$AllowJsonc) {
    if (-not (Test-Path -LiteralPath $Path)) { return @{} }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $raw = [IO.File]::ReadAllText($Path, $utf8NoBom)
    if ([string]::IsNullOrWhiteSpace($raw)) { return @{} }
    try {
        $text = if ($AllowJsonc) { Remove-JsoncComments $raw } else { $raw }
        $parsed = $text | ConvertFrom-Json
        $obj = ConvertTo-HashtableSafe $parsed
    } catch {
        throw "Refusing to overwrite invalid JSON in ${Path}: $($_.Exception.Message)"
    }
    if ($obj -isnot [hashtable]) {
        throw "$Path must contain a JSON object."
    }
    return $obj
}

function Invoke-ApiKeyVerification([string]$Key) {
    try {
        $resp = Invoke-WebRequest -Uri $VerifyUrl -Method Get -Headers @{ "Authorization" = "Bearer $Key" } -TimeoutSec 15 -UseBasicParsing
        if ([int]$resp.StatusCode -ne 200) {
            throw "Unexpected HTTP $($resp.StatusCode) while verifying key at $VerifyUrl"
        }
    } catch [System.Net.WebException] {
        $httpResp = $_.Exception.Response
        if ($httpResp) {
            $code = [int]$httpResp.StatusCode
            if ($code -eq 401) { throw "API key rejected by NormaHub (HTTP 401 Unauthorized). Check $DashboardUrl" }
            if ($code -eq 402) { throw "NormaHub account balance or key limit depleted (HTTP 402). Top up at $DashboardUrl" }
            if ($code -eq 403) { throw "Access forbidden for this API key (HTTP 403). Check $DashboardUrl" }
            if ($code -eq 429) { throw "Rate or budget limit reached verifying key (HTTP 429). Check $DashboardUrl" }
            throw "Unexpected response HTTP $code while verifying key at $VerifyUrl"
        }
        throw "Could not reach $VerifyUrl to verify API key (use -SkipVerify or run check_normahub.bat): $($_.Exception.Message)"
    }
}

function Get-LiveCatalogItems {
    $payload = $null
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        try {
            $payload = Invoke-RestMethod -Uri $ApiUrl -Method Get -TimeoutSec 30
            break
        } catch {
            if ($attempt -eq 3) {
                throw "Failed to download ${ApiUrl}: $($_.Exception.Message)"
            }
            Start-Sleep -Seconds $attempt
        }
    }
    if ($payload -is [string] -and $payload.TrimStart().StartsWith("<")) {
        throw "NormaHub returned HTML instead of JSON (check proxy or captive portal)."
    }
    $items = if ($payload.models) { @($payload.models) } elseif ($payload.data) { @($payload.data) } else { @() }
    if ($items.Count -eq 0) {
        throw "NormaHub returned an empty or invalid model catalog."
    }
    return ,$items
}

function Test-PositivePrice($Value) {
    if ($null -eq $Value -or $Value -is [bool]) { return $false }
    $parsed = 0.0
    if ([double]::TryParse([string]$Value, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
        return ($parsed -gt 0.0)
    }
    return $false
}

function Test-MediaModel([string]$ModelId, $Item) {
    $slug = $ModelId.Trim().ToLowerInvariant()
    if ($slug.Contains("image") -or $slug.Contains("video")) { return $true }
    foreach ($ep in @($Item.endpoints)) {
        if ($ep) {
            $low = ([string]$ep).ToLowerInvariant()
            if ($low.Contains("/images") -or $low.Contains("/video")) { return $true }
        }
    }
    if ($Item.pricing) {
        foreach ($pk in @("image_price", "video_price_480p_per_sec", "video_price_720p_per_sec", "video_price_1080p_per_sec", "video_price_4k_per_sec")) {
            if (Test-PositivePrice $Item.pricing.$pk) { return $true }
        }
    }
    return $false
}

function Test-ClaudeModel([string]$ModelId) {
    $slug = $ModelId.Trim().ToLowerInvariant()
    return ($slug.StartsWith("claude") -or (($slug -split "-") -contains "claude"))
}

function Test-SupportsEndpoint($Item, [string]$TargetEndpoint) {
    $eps = @($Item.endpoints | Where-Object { $_ -and -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })
    if ($eps.Count -eq 0) { return $true }
    return ($eps -contains $TargetEndpoint)
}

function Get-BestModel($Items, [string[]]$Prefixes) {
    $bestItem = $null
    $bestScore = ""
    foreach ($it in $Items) {
        $id = ([string]$it.id).Trim()
        $slug = $id.ToLowerInvariant()
        $famScore = 0
        for ($i = 0; $i -lt $Prefixes.Length; $i++) {
            if ($slug.StartsWith($Prefixes[$i])) {
                $famScore = $Prefixes.Length - $i
                break
            }
        }
        if ($famScore -eq 0) { continue }
        $nums = @([regex]::Matches($slug, '\d+') | ForEach-Object { [int]$_.Value })
        $v0 = if ($nums.Count -gt 0) { $nums[0] } else { 0 }
        $v1 = if ($nums.Count -gt 1) { $nums[1] } else { 0 }
        $v2 = if ($nums.Count -gt 2) { $nums[2] } else { 0 }
        $v3 = if ($nums.Count -gt 3) { $nums[3] } else { 0 }
        $feat = if ($it.pricing -and $it.pricing.is_featured -eq $true) { 1 } else { 0 }
        $score = "{0:D2}.{1:D5}.{2:D5}.{3:D5}.{4:D5}.{5}.{6}" -f $famScore, $v0, $v1, $v2, $v3, $feat, $slug
        if ([string]::CompareOrdinal($score, $bestScore) -gt 0) {
            $bestScore = $score
            $bestItem = $id
        }
    }
    return $bestItem
}

function ConvertTo-TomlString([string]$Value) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $Value.ToCharArray()) {
        $code = [int][char]$ch
        switch ($code) {
            0x08 { [void]$sb.Append('\b') }
            0x09 { [void]$sb.Append('\t') }
            0x0A { [void]$sb.Append('\n') }
            0x0C { [void]$sb.Append('\f') }
            0x0D { [void]$sb.Append('\r') }
            0x22 { [void]$sb.Append('\"') }
            0x5C { [void]$sb.Append('\\') }
            default {
                if ($code -lt 0x20 -or $code -eq 0x7F) {
                    [void]$sb.AppendFormat('\u{0:X4}', $code)
                } else {
                    [void]$sb.Append($ch)
                }
            }
        }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Remove-NormaHubCodexToml([string]$Text) {
    $lines = $Text -split "\r?\n"
    $kept = New-Object System.Collections.Generic.List[string]
    $inMarker = $null
    $skipTable = $false
    $seenTable = $false
    $inMultiline = $null

    foreach ($line in $lines) {
        $trim = $line.Trim()
        if ($null -ne $inMultiline) {
            if (-not ($inMarker -or $skipTable)) { $kept.Add($line) | Out-Null }
            if ($line.Contains($inMultiline)) { $inMultiline = $null }
            continue
        }
        if ($null -ne $inMarker) {
            if ($trim -eq $inMarker) { $inMarker = $null }
            continue
        }
        if ($trim -eq "# BEGIN NORMAHUB CODEX ROOT") { $inMarker = "# END NORMAHUB CODEX ROOT"; continue }
        if ($trim -eq "# BEGIN NORMAHUB CODEX PROVIDER") { $inMarker = "# END NORMAHUB CODEX PROVIDER"; continue }

        $noComment = ($line -replace '#.*$', '').Trim()
        if ($noComment -match '^\[([^\]]+)\]$') {
            $seenTable = $true
            $tableName = ($matches[1] -replace '[\s"'''']', '').Trim('[', ']')
            if ($tableName -eq "model_providers.normahub" -or $tableName.StartsWith("model_providers.normahub.")) {
                $skipTable = $true
                continue
            }
            $skipTable = $false
            $kept.Add($line) | Out-Null
            continue
        }
        if ($skipTable) { continue }
        if (-not $seenTable -and $noComment -match '^\s*(model|model_provider|model_catalog_json)\s*=') {
            continue
        }
        $kept.Add($line) | Out-Null
        if ($line -match '"""' -and -not ($line -match '""".*"""')) { $inMultiline = '"""' }
        elseif ($line -match "'''" -and -not ($line -match "'''.*'''")) { $inMultiline = "'''" }
    }
    return ($kept -join "`r`n")
}

function Invoke-ConfigureClaude([string]$ActionName, [string]$Key, $Items, [string]$RequestedModel) {
    $paths = $ClaudePaths
    if ($ActionName -eq "restore") {
        $restored = Restore-LatestBackup $paths.BackupDir @{ "settings.json" = $paths.Settings; "claude.json" = $paths.ClaudeJson }
        if ($restored.Count -eq 0) { throw "No Claude backups found in $($paths.BackupDir)" }
        foreach ($r in $restored) { Write-Host "Restored Claude config: $r" }
        return
    }
    if ($ActionName -eq "uninstall") {
        if (Test-Path -LiteralPath $paths.Settings) {
            $cfg = Load-JsonObject $paths.Settings
            if ($cfg.ContainsKey("env") -and $cfg.env -is [hashtable]) {
                foreach ($k in @("ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY", "CLAUDE_CODE_DISABLE_1M_CONTEXT", "ANTHROPIC_DEFAULT_OPUS_MODEL", "ANTHROPIC_DEFAULT_SONNET_MODEL", "ANTHROPIC_DEFAULT_HAIKU_MODEL", "ANTHROPIC_DEFAULT_FABLE_MODEL")) {
                    $cfg.env.Remove($k)
                }
                if ($cfg.env.Count -eq 0) { $cfg.Remove("env") }
            }
            if ($cfg.ContainsKey("model") -and ([string]$cfg.model).StartsWith("claude-")) { $cfg.Remove("model") }
            Write-WithBackup $paths.Settings (($cfg | ConvertTo-Json -Depth 20) + "`n") $paths.BackupDir "settings.json" | Out-Null
            Write-Host "Removed NormaHub Claude configuration from $($paths.Settings)"
        }
        if (Test-Path -LiteralPath $paths.Catalog) {
            Remove-Item -LiteralPath $paths.Catalog -Force
            Write-Host "Removed $($paths.Catalog)"
        }
        return
    }

    $validItems = New-Object System.Collections.Generic.List[object]
    $modelIds = New-Object System.Collections.Generic.List[string]
    foreach ($it in $Items) {
        if (-not $it.id) { continue }
        $id = ([string]$it.id).Trim()
        if (-not (Test-ClaudeModel $id)) { continue }
        if (Test-MediaModel $id $it) { continue }
        if (-not (Test-SupportsEndpoint $it "/v1/messages")) { continue }
        $modelIds.Add($id) | Out-Null
        $validItems.Add($it) | Out-Null
    }
    if ($modelIds.Count -eq 0) { throw "NormaHub catalog contains no valid Claude /v1/messages models." }

    $settings = Load-JsonObject $paths.Settings
    if (-not $settings.ContainsKey("env") -or $settings.env -isnot [hashtable]) { $settings.env = @{} }
    if ($settings.env.ContainsKey("ANTHROPIC_API_KEY") -or $env:ANTHROPIC_API_KEY) {
        Write-Warning "ANTHROPIC_API_KEY is set and may conflict with NormaHub ANTHROPIC_AUTH_TOKEN."
    }

    $effectiveKey = if ($Key) { $Key } else { [string]$settings.env["ANTHROPIC_AUTH_TOKEN"] }
    if ([string]::IsNullOrWhiteSpace($effectiveKey)) {
        throw "No existing Claude ANTHROPIC_AUTH_TOKEN found; run install with an API key."
    }

    $settings.env.Remove("ANTHROPIC_DEFAULT_FABLE_MODEL")
    $settings.env["ANTHROPIC_BASE_URL"] = $AnthropicBaseUrl
    $settings.env["ANTHROPIC_AUTH_TOKEN"] = $effectiveKey
    $settings.env["CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY"] = "1"
    $settings.env["CLAUDE_CODE_DISABLE_1M_CONTEXT"] = "1"

    $bestOpus = Get-BestModel $validItems @("claude-opus-")
    $bestSonnet = Get-BestModel $validItems @("claude-sonnet-")
    $bestHaiku = Get-BestModel $validItems @("claude-haiku-", "claude-fable-", "claude-sonnet-")
    if ($bestOpus) { $settings.env["ANTHROPIC_DEFAULT_OPUS_MODEL"] = $bestOpus } else { $settings.env.Remove("ANTHROPIC_DEFAULT_OPUS_MODEL") }
    if ($bestSonnet) { $settings.env["ANTHROPIC_DEFAULT_SONNET_MODEL"] = $bestSonnet } else { $settings.env.Remove("ANTHROPIC_DEFAULT_SONNET_MODEL") }
    if ($bestHaiku) { $settings.env["ANTHROPIC_DEFAULT_HAIKU_MODEL"] = $bestHaiku } else { $settings.env.Remove("ANTHROPIC_DEFAULT_HAIKU_MODEL") }

    if ($RequestedModel) {
        if ($modelIds -notcontains $RequestedModel) {
            throw "Requested Claude model '$RequestedModel' is not available."
        }
        $defaultModel = $RequestedModel
    } else {
        $defaultModel = if ($bestSonnet) { $bestSonnet } elseif ($bestOpus) { $bestOpus } else { $modelIds[0] }
    }
    $settings["model"] = $defaultModel

    New-Item -ItemType Directory -Force -Path $paths.Dir | Out-Null
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $paths.Catalog) | Out-Null
    Write-WithBackup $paths.Settings (($settings | ConvertTo-Json -Depth 20) + "`n") $paths.BackupDir "settings.json" | Out-Null
    $catObj = @{ data = @($modelIds | ForEach-Object { @{ id = $_ } }) }
    Write-AtomicText -Path $paths.Catalog -Text (($catObj | ConvertTo-Json -Depth 10) + "`n") -ProtectAcl

    $claudeJsonObj = Load-JsonObject $paths.ClaudeJson
    if ($claudeJsonObj["hasCompletedOnboarding"] -ne $true) {
        $claudeJsonObj["hasCompletedOnboarding"] = $true
        Write-WithBackup $paths.ClaudeJson (($claudeJsonObj | ConvertTo-Json -Depth 20) + "`n") $paths.BackupDir "claude.json" | Out-Null
    }
    Write-Host "Configured $($modelIds.Count) NormaHub Claude model(s) in $($paths.Settings)"
    Write-Host "Default model: $defaultModel"
}

function Invoke-ConfigureCodex([string]$ActionName, [string]$Key, $Items, [string]$RequestedModel, [bool]$UseInline) {
    $paths = $CodexPaths
    if ($ActionName -eq "restore") {
        $restored = Restore-LatestBackup $paths.BackupDir @{ "config.toml" = $paths.Config }
        if ($restored.Count -eq 0) { throw "No Codex backups found in $($paths.BackupDir)" }
        foreach ($r in $restored) { Write-Host "Restored Codex config: $r" }
        return
    }
    if ($ActionName -eq "uninstall") {
        if (Test-Path -LiteralPath $paths.Config) {
            $raw = [IO.File]::ReadAllText($paths.Config, (New-Object System.Text.UTF8Encoding($false)))
            $cleaned = (Remove-NormaHubCodexToml $raw).Trim()
            $finalText = if ($cleaned) { $cleaned + "`r`n" } else { "" }
            Write-WithBackup $paths.Config $finalText $paths.BackupDir "config.toml" | Out-Null
            Write-Host "Removed NormaHub Codex configuration from $($paths.Config)"
        }
        if (Test-Path -LiteralPath $paths.Catalog) {
            Remove-Item -LiteralPath $paths.Catalog -Force
            Write-Host "Removed $($paths.Catalog)"
        }
        return
    }

    $catalog = New-Object System.Collections.Generic.List[object]
    $validItems = New-Object System.Collections.Generic.List[object]
    $priority = 0
    foreach ($it in $Items) {
        if (-not $it.id) { continue }
        $id = ([string]$it.id).Trim()
        if ((Test-ClaudeModel $id) -or (Test-MediaModel $id $it)) { continue }
        if (-not (Test-SupportsEndpoint $it "/v1/responses")) { continue }
        $priority++
        $context = if ($it.context_window -is [ValueType] -and $it.context_window -gt 0) { [long]$it.context_window } else { $null }
        $modalities = if ($it.capabilities -and $it.capabilities.vision -eq $true) { @("text", "image") } else { @("text") }
        $entry = [ordered]@{
            slug = $id
            display_name = $id
            description = "Available through NormaHub"
            default_reasoning_level = "medium"
            supported_reasoning_levels = @(
                [ordered]@{ effort = "low"; description = "Faster responses" },
                [ordered]@{ effort = "medium"; description = "Balanced reasoning" },
                [ordered]@{ effort = "high"; description = "Deeper reasoning" }
            )
            shell_type = "unified_exec"
            visibility = "list"
            supported_in_api = $true
            priority = $priority
            availability_nux = $null
            upgrade = $null
            base_instructions = "You are Codex, a coding agent. Work with the user in the current workspace to complete software engineering tasks."
            support_verbosity = $true
            default_verbosity = $null
            apply_patch_tool_type = "freeform"
            truncation_policy = [ordered]@{ mode = "tokens"; limit = 10000 }
            supports_parallel_tool_calls = $true
            context_window = $context
            max_context_window = $context
            experimental_supported_tools = @()
            input_modalities = $modalities
        }
        $catalog.Add($entry) | Out-Null
        $validItems.Add($it) | Out-Null
    }
    if ($catalog.Count -eq 0) { throw "NormaHub catalog contains no valid Codex /v1/responses models." }

    $availableIds = @($catalog | ForEach-Object { $_.slug })
    if ($RequestedModel) {
        if ($availableIds -notcontains $RequestedModel) { throw "Requested Codex model '$RequestedModel' is not available." }
        $defaultModel = $RequestedModel
    } else {
        $bestGpt = Get-BestModel $validItems @("gpt-")
        $defaultModel = if ($bestGpt) { $bestGpt } else { $availableIds[0] }
    }

    New-Item -ItemType Directory -Force -Path $paths.Dir | Out-Null
    $catalogAbs = [IO.Path]::GetFullPath($paths.Catalog)
    Write-AtomicText -Path $paths.Catalog -Text (([ordered]@{ models = $catalog.ToArray() } | ConvertTo-Json -Depth 10) + "`n") -ProtectAcl

    $existing = if (Test-Path -LiteralPath $paths.Config) {
        [IO.File]::ReadAllText($paths.Config, (New-Object System.Text.UTF8Encoding($false)))
    } else { "" }

    $preservedBearer = ""
    if ($existing -match '(?m)^\s*experimental_bearer_token\s*=\s*"([^"\\]*(?:\\.[^"\\]*)*)"') {
        $preservedBearer = $matches[1]
    }
    $stripped = (Remove-NormaHubCodexToml $existing).Trim()
    $inlineMode = $UseInline -or ($ActionName -eq "sync-models" -and $preservedBearer -and -not $Key)
    $effectiveBearer = if ($Key) { $Key } else { $preservedBearer }
    $authLine = if ($inlineMode -and $effectiveBearer) {
        "experimental_bearer_token = $(ConvertTo-TomlString $effectiveBearer)"
    } else {
        'env_key = "NORMAHUB_API_KEY"'
    }

    $root = "# BEGIN NORMAHUB CODEX ROOT`r`n" +
        "model = $(ConvertTo-TomlString $defaultModel)`r`n" +
        'model_provider = "normahub"' + "`r`n" +
        "model_catalog_json = $(ConvertTo-TomlString $catalogAbs)`r`n" +
        "# END NORMAHUB CODEX ROOT`r`n"
    $provider = "# BEGIN NORMAHUB CODEX PROVIDER`r`n" +
        "[model_providers.normahub]`r`n" +
        'name = "NormaHub"' + "`r`n" +
        "base_url = $(ConvertTo-TomlString $OpenAiBaseUrl)`r`n" +
        'wire_api = "responses"' + "`r`n" +
        "$authLine`r`n" +
        "# END NORMAHUB CODEX PROVIDER`r`n"

    $finalToml = if ($stripped) { "$root`r`n$stripped`r`n`r`n$provider" } else { "$root`r`n$provider" }
    Write-WithBackup $paths.Config $finalToml $paths.BackupDir "config.toml" | Out-Null
    Write-Host "Configured $($catalog.Count) NormaHub Codex model(s) in $($paths.Config)"
    Write-Host "Default model: $defaultModel"
    if (-not $inlineMode) {
        Write-Host 'Codex auth uses env var: setx NORMAHUB_API_KEY "<your-key>"'
    }
}

function Invoke-ConfigureOpenCode([string]$ActionName, [string]$Key, $Items, [string]$RequestedModel, [bool]$UseInline) {
    $paths = $OpenCodePaths
    if ($ActionName -eq "restore") {
        $restored = Restore-LatestBackup $paths.BackupDir @{ $paths.ConfigName = $paths.Config }
        if ($restored.Count -eq 0) { throw "No OpenCode backups found in $($paths.BackupDir)" }
        foreach ($r in $restored) { Write-Host "Restored OpenCode config: $r" }
        return
    }
    if ($ActionName -eq "uninstall") {
        if (Test-Path -LiteralPath $paths.Config) {
            $cfg = Load-JsonObject $paths.Config -AllowJsonc
            if ($cfg.ContainsKey("provider") -and $cfg.provider -is [hashtable]) {
                $cfg.provider.Remove("normahub")
                $cfg.provider.Remove("normahub-anthropic")
                if ($cfg.provider.Count -eq 0) { $cfg.Remove("provider") }
            }
            if ($cfg.ContainsKey("model")) {
                $m = [string]$cfg.model
                if ($m.StartsWith("normahub/") -or $m.StartsWith("normahub-anthropic/")) { $cfg.Remove("model") }
            }
            Write-WithBackup $paths.Config (($cfg | ConvertTo-Json -Depth 20) + "`n") $paths.BackupDir $paths.ConfigName | Out-Null
            Write-Host "Removed NormaHub OpenCode configuration from $($paths.Config)"
        }
        return
    }

    $openaiModels = [ordered]@{}
    $anthropicModels = [ordered]@{}
    $openaiItems = New-Object System.Collections.Generic.List[object]
    $anthropicItems = New-Object System.Collections.Generic.List[object]

    foreach ($it in $Items) {
        if (-not $it.id) { continue }
        $id = ([string]$it.id).Trim()
        if (Test-MediaModel $id $it) { continue }
        $context = if ($it.context_window -is [ValueType] -and $it.context_window -gt 0) { [long]$it.context_window } else { 128000 }
        $output = if ($it.max_output_tokens -is [ValueType] -and $it.max_output_tokens -gt 0) { [long]$it.max_output_tokens }
            elseif ($it.output_tokens -is [ValueType] -and $it.output_tokens -gt 0) { [long]$it.output_tokens }
            elseif ($it.limits -and $it.limits.output -is [ValueType] -and $it.limits.output -gt 0) { [long]$it.limits.output }
            else { 65536 }
        $inMod = if ($it.capabilities -and $it.capabilities.vision -eq $true) { @("text", "image") } else { @("text") }
        $entry = [ordered]@{
            name = $id
            modalities = [ordered]@{ input = $inMod; output = @("text") }
            limit = [ordered]@{ context = $context; output = $output }
        }
        if ((Test-ClaudeModel $id) -and (Test-SupportsEndpoint $it "/v1/messages")) {
            $anthropicModels[$id] = $entry
            $anthropicItems.Add($it) | Out-Null
        } else {
            $openaiModels[$id] = $entry
            $openaiItems.Add($it) | Out-Null
        }
    }
    if ($openaiModels.Count -eq 0 -and $anthropicModels.Count -eq 0) {
        throw "NormaHub catalog contains no valid OpenCode models."
    }

    $config = Load-JsonObject $paths.Config -AllowJsonc
    if (-not $config.ContainsKey("provider") -or $config.provider -isnot [hashtable]) { $config.provider = @{} }

    $existingKey = ""
    if ($config.provider.ContainsKey("normahub") -and $config.provider.normahub -is [hashtable] -and $config.provider.normahub.options -is [hashtable]) {
        $existingKey = [string]$config.provider.normahub.options["apiKey"]
    }
    $envPlaceholder = "{env:NORMAHUB_API_KEY}"
    $inlineMode = $UseInline -or ($ActionName -eq "sync-models" -and $existingKey -and $existingKey -ne $envPlaceholder -and -not $Key)
    $keyVal = if ($inlineMode) { if ($Key) { $Key } else { $existingKey } } else { $envPlaceholder }

    if ($openaiModels.Count -gt 0) {
        $config.provider["normahub"] = @{
            npm = "@ai-sdk/openai-compatible"
            name = "NormaHub (OpenAI)"
            options = @{ apiKey = $keyVal; baseURL = $OpenAiBaseUrl }
            models = $openaiModels
        }
    } else {
        $config.provider.Remove("normahub")
    }
    if ($anthropicModels.Count -gt 0) {
        $config.provider["normahub-anthropic"] = @{
            npm = "@ai-sdk/anthropic"
            name = "NormaHub (Claude)"
            options = @{
                apiKey = $keyVal
                baseURL = $AnthropicBaseUrl
                headers = @{ Authorization = "Bearer " + $keyVal }
            }
            models = $anthropicModels
        }
    } else {
        $config.provider.Remove("normahub-anthropic")
    }
    if (-not $config.ContainsKey('$schema')) { $config['$schema'] = "https://opencode.ai/config.json" }

    $qualified = @{}
    foreach ($k in $openaiModels.Keys) { $qualified[$k] = "normahub/$k" }
    foreach ($k in $anthropicModels.Keys) { $qualified[$k] = "normahub-anthropic/$k" }

    if ($RequestedModel) {
        if ($qualified.ContainsKey($RequestedModel)) { $config["model"] = $qualified[$RequestedModel] }
        elseif ($qualified.Values -contains $RequestedModel) { $config["model"] = $RequestedModel }
        else { throw "Requested OpenCode model '$RequestedModel' is not available." }
    } else {
        $curr = [string]$config["model"]
        $keep = (-not [string]::IsNullOrWhiteSpace($curr)) -and (
            (-not $curr.StartsWith("normahub/") -and -not $curr.StartsWith("normahub-anthropic/")) -or
            ($qualified.Values -contains $curr)
        )
        if (-not $keep) {
            $bestOai = Get-BestModel $openaiItems @("gpt-")
            $bestAnt = Get-BestModel $anthropicItems @("claude-sonnet-", "claude-opus-")
            if ($bestOai) { $config["model"] = "normahub/$bestOai" }
            elseif ($openaiModels.Count -gt 0) { $config["model"] = "normahub/" + ([string](@($openaiModels.Keys)[0])) }
            elseif ($bestAnt) { $config["model"] = "normahub-anthropic/$bestAnt" }
            else { $config["model"] = "normahub-anthropic/" + ([string](@($anthropicModels.Keys)[0])) }
        }
    }

    New-Item -ItemType Directory -Force -Path $paths.Dir | Out-Null
    Write-WithBackup $paths.Config (($config | ConvertTo-Json -Depth 20) + "`n") $paths.BackupDir $paths.ConfigName | Out-Null
    Write-Host "Configured $($openaiModels.Count + $anthropicModels.Count) NormaHub OpenCode model(s) in $($paths.Config)"
    Write-Host "Default model: $($config.model)"
    if (-not $inlineMode) {
        Write-Host 'OpenCode auth uses env var: setx NORMAHUB_API_KEY "<your-key>"'
    }
}

$ApiKey = ""
if ($Action -eq "install") {
    $ApiKey = Read-NormaHubApiKey
    Assert-ValidApiKey $ApiKey
    if (-not $SkipVerify) {
        Invoke-ApiKeyVerification $ApiKey
    }
}

$SelectedTool = $Tool
if ($SelectedTool -eq "auto") {
    $SelectedTool = "all"
}
if ($Model -and $SelectedTool -eq "all" -and ($Action -eq "install" -or $Action -eq "sync-models")) {
    throw "-Model requires a specific -Tool (claude, codex, or opencode)."
}

$CatalogItems = @()
if ($Action -eq "install" -or $Action -eq "sync-models") {
    $CatalogItems = Get-LiveCatalogItems
}

$Targets = if ($SelectedTool -eq "all") { @("claude", "codex", "opencode") } else { @($SelectedTool) }
try {
    foreach ($t in $Targets) {
        if ($t -eq "claude") { Invoke-ConfigureClaude $Action $ApiKey $CatalogItems $Model }
        elseif ($t -eq "codex") { Invoke-ConfigureCodex $Action $ApiKey $CatalogItems $Model ([bool]$InlineKey) }
        elseif ($t -eq "opencode") { Invoke-ConfigureOpenCode $Action $ApiKey $CatalogItems $Model ([bool]$InlineKey) }
    }
} finally {
    $ApiKey = $null
}

if ($Action -eq "install" -or $Action -eq "sync-models") {
    Write-Host "Docs: $DocsUrl | Restart your AI tool(s) to apply changes."
}
