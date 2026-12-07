<#
  AI Platform - opencode client installer (Windows, PowerShell 5.1+ / 7+)

  Installs into the global opencode config (%USERPROFILE%\.config\opencode, or $env:XDG_CONFIG_HOME\opencode):
    plugins\ai-platform-auth.ts       server plugin: Keycloak login (PKCE) + token refresh
    tui-plugins\ai-platform-login.ts  TUI plugin: /login and /logout slash commands
    opencode.json                     provider "ai-platform" merged in (existing settings kept, backup made)
    tui.json                          TUI plugin registered (existing settings kept, backup made)
  Air-gapped: plugin runtime packages come from ..\..\..\airgap\dependencies\npm (no npm needed);
              -WithBinaries also installs opencode from ..\..\..\airgap\dependencies\opencode;
              -Airgap = -WithBinaries + offline environment (no model catalog / LSP download / self-update).

  Usage:  powershell -ExecutionPolicy Bypass -File .\install.ps1 [-LiteLLMUrl http://host:4000] [-WithBinaries] [-Airgap]
#>
param(
  [string]$LiteLLMUrl = $(if ($env:LITELLM_URL) { $env:LITELLM_URL } else { "http://localhost:4000" }),
  [switch]$WithBinaries,
  [switch]$Airgap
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
Copy-Item (Join-Path $Here "ai-platform-rules.md") (Join-Path $CfgDir "ai-platform-rules.md") -Force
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
  $dst = Read-JsonFile $target
  $src = Read-JsonFile $source
  # the platform owns the "ai-platform" provider: replace it wholesale (drops models that no longer exist)
  if ($src.Contains("provider") -and $src["provider"].Contains("ai-platform") -and $dst.Contains("provider")) {
    $dst["provider"].Remove("ai-platform")
  }
  $merged = Merge-Hash $dst $src
  if ($merged.Contains("provider") -and $merged["provider"].Contains("ai-platform")) {
    $merged["provider"]["ai-platform"]["options"]["baseURL"] = $LiteLLMUrl.TrimEnd("/") + "/v1"
    # skills are synced from LiteLLM into this cache folder by the plugin
    $cacheBase = if ($env:XDG_CACHE_HOME) { $env:XDG_CACHE_HOME } else { Join-Path $env:USERPROFILE ".cache" }
    $skillsDir = Join-Path (Join-Path $cacheBase "opencode") "ai-platform-skills"
    New-Item -ItemType Directory -Force -Path $skillsDir | Out-Null
    if (-not $merged.Contains("skills")) { $merged["skills"] = [ordered]@{} }
    if (-not $merged["skills"].Contains("paths")) { $merged["skills"]["paths"] = @() }
    if (@($merged["skills"]["paths"]) -notcontains $skillsDir) { $merged["skills"]["paths"] = @($merged["skills"]["paths"]) + $skillsDir }
    # platform rules (spec-driven development) are always part of the system prompt
    $rules = Join-Path $CfgDir "ai-platform-rules.md"
    if (-not $merged.Contains("instructions")) { $merged["instructions"] = @() }
    if (@($merged["instructions"]) -notcontains $rules) { $merged["instructions"] = @($merged["instructions"]) + $rules }
  }
  [System.IO.File]::WriteAllText($target, ($merged | ConvertTo-Json -Depth 32), $Utf8NoBom)
  Write-Host "merged     $target (backup: $(Split-Path -Leaf $target).bak.$Stamp)"
}

Merge-JsonFile (Join-Path $CfgDir "opencode.json") (Join-Path $Here "opencode.json")
Merge-JsonFile (Join-Path $CfgDir "tui.json")      (Join-Path $Here "tui.json")

$Deps = Join-Path $Here "..\..\..\airgap\dependencies"
if ($Airgap) { $WithBinaries = $true }

# Air-gap (optional): opencode from the bundle into %USERPROFILE%\.opencode\bin
if ($WithBinaries) {
  $Bin = Join-Path $env:USERPROFILE ".opencode\bin"
  New-Item -ItemType Directory -Force -Path $Bin | Out-Null
  Expand-Archive -Path (Join-Path $Deps "opencode\opencode-windows-x64.zip") -DestinationPath $Bin -Force
  $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
  if (($userPath -split ";") -notcontains $Bin) { [Environment]::SetEnvironmentVariable("Path", "$userPath;$Bin", "User") }
  Write-Host "installed  $Bin\opencode.exe (added to your user PATH; open a new terminal)"
}

# Air-gap: plugin runtime packages (@opencode-ai/plugin + deps) from the bundle into every opencode config dir.
# opencode skips its npm install only when package-lock.json covers package.json, so all three files are seeded.
function Seed-Runtime($dir) {
  $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("aip-" + [guid]::NewGuid())
  Expand-Archive -Path $NpmZip -DestinationPath $tmp -Force
  New-Item -ItemType Directory -Force -Path (Join-Path $dir "node_modules") | Out-Null
  Copy-Item -Path (Join-Path $tmp "node_modules\*") -Destination (Join-Path $dir "node_modules") -Recurse -Force
  $pkgPath = Join-Path $dir "package.json"
  $deps = @()
  if (Test-Path $pkgPath) { $p = Read-JsonFile $pkgPath; if ($p.Contains("dependencies")) { $deps = @($p["dependencies"].Keys) } }
  if (@($deps | Where-Object { $_ -ne "@opencode-ai/plugin" }).Count -eq 0) {
    Copy-Item (Join-Path $tmp "package.json"), (Join-Path $tmp "package-lock.json") -Destination $dir -Force
    Write-Host "installed  plugin runtime packages -> $dir (offline)"
  } else {
    Write-Host "note       $pkgPath has extra dependencies; node_modules seeded, lock file left untouched"
  }
  Remove-Item -Recurse -Force $tmp
}
$NpmZip = Join-Path $Deps "npm\opencode-config-node_modules.zip"
if (Test-Path $NpmZip) {
  Seed-Runtime $CfgDir
  $dotOpencode = Join-Path $env:USERPROFILE ".opencode"
  if (Test-Path $dotOpencode) { Seed-Runtime $dotOpencode }
}

# Air-gap: tell opencode not to try the internet (model catalog, LSP downloads, self-update).
if ($Airgap) {
  foreach ($v in "OPENCODE_DISABLE_MODELS_FETCH", "OPENCODE_DISABLE_LSP_DOWNLOAD", "OPENCODE_DISABLE_AUTOUPDATE") {
    [Environment]::SetEnvironmentVariable($v, "1", "User")
  }
  Write-Host "configured OPENCODE_DISABLE_* user environment variables (open a new terminal)"
}

$issuer = if ($env:KEYCLOAK_ISSUER) { $env:KEYCLOAK_ISSUER } else { "http://localhost:8080/realms/ai-platform" }
Write-Host ""
Write-Host "Done. Start opencode and type /login - your browser opens the AI Platform (Keycloak) login page."
Write-Host "  /logout       sign out (revokes the Keycloak session)"
Write-Host "  CLI login:    opencode auth login -p ai-platform"
Write-Host "Keycloak issuer: $issuer (set `$env:KEYCLOAK_ISSUER to change)"
