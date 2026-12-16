# Optional online test. Uses a new fixture only. Never starts the game.
$ErrorActionPreference = 'Stop'
$fixture = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ("Launcher3-" + [guid]::NewGuid()))
$profile = Join-Path $fixture.FullName 'client\native'
$settings = @{
    Username = 'Fixture'
    UpdateChannel = 1
    ModernClientPath = (Join-Path $fixture.FullName 'client')
    UseCustomAshitaPath = $true
    AshitaPath = (Join-Path $fixture.FullName 'empty')
}
$settings | ConvertTo-Json | Set-Content (Join-Path $fixture.FullName 'settings.json')
function Invoke-FixtureWorker([string]$Action, [switch]$TestPause) {
    $exe = (Resolve-Path "$PSScriptRoot\..\publish\SoulspireUpdater.exe").Path
    $start = [Diagnostics.ProcessStartInfo]::new($exe, '--worker')
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $proc = [Diagnostics.Process]::Start($start)
    try {
        $request = @{action=$Action; home=$fixture.FullName; parent=$PID; options=@{}}
        $proc.StandardInput.WriteLine(($request | ConvertTo-Json -Compress))
        if ($TestPause) {
            $proc.StandardInput.WriteLine('pause')
            Start-Sleep -Seconds 3
            if ($proc.HasExited) {throw 'Worker exited while paused'}
            $proc.StandardInput.WriteLine('resume')
        }
        while ($null -ne ($line = $proc.StandardOutput.ReadLine())) {
            $item = $line | ConvertFrom-Json
            if ($item.error) {throw $item.error}
            if ($item.result) {return $item.result}
        }
        throw 'Worker ended without a result'
    } finally {
        $proc.StandardInput.Close()
        $proc.WaitForExit()
        $proc.Dispose()
    }
}
Write-Host "Fixture retained at $fixture"
(Invoke-FixtureWorker sync -TestPause).message
$target = Join-Path $profile 'addons\vanacore\soulspire_core\soulspire_core.lua'
$hash = (Get-FileHash $target).Hash
$examples = 'settings/vanastore/player.json','screenshots/example.png','macros/example.txt','addons/vanacore/personal/test.lua','vanacore.example-player.ini','addons/vanacore/vanastore/player.json'
foreach ($name in $examples) {
    $path = Join-Path $profile $name
    [void][IO.Directory]::CreateDirectory((Split-Path $path))
    [IO.File]::WriteAllText($path,'unchanged')
}
Set-Content $target 'corrupt'
if ((Invoke-FixtureWorker verify).message -notmatch 'needs repair') {throw 'Corruption missed'}
(Invoke-FixtureWorker sync).message
if ((Get-FileHash $target).Hash -ne $hash) {throw 'Repair failed'}
foreach ($name in $examples) {
    if ([IO.File]::ReadAllText((Join-Path $profile $name)) -ne 'unchanged') {throw "Modified $name"}
}
if (Test-Path $settings.AshitaPath) {throw 'Created an Ashita tree'}
if ((Invoke-FixtureWorker verify).message -ne 'All managed files verified.') {throw 'Verification failed'}
Write-Host 'Passed fresh setup, repair, file protection and verification.'
