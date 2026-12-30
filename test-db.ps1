# Local QA only. Run from PowerShell 7 on Windows with PostgreSQL 17 installed.
# .\test-db.ps1 start  |  .\test-db.ps1 env  |  .\test-db.ps1 stop
# Start and env set DATABASE_URL in this shell. Stop preserves the cluster.
# For fresh data stop the existing instance and use a new name, for example:
# $run = [guid]::NewGuid().ToString('N')
# .\test-db.ps1 start -Instance $run
# .\test-db.ps1 env -Instance $run
# .\test-db.ps1 stop -Instance $run
# Each name has a separate directory. Never supply production data to this runner.
[CmdletBinding()]
param(
    [ValidateSet('start','env','stop')][string]$Action = 'start',
    [ValidatePattern('^[a-zA-Z0-9_-]{1,40}$')][string]$Instance = 'default'
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false # pg_ctl status returns 3 if stopped.
$bin = 'C:\Program Files\PostgreSQL\17\bin'
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
$port = 55439
$base = Join-Path ([IO.Path]::GetTempPath()) "NivaClinic.PG17.$port.$sid"
if ($Instance -ne 'default') { $base += ".$Instance" }
$data = Join-Path $base 'data'
$adminKey = Join-Path $base 'admin.dpapi'
$runtimeKey = Join-Path $base 'runtime.dpapi'
$log = Join-Path $base 'server.log'
if (-not (Test-Path -LiteralPath "$bin\pg_ctl.exe")) {throw 'PostgreSQL 17 for Windows is required.'}

function New-TestDbSecret {
    [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
}
function Save-TestDbSecret($file, $password) {
    ConvertTo-SecureString $password -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath $file
}
function Read-TestDbSecret($file) {
    Get-Content -LiteralPath $file | ConvertTo-SecureString | ConvertFrom-SecureString -AsPlainText
}
function Set-TestDbUrl {
    $runtime = Read-TestDbSecret $runtimeKey
    $env:DATABASE_URL = "postgresql://niva_runtime:${runtime}@127.0.0.1:${port}/postgres?sslmode=disable"
}

if (!(Test-Path -LiteralPath $base)) {
    if ($Action -ne 'start') {throw 'Start the test cluster first.'}
    $acl = [Security.AccessControl.DirectorySecurity]::new()
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner($sid)
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
        $sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
    [IO.FileSystemAclExtensions]::Create([IO.DirectoryInfo]::new($base),$acl)
    Save-TestDbSecret $adminKey (New-TestDbSecret)
}
$acl = Get-Acl -LiteralPath $base
$outsideAccess = $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) |
    Where-Object { $_.AccessControlType -eq 'Allow' -and $_.IdentityReference -ne $sid }
if (((Get-Item -LiteralPath $base).Attributes -band [IO.FileAttributes]::ReparsePoint) -or
    $outsideAccess -or !$acl.AreAccessRulesProtected -or $acl.GetOwner([Security.Principal.SecurityIdentifier]) -ne $sid -or
    !(Test-Path -LiteralPath $adminKey)) {throw 'Refusing an unrecognized test directory.'}

if (Test-Path -LiteralPath $data) {
    if (((Get-Item -LiteralPath $data).Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        !(Test-Path -LiteralPath "$data\PG_VERSION")) {throw 'Unrecognized test database directory.'}
} else {
    if ($Action -ne 'start') {throw 'No test cluster exists.'}
    $file = Join-Path $base 'initdb-password.tmp'
    try {
        Read-TestDbSecret $adminKey | Set-Content -LiteralPath $file -Encoding ascii
        & "$bin\initdb.exe" -D $data -U postgres -A scram-sha-256 -E UTF8 --locale=C "--pwfile=$file" | Out-Null
        if ($LASTEXITCODE) {throw 'Test database initialization failed.'}
        Add-Content -LiteralPath "$data\postgresql.conf" -Value @"
listen_addresses = '127.0.0.1'
port = $port
password_encryption = 'scram-sha-256'
log_min_error_statement = 'panic'
log_parameter_max_length_on_error = 0
"@
    } finally {
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file }
    }
}

& "$bin\pg_ctl.exe" -D $data status *> $null
if ($LASTEXITCODE -notin 0,3) {throw 'Cannot determine test cluster status.'}
$running = $LASTEXITCODE -eq 0
if ($Action -eq 'env') {
    if (!$running) {throw 'Start this test instance first.'}
    Set-TestDbUrl
    return
}
if ($Action -eq 'stop') {
    if ($running) {
        & "$bin\pg_ctl.exe" -D $data -m fast -w stop
        if ($LASTEXITCODE) {throw 'Could not stop the test cluster.'}
    }
    if (Test-Path -LiteralPath $runtimeKey) {
        $runtime = Read-TestDbSecret $runtimeKey
        if ($env:DATABASE_URL -eq "postgresql://niva_runtime:${runtime}@127.0.0.1:${port}/postgres?sslmode=disable") {
            $env:DATABASE_URL = $null
        }
    }
    return
}
if (!$running) {
    $probe = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $port)
    try { $probe.Start() } finally { $probe.Stop() }
    # Explicit overrides keep even a restarted test server bound to loopback.
    $ctl = Start-Process -WindowStyle Hidden -PassThru -FilePath "$bin\pg_ctl.exe" `
        -ArgumentList "-D `"$data`" -l `"$log`" -o `"-h 127.0.0.1 -p $port`" -w -t 30 start"
    $ctl.WaitForExit()
    if ($ctl.ExitCode) {throw "Test cluster startup failed. See $log"}
}

# Isolate libpq from any configured remote host, service or password.
$prior = Get-ChildItem Env: | Where-Object Name -Match '^PG'
try {
    foreach ($item in $prior) { [Environment]::SetEnvironmentVariable($item.Name,$null,'Process') }
    $env:PGPASSWORD = Read-TestDbSecret $adminKey
    $env:PGCONNECT_TIMEOUT = 5
    $argsDb = @('-X','-w','-v','ON_ERROR_STOP=1','-h','127.0.0.1','-p',$port,'-U','postgres','-d','postgres')
    $location = & "$bin\psql.exe" @argsDb -Atc 'show data_directory'
    if ($LASTEXITCODE -or [IO.Path]::GetFullPath($location) -ne $data) {throw 'Unexpected test server.'}
    $present = & "$bin\psql.exe" @argsDb -Atc "SELECT to_regclass('niva.owners') IS NOT NULL"
    if ($LASTEXITCODE) {throw 'Failed to check test schema.'}
    if ($present -eq 'f') {
        & "$bin\psql.exe" @argsDb -f "$PSScriptRoot\server\schema.sql" | Out-Null
        if ($LASTEXITCODE) {throw 'Failed to initialize test schema.'}
    }
    if (!$running -or !(Test-Path -LiteralPath $runtimeKey)) {
        $runtime = New-TestDbSecret
        "ALTER ROLE niva_runtime PASSWORD '$runtime';" | & "$bin\psql.exe" @argsDb -q
        if ($LASTEXITCODE) {throw 'Failed to rotate the test runtime password.'}
        Save-TestDbSecret $runtimeKey $runtime
    }
    Set-TestDbUrl
    Write-Host "Test database ready on 127.0.0.1:$port. DATABASE_URL set for this shell."
} finally {
    $env:PGPASSWORD = $null
    $env:PGCONNECT_TIMEOUT = $null
    foreach ($item in $prior) { [Environment]::SetEnvironmentVariable($item.Name,$item.Value,'Process') }
}
