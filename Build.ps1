[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$bundledGo=Join-Path $env:LOCALAPPDATA 'NivaClinic\sdk\go\bin\go.exe'
$go=if (Test-Path -LiteralPath $bundledGo) {$bundledGo} else {(Get-Command go.exe).Source}
Push-Location -LiteralPath $PSScriptRoot
try {
    Set-Location -LiteralPath client
    $env:NODE_USE_SYSTEM_CA='1'
    & npm.cmd ci --no-fund --no-audit
    if($LASTEXITCODE){throw 'Could not install web dependencies'}
    & npm.cmd run build
    if($LASTEXITCODE){throw 'React build failed'}
    Set-Location ..\server
    & $go test ./...
    if($LASTEXITCODE){throw 'Go tests failed'}
    & $go build -trimpath -o niva.exe .
    if($LASTEXITCODE){throw 'Stop any running portal before rebuilding'}
} finally {Pop-Location}
