# Start the compiled app from its own directory. Avoid storing passwords in URLs or in this file.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath (Join-Path $PSScriptRoot 'server')
if (!(Test-Path -LiteralPath '.\niva.exe') -or !(Test-Path -LiteralPath '..\client\dist\index.html')) {
    throw 'Run Build.ps1 before starting the portal.'
}
$settings = Join-Path $env:LOCALAPPDATA 'NivaClinic'
$credential = Join-Path $settings 'runtime.cred'
if (!$env:DATABASE_URL) {
    if (!(Test-Path -LiteralPath $credential)) { throw 'Missing database credentials. See README.md.' }
    if (!$env:PGHOST) { throw 'Set PGHOST to the clinic database hostname or provide DATABASE_URL. See README.md.' }
    $env:PGPORT = '5432'
    $env:PGDATABASE = 'postgres'
    $env:PGUSER = 'niva_runtime'
    $env:PGSSLMODE = 'verify-full'
    $env:PGSSLROOTCERT = Join-Path $settings 'prod-ca-2021.crt'
    $encrypted = Get-Content -LiteralPath $credential | ConvertTo-SecureString
    $env:PGPASSWORD = [System.Net.NetworkCredential]::new('', $encrypted).Password
}
try {
    & .\niva.exe
    if ($LASTEXITCODE) {throw 'Niva exited. Check the database connection and available port.'}
} finally {
    if ($encrypted) { $env:PGPASSWORD = $null }
}
