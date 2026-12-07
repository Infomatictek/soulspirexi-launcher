$ErrorActionPreference = 'Stop'
$directory = Join-Path $PSScriptRoot '../publish/rollback-48'
$null = New-Item -ItemType Directory -Force -Path $directory
$temporary = Join-Path $directory ([guid]::NewGuid().ToString())
try {
    $url = 'https://downloads.soulspirexi.com/launcher/testing/v2.2.3-testing.48/SoulspireUpdater.exe'
    Invoke-WebRequest -Uri $url -OutFile $temporary
    $expected = '36061e248a7f540686830857d51ac1feed814c8db7bc3a4dc51a868cca1f29e1'
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $temporary).Hash -ne $expected) {
        throw 'Testing .48 rollback updater differs from its signed release metadata.'
    }
    [IO.File]::Move($temporary, (Join-Path $directory 'SoulspireUpdater.exe'), $true)
} finally {
    if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary }
}
