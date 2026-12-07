<#
  AI Platform - opencode 2 client installer (Windows, PowerShell 5.1+ / 7+)

  Installs into the global opencode config (%USERPROFILE%\.config\opencode, or $env:XDG_CONFIG_HOME\opencode):
    plugins\ai-platform\server.ts      Keycloak login (integration "ai-platform", PKCE) + refresh/revoke,
                                       skills sync from LiteLLM, OpenSpec edit guard
    plugins\ai-platform\tui.tsx        /login and /logout dialogs (loaded automatically with server.ts; uses account.ts)
    plugins\ai-platform\settings.json  Keycloak issuer + LiteLLM URL for the plugin
    ai-platform-rules.md               platform rules, added to "instructions"
    opencode.json                      provider "ai-platform" merged in (existing settings kept, backup made)
  Removes the opencode 1.x platform files (plugins\ai-platform-auth.ts, tui-plugins\ai-platform-login.ts) if present:
  opencode 2 would try to load the old plugin and fail.

    -WithBinaries   also install opencode 2 from ..\..\..\airgap\dependencies\opencode-v2
    -Airgap         -WithBinaries + offline environment (no model catalog / free models / self-update)

  Usage:  powershell -ExecutionPolicy Bypass -File .\install.ps1 [-LiteLLMUrl http://host:4000] [-KeycloakIssuer http://host:8080/realms/ai-platform] [-WithBinaries] [-Airgap]
#>
param(
  [string]$LiteLLMUrl = $env:LITELLM_URL,   # default: the baseURL in opencode.json next to this script, without /v1
  [string]$KeycloakIssuer = $(if ($env:KEYCLOAK_ISSUER) { $env:KEYCLOAK_ISSUER } else { "http://localhost:8080/realms/ai-platform" }),
  [switch]$WithBinaries,
  [switch]$Airgap
)
$ErrorActionPreference = "Stop"
$Here      = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $LiteLLMUrl) {
  $LiteLLMUrl = ((Get-Content -Raw (Join-Path $Here "opencode.json") | ConvertFrom-Json).providers."ai-platform".settings.baseURL.TrimEnd("/")) -replace "/v1$", ""
}
$UserHome  = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$CfgBase   = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $UserHome ".config" }
$CacheBase = if ($env:XDG_CACHE_HOME) { $env:XDG_CACHE_HOME } else { Join-Path $UserHome ".cache" }
$CfgDir    = Join-Path $CfgBase "opencode"
$SkillsDir = Join-Path (Join-Path $CacheBase "opencode") "ai-platform-skills"
$Stamp     = Get-Date -Format "yyyyMMddHHmmss"
$Deps      = Join-Path $Here (Join-Path ".." (Join-Path ".." (Join-Path ".." (Join-Path "airgap" "dependencies"))))
$Utf8NoBom = New-Object System.Text.UTF8Encoding $false
if ($Airgap) { $WithBinaries = $true }

# 1. opencode binary (air-gap bundle) -------------------------------------------------------------
if ($WithBinaries) {
  $Bin = Join-Path (Join-Path $UserHome ".opencode") "bin"
  New-Item -ItemType Directory -Force -Path $Bin | Out-Null
  $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("aip-" + [guid]::NewGuid())
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  tar -xzf (Join-Path (Join-Path $Deps "opencode-v2") "opencode-windows-x64.tgz") -C $tmp   # tar.exe ships with Windows 10+
  Copy-Item (Join-Path $tmp "package/bin/opencode.exe") (Join-Path $Bin "opencode.exe") -Force
  Remove-Item -Recurse -Force $tmp
  $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
  if (($userPath -split ";") -notcontains $Bin) { [Environment]::SetEnvironmentVariable("Path", "$userPath;$Bin", "User") }
  $env:Path = "$Bin;$env:Path"
  Write-Host "installed  $Bin\opencode.exe (added to your user PATH; open a new terminal)"
}

# 2. require opencode 2 ---------------------------------------------------------------------------
if (Get-Command opencode -ErrorAction SilentlyContinue) {
  $ver = ((& opencode --version 2>$null) | Out-String).Trim() -replace '^.*?(\d+\.\d+\.\d+).*$', '$1'
  if (-not $ver.StartsWith("2.")) {
    throw "opencode $ver found; this client needs opencode 2. Install it: npm install -g @opencode/cli (or use ..\..\v1 for opencode 1.x)"
  }
} else {
  Write-Host "note       opencode is not on PATH yet; install opencode 2 (npm install -g @opencode/cli)"
}

# 3. plugin + rules ---------------------------------------------------------------------------------
New-Item -ItemType Directory -Force -Path (Join-Path $CfgDir "plugins"), $SkillsDir | Out-Null
# opencode 1.x leftovers
Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path (Join-Path $CfgDir "plugins") "ai-platform-auth.ts"), (Join-Path (Join-Path $CfgDir "tui-plugins") "ai-platform-login.ts")
$PluginDir = Join-Path (Join-Path $CfgDir "plugins") "ai-platform"
if (Test-Path $PluginDir) { Remove-Item -Recurse -Force $PluginDir }
Copy-Item -Recurse (Join-Path (Join-Path $Here "plugins") "ai-platform") $PluginDir
$settings = [ordered]@{ issuer = $KeycloakIssuer.TrimEnd("/"); litellmUrl = $LiteLLMUrl.TrimEnd("/") }
[System.IO.File]::WriteAllText((Join-Path $PluginDir "settings.json"), ($settings | ConvertTo-Json), $Utf8NoBom)
Copy-Item (Join-Path $Here "ai-platform-rules.md") (Join-Path $CfgDir "ai-platform-rules.md") -Force
Write-Host "installed  $PluginDir (server.ts, tui.tsx, account.ts, settings.json)"

# 4. opencode.json ----------------------------------------------------------------------------------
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
function Read-JsonFile($path) {
  if (-not (Test-Path $path)) { return [ordered]@{} }
  $text = [System.IO.File]::ReadAllText($path)
  if ([string]::IsNullOrWhiteSpace($text)) { return [ordered]@{} }
  return ConvertTo-Hash ($text | ConvertFrom-Json)
}
# list items are compared by their JSON text, so policy/permission objects are not duplicated
function Test-InList($list, $item) {
  $j = $item | ConvertTo-Json -Compress -Depth 32
  foreach ($x in @($list)) { if (($x | ConvertTo-Json -Compress -Depth 32) -eq $j) { return $true } }
  return $false
}
function Merge-Hash($a, $b) {
  foreach ($k in @($b.Keys)) {
    $v = $b[$k]
    if ($v -is [System.Collections.IDictionary] -and $a.Contains($k) -and $a[$k] -is [System.Collections.IDictionary]) {
      Merge-Hash $a[$k] $v | Out-Null
    } elseif ($v -is [array] -and $a.Contains($k) -and $a[$k] -is [array]) {
      $add = @($v | Where-Object { -not (Test-InList $a[$k] $_) })
      $a[$k] = @($a[$k]) + $add
    } else {
      $a[$k] = $v
    }
  }
  return $a
}

$Target = Join-Path $CfgDir "opencode.json"
if (Test-Path $Target) { Copy-Item $Target "$Target.bak.$Stamp" -Force }
$dst = Read-JsonFile $Target
$src = Read-JsonFile (Join-Path $Here "opencode.json")
# drop this platform's opencode 1.x keys (opencode 2 uses "providers", "policies", "commands", ...)
if ($dst.Contains("provider")) { $dst["provider"].Remove("ai-platform"); if ($dst["provider"].Count -eq 0) { $dst.Remove("provider") } }
if ($dst.Contains("enabled_providers") -and ((@($dst["enabled_providers"]) -join ",") -eq "ai-platform")) { $dst.Remove("enabled_providers") }
if ($dst.Contains("small_model") -and "$($dst["small_model"])".StartsWith("ai-platform/")) { $dst.Remove("small_model") }
if ($dst.Contains("skills") -and $dst["skills"] -is [System.Collections.IDictionary]) {   # v1 {"paths": [...]} -> v2 list
  $dst["skills"] = @(@($dst["skills"]["paths"]) + @($dst["skills"]["urls"]) | Where-Object { $_ })
}
if ($dst.Contains("providers")) { $dst["providers"].Remove("ai-platform") }   # the platform owns its provider
foreach ($key in "commands", "command") {   # /spec commands of earlier platform versions
  if ($dst.Contains($key) -and $dst[$key] -is [System.Collections.IDictionary]) {
    foreach ($n in "spec", "specs", "openspec", "openspecs") {
      if ($dst[$key].Contains($n) -and "$($dst[$key][$n]["template"])" -like "*openspec*") { $dst[$key].Remove($n) }
    }
    if ($dst[$key].Count -eq 0) { $dst.Remove($key) }
  }
}
$merged = Merge-Hash $dst $src
$merged["providers"]["ai-platform"]["settings"]["baseURL"] = $LiteLLMUrl.TrimEnd("/") + "/v1"
$rules = Join-Path $CfgDir "ai-platform-rules.md"
foreach ($pair in @(@("skills", $SkillsDir), @("instructions", $rules))) {
  $key, $value = $pair
  if (-not $merged.Contains($key)) { $merged[$key] = @() }
  if (@($merged[$key]) -notcontains $value) { $merged[$key] = @($merged[$key]) + $value }
}
[System.IO.File]::WriteAllText($Target, ($merged | ConvertTo-Json -Depth 32), $Utf8NoBom)
Write-Host "merged     $Target (backup: opencode.json.bak.$Stamp)"

# 5. offline environment ----------------------------------------------------------------------------
if ($Airgap) {
  foreach ($v in "OPENCODE_DISABLE_MODELS_FETCH", "OPENCODE_DISABLE_FREE_MODELS", "OPENCODE_DISABLE_AUTOUPDATE") {
    [Environment]::SetEnvironmentVariable($v, "1", "User")
    Set-Item -Path "env:$v" -Value "1"
  }
  Write-Host "configured OPENCODE_DISABLE_* user environment variables (open a new terminal)"
}

# 6. opencode 2 runs plugins in a shared background service: restart it so it loads the new plugin/config.
if (Get-Command opencode -ErrorAction SilentlyContinue) {
  if (((& opencode service status 2>$null) | Out-String) -match '^\s*http') {
    & opencode service restart *> $null
    Write-Host "restarted  opencode background service"
  }
}

Write-Host ""
Write-Host "Done. Start opencode and type /login - your browser opens the AI Platform (Keycloak) login page."
Write-Host "  /logout       sign out (revokes the Keycloak session)"
Write-Host "  CLI login:    opencode auth login ai-platform        CLI logout: opencode auth logout ai-platform"
Write-Host "Keycloak issuer: $KeycloakIssuer     LiteLLM: $LiteLLMUrl"
