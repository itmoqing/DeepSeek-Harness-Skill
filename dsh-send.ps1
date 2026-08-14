# compat forward to scripts\dsh-send.ps1 (files reorganized)
$real = Join-Path $PSScriptRoot 'scripts\dsh-send.ps1'
& $real @args
exit $LASTEXITCODE
