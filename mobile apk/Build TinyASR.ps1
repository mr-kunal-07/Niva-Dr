# Build the JNI bridge and local models for all Flutter Android ABIs.
# The toolchain and engine source stay out of git. No system-wide Rust install.
[CmdletBinding()]
param([switch]$Offline)
$ErrorActionPreference = 'Stop'
$cache = Join-Path $env:LOCALAPPDATA 'NivaClinic\TinyBuild'
$out = Join-Path $PSScriptRoot 'build\tinyasr'
$androidSdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
$clang = Join-Path $androidSdk 'ndk\28.2.13676358\toolchains\llvm\prebuilt\windows-x86_64\bin\clang.exe'
if (!(Test-Path -LiteralPath $clang)) { throw 'Install Android SDK NDK 28.2.13676358.' }
$revision = '82df8aaa266baacd80f54f80459028dd24e55b31'
$rust = '1.101.0'
$dist = 'https://static.rust-lang.org/dist/2026-12-24'
$packages = @{
    'rustc-1.101.0-x86_64-pc-windows-msvc' = '53cc02e86e43f2c41a73a12f4e585ba17421cb3dab492c88cf92152d0a74ac6e'
    'rust-std-1.101.0-armv7-linux-androideabi' = '8bde579dbadc6dbd5c3e161a0b067890f75cf502da14aef3de8755dca7138018'
    'rust-std-1.101.0-aarch64-linux-android' = '6ab270a5352bf2eeeda50cb0071251e311f9c53f44614b13e85c91e1b55bef71'
    'rust-std-1.101.0-x86_64-linux-android' = '97d5ff9f85e12f79ba2fd4579940571ca28f563cd83ad639e529ba60b0ab9fca'
}
$targets = [ordered]@{
    'x86_64-linux-android' = 'x86_64'
    'aarch64-linux-android' = 'arm64-v8a'
    'armv7-linux-androideabi' = 'armeabi-v7a'
}
function Get-VerifiedSpeechInput([string]$Url, [string]$File, [string]$Hash) {
    if ((Test-Path -LiteralPath $File) -and (Get-FileHash -LiteralPath $File).Hash -eq $Hash) { return }
    if ($Offline) { throw "Missing verified $File. Run Build TinyASR.ps1 once with network access." }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $File) | Out-Null
    & curl.exe -fLsS --proto '=https' --proto-redir '=https' --retry 3 --max-time 360 $Url -o $File
    if ($LASTEXITCODE -or (Get-FileHash -LiteralPath $File).Hash -ne $Hash) { throw "Unverified download $File" }
}
$models = @{
    'en-ru-uk.tzf' = '5215D4E6C90B9C119F1267862D83833BA5B6EA9C28C5DF4EBEFE4265E26F2F53'
    'hi-mr-ur.tzf' = 'E3E961DB0DFB0FC7508B70015280A1E7AAE97D5A458840CA08B7D475E59A94ED'
    'silero_vad.onnx' = '4F4FD094F7D05A852D037C5C190C91FD2C0B87047F4F788DA63AD7322E7FBC13'
}
$public = Join-Path $PSScriptRoot '..\client\public\tinyasr'
$assets = Join-Path $out 'assets\tinyasr'
New-Item -ItemType Directory -Force -Path $assets | Out-Null
foreach ($name in $models.Keys) {
    $file = Join-Path $public "$name.gz"
    if ((Get-FileHash -LiteralPath $file).Hash -ne $models[$name]) { throw "Unexpected $name model" }
    $gzip = [IO.Compression.GZipStream]::new([IO.File]::OpenRead($file), [IO.Compression.CompressionMode]::Decompress)
    try {
        $output = [IO.File]::Create((Join-Path $assets $name))
        try { $gzip.CopyTo($output) } finally { $output.Dispose() }
    } finally { $gzip.Dispose() }
}
Copy-Item -LiteralPath (Join-Path $public 'NOTICE.txt') -Destination $assets -Force

# Fetch only the pinned sources. Upstream's complete archive includes over a GB of other languages.
$native = Join-Path $PSScriptRoot 'android\native'
$source = Join-Path $cache 'tinyasr'
$pins = Get-Content -LiteralPath "$native\sources.json" -Raw | ConvertFrom-Json
foreach ($entry in $pins.PSObject.Properties) {
    Get-VerifiedSpeechInput "https://raw.githubusercontent.com/dkaraush/tinyasr/$revision/$($entry.Name)" (Join-Path $source $entry.Name) $entry.Value
}
$tools = Join-Path $cache "portable-$rust"
New-Item -ItemType Directory -Force -Path $tools | Out-Null
foreach ($pkg in $packages.Keys) {
    $archive = Join-Path $cache "$pkg.tar.xz"
    Get-VerifiedSpeechInput "$dist/$pkg.tar.xz" $archive $packages[$pkg]
    $marker = Join-Path $tools "$pkg.ready"
    if (!(Test-Path -LiteralPath $marker)) {
        $folder = if ($pkg.StartsWith('rustc-')) { 'rustc' } else { $pkg.Replace("$rust-", '') }
        & tar.exe -xf $archive -C $tools --strip-components 2 "$pkg/$folder"
        if ($LASTEXITCODE) { throw "Cannot unpack $pkg" }
        New-Item -ItemType File -Path $marker -Force | Out-Null
    }
}
# No Cargo dependencies. Response file preserves quoted --cfg values in Windows PowerShell.
$flags = @('--crate-name','tinyasr','--crate-type','staticlib','--edition','2024','--cfg','feature="std"',
    '--cfg','feature="c-api"','-Copt-level=3','-Cpanic=abort','-Crelocation-model=pic','-Ccodegen-units=4','-Cdebuginfo=0')
$argsFile = Join-Path $tools 'rust.flags'
[IO.File]::WriteAllLines($argsFile, $flags, [Text.UTF8Encoding]::new($false))
$buildId = "$revision-$((Get-FileHash -LiteralPath $PSCommandPath).Hash.Substring(0,12))"
foreach ($target in $targets.Keys) {
    $abi = $targets[$target]
    $dest = Join-Path $out "jniLibs\$abi"
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $static = Join-Path $tools "$buildId-$target.a"
    if (!(Test-Path -LiteralPath $static)) {
        Write-Host "Compiling TinyASR $abi"
        $arch = @()
        if ($abi -eq 'armeabi-v7a') { $arch += '-Ctarget-feature=+neon' }
        & "$tools\bin\rustc.exe" "@$argsFile" @arch --target $target --remap-path-prefix "$cache=/tinybuild" "$source\src\lib.rs" -o $static
        if ($LASTEXITCODE) { throw "TinyASR build failed for $abi" }
    }
    & $clang "--target=${target}24" -O2 -shared -fPIC -Wall -Werror "-I$source/include" "$native\tinyasr_jni.c" $static `
        '-Wl,--gc-sections,--exclude-libs,ALL,-z,max-page-size=16384,-z,defs,-soname,libniva_asr.so' `
        -s -landroid -llog -ldl -lm -o "$dest\libniva_asr.so"
    if ($LASTEXITCODE) { throw "TinyASR JNI link failed for $abi" }
}
Write-Host 'Android TinyASR libraries and bundled models ready.'
