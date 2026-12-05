<#
.SYNOPSIS
NormaHub Windows Network, Gateway Health & Local Config Diagnostic Tool.
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$KeyArg = "",
    [switch]$Json,
    [Alias("h")]
    [switch]$Help
)

$ErrorActionPreference = "Stop"

$HostName = "api.normahub.cc"
$BaseUrl = "https://api.normahub.cc/v1"
$HealthUrl = "https://api.normahub.cc/health"
$CatalogUrl = "https://api.normahub.cc/api/v1/public/models"
$DocsUrl = "https://normahub.cc/docs"
$DashboardUrl = "https://normahub.cc/dashboard"

if ($KeyArg -in @("--help", "-h")) {
    $Help = $true
    $KeyArg = ""
} elseif ($KeyArg -eq "--json") {
    $Json = $true
    $KeyArg = ""
} elseif ($KeyArg -like "-*") {
    Write-Error "Unknown option: $KeyArg"
    exit 2
}

if ($Help) {
    @"
Usage: doctor.ps1 [-Json] [-Help] [API_KEY]

Checks DNS, proxy/TLS, /health, public catalog, API key authentication,
and local AI tool configs (Claude, Codex, OpenCode, Continue, Roo, Cline, Cursor).
Read-only: modifies no files. Prefer `$env:NORMAHUB_API_KEY over passing API_KEY as a CLI argument.
Docs: $DocsUrl
"@
    exit 0
}

[Net.ServicePointManager]::SecurityProtocol = (
    [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
)

$ApiKey = ""
if ($KeyArg) {
    Write-Warning "Passing the API key as an argument exposes it in command history. Prefer `$env:NORMAHUB_API_KEY."
    $ApiKey = $KeyArg
} elseif ($env:NORMAHUB_API_KEY) {
    $ApiKey = [string]$env:NORMAHUB_API_KEY
}

if ($ApiKey -and $ApiKey -notmatch '^[\x21-\x7E]+\z') {
    Write-Error "API key contains whitespace or non-printable control characters."
    exit 2
}

$Errors = 0
$Warnings = 0
$ResolvedIp = $null
$HealthHttp = 0
$CatalogHttp = 0
$AuthStatus = "skipped"
$AuthHttp = 0
$AuditItems = New-Object System.Collections.Generic.List[object]

function Write-Diag([string]$Text, [string]$Color = "Gray") {
    if (-not $Json) {
        Write-Host $Text -ForegroundColor $Color
    }
}

Write-Diag "normahub / doctor  ($HostName · $BaseUrl)" White
Write-Diag "------------------------------------------------------------------------" DarkGray

function Get-HttpStatusCode($Err) {
    $ex = $Err.Exception
    if ($null -eq $ex) { return 0 }
    if ($ex.PSObject.Properties["Response"] -and $null -ne $ex.Response) {
        try { return [int]$ex.Response.StatusCode } catch {}
    }
    return 0
}

function Remove-JsoncCommentsDiag([string]$Raw) {
    $sb = New-Object System.Text.StringBuilder
    $i = 0; $n = $Raw.Length; $inString = $false
    while ($i -lt $n) {
        $ch = $Raw[$i]
        if ($inString) {
            [void]$sb.Append($ch)
            if ($ch -eq '\' -and ($i + 1) -lt $n) { [void]$sb.Append($Raw[$i + 1]); $i += 2; continue }
            if ($ch -eq '"') { $inString = $false }
            $i++; continue
        }
        if ($ch -eq '"') { $inString = $true; [void]$sb.Append($ch); $i++ }
        elseif ($ch -eq '/' -and ($i + 1) -lt $n -and $Raw[$i + 1] -eq '/') {
            $i += 2; while ($i -lt $n -and $Raw[$i] -ne "`n" -and $Raw[$i] -ne "`r") { $i++ }
        } elseif ($ch -eq '/' -and ($i + 1) -lt $n -and $Raw[$i + 1] -eq '*') {
            $i += 2; while (($i + 1) -lt $n -and -not ($Raw[$i] -eq '*' -and $Raw[$i + 1] -eq '/')) { $i++ }
            if (($i + 1) -ge $n) { throw "Unterminated /* comment" }
            $i += 2
        } else { [void]$sb.Append($ch); $i++ }
    }
    $nc = $sb.ToString(); $out = New-Object System.Text.StringBuilder
    $m = $nc.Length; $i = 0; $inString = $false
    while ($i -lt $m) {
        $ch = $nc[$i]
        if ($inString) {
            [void]$out.Append($ch)
            if ($ch -eq '\' -and ($i + 1) -lt $m) { [void]$out.Append($nc[$i + 1]); $i += 2; continue }
            if ($ch -eq '"') { $inString = $false }
            $i++; continue
        }
        if ($ch -eq '"') { $inString = $true; [void]$out.Append($ch); $i++; continue }
        if ($ch -eq ',') {
            $j = $i + 1
            while ($j -lt $m -and ($nc[$j] -eq ' ' -or $nc[$j] -eq "`t" -or $nc[$j] -eq "`r" -or $nc[$j] -eq "`n")) { $j++ }
            if ($j -lt $m -and ($nc[$j] -eq '}' -or $nc[$j] -eq ']')) { $i++; continue }
        }
        [void]$out.Append($ch); $i++
    }
    return $out.ToString()
}

$ProxyEnv = @("HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy") | Where-Object { [Environment]::GetEnvironmentVariable($_) }

# Step 1: DNS Resolution
try {
    $addrs = [System.Net.Dns]::GetHostAddresses($HostName)
    $ResolvedIp = $addrs[0].IPAddressToString
    Write-Diag "[1/5] DNS ($HostName): [OK] Resolved to $ResolvedIp" Green
} catch {
    if ($ProxyEnv.Count -gt 0) {
        $Warnings++
        Write-Diag "[1/5] DNS ($HostName): [WARN] Local DNS lookup failed while proxy env set ($($ProxyEnv -join ', '))" Yellow
    } else {
        Write-Diag "[1/5] DNS ($HostName): [FAIL] $($_.Exception.Message)" Red
        $Errors++
    }
}

# Step 2: TLS & /health (proxy-aware HTTP client)
try {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $healthResp = Invoke-WebRequest -Uri $HealthUrl -Method Get -TimeoutSec 12 -UseBasicParsing -ErrorAction Stop
    $sw.Stop()
    $HealthHttp = [int]$healthResp.StatusCode
    if ($HealthHttp -eq 200) {
        Write-Diag "[2/5] TLS & /health: [OK] HTTP 200 ($($sw.ElapsedMilliseconds)ms)" Green
    } else {
        Write-Diag "[2/5] TLS & /health: [FAIL] HTTP $HealthHttp" Red
        $Errors++
    }
} catch {
    $HealthHttp = Get-HttpStatusCode $_
    Write-Diag "[2/5] TLS & /health: [FAIL] HTTP $HealthHttp ($($_.Exception.Message))" Red
    $Errors++
}

# Step 3: Public Catalog
try {
    $cat = Invoke-RestMethod -Uri $CatalogUrl -Method Get -TimeoutSec 12 -ErrorAction Stop
    $modelsList = if ($null -ne $cat -and $cat.models) { @($cat.models) } elseif ($null -ne $cat -and $cat.data) { @($cat.data) } else { @() }
    $count = $modelsList.Count
    if ($count -gt 0) {
        $CatalogHttp = 200
        Write-Diag "[3/5] Public Model Catalog: [OK] HTTP 200 ($count models)" Green
    } else {
        $CatalogHttp = 200
        Write-Diag "[3/5] Public Model Catalog: [FAIL] Empty or HTML payload returned" Red
        $Errors++
    }
} catch {
    $CatalogHttp = Get-HttpStatusCode $_
    Write-Diag "[3/5] Public Model Catalog: [FAIL] HTTP $CatalogHttp ($($_.Exception.Message))" Red
    $Errors++
}

# Step 4: API Key Authentication
if (-not [string]::IsNullOrEmpty($ApiKey)) {
    try {
        $authResp = Invoke-WebRequest -Uri "$BaseUrl/models" -Headers @{ "Authorization" = "Bearer $ApiKey" } -TimeoutSec 12 -Method Get -UseBasicParsing -ErrorAction Stop
        $AuthHttp = [int]$authResp.StatusCode
        if ($AuthHttp -eq 200) {
            $AuthStatus = "valid"
            Write-Diag "[4/5] API Key Auth: [OK] Valid and authorized (HTTP 200)" Green
        } else {
            $AuthStatus = "http_$AuthHttp"
            Write-Diag "[4/5] API Key Auth: [FAIL] Unexpected HTTP $AuthHttp" Red
            $Errors++
        }
    } catch {
        $AuthHttp = Get-HttpStatusCode $_
        if ($AuthHttp -eq 401) {
            $AuthStatus = "invalid_api_key"
            Write-Diag "[4/5] API Key Auth: [FAIL] Invalid API Key (HTTP 401 Unauthorized)" Red
        } elseif ($AuthHttp -eq 402) {
            $AuthStatus = "insufficient_balance"
            Write-Diag "[4/5] API Key Auth: [FAIL] Balance or limit depleted (HTTP 402). Top up: $DashboardUrl" Red
        } elseif ($AuthHttp -eq 403) {
            $AuthStatus = "forbidden"
            Write-Diag "[4/5] API Key Auth: [FAIL] Access forbidden (HTTP 403)" Red
        } elseif ($AuthHttp -eq 429) {
            $AuthStatus = "rate_or_budget_limit"
            Write-Diag "[4/5] API Key Auth: [FAIL] Rate limit or budget_exceeded (HTTP 429)" Red
        } else {
            $AuthStatus = "error_$AuthHttp"
            Write-Diag "[4/5] API Key Auth: [FAIL] HTTP $AuthHttp ($($_.Exception.Message))" Red
        }
        $Errors++
    }
} else {
    Write-Diag "[4/5] API Key Auth: [SKIP] No API key provided (set NORMAHUB_API_KEY)" Cyan
}

# Step 5: Local Tool Configuration Audit
function Add-Audit([string]$Level, [string]$Message) {
    $AuditItems.Add(@{ level = $Level; message = $Message }) | Out-Null
    if ($Level -eq "FAIL") {
        $script:Errors++
        Write-Diag "  [FAIL] $Message" Red
    } elseif ($Level -eq "WARN") {
        $script:Warnings++
        Write-Diag "  [WARN] $Message" Yellow
    } else {
        Write-Diag "  [OK] $Message" Green
    }
}

Write-Diag "[5/5] Local Tool Configuration Audit..." White
$claudeDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME ".claude" }
$claudeSettings = Join-Path $claudeDir "settings.json"
$claudeJson = if ($env:CLAUDE_CONFIG_DIR) { Join-Path $env:CLAUDE_CONFIG_DIR ".claude.json" } else { Join-Path $HOME ".claude.json" }

if ($env:ANTHROPIC_API_KEY) {
    Add-Audit "WARN" "ANTHROPIC_API_KEY env var is set and may conflict with Claude ANTHROPIC_AUTH_TOKEN"
}
if (Test-Path -LiteralPath $claudeSettings) {
    try {
        $csRaw = [IO.File]::ReadAllText($claudeSettings, [System.Text.Encoding]::UTF8)
        $cs = $csRaw | ConvertFrom-Json
        if ($cs.env -and $cs.env.ANTHROPIC_BASE_URL) {
            $baseStr = [string]$cs.env.ANTHROPIC_BASE_URL
            if ($baseStr.ToLowerInvariant().Contains("normahub") -and $baseStr.TrimEnd("/").EndsWith("/v1")) {
                Add-Audit "FAIL" "${claudeSettings}: ANTHROPIC_BASE_URL must NOT include /v1"
            }
        }
        if ($cs.env -and $cs.env.PSObject.Properties["ANTHROPIC_DEFAULT_FABLE_MODEL"]) {
            Add-Audit "WARN" "${claudeSettings}: deprecated ANTHROPIC_DEFAULT_FABLE_MODEL present; use ANTHROPIC_DEFAULT_HAIKU_MODEL"
        }
    } catch {
        Add-Audit "FAIL" "${claudeSettings}: invalid JSON or unreadable"
    }
    if (-not (Test-Path -LiteralPath $claudeJson)) {
        Add-Audit "WARN" "$claudeJson missing (hasCompletedOnboarding: true needed to skip login prompt)"
    }
}

$ocDir = if ($env:OPENCODE_CONFIG_DIR) { $env:OPENCODE_CONFIG_DIR } elseif ($env:XDG_CONFIG_HOME) { Join-Path $env:XDG_CONFIG_HOME "opencode" } else { Join-Path (Join-Path $HOME ".config") "opencode" }
foreach ($name in @("opencode.json", "opencode.jsonc")) {
    $ocCfg = Join-Path $ocDir $name
    if (Test-Path -LiteralPath $ocCfg) {
        try {
            $raw = [IO.File]::ReadAllText($ocCfg, [System.Text.Encoding]::UTF8)
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $ocParsed = (Remove-JsoncCommentsDiag $raw) | ConvertFrom-Json
                if ($ocParsed.provider -and $ocParsed.provider.PSObject.Properties["normahub-anthropic"]) {
                    $ant = $ocParsed.provider."normahub-anthropic"
                    if ($ant.options -and $ant.options.baseURL) {
                        $antBase = [string]$ant.options.baseURL
                        if ($antBase.ToLowerInvariant().Contains("normahub") -and $antBase.TrimEnd("/").EndsWith("/v1")) {
                            Add-Audit "FAIL" "${ocCfg}: normahub-anthropic baseURL must NOT include /v1"
                        }
                    }
                }
            }
        } catch {
            Add-Audit "WARN" "${ocCfg}: invalid JSONC/JSON or unreadable"
        }
    }
}

$contDir = if ($env:CONTINUE_GLOBAL_DIR) { $env:CONTINUE_GLOBAL_DIR } else { Join-Path $HOME ".continue" }
$contCfg = Join-Path $contDir "config.yaml"
if (Test-Path -LiteralPath $contCfg) {
    try {
        $contRaw = [IO.File]::ReadAllText($contCfg, [System.Text.Encoding]::UTF8)
        foreach ($ln in ($contRaw -split "\r?\n")) {
            $s = $ln.Trim()
            if ($s.StartsWith("apiBase:") -and $s.ToLowerInvariant().Contains("normahub")) {
                $val = $s.Substring(8).Trim().Trim('"', "'")
                if (-not $val.TrimEnd("/").EndsWith("/v1")) {
                    Add-Audit "FAIL" "${contCfg}: Continue apiBase must include /v1 (found $val)"
                }
            }
        }
    } catch {
        Add-Audit "WARN" "${contCfg}: unreadable"
    }
}

$profDir = if ($env:NORMAHUB_PROFILES_DIR) { $env:NORMAHUB_PROFILES_DIR } else { Join-Path (Join-Path $HOME ".normahub") "profiles" }
foreach ($pname in @("roo-code-settings.json", "cline-openai-compatible.json", "cursor-normahub.json")) {
    $pf = Join-Path $profDir $pname
    if (Test-Path -LiteralPath $pf) {
        try {
            $null = ([IO.File]::ReadAllText($pf, [System.Text.Encoding]::UTF8)) | ConvertFrom-Json
        } catch {
            Add-Audit "WARN" "${pf}: invalid JSON or unreadable"
        }
    }
}

$clineGs = if ($env:CLINE_DIR) { Join-Path (Join-Path $env:CLINE_DIR "data") "globalState.json" } else { Join-Path (Join-Path (Join-Path $HOME ".cline") "data") "globalState.json" }
if (Test-Path -LiteralPath $clineGs) {
    try {
        $cg = ([IO.File]::ReadAllText($clineGs, [System.Text.Encoding]::UTF8)) | ConvertFrom-Json
        if ($cg.openAiBaseUrl) {
            $cb = [string]$cg.openAiBaseUrl
            if ($cb.ToLowerInvariant().Contains("normahub") -and -not $cb.TrimEnd("/").EndsWith("/v1")) {
                Add-Audit "FAIL" "${clineGs}: openAiBaseUrl must include /v1 (found $cb)"
            }
        }
    } catch {
        Add-Audit "WARN" "${clineGs}: invalid JSON or unreadable"
    }
}

if ($AuditItems.Count -eq 0) {
    Add-Audit "OK" "No local configuration issues detected"
}

if ($Json) {
    @{
        host = $HostName
        resolved_ip = $ResolvedIp
        health_http = $HealthHttp
        catalog_http = $CatalogHttp
        auth_status = $AuthStatus
        auth_http = $AuthHttp
        errors = $Errors
        warnings = $Warnings
        local_audit = $AuditItems.ToArray()
    } | ConvertTo-Json -Depth 10
} else {
    Write-Diag ""
    Write-Diag "------------------------------------------------------------------------" DarkGray
    if ($Errors -eq 0) {
        Write-Diag "PASS  $Warnings warning(s) · Connection to NormaHub is healthy." Green
        Write-Diag "      Docs: $DocsUrl | VS Code: https://github.com/normahubcc/normahub-vscode-extension" Gray
    } else {
        Write-Diag "FAIL  $Errors error(s), $Warnings warning(s) · Resolve FAIL items above." Red
    }
}

if ($Errors -eq 0) { exit 0 } else { exit 1 }
