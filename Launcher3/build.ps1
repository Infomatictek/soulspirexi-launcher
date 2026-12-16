$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
Push-Location $PSScriptRoot
try {
  $env:RUSTUP_TOOLCHAIN='stable-x86_64-pc-windows-msvc'
  npm ci --ignore-scripts --no-audit --no-fund
  npm run build
  Copy-Item web/*.html,web/*.css dist/
  Copy-Item ../SoulspireLauncher/Assets/app.png dist/soulspire-crest.png
  dotnet publish Updater.csproj -c Release -o publish
  cargo build --locked --release
  Copy-Item target/release/SoulspireLauncher.exe publish/
  Compress-Archive -LiteralPath publish/SoulspireLauncher.exe,publish/SoulspireUpdater.exe -DestinationPath SoulspireLauncher-win-x64.zip -Force
} finally { Pop-Location }
