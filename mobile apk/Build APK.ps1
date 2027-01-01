# Windows release builds. Keep signing material outside the project.
[CmdletBinding()]
param(
    [switch]$Offline,
    [ValidateNotNullOrEmpty()][string]$ClinicUrl
)
$ErrorActionPreference = 'Stop'

# This value is embedded in the APK. Accept only a public HTTPS origin.
function Get-ClinicDartDefine([string]$Address) {
    $uri = $null
    $Address = $Address.Trim()
    if ($Address -notmatch '^https://(?:[a-z0-9.-]+|\[[a-f0-9:]+\])(?::[0-9]{1,5})?/?$' -or
        ![Uri]::TryCreate($Address, [UriKind]::Absolute, [ref]$uri) -or
        $uri.HostNameType -eq [UriHostNameType]::Basic -or $uri.Port -lt 1) {
        throw 'ClinicUrl must be an HTTPS origin without credentials, path, query or fragment.'
    }
    $value = 'NIVA_CLINIC_URL=' + $uri.GetLeftPart([UriPartial]::Authority)
    return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($value))
}

$gradleArgs = @(':app:assembleRelease', '--console=plain', '--max-workers=4')
if ($PSBoundParameters.ContainsKey('ClinicUrl')) {
    $gradleArgs += '-Pdart-defines=' + (Get-ClinicDartDefine $ClinicUrl)
}
$previous = @{}
foreach ($key in 'NIVA_KEYSTORE','NIVA_KEY_PASSWORD','JAVA_TOOL_OPTIONS','JAVA_HOME','ANDROID_HOME','PATH') {
    $previous[$key] = [Environment]::GetEnvironmentVariable($key,'Process')
}
Push-Location -LiteralPath $PSScriptRoot
try {
    $voiceOptions = @()
    if ($Offline) { $voiceOptions += '--offline' }
    & node --use-system-ca (Join-Path $PSScriptRoot '../client/prepare-voice.mjs') @voiceOptions
    if ($LASTEXITCODE) { throw 'Could not prepare verified speech assets.' }
    & (Join-Path $PSScriptRoot 'Build TinyASR.ps1') -Offline:$Offline
    $localJdk = "$env:USERPROFILE\dev\jdk-21.0.12.1+1"
    if (Test-Path "$localJdk\bin\keytool.exe") { $env:JAVA_HOME = $localJdk }
    if (!$env:JAVA_HOME) { throw 'Set JAVA_HOME to your JDK 21 installation.' }
    if (!$env:ANDROID_HOME) { $env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\Sdk" }
    $env:PATH = "$env:JAVA_HOME\bin;$env:PATH"
    $tools = Get-ChildItem -LiteralPath "$env:ANDROID_HOME\build-tools" -Directory |
        Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' -and (Test-Path -LiteralPath "$($_.FullName)\apksigner.bat") } |
        Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
    if (!$tools) { throw 'Install Android SDK build tools.' }
    $socket = Join-Path $PSScriptRoot 'build\java\nio\socketfiles\gradle\channels\windows\local\communication\temporary\socket-directory-for-windows-builds'
    New-Item -ItemType Directory -Force -Path $socket | Out-Null
    $env:JAVA_TOOL_OPTIONS = "$env:JAVA_TOOL_OPTIONS -Djava.net.preferIPv4Stack=true -Djavax.net.ssl.trustStoreType=Windows-ROOT -Djavax.net.ssl.trustStore=NONE " + '"-Djdk.net.unixdomain.tmpdir=' + $socket + '"'
    $keyDir = Join-Path $env:LOCALAPPDATA 'NivaClinic\android-signing'
    if (!$env:NIVA_KEYSTORE) {
        New-Item -ItemType Directory -Force -Path $keyDir | Out-Null
        $env:NIVA_KEYSTORE = Join-Path $keyDir 'niva-release.p12'
        $secret = Join-Path $keyDir 'niva-release.dpapi'
        if (!(Test-Path -LiteralPath $env:NIVA_KEYSTORE) -and !(Test-Path -LiteralPath $secret)) {
            $bytes = New-Object byte[] 32
            $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
            try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
            $env:NIVA_KEY_PASSWORD = [Convert]::ToBase64String($bytes)
            ConvertTo-SecureString $env:NIVA_KEY_PASSWORD -AsPlainText -Force |
                ConvertFrom-SecureString | Set-Content -LiteralPath $secret -Encoding ascii
            & keytool.exe -genkeypair -noprompt -keystore $env:NIVA_KEYSTORE -storetype PKCS12 -storepass:env NIVA_KEY_PASSWORD -keypass:env NIVA_KEY_PASSWORD -alias niva -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=Niva Clinic Android'
            if ($LASTEXITCODE) { throw 'Could not create the local Android signing key.' }
        } else {
            if (!(Test-Path -LiteralPath $env:NIVA_KEYSTORE) -or !(Test-Path -LiteralPath $secret)) { throw 'Restore the missing signing files before updating this app.' }
            $secure = Get-Content -LiteralPath $secret | ConvertTo-SecureString
            $env:NIVA_KEY_PASSWORD = [System.Net.NetworkCredential]::new('', $secure).Password
        }
    }
    if (!$env:NIVA_KEY_PASSWORD) { throw 'Set NIVA_KEY_PASSWORD for your custom keystore.' }
    $flutter = (Get-Command flutter.bat).Source
    $sdk = Split-Path -Parent (Split-Path -Parent $flutter)
    $version = ((Select-String -LiteralPath pubspec.yaml -Pattern '^version:\s*(.+)$').Matches[0].Groups[1].Value.Trim()).Split('+')
    $config = @(
        ('sdk.dir=' + $env:ANDROID_HOME.Replace('\','/')),
        ('flutter.sdk=' + $sdk.Replace('\','/')),
        'flutter.buildMode=release',
        ('flutter.versionName=' + $version[0]),
        ('flutter.versionCode=' + $version[1])
    )
    [IO.File]::WriteAllLines((Join-Path $PSScriptRoot 'android\local.properties'), $config, [Text.UTF8Encoding]::new($false))
    $pubArgs = @('pub','get')
    if ($Offline) { $pubArgs += '--offline' }
    & $flutter @pubArgs
    if ($LASTEXITCODE) { throw 'Flutter dependencies unavailable.' }
    Push-Location -LiteralPath (Join-Path $PSScriptRoot 'android')
    try {
        & '.\gradlew.bat' @gradleArgs
        if ($LASTEXITCODE) { throw 'Android release build failed.' }
    } finally { Pop-Location }
    $apk = Join-Path $PSScriptRoot 'build\app\outputs\apk\release\app-release.apk'
    & "$($tools.FullName)\apksigner.bat" verify --verbose $apk
    if ($LASTEXITCODE) { throw 'Signature verification failed.' }
    Copy-Item -LiteralPath $apk -Destination 'Niva-Clinic.apk' -Force
    Get-FileHash -LiteralPath 'Niva-Clinic.apk' -Algorithm SHA256
} finally {
    foreach ($key in $previous.Keys) { [Environment]::SetEnvironmentVariable($key, $previous[$key], 'Process') }
    Pop-Location
}
