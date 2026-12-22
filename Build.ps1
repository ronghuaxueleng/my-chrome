[CmdletBinding()]
param([string]$AutoItDir, [string]$OutputDirectory, [switch]$Online)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if (-not $AutoItDir) {
    $AutoItDir = @("$([Environment]::GetFolderPath('ProgramFilesX86'))\AutoIt3", 'D:\autoit3') |
        Where-Object { Test-Path -LiteralPath (Join-Path $_ 'Au3Check.exe') } | Select-Object -First 1
}
if (-not $AutoItDir) { throw 'Specify -AutoItDir with the AutoIt3 installation path.' }
$AutoItDir = (Resolve-Path -LiteralPath $AutoItDir).Path
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $PSScriptRoot ('dist\' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
if (Test-Path -LiteralPath $OutputDirectory) { throw "Use a new output directory: $OutputDirectory" }
$out = (New-Item -ItemType Directory -Path $OutputDirectory).FullName
$release = (New-Item -ItemType Directory -Path (Join-Path $out 'release')).FullName
$source = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'MyChrome.au3') -Encoding UTF8 -Raw
if ($source -notmatch 'Global Const \$AppVersion = "(\d+\.\d+\.\d+)"') { throw 'Missing launcher version' }
$version = $Matches[1]
$urls = @()
$hashes = @()

function Invoke-CheckedProgram([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) { throw "$Program failed ($LASTEXITCODE): $Arguments" }
}

function New-LauncherBinary([string]$InputFile, [string]$Destination, [string]$Arch) {
    $arguments = @('/in', ('"' + $PSScriptRoot + '\' + $InputFile + '"'), '/out', ('"' + $Destination + '"'), "/$Arch", '/nopack')
    if ($InputFile -eq 'MyChrome.au3') { $arguments += @('/icon', ('"' + $PSScriptRoot + '\Icon_1.ico"')) }
    $proc = Start-Process -FilePath (Join-Path $AutoItDir 'Aut2Exe\Aut2exe.exe') -ArgumentList $arguments -WindowStyle Hidden -WorkingDirectory $PSScriptRoot -PassThru
    if (-not $proc.WaitForExit(90000)) { throw "Compilation timed out: $InputFile" }
    if ($proc.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $Destination)) { throw "Compilation failed: $InputFile" }
    $bytes = [IO.File]::ReadAllBytes($Destination)
    $machine = [BitConverter]::ToUInt16($bytes, ([BitConverter]::ToInt32($bytes, 60) + 4))
    if (($Arch -eq 'x86' -and $machine -ne 332) -or ($Arch -eq 'x64' -and $machine -ne 34404)) { throw "Wrong architecture: $Destination" }
}

Push-Location -LiteralPath $PSScriptRoot
try {
    foreach ($file in 'MyChrome.au3', 'TestUpdates.au3', 'tests\Lifecycle.au3', 'tests\BrowserFixture.au3', 'tests\Download.au3') {
        Invoke-CheckedProgram (Join-Path $AutoItDir 'Au3Check.exe') @('-q', $file)
    }
    foreach ($arch in 'x86', 'x64') {
        $suffix = if ($arch -eq 'x64') { '_x64' } else { '' }
        $runner = Join-Path $AutoItDir "AutoIt3$suffix.exe"
        $dir = (New-Item -ItemType Directory -Path (Join-Path $out $arch)).FullName
        $exe = Join-Path $dir 'MyChrome.exe'
        $fixture = Join-Path $dir 'BrowserFixture.exe'
        New-LauncherBinary 'MyChrome.au3' $exe $arch
        New-LauncherBinary 'tests\BrowserFixture.au3' $fixture $arch
        if ((Get-Item -LiteralPath $exe).VersionInfo.FileVersion -ne "$version.0") { throw "Version mismatch: $exe" }
        Write-Host "Testing $arch"
        Invoke-CheckedProgram $runner @('/ErrorStdOut', 'tests\Download.au3', $exe)
        Invoke-CheckedProgram $runner @('/ErrorStdOut', 'tests\Lifecycle.au3', $exe, $fixture)
        Invoke-CheckedProgram $runner @('/ErrorStdOut', 'TestUpdates.au3')
        if ($Online) { Invoke-CheckedProgram $runner @('/ErrorStdOut', 'TestUpdates.au3', '-online') }
        $name = "MyChrome_v$version$suffix.7z"
        $archive = Join-Path $release $name
        Invoke-CheckedProgram "$PSScriptRoot\7zr.exe" @('a', '-t7z', '-mx=9', $archive, $exe)
        Invoke-CheckedProgram "$PSScriptRoot\7zr.exe" @('t', $archive)
        $urls += "url$suffix=https://raw.githubusercontent.com/ronghuaxueleng/my-chrome/master/release/$name"
        $hashes += "sha256$suffix=$((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash)"
    }
    $notes = Get-Content -LiteralPath 'ReleaseNotes.txt' -Encoding UTF8
    $manifest = @("latest=$version") + $urls + $hashes + $notes
    [IO.File]::WriteAllLines((Join-Path $out 'Update.txt'), [string[]]$manifest, [Text.UTF8Encoding]::new($false))
    Write-Host "Local packages and candidate manifest: $out"
} finally {
    Pop-Location
}
