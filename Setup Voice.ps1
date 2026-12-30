# One-time local setup with uv and Python 3.13. No credentials or clinic data needed.
$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'; $root=Join-Path $env:USERPROFILE '.niva-clinic\voice';$model=Join-Path $root 'small'; New-Item -ItemType Directory -Force -Path $model | Out-Null
foreach ($file in 'config.json','vocabulary.txt','tokenizer.json','model.bin') {
$path=Join-Path $model $file
if (Test-Path -LiteralPath $path) { continue }
Invoke-WebRequest "https://huggingface.co/Systran/faster-whisper-small/resolve/536b0662742c02347bc0e980a01041f333bce120/$file" -OutFile $path
(Get-Item $path).Length
}
if ((Get-FileHash $path).Hash -ne '3e305921506d8872816023e4c273e75d2419fb89b24da97b4fe7bce14170d671'){throw 'Model check failed'}
if (!(Test-Path "$root\env\Scripts\python.exe")) {
  uv venv --python 3.13 "$root\env"
  if ($LASTEXITCODE) { throw 'Could not create the voice environment.' }
}
& "$root\env\Scripts\python.exe" -I -c 'import sys; assert sys.prefix != sys.base_prefix'
if ($LASTEXITCODE) { throw 'Check the isolated Python environment.' }
uv pip install --system-certs --python "$root\env\Scripts\python.exe" faster-whisper==1.2.1 --only-binary :all:
if ($LASTEXITCODE) { throw 'Could not install local Whisper.' }
