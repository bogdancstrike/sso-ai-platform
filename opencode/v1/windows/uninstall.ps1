<#
  AI Platform - remove the opencode client integration (Windows).
  Removes the two plugins, the "ai-platform" provider, the TUI plugin entry and the stored credential.
  Usage:  powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
#>
$ErrorActionPreference = "Stop"
$CfgBase  = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $env:USERPROFILE ".config" }
$DataBase = if ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { Join-Path $env:USERPROFILE ".local\share" }
$CfgDir   = Join-Path $CfgBase "opencode"
$DataDir  = Join-Path $DataBase "opencode"
$Utf8NoBom = New-Object System.Text.UTF8Encoding $false

Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $CfgDir "plugins\ai-platform-auth.ts"), (Join-Path $CfgDir "tui-plugins\ai-platform-login.ts"), (Join-Path $CfgDir "ai-platform-rules.md")

function Edit-Json($path, [scriptblock]$fn) {
  if (-not (Test-Path $path)) { return }
  $obj = [System.IO.File]::ReadAllText($path) | ConvertFrom-Json
  & $fn $obj
  [System.IO.File]::WriteAllText($path, ($obj | ConvertTo-Json -Depth 32), $Utf8NoBom)
}

Edit-Json (Join-Path $CfgDir "opencode.json") {
  param($o)
  if ($o.provider) { $o.provider.PSObject.Properties.Remove("ai-platform") }
  if ($o.enabled_providers -and (@($o.enabled_providers) -join ",") -eq "ai-platform") { $o.PSObject.Properties.Remove("enabled_providers") }
  if ($o.skills -and $o.skills.paths) {
    $o.skills.paths = @($o.skills.paths | Where-Object { $_ -notlike "*ai-platform-skills" })
    if ($o.skills.paths.Count -eq 0) { $o.PSObject.Properties.Remove("skills") }
  }
  if ($o.instructions) {
    $o.instructions = @($o.instructions | Where-Object { $_ -notlike "*ai-platform-rules.md" })
    if ($o.instructions.Count -eq 0) { $o.PSObject.Properties.Remove("instructions") }
  }
  foreach ($k in "model", "small_model") {
    if ($o.$k -and "$($o.$k)".StartsWith("ai-platform/")) { $o.PSObject.Properties.Remove($k) }
  }
}
Edit-Json (Join-Path $CfgDir "tui.json") {
  param($o)
  if ($o.plugin) { $o.plugin = @($o.plugin | Where-Object { $_ -notlike "*ai-platform-login*" }) }
}
Edit-Json (Join-Path $DataDir "auth.json") { param($o) $o.PSObject.Properties.Remove("ai-platform") }

$CacheBase = if ($env:XDG_CACHE_HOME) { $env:XDG_CACHE_HOME } else { Join-Path $env:USERPROFILE ".cache" }
Remove-Item -Recurse -Force -ErrorAction SilentlyContinue (Join-Path $CacheBase "opencode\ai-platform-skills")
Write-Host "AI Platform opencode integration removed."
