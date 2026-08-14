# dsh-agentmemory installer - Windows / PowerShell edition.
#
# Copies the plugin into $DSH_HOME\profiles\node_modules\dsh-agentmemory and
# registers it in the profile's cordis.patch.yml. No manual dependency
# linking: dsh maintains the flat fallback directory at every boot itself
# (junctions on Windows - no admin rights needed).
#
# NOTE: keep this file pure ASCII. Windows PowerShell 5.1 reads .ps1 files
# with the system ANSI codepage unless a UTF-8 BOM is present, so any
# non-ASCII character (em-dash, CJK, ...) turns into mojibake on screen.
#
# Idempotent: safe to re-run; an existing `id: agentmemory` patch entry is
# left untouched (edit cordis.patch.yml by hand to change settings).
#
# Usage (from a terminal in the repo directory):
#   powershell -ExecutionPolicy Bypass -File install.ps1
#   powershell -ExecutionPolicy Bypass -File install.ps1 -BaseUrl https://<your-host>:9999
#   powershell -ExecutionPolicy Bypass -File install.ps1 -ApiKey <secret>
#
# Env override: DSH_HOME
param(
  [string]$BaseUrl   = "http://localhost:3111",
  [string]$ApiKeyEnv = "AGENTMEMORY_SECRET",
  [string]$ApiKey    = "",
  [string]$Profile   = "web"
)

$ErrorActionPreference = "Stop"

# --- resolve paths -----------------------------------------------------------
$DSH_HOME = if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $env:USERPROFILE ".dsh" }
$src      = Split-Path -Parent $MyInvocation.MyCommand.Path
$target   = Join-Path $DSH_HOME "profiles\node_modules\dsh-agentmemory"

Write-Host "==> target profile: $Profile  baseUrl: $BaseUrl"

# --- sanity: dsh must be installed -------------------------------------------
if (-not (Get-Command dsh -ErrorAction SilentlyContinue)) {
  Write-Error "dsh not found on PATH - install it first: npm i -g @deepseek-ai/dsh"
  exit 1
}

# --- copy plugin into the flat fallback directory ----------------------------
if (Test-Path $target) { Remove-Item -Recurse -Force $target }
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
Copy-Item -Recurse -Force (Join-Path $src "lib")          (Join-Path $target "lib")
Copy-Item -Force        (Join-Path $src "package.json")   (Join-Path $target "package.json")
Write-Host "==> plugin copied to $target"

# --- register in the profile's cordis.patch.yml -------------------------------
$patchDir = Join-Path $DSH_HOME "profiles\$Profile"
New-Item -ItemType Directory -Force -Path $patchDir | Out-Null
$patch = Join-Path $patchDir "cordis.patch.yml"

# meaningful lines = file minus comments and blanks
function Get-Meaningful([string[]]$Lines) {
  @($Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" -and -not $_.StartsWith("#") })
}

$meaningful = @()
if (Test-Path $patch) {
  $meaningful = Get-Meaningful ([System.IO.File]::ReadAllLines($patch))
}
$hasAgent    = @($meaningful | Where-Object { $_ -match '^-\s*id:\s*agentmemory\s*$' }).Count -gt 0
$hasScaffold = @($meaningful | Where-Object { $_ -match '^\[\s*\]$' }).Count -gt 0

# 1) Surgical repair: dsh scaffolds new profiles with a bare `[]` placeholder,
#    and appending after it is invalid YAML ("end of the stream or a document
#    separator is expected"). Remove ONLY the scaffold line(s) in place -
#    comments and any other entries the user has are kept untouched.
if ($hasScaffold) {
  $kept = @([System.IO.File]::ReadAllLines($patch) | Where-Object { $_.Trim() -notmatch '^\[\s*\]$' })
  [System.IO.File]::WriteAllLines($patch, $kept, (New-Object System.Text.ASCIIEncoding))
  Write-Host "==> repaired $patch (removed the default [] scaffold line)"
  $meaningful = Get-Meaningful $kept
  $hasAgent   = @($meaningful | Where-Object { $_ -match '^-\s*id:\s*agentmemory\s*$' }).Count -gt 0
}

$entry = @(
  "- insert:",
  "    - id: agentmemory",
  "      name: dsh-agentmemory",
  "      config:",
  "        baseUrl: $BaseUrl"
)
if ($ApiKey) {
  $entry += "        apiKey: $ApiKey"
} else {
  $entry += "        apiKeyEnv: $ApiKeyEnv"
}

# 2) Idempotent skip / error / append / create
if ($hasAgent) {
  Write-Host "==> $patch already has 'id: agentmemory' - leaving it untouched."
  Write-Host "    (baseUrl/apiKey are read from there; edit the file to change them)"
} elseif ((Test-Path $patch) -and $meaningful.Count -gt 0 -and -not ($meaningful[0] -match '^-')) {
  Write-Error "$patch does not look like a top-level YAML list - fix it manually: replace the whole file with a single '- insert:' entry."
  exit 1
} elseif (Test-Path $patch) {
  Add-Content -Path $patch -Value @("", $entry) -Encoding ASCII
  Write-Host "==> registered in $patch"
} else {
  Set-Content -Path $patch -Value $entry -Encoding ASCII
  Write-Host "==> registered in $patch"
}

# --- next steps ----------------------------------------------------------------
Write-Host ""
Write-Host "Done. Next:"
if ($ApiKey) {
  Write-Host "  1. The secret is now in $patch (make sure the file is not world-readable)."
} else {
  Write-Host "  1. Make the secret visible to the dsh process. In PowerShell:"
  Write-Host "       setx $ApiKeyEnv `"<secret>`""
  Write-Host "     (setx persists for NEW terminals - then start dsh from a new one)"
}
Write-Host "  2. Restart dsh (close and relaunch 'dsh web', or restart your dsh service)."
Write-Host "     cordis.patch.yml config edits hot-reload; a fresh plugin install needs a restart."
Write-Host "  3. Verify, in PowerShell:"
Write-Host "       curl.exe -s -H `"Authorization: Bearer `$env:$ApiKeyEnv`" $BaseUrl/agentmemory/health"
Write-Host "     (must print a JSON health payload; then ask any agent to call memory_health)"
