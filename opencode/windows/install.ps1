<#
  AI Platform - opencode client installer (Windows, PowerShell 5.1+ / 7+)

  Installs into the global opencode config (%USERPROFILE%\.config\opencode, or $env:XDG_CONFIG_HOME\opencode):
    plugins\ai-platform-auth.ts       server plugin: Keycloak login (PKCE) + token refresh
    tui-plugins\ai-platform-login.ts  TUI plugin: /login and /logout slash commands
    opencode.json                     provider "ai-platform" merged in (existing settings kept, backup made)
    tui.json                          TUI plugin registered (existing settings kept, backup made)
  Air-gapped: if ..\..\airgap\dependencies\npm\*.tgz exist, @opencode-ai/plugin is installed from them.

  Usage:  powershell -ExecutionPolicy Bypass -File .\install.ps1 [-LiteLLMUrl http://host:4000]
#>
param(
  [string]$LiteLLMUrl = $(if ($env:LITELLM_URL) { $env:LITELLM_URL } else { "http://localhost:4000" })
)
$ErrorActionPreference = "Stop"
$Here   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Base   = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $env:USERPROFILE ".config" }
$CfgDir = Join-Path $Base "opencode"
$Stamp  = Get-Date -Format "yyyyMMddHHmmss"
$Utf8NoBom = New-Object System.Text.UTF8Encoding $false

New-Item -ItemType Directory -Force -Path (Join-Path $CfgDir "plugins"), (Join-Path $CfgDir "tui-plugins") | Out-Null
Copy-Item (Join-Path $Here "plugins\ai-platform-auth.ts")      (Join-Path $CfgDir "plugins\ai-platform-auth.ts") -Force
Copy-Item (Join-Path $Here "tui-plugins\ai-platform-login.ts") (Join-Path $CfgDir "tui-plugins\ai-platform-login.ts") -Force
Write-Host "installed  $CfgDir\plugins\ai-platform-auth.ts"
Write-Host "installed  $CfgDir\tui-plugins\ai-platform-login.ts"

# PSCustomObject -> ordered hashtable (PowerShell 5.1 has no ConvertFrom-Json -AsHashtable)
function ConvertTo-Hash($obj) {
  if ($null -eq $obj) { return $null }
  if ($obj -is [System.Management.Automation.PSCustomObject]) {
    $h = [ordered]@{}
    foreach ($p in $obj.PSObject.Properties) { $h[$p.Name] = ConvertTo-Hash $p.Value }
    return $h
  }
  if ($obj -is [System.Collections.IEnumerable] -and $obj -isnot [string]) {
    return ,@($obj | ForEach-Object { ConvertTo-Hash $_ })
  }
  return $obj
}

function Merge-Hash($a, $b) {
  foreach ($k in @($b.Keys)) {
    $v = $b[$k]
    if ($v -is [System.Collections.IDictionary] -and $a.Contains($k) -and $a[$k] -is [System.Collections.IDictionary]) {
      Merge-Hash $a[$k] $v | Out-Null
    } elseif ($v -is [array] -and $a.Contains($k) -and $a[$k] -is [array]) {
      $a[$k] = @($a[$k]) + @($v | Where-Object { $a[$k] -notcontains $_ })
    } else {
      $a[$k] = $v
    }
  }
  return $a
}

function Read-JsonFile($path) {
  if (-not (Test-Path $path)) { return [ordered]@{} }
  $text = [System.IO.File]::ReadAllText($path)
  if ([string]::IsNullOrWhiteSpace($text)) { return [ordered]@{} }
  return ConvertTo-Hash ($text | ConvertFrom-Json)
}

function Merge-JsonFile($target, $source) {
  if (Test-Path $target) { Copy-Item $target "$target.bak.$Stamp" -Force }
  $merged = Merge-Hash (Read-JsonFile $target) (Read-JsonFile $source)
  if ($merged.Contains("provider") -and $merged["provider"].Contains("ai-platform")) {
    $merged["provider"]["ai-platform"]["options"]["baseURL"] = $LiteLLMUrl.TrimEnd("/") + "/v1"
    # skills are synced from LiteLLM into this cache folder by the plugin
    $cacheBase = if ($env:XDG_CACHE_HOME) { $env:XDG_CACHE_HOME } else { Join-Path $env:USERPROFILE ".cache" }
    $skillsDir = Join-Path (Join-Path $cacheBase "opencode") "ai-platform-skills"
    New-Item -ItemType Directory -Force -Path $skillsDir | Out-Null
    if (-not $merged.Contains("skills")) { $merged["skills"] = [ordered]@{} }
    if (-not $merged["skills"].Contains("paths")) { $merged["skills"]["paths"] = @() }
    if (@($merged["skills"]["paths"]) -notcontains $skillsDir) { $merged["skills"]["paths"] = @($merged["skills"]["paths"]) + $skillsDir }
  }
  [System.IO.File]::WriteAllText($target, ($merged | ConvertTo-Json -Depth 32), $Utf8NoBom)
  Write-Host "merged     $target (backup: $(Split-Path -Leaf $target).bak.$Stamp)"
}

Merge-JsonFile (Join-Path $CfgDir "opencode.json") (Join-Path $Here "opencode.json")
Merge-JsonFile (Join-Path $CfgDir "tui.json")      (Join-Path $Here "tui.json")

# Offline install of the plugin type package (opencode otherwise fetches it from npm in the background).
$NpmDir = Join-Path $Here "..\..\airgap\dependencies\npm"
$tgz = @(Get-ChildItem -Path $NpmDir -Filter "opencode-ai-*.tgz" -ErrorAction SilentlyContinue)
if ($tgz.Count -gt 0 -and (Get-Command npm -ErrorAction SilentlyContinue)) {
  Push-Location $CfgDir
  try {
    npm install --no-audit --no-fund --offline ($tgz | ForEach-Object { $_.FullName }) | Out-Null
    Write-Host "installed  @opencode-ai/plugin from $NpmDir (offline)"
  } finally { Pop-Location }
}

$issuer = if ($env:KEYCLOAK_ISSUER) { $env:KEYCLOAK_ISSUER } else { "http://localhost:8080/realms/ai-platform" }
Write-Host ""
Write-Host "Done. Start opencode and type /login - your browser opens the AI Platform (Keycloak) login page."
Write-Host "  /logout       sign out (revokes the Keycloak session)"
Write-Host "  CLI login:    opencode auth login -p ai-platform"
Write-Host "Keycloak issuer: $issuer (set `$env:KEYCLOAK_ISSUER to change)"
