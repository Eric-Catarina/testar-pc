# Testar PC

Testa um PC com Windows 10 ou 11 inteiro, antes de comprar, e salva um relatório em texto na Área de Trabalho.

## Usar

Abra o **PowerShell** (menu Iniciar, digite `powershell`), cole a linha abaixo, aperte ENTER e aceite o pedido de administrador:

```powershell
irm https://raw.githubusercontent.com/Eric-Catarina/testar-pc/main/web.ps1 | iex
```

Leva uns 30 minutos (ou 15 no modo rápido) e baixa cerca de 100 MB. Reinicie o PC e não abra nada antes, para sobrar mais RAM para o teste: o PC vai esquentar, fazer barulho e, se a fonte for ruim, pode desligar.

## PC que está longe

**Com alguém na frente do PC (melhor):** mande a linha acima para a pessoa. Ela cola, aceita o pedido de administrador, responde às perguntas e devolve o arquivo `relatorio-pc-....txt` da Área de Trabalho.

**Por AnyDesk, RustDesk ou Assistência Rápida:** abra o PowerShell **como administrador** e cole a linha abaixo. Ela não faz perguntas, então portas, som, microfone e tela ficam como "não testado". Alguém precisa aceitar o pedido de administrador no próprio PC, porque essa tela costuma não aparecer para quem está longe.

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/Eric-Catarina/testar-pc/main/web.ps1))) -Completo -SemPerguntas
```

Troque `-Completo` por `-Rapido` para levar uns 15 minutos. A imagem remota trava durante o teste da placa de vídeo; é normal.

O relatório mostra o nome e as peças do PC. Faça o teste numa chamada de vídeo ou ao vivo antes de pagar: um arquivo de texto pode ser editado, ou ser de outro PC.

## O que testa

| Peça | Como |
|---|---|
| Processador e refrigeração | cálculo pesado com conferência de erro, temperatura, queda de clock e tempo de cálculo para comparar com o mesmo modelo |
| RAM | grava e confere quase toda a memória livre (sobra cerca de 1,25 GB para o Windows); velocidade, latência e se roda na velocidade vendida |
| Placa de vídeo | carga máxima, temperatura, consumo; erros na memória da placa |
| Fonte | processador e placa no máximo ao mesmo tempo |
| Discos | saúde, horas de uso, desgaste, autoteste e velocidade em gravação contínua (até 8 GB por disco no modo completo), leitura e arquivos pequenos |
| Portas, som, microfone e tela | com ajuda de quem está na frente do PC |
| Windows | ativação, sinais de ativador pirata, antivírus, vínculo com empresa |
| Histórico | desligamentos, telas azuis e erros de hardware dos últimos 90 dias |

## O que fica no PC

Nada é enviado para a internet. Os programas são baixados dos sites oficiais, conferidos (SHA-256 ou assinatura da Microsoft) e apagados no final. O driver de sensores (PawnIO) é instalado se faltar e removido no fim. Ficam só o relatório e, se o Windows ainda não tinha, o Visual C++ da Microsoft. Se o PC desligar no meio, o relatório mostra em qual etapa.

## Limites

O teste de RAM não alcança a parte usada pelo Windows; para certeza total, use o MemTest86 pelo pendrive. A fonte é testada na prática, mas a qualidade dela por dentro só se vê pela marca e pelo modelo na etiqueta.

## Programas usados

[y-cruncher](https://github.com/Mysticial/y-cruncher), [FurMark 2](https://geeks3d.com/furmark/), [memtest_vulkan](https://github.com/GpuZelenograd/memtest_vulkan), [smartmontools](https://github.com/smartmontools/smartmontools), [DiskSpd](https://github.com/microsoft/diskspd), [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) e [PawnIO](https://github.com/namazso/PawnIO.Setup). Cada um tem a sua própria licença; nenhum é redistribuído aqui.
