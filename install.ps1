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
    [ValidateSet("auto", "claude", "codex", "opencode", "continue", "roo", "cline", "cursor", "all", "ide", "everything")]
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
Usage: install.ps1 [-Tool NAME] [OPTIONS]

Configures AI coding tools for the NormaHub gateway ($DocsUrl).

  -Tool NAME         claude, codex, opencode, continue, roo, cline, cursor,
                     all (CLI trio), ide (4 IDE targets), or everything (all 7).
  -Model ID          pin a specific default model ID from the live catalog
  -InlineKey         store raw API key in tool config (user-only ACL)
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

$actionFlags = @($Uninstall.IsPresent, $Restore.IsPresent, $SyncModels.IsPresent) | Where-Object { $_ }
if ($actionFlags.Count -gt 1) {
    throw "Conflicting action flags (-Uninstall, -Restore, -SyncModels) cannot be combined."
}

$Action = "install"
if ($Uninstall) { $Action = "uninstall" }
elseif ($Restore) { $Action = "restore" }
elseif ($SyncModels) { $Action = "sync-models" }

if ($Model -and ($Tool -in @("all", "auto", "ide", "everything")) -and ($Action -eq "install" -or $Action -eq "sync-models")) {
    throw "-Model requires a specific -Tool (claude, codex, opencode, continue, roo, cline, or cursor)."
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

function Get-ContinuePaths {
    $cDir = if ($env:CONTINUE_GLOBAL_DIR) { $env:CONTINUE_GLOBAL_DIR } else { Join-Path $HOME ".continue" }
    return @{
        Dir = $cDir
        Config = Join-Path $cDir "config.yaml"
        BackupDir = Join-Path $cDir ".normahub-backups"
    }
}

function Get-ProfilesPaths {
    $pDir = if ($env:NORMAHUB_PROFILES_DIR) { $env:NORMAHUB_PROFILES_DIR } else { Join-Path (Join-Path $HOME ".normahub") "profiles" }
    return @{
        Dir = $pDir
        Roo = Join-Path $pDir "roo-code-settings.json"
        Cline = Join-Path $pDir "cline-openai-compatible.json"
        Cursor = Join-Path $pDir "cursor-normahub.json"
        ClineGlobalState = if ($env:CLINE_DIR) { Join-Path (Join-Path $env:CLINE_DIR "data") "globalState.json" } else { Join-Path (Join-Path (Join-Path $HOME ".cline") "data") "globalState.json" }
        BackupDir = Join-Path $pDir ".normahub-backups"
    }
}

$ClaudePaths = Get-ClaudePaths
$CodexPaths = Get-CodexPaths
$OpenCodePaths = Get-OpenCodePaths
$ContinuePaths = Get-ContinuePaths
$ProfilesPaths = Get-ProfilesPaths

if ($DryRun) {
    $dryTool = if ($Tool -eq "auto") { "all" } else { $Tool }
    $verb = if ($Action -eq "uninstall") { "remove NormaHub configuration from" } elseif ($Action -eq "restore") { "restore latest backup for" } else { "update" }
    Write-Host "dry-run: action=$Action tool=$dryTool inline_key=$([bool]$InlineKey)"
    if ($dryTool -in @("claude", "all", "everything")) {
        Write-Host "dry-run: would $verb Claude Code settings in $($ClaudePaths.Settings) and $($ClaudePaths.ClaudeJson)"
        if ($Action -eq "install" -or $Action -eq "sync-models") {
            Write-Host "dry-run: Claude catalog: $($ClaudePaths.Catalog)"
        }
    }
    if ($dryTool -in @("codex", "all", "everything")) {
        Write-Host "dry-run: would $verb Codex config in $($CodexPaths.Config) and $($CodexPaths.Catalog)"
    }
    if ($dryTool -in @("opencode", "all", "everything")) {
        Write-Host "dry-run: would $verb OpenCode config in $($OpenCodePaths.Config)"
    }
    if ($dryTool -in @("continue", "ide", "everything")) {
        Write-Host "dry-run: would $verb Continue config in $($ContinuePaths.Config)"
    }
    if ($dryTool -in @("roo", "ide", "everything")) {
        Write-Host "dry-run: would $verb Roo Code profile in $($ProfilesPaths.Roo)"
    }
    if ($dryTool -in @("cline", "ide", "everything")) {
        Write-Host "dry-run: would $verb Cline profile in $($ProfilesPaths.Cline)"
    }
    if ($dryTool -in @("cursor", "ide", "everything")) {
        Write-Host "dry-run: would $verb Cursor reference manifest in $($ProfilesPaths.Cursor)"
    }
    Write-Host "dry-run: no network request made, no file written"
    exit 0
}

function Read-NormaHubApiKey {
    if ($ApiKeyFile) {
        if (-not (Test-Path -LiteralPath $ApiKeyFile -PathType Leaf)) {
            throw "Cannot read API key file: $ApiKeyFile"
        }
        $line = (Get-Content -LiteralPath $ApiKeyFile -TotalCount 1 -Encoding UTF8)
        if ($null -eq $line) { return "" }
        return ([string]$line).TrimEnd("`r", "`n")
    }
    if ($env:NORMAHUB_API_KEY) {
        return ([string]$env:NORMAHUB_API_KEY)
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
        $userSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
        $sysSid = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-18")
        $userRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
            $userSid, "FullControl", "Allow"
        )
        $sysRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
            $sysSid, "FullControl", "Allow"
        )
        $acl.AddAccessRule($userRule)
        $acl.AddAccessRule($sysRule)
        Set-Acl -LiteralPath $Path -AclObject $acl
    } catch {
        # Best effort ACL hardening on non-NTFS / restricted hosts.
    }
}

function Resolve-SafePath([string]$Path) {
    return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
}

function Assert-NotReparsePoint([string]$Path) {
    if (Test-Path -LiteralPath $Path) {
        $item = Get-Item -LiteralPath $Path -Force
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Refusing to follow symlink/reparse point at $Path"
        }
    }
}

function Write-AtomicText([string]$Path, [string]$Text, [switch]$ProtectAcl) {
    $resolvedPath = Resolve-SafePath $Path
    $parent = Split-Path -Parent $resolvedPath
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
        if (Test-Path -LiteralPath $resolvedPath) {
            $existingItem = Get-Item -LiteralPath $resolvedPath -Force
            if ($existingItem.IsReadOnly) {
                $existingItem.IsReadOnly = $false
            }
            [IO.File]::Replace($tmp, $resolvedPath, $null)
        } else {
            [IO.File]::Move($tmp, $resolvedPath)
        }
        if ($ProtectAcl) {
            Set-UserOnlyAcl $resolvedPath
        }
    } finally {
        if (Test-Path -LiteralPath $tmp) {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
    }
}

function Write-WithBackup([string]$Path, [string]$Text, [string]$BackupDir, [string]$BackupTag, [switch]$IsUninstall) {
    $resolvedPath = Resolve-SafePath $Path
    $resolvedBackupDir = Resolve-SafePath $BackupDir
    if (Test-Path -LiteralPath $resolvedPath) {
        $existing = [IO.File]::ReadAllText($resolvedPath, [System.Text.Encoding]::UTF8)
        if ($existing -eq $Text) {
            Set-UserOnlyAcl $resolvedPath
            return $false
        }
        Assert-NotReparsePoint $resolvedBackupDir
        if (-not (Test-Path -LiteralPath $resolvedBackupDir)) {
            New-Item -ItemType Directory -Force -Path $resolvedBackupDir | Out-Null
        }
        Set-UserOnlyAcl $resolvedBackupDir
        $ts = [DateTime]::UtcNow.ToString("yyyyMMddTHHmmss_fffffffZ")
        $suffix = if ($IsUninstall) { ".pre-uninstall.bak" } else { ".bak" }
        $bak = Join-Path $resolvedBackupDir "$BackupTag.$ts$suffix"
        $idx = 1
        while (Test-Path -LiteralPath $bak) {
            $bak = Join-Path $resolvedBackupDir "$BackupTag.$ts.$idx$suffix"
            $idx++
        }
        Write-AtomicText -Path $bak -Text $existing -ProtectAcl
    }
    Write-AtomicText -Path $resolvedPath -Text $Text -ProtectAcl
    return $true
}

function Get-RestoreCandidates([string]$BackupDir, [string]$Tag) {
    if (-not (Test-Path -LiteralPath $BackupDir)) { return @() }
    Assert-NotReparsePoint $BackupDir
    return @(Get-ChildItem -LiteralPath $BackupDir -Filter "$Tag.*.bak" | Where-Object { -not $_.Name.EndsWith(".pre-uninstall.bak") } | Sort-Object Name)
}

function Restore-LatestBackup([string]$BackupDir, [hashtable]$Mapping) {
    $restored = New-Object System.Collections.Generic.List[string]
    if (-not (Test-Path -LiteralPath $BackupDir)) {
        return ,$restored.ToArray()
    }
    Assert-NotReparsePoint $BackupDir
    foreach ($tag in $Mapping.Keys) {
        $dest = $Mapping[$tag]
        $candidates = @(Get-RestoreCandidates $BackupDir $tag)
        if ($candidates.Count -eq 0) { continue }
        $latest = $candidates[-1]
        Assert-NotReparsePoint $latest.FullName
        $content = [IO.File]::ReadAllText($latest.FullName, [System.Text.Encoding]::UTF8)
        Write-AtomicText -Path $dest -Text $content -ProtectAcl
        $appliedName = $latest.Name
        try {
            Rename-Item -LiteralPath $latest.FullName -NewName ($latest.Name + ".restored") -Force -ErrorAction SilentlyContinue
        } catch {}
        $restored.Add("$dest <- $appliedName") | Out-Null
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
    $resolvedPath = Resolve-SafePath $Path
    if (-not (Test-Path -LiteralPath $resolvedPath)) { return @{} }
    $raw = [IO.File]::ReadAllText($resolvedPath, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($raw)) { return @{} }
    try {
        $text = if ($AllowJsonc) { Remove-JsoncComments $raw } else { $raw }
        if ($text.TrimStart().StartsWith("[")) {
            throw "JSON root must be an object, not an array."
        }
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

function Get-HttpStatusCodeFromException($Err) {
    $ex = $Err.Exception
    if ($null -eq $ex) { return 0 }
    if ($ex.PSObject.Properties["Response"] -and $null -ne $ex.Response) {
        try { return [int]$ex.Response.StatusCode } catch {}
    }
    return 0
}

function Invoke-ApiKeyVerification([string]$Key) {
    try {
        $resp = Invoke-WebRequest -Uri $VerifyUrl -Method Get -Headers @{ "Authorization" = "Bearer $Key" } -TimeoutSec 15 -UseBasicParsing -ErrorAction Stop
        if ([int]$resp.StatusCode -ne 200) {
            throw "Unexpected HTTP $($resp.StatusCode) while verifying key at $VerifyUrl"
        }
    } catch {
        $code = Get-HttpStatusCodeFromException $_
        if ($code -gt 0) {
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

function Test-TextChatModel($Item) {
    $eps = @($Item.endpoints | Where-Object { $_ -and -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })
    if ($eps.Count -eq 0) { return $true }
    foreach ($allowed in @("/v1/chat/completions", "/v1/responses", "/v1/messages", "/v1/completions")) {
        if ($eps -contains $allowed) { return $true }
    }
    return $false
}

function Get-BestModel($Items, [string[]]$Prefixes) {
    $bestItem = $null
    $bestTuple = $null
    foreach ($it in $Items) {
        $id = ([string]$it.id).Trim()
        $slug = $id.ToLowerInvariant()
        $famScore = [long]0
        for ($i = 0; $i -lt $Prefixes.Length; $i++) {
            if ($slug.StartsWith($Prefixes[$i])) {
                $famScore = [long]($Prefixes.Length - $i)
                break
            }
        }
        if ($famScore -eq 0) { continue }
        $dateScore = [long]0
        $cleaned = $slug
        $dm = [regex]::Match($slug, '-(?:19|20)\d{6}(?=-|$)')
        if ($dm.Success) {
            [void][long]::TryParse($dm.Value.Substring(1), [ref]$dateScore)
            $cleaned = $slug.Substring(0, $dm.Index) + $slug.Substring($dm.Index + $dm.Length)
        }
        $nums = New-Object System.Collections.Generic.List[long]
        foreach ($m in [regex]::Matches($cleaned, '\d+')) {
            $parsedNum = [long]0
            if ([long]::TryParse($m.Value, [ref]$parsedNum)) {
                $nums.Add($parsedNum) | Out-Null
            } else {
                $nums.Add([long]::MaxValue) | Out-Null
            }
        }
        $v0 = if ($nums.Count -gt 0) { $nums[0] } else { [long]0 }
        $v1 = if ($nums.Count -gt 1) { $nums[1] } else { [long]0 }
        $v2 = if ($nums.Count -gt 2) { $nums[2] } else { [long]0 }
        $v3 = if ($nums.Count -gt 3) { $nums[3] } else { [long]0 }
        $feat = if ($it.pricing -and $it.pricing.is_featured -eq $true) { [long]1 } else { [long]0 }
        $cur = @($famScore, $v0, $v1, $v2, $v3, $dateScore, $feat, $slug)
        $isBetter = $false
        if ($null -eq $bestTuple) {
            $isBetter = $true
        } else {
            for ($k = 0; $k -lt 7; $k++) {
                if ($cur[$k] -gt $bestTuple[$k]) { $isBetter = $true; break }
                if ($cur[$k] -lt $bestTuple[$k]) { break }
            }
            if (-not $isBetter -and ($cur[0] -eq $bestTuple[0]) -and ($cur[1] -eq $bestTuple[1]) -and ($cur[2] -eq $bestTuple[2]) -and ($cur[3] -eq $bestTuple[3]) -and ($cur[4] -eq $bestTuple[4]) -and ($cur[5] -eq $bestTuple[5]) -and ($cur[6] -eq $bestTuple[6])) {
                if ([string]::CompareOrdinal($cur[7], $bestTuple[7]) -gt 0) { $isBetter = $true }
            }
        }
        if ($isBetter) {
            $bestTuple = $cur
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

function Strip-TomlCommentPs([string]$Line, [ref]$ActiveDelim) {
    $i = 0
    $n = $Line.Length
    $inQ = $null
    $d = $ActiveDelim.Value
    while ($i -lt $n) {
        if ($null -ne $d) {
            if (($i + 3) -le $n -and $Line.Substring($i, 3) -eq $d) {
                $d = $null
                $i += 3
                continue
            }
            if ($d -eq '"""' -and $Line[$i] -eq '\') {
                $i += 2
                continue
            }
            $i++
            continue
        }
        $ch = $Line[$i]
        if ($null -ne $inQ) {
            if ($ch -eq '\' -and $inQ -eq '"') { $i += 2; continue }
            if ($ch -eq $inQ) { $inQ = $null }
            $i++
            continue
        }
        if ($ch -eq '#') {
            $ActiveDelim.Value = $null
            return $Line.Substring(0, $i)
        }
        if (($i + 3) -le $n) {
            $tri = $Line.Substring($i, 3)
            if ($tri -eq '"""' -or $tri -eq "'''") {
                $d = $tri
                $i += 3
                continue
            }
        }
        if ($ch -eq '"' -or $ch -eq "'") { $inQ = [string]$ch }
        $i++
    }
    $ActiveDelim.Value = $d
    return $Line
}

function Parse-TomlHeaderPs([string]$Trimmed) {
    if (-not ($Trimmed.StartsWith("[") -and $Trimmed.EndsWith("]"))) { return $null }
    $isArr = $Trimmed.StartsWith("[[") -and $Trimmed.EndsWith("]]")
    $inner = if ($isArr) { $Trimmed.Substring(2, $Trimmed.Length - 4) } else { $Trimmed.Substring(1, $Trimmed.Length - 2) }
    $parts = @($inner -split '\.' | ForEach-Object { $_.Trim().Trim('"', "'") } | Where-Object { $_ })
    if ($parts.Count -eq 0) { return $null }
    return ($parts -join ".")
}

function Unescape-TomlBasicPs([string]$Raw) {
    $sb = New-Object System.Text.StringBuilder
    $i = 0
    $n = $Raw.Length
    while ($i -lt $n) {
        $ch = $Raw[$i]
        if ($ch -eq '\' -and ($i + 1) -lt $n) {
            $nxt = $Raw[$i + 1]
            switch ($nxt) {
                'b' { [void]$sb.Append("`b"); $i += 2; continue }
                't' { [void]$sb.Append("`t"); $i += 2; continue }
                'n' { [void]$sb.Append("`n"); $i += 2; continue }
                'f' { [void]$sb.Append("`f"); $i += 2; continue }
                'r' { [void]$sb.Append("`r"); $i += 2; continue }
                '"' { [void]$sb.Append('"'); $i += 2; continue }
                '\' { [void]$sb.Append('\'); $i += 2; continue }
                'u' {
                    if (($i + 6) -le $n) {
                        [void]$sb.Append([char][Convert]::ToInt32($Raw.Substring($i + 2, 4), 16))
                        $i += 6
                        continue
                    }
                }
            }
        }
        [void]$sb.Append($ch)
        $i++
    }
    return $sb.ToString()
}

function Get-CodexNormaHubBearer([string]$Text) {
    $lines = $Text -split "\r?\n"
    $activeDelim = $null
    $inNh = $false
    foreach ($line in $lines) {
        $wasMulti = ($null -ne $activeDelim)
        $dRef = [ref]$activeDelim
        $noC = (Strip-TomlCommentPs $line $dRef).Trim()
        if ($wasMulti -or -not $noC) { continue }
        $hdr = Parse-TomlHeaderPs $noC
        if ($null -ne $hdr) {
            $inNh = ($hdr -eq "model_providers.normahub")
            continue
        }
        if ($inNh) {
            if ($noC -match '^experimental_bearer_token\s*=\s*"([^"\\]*(?:\\.[^"\\]*)*)"') {
                return (Unescape-TomlBasicPs $matches[1])
            }
            if ($noC -match "^experimental_bearer_token\s*=\s*'([^']*)'") {
                return $matches[1]
            }
        }
    }
    return ""
}

function Get-CodexRootProvider([string]$Text) {
    $lines = $Text -split "\r?\n"
    $activeDelim = $null
    foreach ($line in $lines) {
        $wasMulti = ($null -ne $activeDelim)
        $dRef = [ref]$activeDelim
        $noC = (Strip-TomlCommentPs $line $dRef).Trim()
        if ($wasMulti -or -not $noC) { continue }
        if ($null -ne (Parse-TomlHeaderPs $noC)) { break }
        if ($noC -match '^model_provider\s*=\s*"([^"]*)"') { return $matches[1].Trim() }
        if ($noC -match "^model_provider\s*=\s*'([^']*)'") { return $matches[1].Trim() }
    }
    return ""
}

function Remove-NormaHubCodexToml([string]$Text, [bool]$StripRootKeys = $true) {
    $lines = $Text -split "\r?\n"
    $kept = New-Object System.Collections.Generic.List[string]
    $inMarker = $null
    $skipTable = $false
    $seenTable = $false
    $currentTable = ""
    $inMultiline = $null
    $bracketDepth = 0
    $skipBraces = 0

    foreach ($line in $lines) {
        $trim = $line.Trim()
        if ($null -ne $inMultiline) {
            if (-not ($inMarker -or $skipTable -or $skipBraces -gt 0)) { $kept.Add($line) | Out-Null }
            $dRef = [ref]$inMultiline
            [void](Strip-TomlCommentPs $line $dRef)
            continue
        }
        if ($skipBraces -gt 0) {
            $skipBraces += ([regex]::Matches($line, '\{').Count - [regex]::Matches($line, '\}').Count)
            if ($skipBraces -lt 0) { $skipBraces = 0 }
            continue
        }
        if ($null -ne $inMarker) {
            if ($trim -eq $inMarker) { $inMarker = $null; continue }
            $dTmp = $null
            $noCTmp = (Strip-TomlCommentPs $line ([ref]$dTmp)).Trim()
            if ($null -ne (Parse-TomlHeaderPs $noCTmp)) {
                $inMarker = $null
            } else {
                $inMultiline = $dTmp
                continue
            }
        }
        if ($trim -eq "# BEGIN NORMAHUB CODEX ROOT") { $inMarker = "# END NORMAHUB CODEX ROOT"; continue }
        if ($trim -eq "# BEGIN NORMAHUB CODEX PROVIDER") { $inMarker = "# END NORMAHUB CODEX PROVIDER"; continue }

        $nextMulti = $null
        $noComment = (Strip-TomlCommentPs $line ([ref]$nextMulti)).Trim()
        if ($bracketDepth -eq 0) {
            $tableName = Parse-TomlHeaderPs $noComment
            if ($null -ne $tableName) {
                $seenTable = $true
                $currentTable = $tableName
                if ($tableName -eq "model_providers.normahub" -or $tableName.StartsWith("model_providers.normahub.")) {
                    $skipTable = $true
                    continue
                }
                $skipTable = $false
                $kept.Add($line) | Out-Null
                continue
            }
        }
        if ($skipTable) {
            $inMultiline = $nextMulti
            continue
        }
        if ($bracketDepth -eq 0 -and $noComment -match '^([^=]+)=(.*)$') {
            $normKey = (($matches[1] -split '\.' | ForEach-Object { $_.Trim().Trim('"', "'") }) -join ".")
            $isNhDotted = ($normKey -eq "model_providers.normahub" -or $normKey.StartsWith("model_providers.normahub.") -or ($currentTable -eq "model_providers" -and ($normKey -eq "normahub" -or $normKey.StartsWith("normahub."))))
            if ($isNhDotted) {
                $valPart = $matches[2]
                $skipBraces = [Math]::Max(0, [regex]::Matches($valPart, '\{').Count - [regex]::Matches($valPart, '\}').Count)
                $inMultiline = $nextMulti
                continue
            }
            if ($StripRootKeys -and -not $seenTable -and ($normKey -eq "model" -or $normKey -eq "model_provider" -or $normKey -eq "model_catalog_json")) {
                $inMultiline = $nextMulti
                continue
            }
        }
        $kept.Add($line) | Out-Null
        $inMultiline = $nextMulti
        if ($null -eq $inMultiline) {
            $bracketDepth = [Math]::Max(0, $bracketDepth + ([regex]::Matches($noComment, '\[').Count - [regex]::Matches($noComment, '\]').Count))
        }
    }
    return ($kept -join "`r`n")
}

function Invoke-ConfigureClaude([string]$ActionName, [string]$Key, $Items, [string]$RequestedModel, [bool]$AllowMissingBackup = $false) {
    $paths = $ClaudePaths
    if ($ActionName -eq "restore") {
        $restored = Restore-LatestBackup $paths.BackupDir @{ "settings.json" = $paths.Settings; "claude.json" = $paths.ClaudeJson }
        if ($restored.Count -eq 0) {
            if ($AllowMissingBackup) { return $false }
            throw "No Claude backups found in $($paths.BackupDir)"
        }
        foreach ($r in $restored) { Write-Host "Restored Claude config: $r" }
        return $true
    }
    if ($ActionName -eq "uninstall") {
        if (Test-Path -LiteralPath $paths.Settings) {
            $cfg = Load-JsonObject $paths.Settings
            $changed = $false
            $isNormaHubClaude = $false
            if ($cfg.ContainsKey("env") -and $cfg.env -is [hashtable]) {
                $baseVal = [string]$cfg.env["ANTHROPIC_BASE_URL"]
                $tokVal = [string]$cfg.env["ANTHROPIC_AUTH_TOKEN"]
                $isNormaHubClaude = ($baseVal.ToLowerInvariant().Contains("normahub") -or $tokVal.StartsWith("nr_hub_"))
                if ($isNormaHubClaude) {
                    foreach ($k in @("ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY", "CLAUDE_CODE_DISABLE_1M_CONTEXT", "ANTHROPIC_DEFAULT_OPUS_MODEL", "ANTHROPIC_DEFAULT_SONNET_MODEL", "ANTHROPIC_DEFAULT_HAIKU_MODEL", "ANTHROPIC_DEFAULT_FABLE_MODEL")) {
                        if ($cfg.env.ContainsKey($k)) { $cfg.env.Remove($k); $changed = $true }
                    }
                    if ($cfg.env.Count -eq 0) { $cfg.Remove("env"); $changed = $true }
                }
            }
            if ($isNormaHubClaude -and $cfg.ContainsKey("model") -and ([string]$cfg.model).StartsWith("claude-")) { $cfg.Remove("model"); $changed = $true }
            if ($changed) {
                Write-WithBackup $paths.Settings (($cfg | ConvertTo-Json -Depth 20) + "`n") $paths.BackupDir "settings.json" -IsUninstall | Out-Null
                Write-Host "Removed NormaHub Claude configuration from $($paths.Settings)"
            }
        }
        if (Test-Path -LiteralPath $paths.Catalog) {
            Remove-Item -LiteralPath $paths.Catalog -Force
            Write-Host "Removed $($paths.Catalog)"
        }
        return $true
    }

    $validItems = New-Object System.Collections.Generic.List[object]
    $modelIds = New-Object System.Collections.Generic.List[string]
    $seen = New-Object System.Collections.Generic.HashSet[string]
    foreach ($it in $Items) {
        if (-not $it.id) { continue }
        $id = ([string]$it.id).Trim()
        if ([string]::IsNullOrEmpty($id) -or -not $seen.Add($id)) { continue }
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

    $rawAuth = $settings.env["ANTHROPIC_AUTH_TOKEN"]
    $existingAuth = if ($rawAuth -is [string]) { $rawAuth.Trim() } else { "" }
    $effectiveKey = if ($Key) { $Key } else { $existingAuth }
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
    return $true
}

function Invoke-ConfigureCodex([string]$ActionName, [string]$Key, $Items, [string]$RequestedModel, [bool]$UseInline, [bool]$AllowMissingBackup = $false) {
    $paths = $CodexPaths
    if ($ActionName -eq "restore") {
        $restored = Restore-LatestBackup $paths.BackupDir @{ "config.toml" = $paths.Config }
        if ($restored.Count -eq 0) {
            if ($AllowMissingBackup) { return $false }
            throw "No Codex backups found in $($paths.BackupDir)"
        }
        foreach ($r in $restored) { Write-Host "Restored Codex config: $r" }
        return $true
    }
    if ($ActionName -eq "uninstall") {
        $resolvedCfg = Resolve-SafePath $paths.Config
        if (Test-Path -LiteralPath $resolvedCfg) {
            $raw = [IO.File]::ReadAllText($resolvedCfg, [System.Text.Encoding]::UTF8)
            $prov = Get-CodexRootProvider $raw
            $stripRoot = ($prov -eq "" -or $prov -eq "normahub")
            $cleaned = (Remove-NormaHubCodexToml $raw $stripRoot).Trim()
            $finalText = if ($cleaned) { $cleaned + "`r`n" } else { "" }
            if ($finalText -ne $raw) {
                Write-WithBackup $paths.Config $finalText $paths.BackupDir "config.toml" -IsUninstall | Out-Null
                Write-Host "Removed NormaHub Codex configuration from $($paths.Config)"
            }
        }
        if (Test-Path -LiteralPath $paths.Catalog) {
            Remove-Item -LiteralPath $paths.Catalog -Force
            Write-Host "Removed $($paths.Catalog)"
        }
        return $true
    }

    $catalog = New-Object System.Collections.Generic.List[object]
    $validItems = New-Object System.Collections.Generic.List[object]
    $seen = New-Object System.Collections.Generic.HashSet[string]
    $priority = 0
    foreach ($it in $Items) {
        if (-not $it.id) { continue }
        $id = ([string]$it.id).Trim()
        if ([string]::IsNullOrEmpty($id) -or -not $seen.Add($id)) { continue }
        if ((Test-ClaudeModel $id) -or (Test-MediaModel $id $it)) { continue }
        if (-not (Test-SupportsEndpoint $it "/v1/responses")) { continue }
        $priority++
        $context = if ($it.context_window -is [ValueType] -and $it.context_window -isnot [bool] -and $it.context_window -gt 0) { [long]$it.context_window } else { $null }
        $modalities = if ($it.capabilities -and $it.capabilities.vision -eq $true) { @("text", "image") } else { @("text") }
        $supVerb = $false
        if ($it.capabilities) {
            if ($it.capabilities.PSObject.Properties["verbosity"]) {
                $supVerb = [bool]$it.capabilities.verbosity
            } else {
                $supVerb = $true
            }
        }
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
            support_verbosity = $supVerb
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
    $catalogAbs = Resolve-SafePath $paths.Catalog
    Write-AtomicText -Path $paths.Catalog -Text (([ordered]@{ models = $catalog.ToArray() } | ConvertTo-Json -Depth 10) + "`n") -ProtectAcl

    $resolvedCfg = Resolve-SafePath $paths.Config
    $existing = if (Test-Path -LiteralPath $resolvedCfg) {
        [IO.File]::ReadAllText($resolvedCfg, [System.Text.Encoding]::UTF8)
    } else { "" }

    $preservedBearer = Get-CodexNormaHubBearer $existing
    $stripped = (Remove-NormaHubCodexToml $existing $true).Trim()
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
    return $true
}

function Invoke-ConfigureOpenCode([string]$ActionName, [string]$Key, $Items, [string]$RequestedModel, [bool]$UseInline, [bool]$AllowMissingBackup = $false) {
    $paths = $OpenCodePaths
    if ($ActionName -eq "restore") {
        $restored = Restore-LatestBackup $paths.BackupDir @{ "opencode.json" = (Join-Path $paths.Dir "opencode.json"); "opencode.jsonc" = (Join-Path $paths.Dir "opencode.jsonc") }
        if ($restored.Count -eq 0) {
            if ($AllowMissingBackup) { return $false }
            throw "No OpenCode backups found in $($paths.BackupDir)"
        }
        foreach ($r in $restored) { Write-Host "Restored OpenCode config: $r" }
        return $true
    }
    if ($ActionName -eq "uninstall") {
        if (Test-Path -LiteralPath $paths.Config) {
            $cfg = Load-JsonObject $paths.Config -AllowJsonc
            $changed = $false
            if ($cfg.ContainsKey("provider") -and $cfg.provider -is [hashtable]) {
                if ($cfg.provider.ContainsKey("normahub")) { $cfg.provider.Remove("normahub"); $changed = $true }
                if ($cfg.provider.ContainsKey("normahub-anthropic")) { $cfg.provider.Remove("normahub-anthropic"); $changed = $true }
                if ($cfg.provider.Count -eq 0 -and $changed) { $cfg.Remove("provider") }
            }
            if ($cfg.ContainsKey("model")) {
                $m = [string]$cfg.model
                if ($m.StartsWith("normahub/") -or $m.StartsWith("normahub-anthropic/")) { $cfg.Remove("model"); $changed = $true }
            }
            if ($changed) {
                Write-WithBackup $paths.Config (($cfg | ConvertTo-Json -Depth 20) + "`n") $paths.BackupDir $paths.ConfigName -IsUninstall | Out-Null
                Write-Host "Removed NormaHub OpenCode configuration from $($paths.Config)"
            }
        }
        return $true
    }

    $openaiModels = [ordered]@{}
    $anthropicModels = [ordered]@{}
    $openaiItems = New-Object System.Collections.Generic.List[object]
    $anthropicItems = New-Object System.Collections.Generic.List[object]
    $seen = New-Object System.Collections.Generic.HashSet[string]

    foreach ($it in $Items) {
        if (-not $it.id) { continue }
        $id = ([string]$it.id).Trim()
        if ([string]::IsNullOrEmpty($id) -or -not $seen.Add($id)) { continue }
        if ((Test-MediaModel $id $it) -or -not (Test-TextChatModel $it)) { continue }
        $context = if ($it.context_window -is [ValueType] -and $it.context_window -isnot [bool] -and $it.context_window -gt 0) { [long]$it.context_window } else { 128000 }
        $output = if ($it.max_output_tokens -is [ValueType] -and $it.max_output_tokens -isnot [bool] -and $it.max_output_tokens -gt 0) { [long]$it.max_output_tokens }
            elseif ($it.output_tokens -is [ValueType] -and $it.output_tokens -isnot [bool] -and $it.output_tokens -gt 0) { [long]$it.output_tokens }
            elseif ($it.limits -and $it.limits.output -is [ValueType] -and $it.limits.output -isnot [bool] -and $it.limits.output -gt 0) { [long]$it.limits.output }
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
    foreach ($pname in @("normahub", "normahub-anthropic")) {
        if ($config.provider.ContainsKey($pname) -and $config.provider[$pname] -is [hashtable] -and $config.provider[$pname].options -is [hashtable]) {
            $rawK = $config.provider[$pname].options["apiKey"]
            if ($rawK -is [string] -and -not [string]::IsNullOrWhiteSpace($rawK)) {
                $existingKey = $rawK.Trim()
                break
            }
        }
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
    return $true
}

function Get-OpenAiChatPair($Items, [string]$RequestedModel, [string]$ToolLabel) {
    $valid = New-Object System.Collections.Generic.List[object]
    $seen = New-Object System.Collections.Generic.HashSet[string]
    foreach ($it in $Items) {
        if (-not $it.id) { continue }
        $id = ([string]$it.id).Trim()
        if ([string]::IsNullOrEmpty($id) -or -not $seen.Add($id)) { continue }
        if ((Test-MediaModel $id $it) -or -not (Test-SupportsEndpoint $it "/v1/chat/completions")) { continue }
        $valid.Add($it) | Out-Null
    }
    if ($valid.Count -eq 0) { throw "NormaHub catalog contains no valid OpenAI-compatible models for $ToolLabel." }
    $ids = @($valid | ForEach-Object { [string]$_.id })
    if ($RequestedModel) {
        if ($ids -notcontains $RequestedModel) { throw "Requested $ToolLabel model '$RequestedModel' is not available." }
        $primaryId = $RequestedModel
    } else {
        $best = Get-BestModel $valid @("gpt-", "claude-sonnet-", "deepseek-", "gemini-")
        $primaryId = if ($best) { $best } else { $ids[0] }
    }
    $fastPool = New-Object System.Collections.Generic.List[object]
    foreach ($it in $valid) { if ([string]$it.id -ne $primaryId) { $fastPool.Add($it) | Out-Null } }
    $fastBest = if ($fastPool.Count -gt 0) { Get-BestModel $fastPool @("deepseek-", "gemini-", "qwen", "glm-", "claude-fable-", "claude-haiku-") } else { $null }
    $fastId = if ($fastBest) { $fastBest } elseif ($fastPool.Count -gt 0) { [string]$fastPool[0].id } else { $primaryId }
    $primaryObj = $valid | Where-Object { [string]$_.id -eq $primaryId } | Select-Object -First 1
    return @{ Primary = $primaryObj; PrimaryId = $primaryId; FastId = $fastId; All = $valid.ToArray() }
}

function ConvertTo-YamlDoubleQuoted([string]$Value) {
    $s = $Value.Replace('\', '\\').Replace('"', '\"').Replace("`r", '\r').Replace("`n", '\n').Replace("`t", '\t')
    return '"' + $s + '"'
}

function Invoke-ConfigureContinue([string]$ActionName, [string]$Key, $Items, [string]$RequestedModel, [bool]$UseInline, [bool]$AllowMissingBackup = $false) {
    $paths = $ContinuePaths
    if ($ActionName -eq "restore") {
        $restored = Restore-LatestBackup $paths.BackupDir @{ "config.yaml" = $paths.Config }
        if ($restored.Count -eq 0) {
            if ($AllowMissingBackup) { return $false }
            throw "No Continue backups found in $($paths.BackupDir)"
        }
        foreach ($r in $restored) { Write-Host "  continue  restored   $r" }
        return $true
    }
    $beginMark = "# BEGIN NORMAHUB CONTINUE"
    $endMark = "# END NORMAHUB CONTINUE"
    if ($ActionName -eq "uninstall") {
        if (Test-Path -LiteralPath $paths.Config) {
            $raw = [IO.File]::ReadAllText((Resolve-SafePath $paths.Config), [System.Text.Encoding]::UTF8)
            if ($raw.Contains($beginMark)) {
                $outLines = New-Object System.Collections.Generic.List[string]
                $skip = $false
                foreach ($line in ($raw -split "\r?\n")) {
                    $t = $line.Trim()
                    if ($t -eq $beginMark) { $skip = $true; continue }
                    if ($t -eq $endMark -and $skip) { $skip = $false; continue }
                    if (-not $skip) { $outLines.Add($line) | Out-Null }
                }
                $cleaned = ($outLines -join "`n").TrimEnd("`n") + "`n"
                Write-WithBackup $paths.Config $cleaned $paths.BackupDir "config.yaml" -IsUninstall | Out-Null
                Write-Host "  continue  removed    $($paths.Config)"
            }
        }
        return $true
    }

    $pair = Get-OpenAiChatPair $Items $RequestedModel "Continue"
    $existing = if (Test-Path -LiteralPath $paths.Config) { [IO.File]::ReadAllText((Resolve-SafePath $paths.Config), [System.Text.Encoding]::UTF8) } else { "" }
    $preservedKey = ""
    $inBlock = $false
    foreach ($line in ($existing -split "\r?\n")) {
        $t = $line.Trim()
        if ($t -eq $beginMark) { $inBlock = $true; continue }
        if ($t -eq $endMark) { $inBlock = $false; continue }
        if ($inBlock -and $t -match '^apiKey\s*:\s*(.+)$') {
            $kv = $Matches[1].Trim().Trim('"', "'")
            if ($kv -and -not $kv.Contains("secrets.NORMAHUB_API_KEY")) { $preservedKey = $kv }
        }
    }
    $inlineMode = $UseInline -or ($ActionName -eq "sync-models" -and $preservedKey -and -not $Key)
    $effKey = if ($Key) { $Key } else { $preservedKey }
    $keyExpr = if ($inlineMode -and $effKey) { ConvertTo-YamlDoubleQuoted $effKey } else { '${{ secrets.NORMAHUB_API_KEY }}' }

    $block = @(
        "  $beginMark",
        "  - name: NormaHub ($($pair.PrimaryId))",
        "    provider: openai",
        "    model: $($pair.PrimaryId)",
        "    apiBase: $OpenAiBaseUrl",
        "    apiKey: $keyExpr",
        "    roles:",
        "      - chat",
        "      - edit",
        "      - apply"
    )
    if ($pair.FastId -ne $pair.PrimaryId) {
        $block += @(
            "  - name: NormaHub Fast ($($pair.FastId))",
            "    provider: openai",
            "    model: $($pair.FastId)",
            "    apiBase: $OpenAiBaseUrl",
            "    apiKey: $keyExpr",
            "    roles:",
            "      - autocomplete",
            "      - summarize"
        )
    }
    $block += "  $endMark"

    $cleanLines = New-Object System.Collections.Generic.List[string]
    $skip = $false
    foreach ($line in ($existing -split "\r?\n")) {
        $t = $line.Trim()
        if ($t -eq $beginMark) { $skip = $true; continue }
        if ($t -eq $endMark -and $skip) { $skip = $false; continue }
        if (-not $skip) { $cleanLines.Add($line) | Out-Null }
    }
    $stripped = ($cleanLines -join "`n").TrimEnd()
    if ([string]::IsNullOrWhiteSpace($stripped)) {
        $rendered = (@("name: NormaHub Local Config", "version: 1.0.0", "schema: v1", "models:") + $block) -join "`n"
    } else {
        $finalLines = New-Object System.Collections.Generic.List[string]
        $inserted = $false
        foreach ($line in $cleanLines) {
            if (-not $inserted -and $line -match '^models\s*:\s*(\[\s*\])?\s*$') {
                $finalLines.Add("models:") | Out-Null
                foreach ($b in $block) { $finalLines.Add($b) | Out-Null }
                $inserted = $true
            } else {
                $finalLines.Add($line) | Out-Null
            }
        }
        if (-not $inserted) {
            $finalLines.Add("models:") | Out-Null
            foreach ($b in $block) { $finalLines.Add($b) | Out-Null }
        }
        $rendered = ($finalLines -join "`n").TrimEnd()
    }
    New-Item -ItemType Directory -Force -Path $paths.Dir | Out-Null
    Write-WithBackup $paths.Config ($rendered + "`n") $paths.BackupDir "config.yaml" | Out-Null
    Write-Host "  continue  configured  model=$($pair.PrimaryId)  $($paths.Config)"
    return $true
}

function Invoke-ConfigureRoo([string]$ActionName, [string]$Key, $Items, [string]$RequestedModel, [bool]$UseInline, [bool]$AllowMissingBackup = $false) {
    $paths = $ProfilesPaths
    if ($ActionName -eq "restore") {
        $restored = Restore-LatestBackup $paths.BackupDir @{ "roo-code-settings.json" = $paths.Roo }
        if ($restored.Count -eq 0) {
            if ($AllowMissingBackup) { return $false }
            throw "No Roo Code backups found in $($paths.BackupDir)"
        }
        foreach ($r in $restored) { Write-Host "  roo       restored   $r" }
        return $true
    }
    if ($ActionName -eq "uninstall") {
        if (Test-Path -LiteralPath $paths.Roo) {
            $cfg = Load-JsonObject $paths.Roo
            if ($cfg.ContainsKey("providerProfiles") -and $cfg.providerProfiles -is [hashtable]) {
                $pp = $cfg.providerProfiles
                if ($pp.ContainsKey("apiConfigs") -and $pp.apiConfigs -is [hashtable] -and $pp.apiConfigs.ContainsKey("NormaHub")) {
                    $pp.apiConfigs.Remove("NormaHub")
                    if ($pp["currentApiConfigName"] -eq "NormaHub") { $pp["currentApiConfigName"] = "" }
                    if ($pp.apiConfigs.Count -eq 0) {
                        Remove-Item -LiteralPath $paths.Roo -Force
                    } else {
                        Write-WithBackup $paths.Roo (($cfg | ConvertTo-Json -Depth 20) + "`n") $paths.BackupDir "roo-code-settings.json" -IsUninstall | Out-Null
                    }
                    Write-Host "  roo       removed    $($paths.Roo)"
                }
            }
        }
        return $true
    }
    $pair = Get-OpenAiChatPair $Items $RequestedModel "Roo Code"
    $p = $pair.Primary
    $data = Load-JsonObject $paths.Roo
    if (-not $data.ContainsKey("providerProfiles") -or $data.providerProfiles -isnot [hashtable]) { $data["providerProfiles"] = @{} }
    $ppObj = $data["providerProfiles"]
    if (-not $ppObj.ContainsKey("apiConfigs") -or $ppObj.apiConfigs -isnot [hashtable]) { $ppObj["apiConfigs"] = @{} }
    $existingKey = ""
    if ($ppObj.apiConfigs.ContainsKey("NormaHub") -and $ppObj.apiConfigs["NormaHub"] -is [hashtable]) {
        $rk = $ppObj.apiConfigs["NormaHub"]["openAiApiKey"]
        if ($rk -is [string]) { $existingKey = $rk.Trim() }
    }
    $ph = '${NORMAHUB_API_KEY}'
    $inlineMode = $UseInline -or ($ActionName -eq "sync-models" -and $existingKey -and $existingKey -ne $ph -and -not $Key)
    $kv = if ($inlineMode) { if ($Key) { $Key } else { $existingKey } } else { $ph }
    $ctx = if ($p.context_window -is [ValueType] -and $p.context_window -gt 0) { [long]$p.context_window } else { 128000 }
    $out = if ($p.max_output_tokens -is [ValueType] -and $p.max_output_tokens -gt 0) { [long]$p.max_output_tokens } else { 65536 }
    $vis = [bool]($p.capabilities -and $p.capabilities.vision -eq $true)
    $ppObj.apiConfigs["NormaHub"] = @{
        id = "normahub"
        apiProvider = "openai"
        openAiBaseUrl = $OpenAiBaseUrl
        openAiApiKey = $kv
        openAiModelId = $pair.PrimaryId
        diffEnabled = $true
        todoListEnabled = $true
        openAiCustomModelInfo = @{ maxTokens = $out; contextWindow = $ctx; supportsImages = $vis; supportsPromptCache = $false }
    }
    if (-not $ppObj["currentApiConfigName"]) { $ppObj["currentApiConfigName"] = "NormaHub" }
    New-Item -ItemType Directory -Force -Path $paths.Dir | Out-Null
    Write-WithBackup $paths.Roo (($data | ConvertTo-Json -Depth 20) + "`n") $paths.BackupDir "roo-code-settings.json" | Out-Null
    Write-Host "  roo       configured  model=$($pair.PrimaryId)  $($paths.Roo)"
    return $true
}

function Invoke-ConfigureCline([string]$ActionName, [string]$Key, $Items, [string]$RequestedModel, [bool]$UseInline, [bool]$AllowMissingBackup = $false) {
    $paths = $ProfilesPaths
    if ($ActionName -eq "restore") {
        $map = @{ "cline-openai-compatible.json" = $paths.Cline }
        if (Test-Path -LiteralPath $paths.BackupDir) {
            if (Get-ChildItem -LiteralPath $paths.BackupDir -Filter "cline-globalState.json.*.bak" -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike "*.pre-uninstall.bak" }) {
                $map["cline-globalState.json"] = $paths.ClineGlobalState
            }
        }
        $restored = Restore-LatestBackup $paths.BackupDir $map
        if ($restored.Count -eq 0) {
            if ($AllowMissingBackup) { return $false }
            throw "No Cline backups found in $($paths.BackupDir)"
        }
        foreach ($r in $restored) { Write-Host "  cline     restored   $r" }
        return $true
    }
    if ($ActionName -eq "uninstall") {
        if (Test-Path -LiteralPath $paths.Cline) { Remove-Item -LiteralPath $paths.Cline -Force; Write-Host "  cline     removed    $($paths.Cline)" }
        if (Test-Path -LiteralPath $paths.ClineGlobalState) {
            $gs = Load-JsonObject $paths.ClineGlobalState
            if (([string]$gs["openAiBaseUrl"]).ToLowerInvariant().Contains("normahub")) {
                foreach ($rk in @("openAiBaseUrl", "openAiApiKey", "openAiModelId")) { $gs.Remove($rk) }
                Write-WithBackup $paths.ClineGlobalState (($gs | ConvertTo-Json -Depth 20) + "`n") $paths.BackupDir "cline-globalState.json" -IsUninstall | Out-Null
            }
        }
        return $true
    }
    $pair = Get-OpenAiChatPair $Items $RequestedModel "Cline"
    $existing = Load-JsonObject $paths.Cline
    $rk = if ($existing.ContainsKey("openAiApiKey") -and $existing["openAiApiKey"] -is [string]) { ([string]$existing["openAiApiKey"]).Trim() } else { "" }
    $ph = '${NORMAHUB_API_KEY}'
    $inlineMode = $UseInline -or ($ActionName -eq "sync-models" -and $rk -and $rk -ne $ph -and -not $Key)
    $kv = if ($inlineMode) { if ($Key) { $Key } else { $rk } } else { $ph }
    $rec = @($pair.All | Select-Object -First 12 | ForEach-Object { [string]$_.id })
    $payload = [ordered]@{
        apiProvider = "openai-compatible"
        openAiBaseUrl = $OpenAiBaseUrl
        openAiApiKey = $kv
        openAiModelId = $pair.PrimaryId
        planModeApiProvider = "openai-compatible"
        actModeApiProvider = "openai-compatible"
        recommendedModels = $rec
        fastModel = $pair.FastId
        docs = "https://normahub.cc/guides/cline"
    }
    New-Item -ItemType Directory -Force -Path $paths.Dir | Out-Null
    Write-WithBackup $paths.Cline (($payload | ConvertTo-Json -Depth 15) + "`n") $paths.BackupDir "cline-openai-compatible.json" | Out-Null
    if (Test-Path -LiteralPath $paths.ClineGlobalState) {
        $gs = Load-JsonObject $paths.ClineGlobalState
        $gs["apiProvider"] = "openai-compatible"
        $gs["openAiBaseUrl"] = $OpenAiBaseUrl
        $gs["openAiModelId"] = $pair.PrimaryId
        $gs["planModeApiProvider"] = "openai-compatible"
        $gs["actModeApiProvider"] = "openai-compatible"
        if ($inlineMode -and $kv -ne $ph) { $gs["openAiApiKey"] = $kv }
        Write-WithBackup $paths.ClineGlobalState (($gs | ConvertTo-Json -Depth 20) + "`n") $paths.BackupDir "cline-globalState.json" | Out-Null
    }
    Write-Host "  cline     configured  model=$($pair.PrimaryId)  $($paths.Cline)"
    return $true
}

function Invoke-ConfigureCursor([string]$ActionName, $Items, [string]$RequestedModel, [bool]$AllowMissingBackup = $false) {
    $paths = $ProfilesPaths
    if ($ActionName -eq "restore") {
        $restored = Restore-LatestBackup $paths.BackupDir @{ "cursor-normahub.json" = $paths.Cursor }
        if ($restored.Count -eq 0) {
            if ($AllowMissingBackup) { return $false }
            throw "No Cursor backups found in $($paths.BackupDir)"
        }
        foreach ($r in $restored) { Write-Host "  cursor    restored   $r" }
        return $true
    }
    if ($ActionName -eq "uninstall") {
        if (Test-Path -LiteralPath $paths.Cursor) { Remove-Item -LiteralPath $paths.Cursor -Force; Write-Host "  cursor    removed    $($paths.Cursor)" }
        return $true
    }
    $pair = Get-OpenAiChatPair $Items $RequestedModel "Cursor"
    $rec = @($pair.All | Select-Object -First 12 | ForEach-Object { [string]$_.id })
    $manifest = [ordered]@{
        provider = "normahub"
        overrideOpenAIBaseUrl = $OpenAiBaseUrl
        defaultModel = $pair.PrimaryId
        fastModel = $pair.FastId
        recommendedModels = $rec
        steps = @(
            "Open Cursor Settings -> Models -> Enable OpenAI API Key and paste your key from https://normahub.cc/dashboard",
            "Enable Override OpenAI Base URL and set $OpenAiBaseUrl",
            "Add Model ID $($pair.PrimaryId) (and $($pair.FastId) for fast tasks), then click Verify"
        )
        docs = "https://normahub.cc/guides/cursor"
    }
    New-Item -ItemType Directory -Force -Path $paths.Dir | Out-Null
    Write-WithBackup $paths.Cursor (($manifest | ConvertTo-Json -Depth 15) + "`n") $paths.BackupDir "cursor-normahub.json" | Out-Null
    Write-Host "  cursor    configured  model=$($pair.PrimaryId)  $($paths.Cursor)"
    return $true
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
if ($Model -and ($SelectedTool -in @("all", "ide", "everything")) -and ($Action -eq "install" -or $Action -eq "sync-models")) {
    throw "-Model requires a specific -Tool (claude, codex, opencode, continue, roo, cline, or cursor)."
}

$CatalogItems = @()
if ($Action -eq "install" -or $Action -eq "sync-models") {
    $CatalogItems = Get-LiveCatalogItems
}

$Targets = if ($SelectedTool -eq "all") {
    @("claude", "codex", "opencode")
} elseif ($SelectedTool -eq "ide") {
    @("continue", "roo", "cline", "cursor")
} elseif ($SelectedTool -eq "everything") {
    @("claude", "codex", "opencode", "continue", "roo", "cline", "cursor")
} else {
    @($SelectedTool)
}
$AllowMissing = ($Targets.Count -gt 1)
$RestoredAny = $false
try {
    foreach ($t in $Targets) {
        if ($t -eq "claude") { $RestoredAny = (Invoke-ConfigureClaude $Action $ApiKey $CatalogItems $Model $AllowMissing) -or $RestoredAny }
        elseif ($t -eq "codex") { $RestoredAny = (Invoke-ConfigureCodex $Action $ApiKey $CatalogItems $Model ([bool]$InlineKey) $AllowMissing) -or $RestoredAny }
        elseif ($t -eq "opencode") { $RestoredAny = (Invoke-ConfigureOpenCode $Action $ApiKey $CatalogItems $Model ([bool]$InlineKey) $AllowMissing) -or $RestoredAny }
        elseif ($t -eq "continue") { $RestoredAny = (Invoke-ConfigureContinue $Action $ApiKey $CatalogItems $Model ([bool]$InlineKey) $AllowMissing) -or $RestoredAny }
        elseif ($t -eq "roo") { $RestoredAny = (Invoke-ConfigureRoo $Action $ApiKey $CatalogItems $Model ([bool]$InlineKey) $AllowMissing) -or $RestoredAny }
        elseif ($t -eq "cline") { $RestoredAny = (Invoke-ConfigureCline $Action $ApiKey $CatalogItems $Model ([bool]$InlineKey) $AllowMissing) -or $RestoredAny }
        elseif ($t -eq "cursor") { $RestoredAny = (Invoke-ConfigureCursor $Action $CatalogItems $Model $AllowMissing) -or $RestoredAny }
    }
    if ($Action -eq "restore" -and -not $RestoredAny) {
        throw "No backups found to restore."
    }
} finally {
    $ApiKey = $null
}

if ($Action -eq "install" -or $Action -eq "sync-models") {
    Write-Host "Docs: $DocsUrl | Restart your AI tool(s) to apply changes."
    if ($Targets | Where-Object { $_ -in @("continue", "roo", "cline", "cursor") }) {
        Write-Host "Using VS Code? Native BYOK extension: https://github.com/normahubcc/normahub-vscode-extension"
    }
}
