# =====================================================
# EJECUCION REMOTA:  irm TU_URL | iex
# (Windows 7: ver instrucciones con WebClient en el README)
# =====================================================
# URL donde esta alojado este script (raw)
$ScriptUrl = "https://raw.githubusercontent.com/MachinBoyPubg/MAFGTool/main/MAFG_PUBG_TOOL.ps1"

# Windows 7 / .NET viejo: activar TLS 1.2 para poder descargar de GitHub
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

# Ruta del script si se ejecuta desde archivo (compatible con PowerShell 2.0)
$scriptPath = $MyInvocation.MyCommand.Path

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$isSTA = ([Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA')

# Auto-elevacion a Administrador y modo STA (necesario para ventanas en PS 2.0)
if ((-not $isAdmin -or -not $isSTA) -and -not $env:MAFG_RELAUNCHED) {

    $env:MAFG_RELAUNCHED = "1"

    if ($scriptPath) {
        $relaunch = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$scriptPath`""
    }
    else {
        $relaunch = "-NoProfile -ExecutionPolicy Bypass -STA -Command `"try{[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12}catch{}; iex (New-Object Net.WebClient).DownloadString('$ScriptUrl')`""
    }

    Start-Process powershell -Verb RunAs -ArgumentList $relaunch
    exit
}

# Carpeta de logs: junto al script si es archivo, o en LocalAppData si viene de la web
$baseDir = $PSScriptRoot
if (-not $baseDir) {
    if ($scriptPath) { $baseDir = Split-Path $scriptPath }
    else { $baseDir = "$env:LOCALAPPDATA\MAFG_PUBG_TOOL" }
}
New-Item -ItemType Directory -Path $baseDir -Force | Out-Null

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# =====================================================
# PUBG Repair Tool - By MAFG-MachinBoy
# VERSION SOPORTE PREMIUM
# =====================================================

# ==============================
# FORMULARIO
# ==============================
$form = New-Object System.Windows.Forms.Form
$form.Text = "PUBG Repair Tool - By MAFG-MachinBoy"
$form.Size = New-Object System.Drawing.Size(500,600)
$form.StartPosition = "CenterScreen"
$form.BackColor = "Black"

# ==============================
# VARIABLES
# ==============================
$log = "$baseDir\pubg_tool_log.txt"
$report = "$baseDir\diagnostico_pubg.txt"

# ==============================
# LOG
# ==============================
function Write-Log {
    param($msg)

    try {
        Add-Content -Path $log -Value "$(Get-Date) - $msg"
    } catch {}
}

# ==============================
# AYUDAS DE INTERFAZ (mantienen la ventana respondiendo)
# ==============================
function Pump-UI {
    [System.Windows.Forms.Application]::DoEvents()
}

function Wait-UI {
    param($ms)

    $end = (Get-Date).AddMilliseconds($ms)

    while ((Get-Date) -lt $end) {
        Pump-UI
        Start-Sleep -Milliseconds 50
    }
}

function Set-Status {
    param($text)

    $statusLabel.Text = $text
    Pump-UI
}

function Set-Busy {
    param($busy, $text)

    foreach ($c in $form.Controls) {
        if ($c -is [System.Windows.Forms.Button]) {
            $c.Enabled = (-not $busy)
        }
    }

    if ($busy) {
        $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    }
    else {
        $form.Cursor = [System.Windows.Forms.Cursors]::Default
    }

    Set-Status $text
}

# Ejecuta un comando externo sin congelar la ventana
function Run-Cmd {
    param($file, $cmdArgs, $timeoutSec = 90)

    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $file
        $psi.Arguments = $cmdArgs
        $psi.CreateNoWindow = $true
        $psi.UseShellExecute = $false

        $p = [System.Diagnostics.Process]::Start($psi)
        $start = Get-Date

        while (-not $p.HasExited) {
            Pump-UI
            Start-Sleep -Milliseconds 100

            if (((Get-Date) - $start).TotalSeconds -gt $timeoutSec) {
                try { $p.Kill() } catch {}
                Write-Log "Timeout: $file $cmdArgs"
                break
            }
        }
    }
    catch {
        Write-Log "Error ejecutando $file : $($_.Exception.Message)"
    }
}

# Ejecuta una accion de forma segura: bloquea botones, muestra estado y captura errores
function Invoke-Safe {
    param($block, $text)

    if (-not $text) { $text = "Trabajando..." }

    Set-Busy $true $text

    try {
        & $block
    }
    catch {
        Write-Log "ERROR: $($_.Exception.Message)"

        [System.Windows.Forms.MessageBox]::Show(
            "Ocurrio un error:`n$($_.Exception.Message)",
            "MAFG PUBG TOOL"
        ) | Out-Null
    }
    finally {
        Set-Busy $false ""
    }
}

# ==============================
# DETECCION RAPIDA (sin recorrer discos completos)
# ==============================
function Get-FixedDrives {

    $result = @()

    try {
        $disks = Get-WmiObject Win32_LogicalDisk -Filter "DriveType=3"

        foreach ($d in $disks) {
            $result += $d.DeviceID
        }
    } catch {}

    if ($result.Count -eq 0) {
        $result = @("C:")
    }

    return $result
}

function Get-SteamPath {

    $keys = @(
        @("HKLM:\SOFTWARE\WOW6432Node\Valve\Steam", "InstallPath"),
        @("HKLM:\SOFTWARE\Valve\Steam", "InstallPath"),
        @("HKCU:\Software\Valve\Steam", "SteamPath")
    )

    foreach ($k in $keys) {

        try {
            $prop = Get-ItemProperty $k[0] -ErrorAction Stop
            $name = $k[1]
            $value = $prop.$name

            if ($value) {
                $exe = Join-Path ($value -replace '/', '\') "Steam.exe"

                if (Test-Path $exe) {
                    return $exe
                }
            }
        } catch {}
    }

    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {

        if ($base) {
            $exe = Join-Path $base "Steam\Steam.exe"

            if (Test-Path $exe) {
                return $exe
            }
        }
    }

    return $null
}

function Get-EpicPath {

    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {

        if ($base) {

            foreach ($bin in @("Win32", "Win64")) {

                $exe = Join-Path $base "Epic Games\Launcher\Portal\Binaries\$bin\EpicGamesLauncher.exe"

                if (Test-Path $exe) {
                    return $exe
                }
            }
        }
    }

    return $null
}

function Get-SteamLibraries {

    $libs = @()
    $steam = Get-SteamPath

    if ($steam) {

        $root = Split-Path $steam
        $libs += $root

        $vdf = Join-Path $root "steamapps\libraryfolders.vdf"

        if (Test-Path $vdf) {

            try {
                $text = [System.IO.File]::ReadAllText($vdf)

                $m = [regex]::Matches($text, '"path"\s+"([^"]+)"')

                if ($m.Count -eq 0) {
                    $m = [regex]::Matches($text, '"\d+"\s+"([A-Za-z]:[^"]+)"')
                }

                foreach ($x in $m) {
                    $libs += ($x.Groups[1].Value -replace '\\\\', '\')
                }
            } catch {}
        }
    }

    return $libs
}

function Find-PUBGFolder {

    # 1) Bibliotecas de Steam
    foreach ($lib in (Get-SteamLibraries)) {

        if ($lib) {

            foreach ($n in @("PUBG", "PUBG BATTLEGROUNDS")) {

                $p = Join-Path $lib "steamapps\common\$n"

                if (Test-Path $p) {
                    return $p
                }
            }
        }
    }

    # 2) Epic Games
    $dat = Join-Path $env:ProgramData "Epic\UnrealEngineLauncher\LauncherInstalled.dat"

    if (Test-Path $dat) {

        try {
            $text = [System.IO.File]::ReadAllText($dat)
            $m = [regex]::Matches($text, '"InstallLocation"\s*:\s*"([^"]+)"')

            foreach ($x in $m) {

                $p = $x.Groups[1].Value -replace '\\\\', '\'

                if (($p -match 'PUBG|TslGame|Battlegrounds') -and (Test-Path $p)) {
                    return $p
                }
            }
        } catch {}
    }

    # 3) Rutas tipicas en cada disco fijo (solo comprobaciones directas, sin recorrer)
    $relPaths = @(
        "PUBG",
        "Games\PUBG",
        "SteamLibrary\steamapps\common\PUBG",
        "Steam\steamapps\common\PUBG",
        "Program Files (x86)\Steam\steamapps\common\PUBG",
        "Program Files\Steam\steamapps\common\PUBG"
    )

    foreach ($d in (Get-FixedDrives)) {

        if ($d) {

            foreach ($rel in $relPaths) {

                $p = "$d\$rel"

                if (Test-Path $p) {
                    return $p
                }
            }
        }
    }

    return "No encontrado"
}

# ==============================
# CERRAR PUBG
# ==============================
function Kill-PUBG {

    $processes = @(
        "TslGame",
        "TslGame_BE",
        "ExecPubg",
        "BEService",
        "EasyAntiCheat"
    )

    foreach ($p in $processes) {

        Get-Process `
            -Name $p `
            -ErrorAction SilentlyContinue |
            Stop-Process -Force -ErrorAction SilentlyContinue
    }

    Write-Log "PUBG cerrado"
}

# ==============================
# LIMPIAR CACHE
# ==============================
function Clean-Cache {

    Remove-Item `
        "$env:LOCALAPPDATA\TslGame\Saved\Logs" `
        -Recurse `
        -Force `
        -ErrorAction SilentlyContinue

    Remove-Item `
        "$env:LOCALAPPDATA\TslGame\Saved\Crashes" `
        -Recurse `
        -Force `
        -ErrorAction SilentlyContinue

    Write-Log "Cache limpiada"
}

# ==============================
# LIMPIAR DIRECTX SHADER CACHE
# ==============================
function Clean-ShaderCache {

    $paths = @(
        "$env:LOCALAPPDATA\D3DSCache",
        "$env:LOCALAPPDATA\NVIDIA\DXCache",
        "$env:LOCALAPPDATA\NVIDIA\GLCache",
        "$env:LOCALAPPDATA\AMD\DxCache",
        "$env:LOCALAPPDATA\AMD\GLCache",
        "$env:LOCALAPPDATA\Intel\ShaderCache"
    )

    foreach ($path in $paths) {

        if (Test-Path $path) {

            Remove-Item `
                "$path\*" `
                -Recurse `
                -Force `
                -ErrorAction SilentlyContinue

            Write-Log "Shader cache limpiada: $path"
        }

        Pump-UI
    }

    Write-Log "DirectX Shader Cache limpiada"
}

# ==============================
# REPARACION DE RED
# ==============================
function Network-Repair {

    Write-Log "Iniciando reparacion de red"

    Set-Status "Reparando red..."

    Run-Cmd "ipconfig.exe" "/flushdns"
    Run-Cmd "ipconfig.exe" "/release"
    Run-Cmd "ipconfig.exe" "/renew"

    Run-Cmd "netsh.exe" "winsock reset"
    Run-Cmd "netsh.exe" "int ip reset"

    Write-Log "Reparacion de red completada"
}

# ==============================
# INICIAR PUBG
# ==============================
function Launch-PUBG {

    $steam = Get-SteamPath
    $epic = Get-EpicPath

    if ($steam) {

        Start-Process "steam://rungameid/578080"

        Write-Log "PUBG iniciado desde Steam"

        [System.Windows.Forms.MessageBox]::Show(
            "PUBG iniciado desde Steam",
            "MAFG PUBG TOOL"
        ) | Out-Null

    }
    elseif ($epic) {

        Start-Process $epic

        Write-Log "Epic Games Launcher abierto"

        [System.Windows.Forms.MessageBox]::Show(
            "Epic Games Launcher detectado",
            "MAFG PUBG TOOL"
        ) | Out-Null

    }
    else {

        [System.Windows.Forms.MessageBox]::Show(
            "No se detecto Steam ni Epic Games",
            "MAFG PUBG TOOL"
        ) | Out-Null
    }
}

# ==============================
# REINICIO LIMPIO
# ==============================
function Restart-Clean {

    Stop-Process `
        -Name steam `
        -Force `
        -ErrorAction SilentlyContinue

    Stop-Process `
        -Name EpicGamesLauncher `
        -Force `
        -ErrorAction SilentlyContinue

    Kill-PUBG

    Wait-UI 3000

    $steam = Get-SteamPath
    $epic = Get-EpicPath

    if ($steam) {

        Start-Process $steam

        Wait-UI 5000

        Start-Process "steam://rungameid/578080"

        Write-Log "Reinicio limpio Steam"
    }
    elseif ($epic) {

        Start-Process $epic

        Write-Log "Reinicio limpio Epic"
    }
}

# ==============================
# REPARACION COMPLETA
# ==============================
function Full-Repair {

    Set-Status "Cerrando PUBG..."
    Kill-PUBG

    Set-Status "Limpiando cache..."
    Clean-Cache

    Set-Status "Limpiando shader cache..."
    Clean-ShaderCache

    Network-Repair

    Set-Status "Reiniciando..."
    Restart-Clean

    Write-Log "Reparacion completa ejecutada"

    [System.Windows.Forms.MessageBox]::Show(
        "Reparacion completa finalizada.`nSe recomienda chuparsela a MachinBoy 8:::::::D--(_O_).",
        "MAFG PUBG TOOL"
    ) | Out-Null
}

# ==============================
# DIAGNOSTICO
# ==============================
function Run-Diagnostic {

    Set-Status "Leyendo sistema..."

    $osName = "Desconocido"
    $osVer = ""

    try {
        $os = Get-WmiObject Win32_OperatingSystem
        $osName = $os.Caption
        $osVer = $os.Version
    } catch {}

    $psVer = "Desconocida"
    try { $psVer = $PSVersionTable.PSVersion.ToString() } catch {}

    Set-Status "Leyendo hardware..."

    $cpu = "Desconocido"
    try {
        $cpu = (@(Get-WmiObject Win32_Processor |
            Select-Object -ExpandProperty Name) -join ", ")
    } catch {}

    Pump-UI

    $ram = "N/D"
    try {
        $ram = [math]::Round(
            (Get-WmiObject Win32_ComputerSystem).TotalPhysicalMemory / 1GB,
            2
        )
    } catch {}

    Pump-UI

    $gpu = "Desconocido"
    try {
        $gpu = (@(Get-WmiObject Win32_VideoController |
            Select-Object -ExpandProperty Name) -join ", ")
    } catch {}

    Pump-UI

    $sysDrive = $env:SystemDrive
    if (-not $sysDrive) { $sysDrive = "C:" }

    $free = "N/D"
    $total = "N/D"

    try {
        $disk = Get-WmiObject Win32_LogicalDisk `
            -Filter "DeviceID='$sysDrive'"

        if ($disk) {
            $free = [math]::Round($disk.FreeSpace / 1GB, 2)
            $total = [math]::Round($disk.Size / 1GB, 2)
        }
    } catch {}

    Set-Status "Buscando Steam y Epic..."

    $steamPath = Get-SteamPath
    $epicPath = Get-EpicPath

    $steam = if ($steamPath) { "Detectado" } else { "No detectado" }
    $epic = if ($epicPath) { "Detectado" } else { "No detectado" }

    if (-not $steamPath) { $steamPath = "No encontrada" }
    if (-not $epicPath) { $epicPath = "No encontrada" }

    Set-Status "Buscando carpeta de PUBG..."

    $pubgFolder = Find-PUBGFolder

    Set-Status "Guardando reporte..."

$reportContent = @"
==================================================
      PUBG DIAGNOSTIC TOOL
      By MAFG-MachinBoy
==================================================

SISTEMA:
$osName ($osVer)
PowerShell: $psVer

CPU:
$cpu

RAM:
$ram GB

GPU:
$gpu

DISCO $($sysDrive):
Libre: $free GB
Total: $total GB

==================================================
PLATAFORMAS
==================================================

Steam:
$steam

Ruta Steam:
$steamPath

Epic Games:
$epic

Ruta Epic:
$epicPath

Ruta PUBG:
$pubgFolder

==================================================
FECHA
==================================================

$(Get-Date)

==================================================
"@

    $reportContent |
        Out-File `
        -Encoding UTF8 `
        $report

    Write-Log "Diagnostico generado"

    [System.Windows.Forms.MessageBox]::Show(
        "Diagnostico generado:`n$report",
        "MAFG PUBG TOOL"
    ) | Out-Null
}

# ==============================
# CREAR BOTONES
# ==============================
function New-Button {

    param(
        $text,
        $y,
        $action,
        $color = "Gray"
    )

    $btn = New-Object System.Windows.Forms.Button

    $btn.Text = $text
    $btn.Size = "340,45"
    $btn.Location = "70,$y"

    $btn.BackColor = $color
    $btn.ForeColor = "White"

    $btn.FlatStyle = "Flat"

    $btn.Add_Click($action)

    $form.Controls.Add($btn)
}

# ==============================
# TITULO
# ==============================
$title = New-Object System.Windows.Forms.Label
$title.Text = "PUBG Repair Tool"
$title.ForeColor = "Orange"
$title.Font = New-Object System.Drawing.Font("Arial",18,[System.Drawing.FontStyle]::Bold)
$title.AutoSize = $true
$title.Location = New-Object System.Drawing.Point(120,15)

$form.Controls.Add($title)

# ==============================
# ESTADO
# ==============================
$statusLabel = New-Object System.Windows.Forms.Label
$statusLabel.Text = ""
$statusLabel.ForeColor = "Orange"
$statusLabel.AutoSize = $false
$statusLabel.Size = New-Object System.Drawing.Size(340,18)
$statusLabel.Location = New-Object System.Drawing.Point(70,540)

$form.Controls.Add($statusLabel)

# ==============================
# BOTONES
# ==============================
New-Button "Cerrar PUBG" 70 { Invoke-Safe { Kill-PUBG } "Cerrando PUBG..." } "DarkRed"

New-Button "Cierre Profundo" 130 { Invoke-Safe { Kill-PUBG } "Cerrando PUBG..." } "Firebrick"

New-Button "Reinicio Limpio" 190 { Invoke-Safe { Restart-Clean } "Reiniciando..." } "DarkBlue"

New-Button "Limpiar Cache" 250 { Invoke-Safe { Clean-Cache } "Limpiando cache..." } "DarkSlateGray"

New-Button "REPARACION COMPLETA" 310 { Invoke-Safe { Full-Repair } "Reparando..." } "Red"

New-Button "Generar Diagnostico" 370 { Invoke-Safe { Run-Diagnostic } "Generando diagnostico..." } "DarkOrange"

New-Button "Iniciar PUBG" 430 { Invoke-Safe { Launch-PUBG } "Iniciando..." } "Green"

New-Button "Salir" 490 { $form.Close() } "Black"

# ==============================
# MOSTRAR FORM
# ==============================
$form.Topmost = $true
[void]$form.ShowDialog()
