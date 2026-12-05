# Secure release build — loads secrets from local .env (gitignored) or CI env.
# Usage:  .\build_secure.ps1            # APK
#         .\build_secure.ps1 -Aab       # Play Store AAB

param(
  [switch]$Aab
)

$ErrorActionPreference = "Stop"
if (Test-Path ".env") {
  Get-Content ".env" | ForEach-Object {
    $line = $_.Trim()
    if ($line -eq "" -or $line.StartsWith("#")) { return }
    $idx = $line.IndexOf("=")
    if ($idx -lt 1) { return }
    $k = $line.Substring(0, $idx).Trim()
    $v = $line.Substring($idx + 1).Trim()
    Set-Item -Path "Env:$k" -Value $v
  }
}

if (-not $env:ACCESS_TOKEN) {
  Write-Warning "ACCESS_TOKEN is empty — Admin / plot-layer APIs will 401."
}

$defines = @(
  "--dart-define=OPENWEATHER_API_KEY=$($env:OPENWEATHER_API_KEY)",
  "--dart-define=AGMARKNET_API_KEY=$($env:AGMARKNET_API_KEY)",
  "--dart-define=GEMINI_API_KEY=$($env:GEMINI_API_KEY)",
  "--dart-define=GOOGLE_PLACES_API_KEY=$($env:GOOGLE_PLACES_API_KEY)",
  "--dart-define=ACCESS_TOKEN=$($env:ACCESS_TOKEN)",
  "--dart-define=SARVAM_API_KEY=$($env:SARVAM_API_KEY)",
  "--dart-define=GOOGLE_TTS_API_KEY=$($env:GOOGLE_TTS_API_KEY)"
)
if ($env:API_BASE_URL) { $defines += "--dart-define=API_BASE_URL=$($env:API_BASE_URL)" }
if ($env:PLOT_LAYER_BASE_URL) { $defines += "--dart-define=PLOT_LAYER_BASE_URL=$($env:PLOT_LAYER_BASE_URL)" }
if ($env:CROPO_HERO_URL) { $defines += "--dart-define=CROPO_HERO_URL=$($env:CROPO_HERO_URL)" }

$target = if ($Aab) { "appbundle" } else { "apk" }
Write-Host "Building flutter $target --release (obfuscated)..."
flutter build $target --release @defines --obfuscate --split-debug-info=build/debug-info
Write-Host "Done. Secrets come from --dart-define / CI — keep .env out of git."
