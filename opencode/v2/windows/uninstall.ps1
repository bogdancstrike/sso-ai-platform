<#
  AI Platform - remove the opencode 2 client integration (Windows).
  Signs out (revokes the Keycloak session), removes the plugin, the "ai-platform" provider and its config entries.
  opencode itself is left installed (remove it with: opencode uninstall).
  Usage:  powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
#>
$ErrorActionPreference = "Stop"
$UserHome  = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$CfgBase   = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $UserHome ".config" }
$CacheBase = if ($env:XDG_CACHE_HOME) { $env:XDG_CACHE_HOME } else { Join-Path $UserHome ".cache" }
$CfgDir    = Join-Path $CfgBase "opencode"
$PluginDir = Join-Path (Join-Path $CfgDir "plugins") "ai-platform"
$Utf8NoBom = New-Object System.Text.UTF8Encoding $false
$HasOpencode = [bool](Get-Command opencode -ErrorAction SilentlyContinue)

# 1. sign out: revoke each ai-platform refresh token at Keycloak, then delete the credential from opencode
if ($HasOpencode) {
  $settings = @{}
  $sf = Join-Path $PluginDir "settings.json"
  if (Test-Path $sf) { $settings = [System.IO.File]::ReadAllText($sf) | ConvertFrom-Json }
  $issuer = if ($env:KEYCLOAK_ISSUER) { $env:KEYCLOAK_ISSUER } elseif ($settings.issuer) { $settings.issuer } else { "http://localhost:8080/realms/ai-platform" }
  $client = if ($env:KEYCLOAK_CLIENT_ID) { $env:KEYCLOAK_CLIENT_ID } elseif ($settings.clientId) { $settings.clientId } else { "opencode" }
  $creds = @()
  try { $creds = @(((& opencode api GET /api/credential 2>$null) | Out-String | ConvertFrom-Json).data) } catch {}
  foreach ($c in $creds | Where-Object { $_.integrationID -eq "ai-platform" }) {
    if ($c.value.type -eq "oauth" -and $c.value.refresh) {
      try {
        Invoke-RestMethod -Method Post -Uri "$($issuer.TrimEnd('/'))/protocol/openid-connect/revoke" -TimeoutSec 10 `
          -Body @{ client_id = $client; token = $c.value.refresh; token_type_hint = "refresh_token" } | Out-Null
      } catch { Write-Host "note: Keycloak revoke failed ($_)" }
    }
    & opencode api DELETE "/api/credential/$($c.id)" *> $null
    Write-Host "signed out (Keycloak session revoked): $($c.id)"
  }
}

# 2. files
Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $PluginDir, (Join-Path (Join-Path $CacheBase "opencode") "ai-platform-skills")
Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $CfgDir "ai-platform-rules.md")

# 3. opencode.json
$cfg = Join-Path $CfgDir "opencode.json"
if (Test-Path $cfg) {
  $o = [System.IO.File]::ReadAllText($cfg) | ConvertFrom-Json
  if ($o.providers) {
    $o.providers.PSObject.Properties.Remove("ai-platform")
    if (@($o.providers.PSObject.Properties).Count -eq 0) { $o.PSObject.Properties.Remove("providers") }
  }
  if ($o.skills) { $o.skills = @($o.skills | Where-Object { $_ -notlike "*ai-platform-skills" }) }
  if ($o.instructions) { $o.instructions = @($o.instructions | Where-Object { $_ -notlike "*ai-platform-rules.md" }) }
  # list entries the platform added (exactly the ones shipped in opencode.json)
  $shippedPath = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "opencode.json"
  $shipped = if (Test-Path $shippedPath) { [System.IO.File]::ReadAllText($shippedPath) | ConvertFrom-Json } else { $null }
  foreach ($key in "policies", "permissions") {
    if ($o.$key -and $shipped -and $shipped.$key) {
      $own = @($shipped.$key | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 8 })
      $o.$key = @($o.$key | Where-Object { $own -notcontains ($_ | ConvertTo-Json -Compress -Depth 8) })
    }
  }
  if ($shipped -and $o.agents -and $o.agents.plan -and (($o.agents.plan | ConvertTo-Json -Compress -Depth 8) -eq ($shipped.agents.plan | ConvertTo-Json -Compress -Depth 8))) {
    $o.agents.PSObject.Properties.Remove("plan")
  }
  if ($shipped -and $o.compaction -and (($o.compaction | ConvertTo-Json -Compress -Depth 8) -eq ($shipped.compaction | ConvertTo-Json -Compress -Depth 8))) {
    $o.PSObject.Properties.Remove("compaction")
  }
  foreach ($k in "skills", "instructions", "policies", "permissions") {
    if ($o.PSObject.Properties[$k] -and @($o.$k).Count -eq 0) { $o.PSObject.Properties.Remove($k) }
  }
  if ($o.model -and "$($o.model)".StartsWith("ai-platform/")) { $o.PSObject.Properties.Remove("model") }
  if ($o.agents -and $o.agents.title -and "$($o.agents.title.model)".StartsWith("ai-platform/")) {
    $o.agents.PSObject.Properties.Remove("title")
  }
  if ($o.agents -and @($o.agents.PSObject.Properties).Count -eq 0) { $o.PSObject.Properties.Remove("agents") }
  if ($o.commands) {
    foreach ($n in "spec", "specs", "openspec", "openspecs") {
      if ($o.commands.$n -and "$($o.commands.$n.template)" -like "*openspec*") { $o.commands.PSObject.Properties.Remove($n) }
    }
    if (@($o.commands.PSObject.Properties).Count -eq 0) { $o.PSObject.Properties.Remove("commands") }
  }
  [System.IO.File]::WriteAllText($cfg, ($o | ConvertTo-Json -Depth 32), $Utf8NoBom)
}
foreach ($v in "OPENCODE_DISABLE_MODELS_FETCH", "OPENCODE_DISABLE_FREE_MODELS", "OPENCODE_DISABLE_AUTOUPDATE") {
  if ([Environment]::GetEnvironmentVariable($v, "User")) { [Environment]::SetEnvironmentVariable($v, $null, "User") }
}

# 4. reload the background service so the plugin is unloaded
if ($HasOpencode -and (((& opencode service status 2>$null) | Out-String) -match '^\s*http')) { & opencode service restart *> $null }
Write-Host "AI Platform opencode integration removed."
