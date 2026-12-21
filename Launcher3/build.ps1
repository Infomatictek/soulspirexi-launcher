$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
Push-Location $PSScriptRoot
try {
  $env:RUSTUP_TOOLCHAIN='stable-x86_64-pc-windows-msvc'
  npm ci --ignore-scripts --no-audit --no-fund
  npm run build
  node checks/retail-ui.mjs
  node checks/cinematic.mjs
  Copy-Item web/*.html,web/*.css,web/sundering-poster.webp,web/sundering.webm dist/
  dotnet publish Updater.csproj -c Release -o publish
  dotnet publish setup -c Release -o publish/setup
  cargo build --locked --release
  Copy-Item target/release/SoulspireLauncher.exe publish/
  Compress-Archive -LiteralPath publish/SoulspireLauncher.exe,publish/SoulspireUpdater.exe -DestinationPath SoulspireLauncher-win-x64.zip -Force
} finally { Pop-Location }
