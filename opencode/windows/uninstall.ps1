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

Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $CfgDir "plugins\ai-platform-auth.ts"), (Join-Path $CfgDir "tui-plugins\ai-platform-login.ts")

function Edit-Json($path, [scriptblock]$fn) {
  if (-not (Test-Path $path)) { return }
  $obj = [System.IO.File]::ReadAllText($path) | ConvertFrom-Json
  & $fn $obj
  [System.IO.File]::WriteAllText($path, ($obj | ConvertTo-Json -Depth 32), $Utf8NoBom)
}

Edit-Json (Join-Path $CfgDir "opencode.json") {
  param($o)
  if ($o.provider) { $o.provider.PSObject.Properties.Remove("ai-platform") }
  foreach ($k in "model", "small_model") {
    if ($o.$k -and "$($o.$k)".StartsWith("ai-platform/")) { $o.PSObject.Properties.Remove($k) }
  }
}
Edit-Json (Join-Path $CfgDir "tui.json") {
  param($o)
  if ($o.plugin) { $o.plugin = @($o.plugin | Where-Object { $_ -notlike "*ai-platform-login*" }) }
}
Edit-Json (Join-Path $DataDir "auth.json") { param($o) $o.PSObject.Properties.Remove("ai-platform") }

Write-Host "AI Platform opencode integration removed."
