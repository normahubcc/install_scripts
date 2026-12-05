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

$ErrorActionPreference = "Continue"

$HostName = "api.normahub.cc"
$BaseUrl = "https://api.normahub.cc/v1"
$HealthUrl = "https://api.normahub.cc/health"
$CatalogUrl = "https://api.normahub.cc/api/v1/public/models"
$DocsUrl = "https://normahub.cc/docs"
$DashboardUrl = "https://normahub.cc/dashboard"

if ($Help) {
    @"
Usage: doctor.ps1 [-Json] [-Help] [API_KEY]

Checks DNS, proxy/TLS, /health, public catalog, API key authentication,
and local AI tool configs (Claude Code, Codex CLI, OpenCode). Read-only.
Prefer `$env:NORMAHUB_API_KEY over passing API_KEY as a CLI argument.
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

Write-Diag "====================================================================" Cyan
Write-Diag "NormaHub Windows Network, API Gateway & Local Config Diagnostics" White
Write-Diag "Host: $HostName | Gateway: $BaseUrl | Docs: $DocsUrl" Gray
Write-Diag "====================================================================" Cyan

# Step 1: DNS Resolution
try {
    $addrs = [System.Net.Dns]::GetHostAddresses($HostName)
    $ResolvedIp = $addrs[0].IPAddressToString
    Write-Diag "[1/5] DNS ($HostName): [OK] Resolved to $ResolvedIp" Green
} catch {
    Write-Diag "[1/5] DNS ($HostName): [FAIL] $($_.Exception.Message)" Red
    $Errors++
}

# Step 2: TLS & /health (proxy-aware HTTP client)
try {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $healthResp = Invoke-WebRequest -Uri $HealthUrl -Method Get -TimeoutSec 12 -UseBasicParsing
    $sw.Stop()
    $HealthHttp = [int]$healthResp.StatusCode
    if ($HealthHttp -eq 200) {
        Write-Diag "[2/5] TLS & /health: [OK] HTTP 200 ($($sw.ElapsedMilliseconds)ms)" Green
    } else {
        Write-Diag "[2/5] TLS & /health: [FAIL] HTTP $HealthHttp" Red
        $Errors++
    }
} catch [System.Net.WebException] {
    if ($_.Exception.Response) {
        $HealthHttp = [int]$_.Exception.Response.StatusCode
    }
    Write-Diag "[2/5] TLS & /health: [FAIL] $($_.Exception.Message)" Red
    $Errors++
}

# Step 3: Public Catalog
try {
    $cat = Invoke-RestMethod -Uri $CatalogUrl -Method Get -TimeoutSec 12
    $count = if ($cat.models) { @($cat.models).Count } else { 0 }
    if ($count -gt 0) {
        $CatalogHttp = 200
        Write-Diag "[3/5] Public Model Catalog: [OK] HTTP 200 ($count models)" Green
    } else {
        $CatalogHttp = 200
        Write-Diag "[3/5] Public Model Catalog: [FAIL] Empty or HTML payload returned" Red
        $Errors++
    }
} catch {
    Write-Diag "[3/5] Public Model Catalog: [FAIL] $($_.Exception.Message)" Red
    $Errors++
}

# Step 4: API Key Authentication
if (-not [string]::IsNullOrEmpty($ApiKey)) {
    try {
        $authResp = Invoke-WebRequest -Uri "$BaseUrl/models" -Headers @{ "Authorization" = "Bearer $ApiKey" } -TimeoutSec 12 -Method Get -UseBasicParsing
        $AuthHttp = [int]$authResp.StatusCode
        if ($AuthHttp -eq 200) {
            $AuthStatus = "valid"
            Write-Diag "[4/5] API Key Auth: [OK] Valid and authorized (HTTP 200)" Green
        } else {
            $AuthStatus = "http_$AuthHttp"
            Write-Diag "[4/5] API Key Auth: [FAIL] Unexpected HTTP $AuthHttp" Red
            $Errors++
        }
    } catch [System.Net.WebException] {
        $httpResp = $_.Exception.Response
        $AuthHttp = if ($httpResp) { [int]$httpResp.StatusCode } else { 0 }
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
            Write-Diag "[4/5] API Key Auth: [FAIL] $($_.Exception.Message)" Red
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
        $cs = Get-Content -Raw -Encoding UTF8 -LiteralPath $claudeSettings | ConvertFrom-Json
        if ($cs.env -and $cs.env.ANTHROPIC_BASE_URL -and ([string]$cs.env.ANTHROPIC_BASE_URL).TrimEnd("/").EndsWith("/v1")) {
            Add-Audit "FAIL" "${claudeSettings}: ANTHROPIC_BASE_URL must NOT include /v1"
        }
        if ($cs.env -and $cs.env.PSObject.Properties["ANTHROPIC_DEFAULT_FABLE_MODEL"]) {
            Add-Audit "WARN" "${claudeSettings}: deprecated ANTHROPIC_DEFAULT_FABLE_MODEL present; use ANTHROPIC_DEFAULT_HAIKU_MODEL"
        }
    } catch {
        Add-Audit "FAIL" "${claudeSettings}: invalid JSON"
    }
    if (-not (Test-Path -LiteralPath $claudeJson)) {
        Add-Audit "WARN" "$claudeJson missing (hasCompletedOnboarding: true needed to skip login prompt)"
    }
}

$ocDir = if ($env:OPENCODE_CONFIG_DIR) { $env:OPENCODE_CONFIG_DIR } elseif ($env:XDG_CONFIG_HOME) { Join-Path $env:XDG_CONFIG_HOME "opencode" } else { Join-Path (Join-Path $HOME ".config") "opencode" }
foreach ($name in @("opencode.json", "opencode.jsonc")) {
    $ocCfg = Join-Path $ocDir $name
    if (Test-Path -LiteralPath $ocCfg) {
        $raw = Get-Content -Raw -Encoding UTF8 -LiteralPath $ocCfg
        if ($raw -match '"normahub-anthropic"[\s\S]*?"baseURL"\s*:\s*"https://api\.normahub\.cc/v1"') {
            Add-Audit "FAIL" "${ocCfg}: normahub-anthropic baseURL must NOT include /v1"
        }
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
    Write-Diag "--------------------------------------------------------------------" Cyan
    if ($Errors -eq 0) {
        Write-Diag "Diagnostics PASSED ($Warnings warning(s))." Green
        Write-Diag "Docs: $DocsUrl | Dashboard: $DashboardUrl" Gray
    } else {
        Write-Diag "Diagnostics FAILED with $Errors error(s) and $Warnings warning(s)." Red
    }
}

if ($Errors -eq 0) { exit 0 } else { exit 1 }
