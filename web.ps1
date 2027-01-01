# Baixa o testar.ps1 e roda. Uso: irm https://raw.githubusercontent.com/Eric-Catarina/testar-pc/main/web.ps1 | iex
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
$testarPc = Join-Path $env:TEMP 'testar-pc.ps1'
Invoke-WebRequest https://raw.githubusercontent.com/Eric-Catarina/testar-pc/main/testar.ps1 -OutFile $testarPc -UseBasicParsing
powershell -NoProfile -ExecutionPolicy Bypass -File $testarPc @args
