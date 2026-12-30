[CmdletBinding(DefaultParameterSetName='Connect')]
param(
    [Parameter(ParameterSetName='Connect')][switch]$Install,
    [Parameter(ParameterSetName='Stop', Mandatory=$true)][switch]$Disconnect,
    [string]$Serial
)
$ErrorActionPreference = 'Stop'
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { "$env:LOCALAPPDATA\Android\Sdk" }
$adb = Join-Path $sdk 'platform-tools\adb.exe'
if (!(Test-Path -LiteralPath $adb)) { $adb = (Get-Command adb.exe).Source }
$devices = @(& $adb devices | ForEach-Object {
    if ($_ -match '^([A-Za-z0-9._-]+)\s+device\s*$' -and $Matches[1] -notlike 'emulator-*') {
        $Matches[1]
    }
})
if (!$Serial -and $devices.Count -eq 1) { $Serial = $devices[0] }
if (!$Serial -or $devices -cnotcontains $Serial) {
    throw 'Connect one Android phone by USB, enable USB debugging and approve this PC on the phone. For multiple phones, use -Serial DEVICE_ID.'
}
if ($Disconnect) {
    & $adb -s $Serial reverse --remove tcp:8787
    if ($LASTEXITCODE) { throw 'Could not remove the USB connection.' }
    Write-Host 'Disconnected. You can now turn off USB debugging.'
    return
}
try {
    $session = Invoke-RestMethod -Uri 'http://127.0.0.1:8787/api/session' -TimeoutSec 6 -MaximumRedirection 0
    if ($null -eq $session.setup) { throw 'Unexpected response.' }
} catch { throw 'Start the clinic server in local mode on this PC first (port 8787).' }
if ($Install) {
    $apk = Join-Path $PSScriptRoot 'Niva-Clinic.apk'
    if (!(Test-Path -LiteralPath $apk)) { throw 'Niva-Clinic.apk is missing. Run Build APK.ps1 first.' }
    & $adb -s $Serial install -r $apk
    if ($LASTEXITCODE) { throw 'Installation failed. Check the device for a prompt.' }
}
& $adb -s $Serial reverse tcp:8787 tcp:8787
if ($LASTEXITCODE) { throw 'Could not connect the phone to the local portal.' }
Write-Host 'USB connected. Open Niva Clinic, select Use USB in Connection if needed, and sign in using your portal account. Keep the cable connected.'
