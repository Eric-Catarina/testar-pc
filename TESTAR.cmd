@echo off
rem Da dois cliques e aceite o pedido de administrador. Sem o testar.ps1 ao lado, baixa da internet.
if exist "%~dp0testar.ps1" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0testar.ps1" %*
) else (
  powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/Eric-Catarina/testar-pc/main/web.ps1 | iex"
)
