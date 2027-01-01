# Run only on a temporary Android 35 x86_64 emulator started with -read-only.
# Optional -Pcm takes paths to NON-SENSITIVE test speech (16 kHz mono S16LE).
# Test assets stay in that emulator's temporary overlay until it exits.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^emulator-[0-9]+$')][string]$Emulator,
    [string]$Apk = (Join-Path $PSScriptRoot '..\..\..\Niva-Clinic.apk'),
    [string[]]$Pcm = @()
)
$ErrorActionPreference = 'Stop'
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
$adb = "$sdk\platform-tools\adb.exe"
$tools = "$sdk\build-tools\36.0.0"
$android = "$sdk\platforms\android-35\android.jar"
if (!$env:JAVA_HOME) { throw 'Set JAVA_HOME to a JDK 21 installation.' }
if ((& $adb -s $Emulator shell getprop ro.product.cpu.abi) -ne 'x86_64' -or
    (& $adb -s $Emulator shell getprop ro.kernel.qemu) -ne '1') { throw 'Use an x86_64 emulator.' }
$Apk = (Resolve-Path -LiteralPath $Apk).Path
& "$tools\apksigner.bat" verify $Apk
if ($LASTEXITCODE) { throw 'Invalid APK signature.' }
$run = 'niva-speech-' + [guid]::NewGuid().ToString('N')
$dir = Join-Path $env:TEMP $run
$remote = "/data/local/tmp/$run"
New-Item -ItemType Directory -Path "$dir\classes" -Force | Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead($Apk)
try {
    $lib = $archive.GetEntry('lib/x86_64/libniva_asr.so')
    if (!$lib) { throw 'APK does not contain x86_64 TinyASR.' }
    [IO.Compression.ZipFileExtensions]::ExtractToFile($lib, "$dir\libniva_asr.so")
} finally { $archive.Dispose() }
$source = Join-Path $PSScriptRoot '..\..\app\src\main\java\in\nivaclinic\niva_clinic\TinyASR.java'
& "$env:JAVA_HOME\bin\javac.exe" --release 17 -encoding UTF-8 -cp $android -d "$dir\classes" $source "$PSScriptRoot\CheckTiny.java"
if ($LASTEXITCODE) { throw 'Test compilation failed.' }
& "$env:JAVA_HOME\bin\jar.exe" --create --file "$dir\classes.jar" -C "$dir\classes" .
if ($LASTEXITCODE) { throw 'Test archive failed.' }
& "$tools\d8.bat" --min-api 24 --lib $android --output "$dir\test.jar" "$dir\classes.jar"
if ($LASTEXITCODE) { throw 'Test DEX failed.' }
& $adb -s $Emulator shell mkdir $remote
if ($LASTEXITCODE) { throw 'Test directory unavailable.' }
& $adb -s $Emulator push "$dir\libniva_asr.so" "$dir\test.jar" "$remote/"
if ($LASTEXITCODE) { throw 'Test transfer failed.' }
& $adb -s $Emulator push $Apk "$remote/app.apk"
if ($LASTEXITCODE) { throw 'APK transfer failed.' }
$clips = @()
foreach ($file in $Pcm) {
    $item = Get-Item -LiteralPath $file
    if ($item.Extension -ne '.pcm' -or $item.Length -gt 960000 -or ($item.Length % 2) -ne 0) {
        throw 'Only short 16-bit raw .pcm fixtures are supported.'
    }
    $name = "clip$($clips.Count).pcm"
    $clips += $name
    & $adb -s $Emulator push $item.FullName "$remote/$name"
    if ($LASTEXITCODE) { throw 'PCM transfer failed.' }
}
& $adb -s $Emulator shell "cd $remote && chmod 444 test.jar && LD_LIBRARY_PATH=$remote CLASSPATH=$remote/test.jar app_process / in.nivaclinic.niva_clinic.CheckTiny $remote/app.apk $($clips -join ' ')"
if ($LASTEXITCODE) { throw 'Native TinyASR checks failed.' }
