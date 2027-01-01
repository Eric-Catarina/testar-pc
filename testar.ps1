# Testa um PC inteiro e salva um relatorio em texto na Area de Trabalho (e no pendrive, se rodar dele).
# Programas: y-cruncher (processador e RAM), FurMark 2 (placa de video), memtest_vulkan (memoria da placa),
# smartctl e diskspd (discos), LibreHardwareMonitor + PawnIO (sensores). Usa a pasta "ferramentas" ou baixa do site oficial.
# Nada e enviado para a internet. Tudo que foi baixado ou instalado sai no final.
param([switch]$Rapido, [switch]$Completo, [switch]$SemPerguntas, [switch]$Demo, [string]$Origem = $PSScriptRoot)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    $a = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Origem `"$($Origem.TrimEnd('\'))`""
    foreach ($s in 'Rapido', 'Completo', 'SemPerguntas', 'Demo') { if ($PSBoundParameters.ContainsKey($s)) { $a += " -$s" } }
    try { Start-Process powershell -Verb RunAs -ArgumentList $a -ErrorAction Stop } catch { Write-Host 'Precisa aceitar o pedido de administrador. Rode de novo.' -ForegroundColor Red; Start-Sleep 5 }
    exit
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System; using System.Text; using System.Runtime.InteropServices;
public static class Nativo {
    [DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);
    [DllImport("kernel32.dll")] static extern IntPtr GetStdHandle(int n);
    [DllImport("kernel32.dll")] static extern bool GetConsoleMode(IntPtr h, out uint m);
    [DllImport("kernel32.dll")] static extern bool SetConsoleMode(IntPtr h, uint m);
    [DllImport("winmm.dll", CharSet = CharSet.Unicode)] static extern int mciSendString(string c, StringBuilder r, int n, IntPtr w);
    public static int Mci(string c) { return mciSendString(c, null, 0, IntPtr.Zero); }
    // Sem isto, um clique na janela preta congela o teste.
    public static void SemQuickEdit() { var h = GetStdHandle(-10); uint m; if (GetConsoleMode(h, out m)) SetConsoleMode(h, (m & ~0x40u) | 0x80u); }
}
public static class Memoria {
    // Um acesso por linha de cache (64 bytes): mede a RAM, nao a conta do processador. Cada thread tem blocos proprios.
    static long lixo;
    public static double[] Velocidade(int threads, double segundos) {   // GB/s: leitura, copia (so os bytes copiados)
        const int n = 8 * 1024 * 1024;   // 64 MB por bloco, maior que o cache
        var a = new long[threads][]; var b = new long[threads][]; var r = new double[2];
        Rodar(threads, i => { a[i] = new long[n]; b[i] = new long[n]; for (int k = 0; k < n; k += 64) { a[i][k] = k; b[i][k] = k; } });
        for (int modo = 0; modo < 2; modo++) {
            long total = 0; var sw = System.Diagnostics.Stopwatch.StartNew(); int m = modo;
            Rodar(threads, i => {
                long feito = 0, soma = 0; var x = a[i]; var y = b[i];
                while (sw.Elapsed.TotalSeconds < segundos) {
                    if (m == 0) for (int k = 0; k + 31 < x.Length; k += 32) soma += x[k] + x[k + 8] + x[k + 16] + x[k + 24];
                    else Buffer.BlockCopy(x, 0, y, 0, n * 8);
                    feito += n * 8L;
                }
                System.Threading.Interlocked.Add(ref lixo, soma); System.Threading.Interlocked.Add(ref total, feito);
            });
            r[modo] = total / sw.Elapsed.TotalSeconds / 1e9;
        }
        return r;
    }
    static void Rodar(int n, Action<int> f) {
        var t = new System.Threading.Thread[n];
        for (int i = 0; i < n; i++) { int j = i; t[i] = new System.Threading.Thread(() => f(j)); t[i].Start(); }
        foreach (var x in t) x.Join();
    }
    public static double Latencia() {   // ns por acesso, pulando em ordem sorteada por 256 MB
        const int linhas = 4 * 1024 * 1024; var v = new int[linhas * 16]; var o = new int[linhas]; var rnd = new Random(7);
        for (int i = 0; i < linhas; i++) o[i] = i;
        for (int i = linhas - 1; i > 0; i--) { int j = rnd.Next(i); int x = o[i]; o[i] = o[j]; o[j] = x; }
        for (int i = 0; i < linhas; i++) v[o[i] * 16] = o[(i + 1) % linhas] * 16;
        int p = 0; const int passos = 10000000; var sw = System.Diagnostics.Stopwatch.StartNew();
        for (int i = 0; i < passos; i++) p = v[p];
        double ns = sw.Elapsed.TotalMilliseconds * 1e6 / passos; lixo += p; return ns;
    }
}
'@
[Nativo]::SemQuickEdit()
[void][Nativo]::SetThreadExecutionState([uint32]2147483651)   # nao dormir nem apagar a tela
(Get-Process -Id $PID).PriorityClass = 'High'

# ---------- relatorio: gravado a cada linha, para sobreviver se o PC desligar no meio ----------
$inicio = Get-Date
$nome = 'relatorio-pc-{0:yyyyMMdd-HHmm}.txt' -f $inicio
$destino = Join-Path ([Environment]::GetFolderPath('Desktop')) $nome
$corpo = New-Object Collections.Generic.List[string]
$resumo = New-Object Collections.Generic.List[object]
$script:etapa = 'preparando'

function Save-Relatorio {
    $t = New-Object Collections.Generic.List[string]
    $t.Add('RELATORIO DE TESTE DO PC'); $t.Add("Inicio: $($inicio.ToString('dd/MM/yyyy HH:mm'))")
    if ($script:etapa) { $t.Add("SITUACAO: INTERROMPIDO durante: $script:etapa (se o PC desligou ou travou sozinho, a culpa esta nesta etapa)") } else { $t.Add('SITUACAO: terminou ate o fim') }
    $t.Add(''); $t.Add('=== RESUMO ===')
    foreach ($r in $resumo) { $t.Add(('[{0}] {1}: {2}' -f $r.S, $r.P, $r.T)) }
    $t.AddRange($corpo)
    try {
        $b = [Text.Encoding]::UTF8.GetPreamble() + [Text.Encoding]::UTF8.GetBytes(($t -join "`r`n"))
        $f = [IO.File]::Open($destino, 'Create', 'Write', 'Read'); $f.Write($b, 0, $b.Length); $f.Flush($true); $f.Close()
    } catch { Write-Host "Nao consegui salvar o relatorio: $_" -ForegroundColor Red }
}
function Add-Linha($texto) { foreach ($l in (($texto | Out-String -Width 200).TrimEnd() -split "`r?`n")) { $corpo.Add($l.TrimEnd()) } }
function Set-Etapa($t) { $script:etapa = $t; $corpo.Add(''); $corpo.Add("=== $($t.ToUpper()) ==="); Save-Relatorio; Write-Host "`n>> $t" -ForegroundColor Cyan }
# S: OK, ATENCAO, FALHOU ou NAO TESTADO
function Add-Resultado($s, $peca, $t) {
    $resumo.Add([pscustomobject]@{S = $s; P = $peca; T = $t }); Save-Relatorio
    Write-Host ("   [{0}] {1}: {2}" -f $s, $peca, $t) -ForegroundColor $(switch ($s) { 'OK' { 'Green' } 'FALHOU' { 'Red' } default { 'Yellow' } })
}
function Read-SN($p) { do { $r = (Read-Host "   $p (S = sim, N = não, P = pular)").Trim().ToUpper() } until ($r -in 'S', 'N', 'P'); $r }
function Add-Resposta($peca, $r, $bom, $ruim) { switch ($r) { 'S' { Add-Resultado 'OK' $peca $bom } 'N' { Add-Resultado 'FALHOU' $peca $ruim } 'P' { Add-Resultado 'NAO TESTADO' $peca 'pulado' } } }

# ---------- ferramentas ----------
$tmp = Join-Path $env:TEMP 'testar-pc'
$pacotes = [ordered]@{
    ycruncher = @('ycruncher.zip', 'https://github.com/Mysticial/y-cruncher/releases/download/v0.8.7.9547b/y-cruncher.v0.8.7.9547b.zip', '3be696c1cc44907f2ea73aac35de4a5d45048255308f34ed4410a743163a4f87')
    furmark   = @('furmark.zip', 'https://gpumagick.com/downloads/files/2026/fm2/FurMark_2.12.0_win64.zip', 'cc4c2c78598f6ee0851ee0cc7edd3c2398603153a61b2ff2ef0eb34115afd218')
    lhm       = @('lhm.zip', 'https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/download/v0.9.6/LibreHardwareMonitor.zip', '086d9f1b5a99e643edc2cfaaac16051685b551e4c5ac0b32a57c58c0e529c001')
    diskspd   = @('diskspd.zip', 'https://github.com/microsoft/diskspd/releases/download/v2.3/DiskSpd.ZIP', '18609981e8b04b4f645f1fd182ad0541615fe71722de36a9a933c54f747218a3')
    smart     = @('smart.zip', 'https://github.com/smartmontools/smartmontools/releases/download/v8.0/smartmontools-windows-i686-8.0.zip', '6ca3a6ee4793905d19a8114ca8315c60322787e6e2eca6dc0c824e679826ab5d')
    vram      = @('memtest_vulkan.exe', 'https://github.com/GpuZelenograd/memtest_vulkan/releases/download/v0.5.0/memtest_vulkan-v0.5.0.exe', '09e67704210762ae8d8ad70fe6d71275eefbe815cc2c0658cd5afc8e231d0df6')
    pawnio    = @('pawnio.exe', 'https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe', '1f519a22e47187f70a1379a48ca604981c4fcf694f4e65b734aaa74a9fba3032')
}
function Get-Ferramentas {
    New-Item -ItemType Directory -Force $tmp | Out-Null
    foreach ($k in $pacotes.Keys) {
        $arq, $url, $hash = $pacotes[$k]; $alvo = Join-Path $tmp $arq
        $local = if ($Origem) { Join-Path $Origem "ferramentas\$arq" }
        try {
            if ($local -and (Test-Path -LiteralPath $local)) { Copy-Item -LiteralPath $local $alvo -Force }
            else { Write-Host "   baixando $arq..."; Invoke-WebRequest $url -OutFile $alvo -UseBasicParsing -ErrorAction Stop }
            if ((Get-FileHash $alvo -Algorithm SHA256).Hash -ne $hash) { throw 'arquivo diferente do esperado' }
            if ($arq -like '*.zip') { Expand-Archive $alvo (Join-Path $tmp $k) -Force -ErrorAction Stop }
        } catch { Remove-Item $alvo -Force -ErrorAction Ignore; Add-Linha "Ferramenta $k indisponivel: $($_.Exception.Message)" }
    }
}
function Get-Eventos($filtro) { try { Get-WinEvent -FilterHashtable $filtro -ErrorAction Stop } catch {} }   # sem evento ou sem o driver (ex.: NVIDIA num PC com AMD) = vazio
function Install-VCRuntime {   # o y-cruncher precisa dela, e um Windows recem-formatado nao tem
    if (Test-Path "$env:windir\System32\msvcp140.dll") { return }
    $v = "$tmp\vcredist.exe"; $local = if ($Origem) { Join-Path $Origem 'ferramentas\vcredist.exe' }
    try {
        if ($local -and (Test-Path -LiteralPath $local)) { Copy-Item -LiteralPath $local $v -Force } else { Invoke-WebRequest https://aka.ms/vs/17/release/vc_redist.x64.exe -OutFile $v -UseBasicParsing -ErrorAction Stop }
        $a = Get-AuthenticodeSignature $v
        if ($a.Status -ne 'Valid' -or $a.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') { throw 'assinatura da Microsoft nao confere' }
        Start-Process $v '/install', '/quiet', '/norestart' -Wait; Add-Linha 'Instalado: Visual C++ da Microsoft (fica no PC; jogos tambem usam).'
    } catch { Add-Linha "Visual C++ nao instalado: $($_.Exception.Message)" }
}
function Find-Exe($n) { Get-ChildItem $tmp -Recurse -Filter $n -ErrorAction Ignore | Select-Object -First 1 -ExpandProperty FullName }

# ---------- sensores ----------
$script:pc = $null; $script:pawnNosso = $false
function Test-Pawn { Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\PawnIO' }
function Start-Sensores {
    if (-not (Test-Pawn) -and (Test-Path "$tmp\pawnio.exe")) {
        Start-Process "$tmp\pawnio.exe" '-install', '-silent' -Wait
        $script:pawnNosso = Test-Pawn
    }
    try {
        Add-Type -Path (Find-Exe 'LibreHardwareMonitorLib.dll') -ErrorAction Stop
        $c = New-Object LibreHardwareMonitor.Hardware.Computer
        $c.IsCpuEnabled = $true; $c.IsGpuEnabled = $true; $c.IsMotherboardEnabled = $true; $c.IsControllerEnabled = $true
        $c.Open(); $script:pc = $c
    } catch { Add-Linha "Sensores indisponiveis: $($_.Exception.Message)" }
}
function Get-Max($v) { ($v | Measure-Object -Maximum).Maximum }
function Get-Media($v) { $m = ($v | Measure-Object -Average).Average; if ($null -ne $m) { [math]::Round($m, 1) } }
function Read-Sensores {
    $o = [ordered]@{cpuT = $null; cpuW = $null; cpuMHz = $null; cpuUso = $null; gpuT = $null; gpuHot = $null; gpuW = $null; gpuMHz = $null; gpuUso = $null; fan = $null; ramUso = $null; volts = @{} }
    $w = Get-CimInstance Win32_OperatingSystem; $o.ramUso = 100 * (1 - $w.FreePhysicalMemory / $w.TotalVisibleMemorySize)
    if (-not $script:pc) { return [pscustomobject]$o }
    $gpus = @()
    foreach ($h in $script:pc.Hardware) {
        $h.Update(); foreach ($x in $h.SubHardware) { $x.Update() }
        $s = @($h.Sensors) + @($h.SubHardware | ForEach-Object { $_.Sensors }) | Where-Object { $_ -and $null -ne $_.Value -and -not [float]::IsNaN($_.Value) }
        $tipo = "$($h.HardwareType)"
        if ($tipo -eq 'Cpu') {
            $t = $s | Where-Object { "$($_.SensorType)" -eq 'Temperature' -and $_.Name -notmatch 'Distance|Average' -and $_.Value -gt 0 }
            $o.cpuT = Get-Max $t.Value
            $o.cpuW = ($s | Where-Object { "$($_.SensorType)" -eq 'Power' -and $_.Name -match 'Package' } | Select-Object -First 1).Value
            $o.cpuMHz = Get-Media ($s | Where-Object { "$($_.SensorType)" -eq 'Clock' -and $_.Name -match 'Core' -and $_.Name -notmatch 'Effective|Average' }).Value
            $o.cpuUso = ($s | Where-Object { "$($_.SensorType)" -eq 'Load' -and $_.Name -eq 'CPU Total' } | Select-Object -First 1).Value
        }
        elseif ($tipo -like 'Gpu*') {
            $pega = { param($ty, $re) ($s | Where-Object { "$($_.SensorType)" -eq $ty -and $_.Name -match $re } | Select-Object -First 1).Value }
            $gpus += [pscustomobject]@{Nome = $h.Name; Mem = [double](& $pega 'SmallData' '^GPU Memory Total'); Peso = $(if ($tipo -eq 'GpuIntel') { 0 } else { 1 })
                T = & $pega 'Temperature' '^GPU Core'; Hot = & $pega 'Temperature' 'Hot ?Spot'; W = & $pega 'Power' 'Package|^GPU Power|GPU Core'; MHz = & $pega 'Clock' '^GPU Core'; Uso = & $pega 'Load' '^(GPU Core|D3D 3D)'
            }
        }
        if ($tipo -in 'Motherboard', 'SuperIO', 'Cooler') {
            foreach ($v in ($s | Where-Object { "$($_.SensorType)" -eq 'Voltage' -and $_.Name -match '12 ?V|5 ?V|3\.3|3VCC|VBat' })) { $o.volts[$v.Name] = [math]::Round($v.Value, 3) }
        }
        $fans = ($s | Where-Object { "$($_.SensorType)" -eq 'Fan' -and $_.Value -gt 0 }).Value
        if ($fans) { $o.fan = Get-Max (@($fans) + @($o.fan)) }
    }
    $g = $gpus | Sort-Object Peso, Mem -Descending | Select-Object -First 1
    if ($g) { $o.gpuT = $g.T; $o.gpuHot = $g.Hot; $o.gpuW = $g.W; $o.gpuMHz = $g.MHz; $o.gpuUso = $g.Uso }
    [pscustomobject]$o
}

# ---------- carga: liga programas, mede a cada 2 s e para se esquentar demais ----------
$script:filhos = @()
function Start-Programa($exe, $argumentos, $saida) {
    $i = New-Object Diagnostics.ProcessStartInfo 'cmd.exe', "/d /s /c `"`"$exe`" $argumentos <nul >`"$saida`" 2>&1`""
    $i.UseShellExecute = $false; $i.CreateNoWindow = $true; $i.WorkingDirectory = Split-Path $exe
    $p = [Diagnostics.Process]::Start($i); $script:filhos += $p; $p
}
function Stop-Programas { foreach ($p in $script:filhos) { if (-not $p.HasExited) { & taskkill /PID $p.Id /T /F 2>$null | Out-Null } }; $script:filhos = @() }
function Measure-Carga($segundos, $rotulo) {
    $a = @(); $fim = (Get-Date).AddSeconds($segundos); $quente = 0; $motivo = 'tempo'
    while ((Get-Date) -lt $fim) {
        $m = Read-Sensores; $a += $m
        $quente = if ($m.cpuT -ge 105 -or $m.gpuT -ge 95) { $quente + 1 } else { 0 }
        if ($quente -ge 5) { $motivo = 'calor'; break }
        if ($script:filhos.Count -and -not ($script:filhos | Where-Object { -not $_.HasExited })) { $motivo = 'terminou'; break }
        $falta = [int]($fim - (Get-Date)).TotalSeconds
        Write-Host ("`r   {0}: faltam {1,4} s | CPU {2,3:0} C {3,4:0} W | placa {4,3:0} C {5,4:0} W {6,3:0}%   " -f $rotulo, $falta, $m.cpuT, $m.cpuW, $m.gpuT, $m.gpuW, $m.gpuUso) -NoNewline
        Start-Sleep 2
    }
    Write-Host ''
    $n = $a.Count; $c = [math]::Max(1, [int]($n / 5)); $ini = $a | Select-Object -First $c; $ult = $a | Select-Object -Last $c
    Add-Linha ("Duracao medida: {0} leituras. Motivo do fim: {1}" -f $n, $motivo)
    foreach ($k in @(@('cpuT', 'CPU temperatura (C)'), @('cpuW', 'CPU consumo (W)'), @('cpuMHz', 'CPU clock medio (MHz)'), @('cpuUso', 'CPU uso (%)'), @('gpuT', 'Placa temperatura (C)'), @('gpuHot', 'Placa ponto quente (C)'), @('gpuW', 'Placa consumo (W)'), @('gpuMHz', 'Placa clock (MHz)'), @('gpuUso', 'Placa uso (%)'), @('fan', 'Ventoinha mais rapida (RPM)'), @('ramUso', 'RAM ocupada no PC todo (%)'))) {
        $v = @($a.($k[0]) | Where-Object { $null -ne $_ })
        if ($v.Count) { Add-Linha ('{0,-28} media {1,7} | maximo {2,7:0.#} | comeco {3,7} | fim {4,7}' -f $k[1], (Get-Media $v), (Get-Max $v), (Get-Media $ini.($k[0])), (Get-Media $ult.($k[0]))) }
    }
    foreach ($k in ($a | ForEach-Object { $_.volts.Keys } | Sort-Object -Unique)) { $v = $a | ForEach-Object { $_.volts[$k] } | Measure-Object -Minimum -Maximum; Add-Linha "Tensao $k : minimo $($v.Minimum) V | maximo $($v.Maximum) V" }
    Save-Relatorio
    [pscustomobject]@{Motivo = $motivo; CpuT = Get-Max $a.cpuT; CpuW = Get-Max $a.cpuW; MHzIni = Get-Media $ini.cpuMHz; MHzFim = Get-Media $ult.cpuMHz; GpuT = Get-Max $a.gpuT; GpuHot = Get-Max $a.gpuHot; GpuW = Get-Max $a.gpuW; GpuUso = Get-Media $a.gpuUso; RamUso = Get-Max $a.ramUso }
}
function Read-Saida($f) {   # leitura compartilhada: o programa pode ainda estar soltando o arquivo
    if (-not (Test-Path $f)) { return '' }
    $a = [IO.File]::Open($f, 'Open', 'Read', 'ReadWrite, Delete'); try { (New-Object IO.StreamReader $a).ReadToEnd() } finally { $a.Close() }
}
function Test-Ycruncher($saida, $peca, $m) {
    $t = Read-Saida $saida; $ok = [regex]::Matches($t, 'Running \S+: Passed').Count
    $ruim = @($t -split "`r?`n" | Where-Object { $_ -match 'Fail|Error|Exception|Mismatch|Corrupt' -and $_ -notmatch 'Stop on Error' })
    if ($ruim) { Add-Linha 'Mensagens de erro:'; Add-Linha ($ruim | Select-Object -First 15); Add-Resultado 'FALHOU' $peca "erro de calculo depois de $ok etapas certas" }
    elseif ($m.Motivo -eq 'calor') { Add-Resultado 'FALHOU' $peca 'parado por calor demais' }
    elseif ($ok) { Add-Resultado 'OK' $peca "$ok etapas de calculo, nenhum erro" }
    else { Add-Linha ($t -split "`r?`n" | Select-Object -Last 12); Add-Resultado 'NAO TESTADO' $peca 'o programa nao chegou a rodar' }
}

# ---------- etapas ----------
function Test-Ficha {
    Set-Etapa 'Ficha das pecas'
    $cpu = Get-CimInstance Win32_Processor; $os = Get-CimInstance Win32_OperatingSystem; $bb = Get-CimInstance Win32_BaseBoard; $bios = Get-CimInstance Win32_BIOS; $cs = Get-CimInstance Win32_ComputerSystem
    Add-Linha ($cpu | ForEach-Object { "Processador: $($_.Name.Trim()) | $($_.NumberOfCores) nucleos, $($_.NumberOfLogicalProcessors) threads | maximo base $($_.MaxClockSpeed) MHz" })
    Add-Linha "Computador: $($cs.Manufacturer) $($cs.Model)"
    Add-Linha "Placa-mae: $($bb.Manufacturer) $($bb.Product) | BIOS $($bios.SMBIOSBIOSVersion) de $($bios.ReleaseDate.ToString('dd/MM/yyyy'))"
    Add-Linha "Windows: $($os.Caption) $($os.Version), instalado em $($os.InstallDate.ToString('dd/MM/yyyy'))"
    $sb = try { Confirm-SecureBootUEFI -ErrorAction Stop } catch { 'nao suportado ou BIOS antiga' }
    $tpm = try { (Get-Tpm -ErrorAction Stop).TpmReady } catch { 'desconhecido' }
    Add-Linha "Secure Boot: $sb | TPM pronto: $tpm"
    Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0*' -ErrorAction Ignore | Where-Object DriverDesc | ForEach-Object {
        $q = $_.'HardwareInformation.qwMemorySize'; Add-Linha ("Placa de video: {0} | memoria {1} GB | driver {2} de {3} | {4}" -f $_.DriverDesc, $(if ($q) { [math]::Round($q / 1GB, 1) } else { '?' }), $_.DriverVersion, $_.DriverDate, $_.MatchingDeviceId) }
    $ram = @(Get-CimInstance Win32_PhysicalMemory)
    Add-Linha ($ram | Format-Table DeviceLocator, @{n = 'GB'; e = { $_.Capacity / 1GB } }, @{n = 'Vendida a'; e = { $_.Speed } }, @{n = 'Rodando a'; e = { $_.ConfiguredClockSpeed } }, Manufacturer, PartNumber -AutoSize)
    if ($ram.Count -eq 1) { Add-Resultado 'ATENCAO' 'RAM' 'so um pente: perde desempenho em jogos (o certo sao dois)' }
    if (@($ram.PartNumber | ForEach-Object { "$_".Trim() } | Sort-Object -Unique).Count -gt 1) { Add-Resultado 'ATENCAO' 'RAM' 'pentes de modelos diferentes misturados' }
    $slots = (Get-CimInstance Win32_PhysicalMemoryArray | Measure-Object MemoryDevices -Sum).Sum; Add-Linha "Encaixes de RAM: $($ram.Count) usados de $slots, segundo a BIOS (em notebook esse total costuma vir errado)"
    $bat = Get-CimInstance Win32_Battery
    if ($bat) {
        $d = (Get-CimInstance -Namespace root\wmi BatteryStaticData -ErrorAction Ignore | Select-Object -First 1).DesignedCapacity; $f = (Get-CimInstance -Namespace root\wmi BatteryFullChargedCapacity -ErrorAction Ignore | Select-Object -First 1).FullChargedCapacity
        if ($d -and $f) { Add-Linha "Bateria: guarda $([math]::Round(100 * $f / $d))% do que guardava nova" }
        if ($bat.BatteryStatus -contains 1) { Add-Resultado 'ATENCAO' 'Energia' 'notebook fora da tomada: o teste sai mais fraco' }
    }
    $ruins = @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -notin 0, 22, 45 })
    if ($ruins) { Add-Linha ($ruins | Format-Table Name, ConfigManagerErrorCode -AutoSize); Add-Resultado 'ATENCAO' 'Drivers' "$($ruins.Count) peca(s) com erro no Gerenciador de Dispositivos" } else { Add-Resultado 'OK' 'Drivers' 'nenhuma peca com erro no Windows' }
}

function Test-Historico {
    Set-Etapa 'Historico de falhas (90 dias)'
    $desde = (Get-Date).AddDays(-90); $total = 0
    foreach ($f in @(
            @('Desligou ou reiniciou sozinho (pode ser queda de luz ou botao segurado)', 'Microsoft-Windows-Kernel-Power', @(41)),
            @('Tela azul', 'Microsoft-Windows-WER-SystemErrorReporting', @(1001)),
            @('Erro de hardware avisado pela CPU, RAM ou PCIe', 'Microsoft-Windows-WHEA-Logger', $null),
            @('Erro de leitura ou gravacao em disco', 'disk', @(7, 11, 51, 153)),
            @('Driver de video travou', 'Display', @(4101)),
            @('Erro da placa NVIDIA', 'nvlddmkm', $null))) {
        $q = @{LogName = 'System'; ProviderName = $f[1]; StartTime = $desde; Level = 1, 2, 3 }; if ($f[2]) { $q.Id = $f[2] }
        $e = @(Get-Eventos $q); $total += $e.Count
        Add-Linha ("{0}: {1}{2}" -f $f[0], $e.Count, $(if ($e) { " (ultimo em $($e[0].TimeCreated.ToString('dd/MM/yyyy HH:mm')))" }))
    }
    $velho = Get-WinEvent -LogName System -Oldest -MaxEvents 1 -ErrorAction Ignore
    if ($velho) { Add-Linha "O registro do Windows comeca em $($velho.TimeCreated.ToString('dd/MM/yyyy')) (recente demais = Windows recem-instalado ou registro apagado)" }
    if ($total) { Add-Resultado 'ATENCAO' 'Historico' "$total evento(s) de falha em 90 dias, ver detalhes" } else { Add-Resultado 'OK' 'Historico' 'nenhuma falha registrada em 90 dias' }
}

function Test-Windows {
    Set-Etapa 'Windows, licenca e seguranca'
    $l = Get-CimInstance SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" | Select-Object -First 1
    $sinais = @()
    if ($l) {
        Add-Linha "Licenca: $($l.Description) | status $($l.LicenseStatus) (1 = ativado) | expira em $($l.GracePeriodRemaining) min (0 = permanente)"
        if ($l.Description -match 'KMSCLIENT') { $sinais += 'ativacao KMS, normal so em empresa' }
        $srv = "$($l.KeyManagementServiceMachine)$($l.DiscoveredKeyManagementServiceMachineName)"; if ($srv) { $sinais += 'servidor KMS configurado' }
    }
    $bios = [bool](Get-CimInstance SoftwareLicensingService).OA3xOriginalProductKey
    Add-Linha "Chave do Windows gravada de fabrica na BIOS: $(if ($bios) { 'sim' } else { 'nao (normal em PC montado)' })"
    $re = 'KMSpico|AutoKMS|KMSAuto|KMS_VL|Activation-Renewal|Online_KMS|SppExtComObj(Hook|Patcher)|AAct'
    $sinais += @(Get-ScheduledTask -ErrorAction Ignore | Where-Object { "$($_.TaskPath)$($_.TaskName)" -match $re } | ForEach-Object { "tarefa $($_.TaskName)" })
    $sinais += @(Get-Service -ErrorAction Ignore | Where-Object { $_.Name -match $re } | ForEach-Object { "servico $($_.Name)" })
    $sinais += @("$env:ProgramFiles\KMSpico", "$env:windir\AutoKMS", "$env:windir\System32\SppExtComObjHook.dll", "$env:ProgramData\KMSAuto", "$env:ProgramFiles\Activation-Renewal", "$env:ProgramFiles\Microsoft Office\root\vfs\System\sppc.dll", "$env:ProgramFiles\Microsoft Office\root\vfs\SystemX86\sppc.dll" | Where-Object { Test-Path $_ } | ForEach-Object { "arquivo $_" })
    $hosts = @(Get-Content "$env:windir\System32\drivers\etc\hosts" -ErrorAction Ignore | Where-Object { $_ -notmatch '^\s*#' -and $_ -match 'adobe|microsoft|autodesk|activation' }); if ($hosts) { $sinais += 'arquivo hosts bloqueia servidores de ativacao' }
    if ($sinais) { Add-Linha "Sinais de pirataria: $($sinais -join '; ')"; Add-Resultado 'ATENCAO' 'Windows' "sinais de ativador: $($sinais -join '; ')" }
    elseif ($l.LicenseStatus -ne 1) { Add-Resultado 'ATENCAO' 'Windows' 'nao esta ativado' }
    else { Add-Resultado 'OK' 'Windows' 'ativado, sem sinal de ativador conhecido (um ativador que imita licenca digital nao aparece; peca a nota ou a chave)' }
    $mp = Get-MpComputerStatus -ErrorAction Ignore; $pref = Get-MpPreference -ErrorAction Ignore
    $exc = @($pref.ExclusionPath) + @($pref.ExclusionProcess) | Where-Object { $_ }; $amea = @(Get-MpThreat -ErrorAction Ignore)
    Add-Linha "Antivirus do Windows ligado: $($mp.RealTimeProtectionEnabled) | excecoes: $($exc.Count) | ameacas ja vistas: $($amea.Count)"
    if ($amea) { Add-Linha ($amea | Select-Object -First 10 ThreatName, IsActive | Format-Table -AutoSize) }
    if ($exc) { Add-Linha ($exc | Select-Object -First 15 | ForEach-Object { "  excecao: $_" }) }
    if ($mp -and (-not $mp.RealTimeProtectionEnabled -or $exc -or $amea)) { Add-Resultado 'ATENCAO' 'Antivirus' 'desligado, com excecoes ou com ameacas no historico; formate o PC antes de usar' }
    $emp = @(dsregcmd /status 2>$null | Where-Object { $_ -match '(AzureAdJoined|DomainJoined)\s*:\s*YES' })
    if ($emp) { Add-Resultado 'ATENCAO' 'Dono do PC' 'ligado a uma empresa ou escola: pode ser bloqueado depois; peca para desvincular' } else { Add-Linha 'Nao esta ligado a empresa ou escola.' }
}

$script:discos = @()
function Start-Discos {
    $x = Find-Exe 'smartctl.exe'; if (-not $x) { return }
    foreach ($d in ((& $x --scan -j | Out-String | ConvertFrom-Json).devices)) { $script:discos += $d; & $x -d $d.type -t short $d.name 2>$null | Out-Null }
}
function Test-Discos {
    Set-Etapa 'Discos'
    $x = Find-Exe 'smartctl.exe'; $ds = Find-Exe 'diskspd.exe'; $vistos = 0
    foreach ($d in $script:discos) {
        $j = try { & $x -d $d.type -j -x $d.name | Out-String | ConvertFrom-Json } catch { $null }
        if (-not $j.model_name -or $null -eq $j.smart_status) { Add-Linha "$($d.name): nao deu para ler a saude"; continue }
        $vistos++; $n = $j.nvme_smart_health_information_log; $at = @{}; foreach ($r in $j.ata_smart_attributes.table) { $at[[int]$r.id] = [double]$r.raw.value }
        $gb = [math]::Round($j.user_capacity.bytes / 1e9); $prob = @()
        $i = "$($j.model_name) ($gb GB): $($j.power_on_time.hours) horas ligado, $($j.power_cycle_count) ligadas, $($j.temperature.current) C"
        if ($n) {
            $i += ", desgaste $($n.percentage_used)%, reserva $($n.available_spare)%, gravados $([math]::Round($n.data_units_written * 512000 / 1e12, 1)) TB, erros de midia $($n.media_errors)"
            if ($n.media_errors -gt 0) { $prob += 'erros de midia' }; if ($n.critical_warning -eq 2) { $prob += "so aviso de temperatura ($($n.temperature) C; 0 C = sensor do disco quebrado)" } elseif ($n.critical_warning -gt 0) { $prob += 'aviso critico' }; if ($n.percentage_used -ge 80) { $prob += 'muito desgastado' }
        }
        foreach ($p in @(@(5, 'setores realocados'), @(197, 'setores pendentes'), @(198, 'setores irrecuperaveis'), @(187, 'erros nao corrigidos'))) { if ($at[$p[0]] -gt 0) { $prob += "$($p[1]): $($at[$p[0]])" } }
        $st = $j.ata_smart_data.self_test.status; $nt = @($j.nvme_self_test_log.table)[0]
        if ($st) { $i += ", autoteste: $($st.string)"; if ($st.passed -eq $false) { $prob += 'autoteste falhou' } }
        elseif ($nt) { $i += ", autoteste: $($nt.self_test_result.string)"; if ($nt.self_test_result.value -in 5, 6, 7) { $prob += 'autoteste falhou' } }
        Add-Linha $i
        if (-not $j.smart_status.passed -and $n.critical_warning -ne 2) { Add-Resultado 'FALHOU' "Disco $($j.model_name)" 'o proprio disco avisa que vai falhar' }
        elseif ($prob) { Add-Resultado 'ATENCAO' "Disco $($j.model_name)" ($prob -join ', ') } else { Add-Resultado 'OK' "Disco $($j.model_name)" "saudavel, $($j.power_on_time.hours) h de uso" }
    }
    if (-not $vistos) { Add-Resultado 'NAO TESTADO' 'Saude dos discos' 'nenhum disco respondeu'; Add-Linha (Get-PhysicalDisk | Format-Table FriendlyName, MediaType, HealthStatus -AutoSize) }
    if (-not $ds) { return }
    foreach ($v in (Get-Volume | Where-Object { $_.DriveType -eq 'Fixed' -and $_.DriveLetter -and $_.SizeRemaining -gt 5GB })) {
        $arq = "$($v.DriveLetter):\testar-pc.tmp"; $r = @{}; $tam = if ($tDisco -ge 20 -and $v.SizeRemaining -gt 40GB) { '8G' } else { '1G' }   # 8 GB por 20 s: mostra o SSD que so e rapido no comeco
        try {
            $area = "-c$tam"
            foreach ($m in @(@('gravacao', 100), @('leitura', 0))) {
                if ($m[1] -eq 0) { Start-Sleep 6 }   # deixa o disco terminar de gravar
                $o = [xml](& $ds $area -b1M -o8 -t1 -W1 "-d$tDisco" -Sh -Zr "-w$($m[1])" -Rxml $arq | Out-String)
                if (-not $o.Results.TimeSpan.TestTimeSeconds) { throw 'sem permissao ou sem resposta' }
                $b = ($o.Results.TimeSpan.Thread.Target | Measure-Object BytesCount -Sum).Sum; $r[$m[0]] = [math]::Round($b / 1MB / [double]$o.Results.TimeSpan.TestTimeSeconds)
                if ($m[1]) { $area = "-f$([math]::Max(64, [math]::Min([int]$tam.TrimEnd('G') * 1024, [math]::Floor($b / 1MB))))M" }   # ler so o que foi gravado: area vazia de SSD responde rapido demais
            }
            $o = [xml](& $ds $area -b4K -o32 -t4 -r -W1 -d5 -Sh -w0 -Rxml $arq | Out-String)
            $r.pequenos = [math]::Round(($o.Results.TimeSpan.Thread.Target | Measure-Object IOCount -Sum).Sum / [double]$o.Results.TimeSpan.TestTimeSeconds)
            Add-Linha "Velocidade de $($v.DriveLetter): leitura $($r.leitura) MB/s, gravacao $($r.gravacao) MB/s, arquivos pequenos $($r.pequenos) IOPS (SSD SATA: cerca de 500; NVMe: 1500 ou mais; HD: 100 a 200)"
            if ($r.gravacao -lt 80) { Add-Resultado 'ATENCAO' "Gravacao em $($v.DriveLetter):" "so $($r.gravacao) MB/s em gravacao continua: disco fraco, cheio, cansado ou em uso por outro programa" }
        } catch { Add-Linha "Velocidade de $($v.DriveLetter): nao medida ($($_.Exception.Message))" } finally { Remove-Item $arq -Force -ErrorAction Ignore }
    }
}

function Test-Rede {
    Set-Etapa 'Rede'
    Add-Linha (Get-NetAdapter -Physical -ErrorAction Ignore | Format-Table InterfaceDescription, Status, LinkSpeed -AutoSize)
    $p = @(Test-Connection 1.1.1.1 -Count 8 -ErrorAction Ignore)
    if ($p) { Add-Resultado 'OK' 'Internet' "$($p.Count) de 8 respostas, $(Get-Media $p.ResponseTime) ms" } else { Add-Resultado 'NAO TESTADO' 'Internet' 'PC sem internet agora' }
}

function New-Som($f) {   # 1 s so na esquerda, 1 s so na direita
    $r = 44100; $n = $r * 2; $m = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $m
    $w.Write([Text.Encoding]::ASCII.GetBytes('RIFF')); $w.Write([int](36 + $n * 4)); $w.Write([Text.Encoding]::ASCII.GetBytes('WAVEfmt ')); $w.Write(16); $w.Write([int16]1); $w.Write([int16]2); $w.Write($r); $w.Write($r * 4); $w.Write([int16]4); $w.Write([int16]16); $w.Write([Text.Encoding]::ASCII.GetBytes('data')); $w.Write([int]($n * 4))
    for ($i = 0; $i -lt $n; $i++) { $v = [int16](9000 * [math]::Sin(2 * [math]::PI * 520 * $i / $r)); if ($i -lt $r) { $w.Write($v); $w.Write([int16]0) } else { $w.Write([int16]0); $w.Write($v) } }
    [IO.File]::WriteAllBytes($f, $m.ToArray())
}
function Show-Cores {
    $f = New-Object Windows.Forms.Form; $f.FormBorderStyle = 'None'; $f.WindowState = 'Maximized'; $f.TopMost = $true; $f.KeyPreview = $true
    $script:cor = 0; $f.BackColor = 'Black'
    $prox = { $script:cor++; if ($script:cor -ge 5) { $f.Close() } else { $f.BackColor = ('Black', 'White', 'Red', 'Lime', 'Blue')[$script:cor] } }
    $f.Add_KeyDown($prox); $f.Add_Click($prox); [void]$f.ShowDialog(); $f.Dispose()
}
function Get-Conexoes {
    $o = @{}
    foreach ($d in (Get-CimInstance Win32_PnPEntity -Filter "PNPDeviceID LIKE 'USB\\VID%'")) {
        if ($d.PNPDeviceID -match '&MI_') { continue }
        $loc = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Enum\$($d.PNPDeviceID)" -ErrorAction Ignore).LocationInformation
        $o["USB $loc"] = $d.Name
    }
    foreach ($m in (Get-CimInstance -Namespace root\wmi WmiMonitorConnectionParams -ErrorAction Ignore | Where-Object Active)) {
        $t = switch ("$($m.VideoOutputTechnology)") { '0' { 'VGA' } '4' { 'DVI' } '5' { 'HDMI' } '10' { 'DisplayPort' } '11' { 'tela interna' } '2147483648' { 'tela interna' } default { "saida tipo $_" } }
        $o["VIDEO $($m.InstanceName -replace '^.*&(UID\d+).*$', '$1')"] = "monitor em $t"
    }
    foreach ($n in (Get-NetAdapter -Physical -ErrorAction Ignore | Where-Object { $_.Status -eq 'Up' })) { $o["REDE $($n.Name)"] = "$($n.InterfaceDescription) a $($n.LinkSpeed)" }
    $o
}
function Test-Portas {
    Set-Etapa 'Portas, som e tela (com a sua ajuda)'
    if ($SemPerguntas) { Add-Resultado 'NAO TESTADO' 'Portas, som e tela' 'rodou sem perguntas'; return }
    Write-Host "   Encaixe o pendrive (ou o mouse) em CADA porta USB, da frente e de trás, uma por uma.`n   Espere o bipe antes de trocar. Passe também o monitor e o cabo de rede por cada entrada, se puder.`n   Aperte ENTER quando terminar." -ForegroundColor Yellow
    $antes = Get-Conexoes; $vistas = @{}; foreach ($k in $antes.Keys) { $vistas[$k] = $antes[$k] }
    while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }
    while ($true) {
        if ([Console]::KeyAvailable -and [Console]::ReadKey($true).Key -eq 'Enter') { break }
        $agora = Get-Conexoes
        foreach ($k in $agora.Keys) { if (-not $vistas.ContainsKey($k)) { $vistas[$k] = $agora[$k]; [Console]::Beep(1200, 150); Write-Host "   funcionou: $($agora[$k]) ($k)" -ForegroundColor Green } }
        Start-Sleep -Milliseconds 300
    }
    Add-Linha ($vistas.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name): $($_.Value)" })
    $u = @($vistas.Keys | Where-Object { $_ -like 'USB*' }).Count; $novas = @($vistas.Keys | Where-Object { -not $antes.ContainsKey($_) }).Count
    Add-Linha "Uma porta USB 3 pode contar como duas (uma para aparelho antigo, outra para rapido)."
    $r = Read-SN "Apitou em todas as portas? ($novas encaixes novos, $u portas USB vistas ao todo)"
    Add-Resposta 'Portas' $r "todas responderam ($novas encaixes novos)" 'alguma porta nao respondeu'
    $w = Join-Path $tmp 'som.wav'; New-Som $w
    Write-Host '   Som: vai tocar na ESQUERDA e depois na DIREITA.'; $sp = New-Object Media.SoundPlayer $w
    do { $sp.PlaySync(); $r = (Read-Host '   Ouviu dos dois lados? (S, N, P = pular, R = repetir; troque o fone de entrada e use R)').Trim().ToUpper() } until ($r -in 'S', 'N', 'P')
    Add-Resposta 'Som' $r 'saiu dos dois lados' 'sem som em algum lado'
    $g = Join-Path $tmp 'mic.wav'
    if ((Read-SN 'Testar o microfone? Ele grava 4 s, toca de volta e apaga') -eq 'S') {
        [void][Nativo]::Mci('open new type waveaudio alias mic'); $e = [Nativo]::Mci('record mic'); Write-Host '   FALE AGORA...' -ForegroundColor Yellow; Start-Sleep 4
        [void][Nativo]::Mci('stop mic'); [void][Nativo]::Mci("save mic `"$g`""); [void][Nativo]::Mci('close mic')
        if ($e -or -not (Test-Path $g)) { Add-Resultado 'NAO TESTADO' 'Microfone' 'nenhum microfone encontrado' } else { (New-Object Media.SoundPlayer $g).PlaySync(); Add-Resposta 'Microfone' (Read-SN 'Ouviu a sua voz?') 'gravou e tocou' 'nao gravou' }
        Remove-Item $g -Force -ErrorAction Ignore
    }
    [void](Read-Host '   Tela: vão aparecer 5 cores cheias. Procure pontos e manchas; clique para passar. ENTER para começar')
    Show-Cores; Add-Resposta 'Tela' (Read-SN 'A tela estava limpa, sem ponto preso nem mancha?') 'sem defeito visivel' 'pontos ou manchas vistos'
}

function Test-Parado { Set-Etapa 'Temperatura parado'; $script:parado = Measure-Carga $tParado 'Parado' }
function Test-Cpu {
    Set-Etapa 'Processador e refrigeracao'
    $y = Find-Exe 'y-cruncher.exe'; if (-not $y) { Add-Resultado 'NAO TESTADO' 'Processador' 'ferramenta indisponivel'; return }
    $s = "$tmp\cpu.txt"; [void](Start-Programa $y "colors:0 pause:-2 stress -D:$passo -TL:$tCpu BKT BBP SFTv4 SNT SVT" $s)
    $m = Measure-Carga ($tCpu + 30) 'Processador'; Stop-Programas; Test-Ycruncher $s 'Processador' $m
    if ($null -eq $m.CpuT) { Add-Resultado 'NAO TESTADO' 'Refrigeracao da CPU' 'sensor de temperatura nao respondeu'; return }
    $perda = if ($m.MHzIni) { [math]::Round(100 * (1 - $m.MHzFim / $m.MHzIni)) } else { 0 }
    $t = "maximo {0:0} C, clock {1:0} MHz no comeco e {2:0} no fim" -f $m.CpuT, $m.MHzIni, $m.MHzFim
    Add-Resultado $(if ($m.Motivo -eq 'calor') { 'FALHOU' } elseif ($m.CpuT -ge 95 -or $perda -ge 15) { 'ATENCAO' } else { 'OK' }) 'Refrigeracao da CPU' $t
}
$reservaRam = 1.25   # GB que ficam para o Windows; com menos ele passa a usar o disco e o teste deixa de ser da RAM
function Test-Ram {
    Set-Etapa 'Memoria RAM'
    $y = Find-Exe 'y-cruncher.exe'; if (-not $y) { Add-Resultado 'NAO TESTADO' 'RAM' 'ferramenta indisponivel'; return }
    $os = Get-CimInstance Win32_OperatingSystem; $total = $os.TotalVisibleMemorySize / 1MB
    $livre = [math]::Min($os.FreePhysicalMemory, $os.FreeVirtualMemory) / 1MB; $usar = [math]::Round([math]::Max(0.5, $livre - $reservaRam), 1)
    $pct = [math]::Round(100 * $usar / $total)
    Add-Linha ("Gravando e conferindo {0} GB dos {1:0.0} GB do PC ({2}%); o resto esta em uso pelo Windows e programas abertos" -f $usar, $total, $pct)
    $s = "$tmp\ram.txt"; [void](Start-Programa $y "colors:0 pause:-2 stress -M:$($usar.ToString([Globalization.CultureInfo]::InvariantCulture))G -D:$passo -TL:$tRam FFTv4 N63 VT3" $s)
    $m = Measure-Carga ($tRam + 60) 'RAM'; Stop-Programas
    Test-Ycruncher $s ("RAM ({0} GB testados, {1}% do total; pico de {2:0}% ocupada)" -f $usar, $pct, $m.RamUso) $m
    if ($pct -lt 70) { Add-Resultado 'ATENCAO' 'Cobertura da RAM' "so $pct% foi testada: feche tudo, reinicie o PC e rode de novo" }
}
function Test-Velocidade {
    Set-Etapa 'Velocidade do processador e da RAM'
    $ram = @(Get-CimInstance Win32_PhysicalMemory); $mt = ($ram.ConfiguredClockSpeed | Measure-Object -Minimum).Minimum; $vend = ($ram.Speed | Measure-Object -Minimum).Minimum
    try {
        $v = [Memoria]::Velocidade([math]::Min(8, [Environment]::ProcessorCount), 4); [GC]::Collect(); $ns = [Memoria]::Latencia(); [GC]::Collect()
        $txt = 'leitura {0:0.0} GB/s, copia {1:0.0} GB/s, latencia {2:0} ns' -f $v[0], $v[1], $ns
        $teto = $mt * 8 * [math]::Min(2, $ram.Count) / 1000
        if ($teto) { Add-Linha ("RAM a {0} MT/s: o teto teorico com {1} pente(s) e {2:0.0} GB/s" -f $mt, $ram.Count, $teto) }
        if ($teto -and $v[0] -lt $teto * 0.5) { Add-Resultado 'ATENCAO' 'Velocidade da RAM' "$txt; menos da metade do teto de $([math]::Round($teto)) GB/s (pentes no encaixe errado ou programa aberto pesando)" }
        else { Add-Resultado 'OK' 'Velocidade da RAM' $txt }
    } catch { Add-Resultado 'NAO TESTADO' 'Velocidade da RAM' "$($_.Exception.Message)" }
    if ($mt -and $vend -gt $mt) { Add-Resultado 'ATENCAO' 'Ajuste da RAM' "pente de $vend MT/s rodando a $mt (desktop: ligue o XMP/EXPO na BIOS; notebook: limite da BIOS ou pentes misturados)" }
    $y = Find-Exe 'y-cruncher.exe'; if (-not $y) { Add-Resultado 'NAO TESTADO' 'Velocidade do processador' 'ferramenta indisponivel'; return }
    $n = @{}
    foreach ($k in @(@('todos', 'bench 250m -od:0'), @('um', 'bench 50m -TD:1 -PF:none -od:0'))) {
        $s = "$tmp\vel-$($k[0]).txt"; $p = Start-Programa $y "colors:0 pause:-2 $($k[1])" $s; [void]$p.WaitForExit(120000); Stop-Programas
        $t = Read-Saida $s; if ($t -match 'Total Computation Time:\s+([\d.]+) seconds' -and $t -match 'Spot Check: Good') { $n[$k[0]] = [double]::Parse(([regex]::Match($t, 'Total Computation Time:\s+([\d.]+)').Groups[1].Value), [Globalization.CultureInfo]::InvariantCulture) }
    }
    if ($n.todos -and $n.um) { Add-Resultado 'OK' 'Velocidade do processador' ("Pi com 250 milhoes de digitos em {0:0.0} s (todos os nucleos); 50 milhoes em {1:0.0} s (um nucleo); menor = melhor, compare com o mesmo modelo" -f $n.todos, $n.um) }
    else { Add-Resultado 'NAO TESTADO' 'Velocidade do processador' 'o teste nao terminou ou deu conta errada' }
}
function Test-Gpu {
    Set-Etapa 'Placa de video'
    $f = Find-Exe 'furmark.exe'; if (-not $f) { Add-Resultado 'NAO TESTADO' 'Placa de video' 'ferramenta indisponivel'; return }
    Write-Host '   Olhe a janela: riscos, quadrados coloridos ou piscadas são defeito.' -ForegroundColor Yellow
    $s = "$tmp\gpu.txt"; [void](Start-Programa $f "--demo furmark-gl --hpgfx 1 --width 1920 --height 1080 --max-time $tGpu --no-score-box" $s)
    Start-Sleep ([math]::Min(15, $tGpu / 2)); $nv = Get-Command nvidia-smi -ErrorAction Ignore
    if ($nv) { Add-Linha (& nvidia-smi '--query-gpu=name,memory.total,vbios_version,pcie.link.gen.current,pcie.link.width.current,pcie.link.width.max,power.limit' --format=csv) }
    $m = Measure-Carga ($tGpu + 10) 'Placa'; Stop-Programas
    $t = Read-Saida $s; Add-Linha ($t -split "`r?`n" | Where-Object { $_ -match 'renderer|FPS|max|frames|resolution' })
    if ($t -notmatch 'FPS') { Add-Resultado $(if ($m.Motivo -eq 'calor') { 'FALHOU' } else { 'ATENCAO' }) 'Placa de video' $(if ($m.Motivo -eq 'calor') { 'parada por calor demais' } else { 'o teste fechou antes do fim' }); return }
    Add-Resultado $(if ($m.GpuT -ge 88 -or $m.GpuHot -ge 105 -or ($null -ne $m.GpuUso -and $m.GpuUso -lt 80)) { 'ATENCAO' } else { 'OK' }) 'Placa de video' ("uso medio {0}%, maximo {1:0} C (ponto quente {2:0} C), {3:0} W" -f $m.GpuUso, $m.GpuT, $m.GpuHot, $m.GpuW)
}
function Test-Vram {
    Set-Etapa 'Memoria da placa de video'
    $x = "$tmp\memtest_vulkan.exe"; if (-not (Test-Path $x)) { Add-Resultado 'NAO TESTADO' 'Memoria da placa' 'ferramenta indisponivel'; return }
    $s = "$tmp\vram.txt"; [void](Start-Programa $x '' $s); $m = Measure-Carga $tVram 'Memoria da placa'; Stop-Programas
    $t = Read-Saida $s; Add-Linha ($t -split "`r?`n" | Where-Object { $_ -match 'Bus=|iteration|rror|PASS' } | Select-Object -Last 12)
    if ($t -match 'Error found|Runtime error|DEVICE_LOST') { Add-Resultado 'FALHOU' 'Memoria da placa' 'erros encontrados' }
    elseif ($t -match '\d+ iteration') { Add-Resultado 'OK' 'Memoria da placa' 'nenhum erro' } else { Add-Resultado 'NAO TESTADO' 'Memoria da placa' 'o programa nao chegou a rodar' }
}
function Test-Fonte {
    Set-Etapa 'Fonte: processador e placa no maximo juntos'
    $y = Find-Exe 'y-cruncher.exe'; $f = Find-Exe 'furmark.exe'
    if (-not $y -or -not $f) { Add-Resultado 'NAO TESTADO' 'Fonte' 'ferramenta indisponivel'; return }
    $s = "$tmp\fonte-cpu.txt"; $g = "$tmp\fonte-gpu.txt"
    [void](Start-Programa $f "--demo furmark-gl --hpgfx 1 --width 1920 --height 1080 --max-time $tFonte --no-score-box" $g)
    [void](Start-Programa $y "colors:0 pause:-2 stress -M:2G -D:$passo -TL:$tFonte BKT SFTv4 SVT FFTv4 VT3" $s)
    $m = Measure-Carga ($tFonte + 20) 'CPU + placa'; Stop-Programas
    if ((Read-Saida $g) -notmatch 'FPS') { Add-Resultado 'ATENCAO' 'Fonte' 'a placa parou antes do fim com tudo no maximo' }
    else { Test-Ycruncher $s 'Fonte (carga total)' $m; Add-Linha ('Pico somado de CPU e placa: cerca de {0:0} W. O PC nao desligou.' -f ($m.CpuW + $m.GpuW)) }
}
function Test-ErrosNovos {
    Set-Etapa 'Erros de hardware durante o teste'
    $n = @(foreach ($p in 'Microsoft-Windows-WHEA-Logger', 'nvlddmkm', 'Display', 'disk') { Get-Eventos @{LogName = 'System'; ProviderName = $p; StartTime = $inicio; Level = 1, 2, 3 } })
    if ($n) { Add-Linha ($n | Select-Object -First 10 | ForEach-Object { "$($_.TimeCreated.ToString('HH:mm:ss')) $($_.ProviderName) $($_.Id): $(("$($_.Message)" -split "`n")[0])" }); Add-Resultado 'FALHOU' 'Erros escondidos' "$($n.Count) erro(s) de hardware registrado(s) enquanto testava" }
    else { Add-Resultado 'OK' 'Erros escondidos' 'o Windows nao registrou erro de hardware durante o teste' }
}

# ---------- roteiro ----------
Clear-Host
Write-Host '=== TESTE COMPLETO DO PC ===' -ForegroundColor Cyan
Write-Host "Salve e feche tudo antes. Notebook: deixe na tomada. O PC vai esquentar e fazer barulho, é normal.`nPara parar: Ctrl+C. Nada é enviado para a internet.`n"
if (-not ($Rapido -or $Completo -or $Demo)) { $Rapido = (Read-Host 'ENTER = completo (uns 30 min)   |   R = rápido (uns 15 min)').Trim() -eq 'R' }
if ($Demo) { $tParado = 6; $tCpu = 20; $tRam = 20; $tGpu = 20; $tVram = 15; $tFonte = 20; $passo = 5; $tDisco = 3 }
elseif ($Rapido) { $tParado = 20; $tCpu = 150; $tRam = 120; $tGpu = 120; $tVram = 90; $tFonte = 120; $passo = 15; $tDisco = 5 }
else { $tParado = 30; $tCpu = 360; $tRam = 360; $tGpu = 300; $tVram = 310; $tFonte = 300; $passo = 30; $tDisco = 20 }

try {
    Set-Etapa 'Preparando as ferramentas'
    Get-Ferramentas; Install-VCRuntime; Start-Sensores; Start-Discos
    # Uma etapa que quebra nao derruba as outras.
    foreach ($e in 'Ficha', 'Windows', 'Historico', 'Portas', 'Rede', 'Parado', 'Velocidade', 'Cpu', 'Ram', 'Gpu', 'Vram', 'Fonte', 'Discos', 'ErrosNovos') {
        try { & "Test-$e" } catch { Stop-Programas; Add-Linha "Erro no script: $_ $($_.InvocationInfo.PositionMessage)"; Add-Resultado 'NAO TESTADO' $e 'o script tropecou nesta etapa' }
    }
    if (-not $SemPerguntas) { [Console]::Beep(900, 600); Add-Resposta 'Imagem durante o teste' (Read-SN 'A imagem ficou limpa no teste da placa, sem riscos nem quadrados coloridos?') 'sem defeito visivel' 'riscos ou quadrados vistos' }
    $script:etapa = $null
} finally {
    Stop-Programas
    if ($script:pc) { try { $script:pc.Close() } catch {} }
    if ($script:pawnNosso) { Start-Process "$tmp\pawnio.exe" '-uninstall', '-silent' -Wait }
    Save-Relatorio
    [void][Nativo]::SetThreadExecutionState([uint32]2147483648)
    if ($Origem -and (Test-Path -LiteralPath "$Origem\ferramentas")) { Copy-Item $destino "$Origem\" -Force -ErrorAction Ignore }
    # A DLL dos sensores fica presa neste processo; outro apaga a pasta temporaria depois que ele sair.
    Start-Process powershell "-NoProfile -Command Wait-Process -Id $PID; Start-Sleep 2; Remove-Item -LiteralPath '$tmp' -Recurse -Force" -WindowStyle Hidden
}
Write-Host "`n=== RESUMO ===" -ForegroundColor Cyan
foreach ($r in $resumo) { Write-Host ('[{0}] {1}: {2}' -f $r.S, $r.P, $r.T) -ForegroundColor $(switch ($r.S) { 'OK' { 'Green' } 'FALHOU' { 'Red' } default { 'Yellow' } }) }
Write-Host "`nRelatório salvo em: $destino" -ForegroundColor Cyan
Start-Process explorer.exe "/select,`"$destino`""
if (-not $SemPerguntas) { [void](Read-Host 'ENTER para fechar') }
