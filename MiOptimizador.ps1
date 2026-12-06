# ==========================================================
#  MI OPTIMIZADOR DE WINDOWS (juegos / rendimiento)
#  - Todo es local: no descarga ni ejecuta nada de internet
#  - Cada ajuste guarda el valor original y se puede revertir
#  - Crea un punto de restauracion antes de aplicar
# ==========================================================

$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = 'Mi Optimizador'

# ---- Pedir permisos de administrador ----
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    Start-Process powershell -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    exit
}

$StateDir  = Join-Path $env:ProgramData 'MiOptimizador'
$StateFile = Join-Path $StateDir 'estado.json'
$LogFile   = Join-Path $StateDir 'registro.log'
if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }

# ---------------- Utilidades ----------------
function Log([string]$msg, [string]$color = 'Gray') {
    Write-Host $msg -ForegroundColor $color
    Add-Content -Path $LogFile -Value ("{0}  {1}" -f (Get-Date -Format 's'), $msg)
}

function Load-State {
    if (Test-Path $StateFile) {
        $raw = Get-Content $StateFile -Raw
        if ($raw -and $raw.Trim().Length -gt 2) { return @($raw | ConvertFrom-Json) }
    }
    return @()
}
function Save-State { ConvertTo-Json -InputObject @($script:State) -Depth 4 | Set-Content -Path $StateFile -Encoding UTF8 }

$script:State = Load-State

function Is-Applied([string]$id) { return [bool]($script:State | Where-Object { $_.Tweak -eq $id }) }

# Cambia un valor del registro guardando antes el original
function Set-Reg {
    param([string]$Tweak, [string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
    try {
        if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
        $item = Get-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
        $ya = $script:State | Where-Object { $_.Tweak -eq $Tweak -and $_.Path -eq $Path -and $_.Name -eq $Name }
        if (-not $ya) {
            $orig = $null
            if ($item) { $orig = $item.$Name }
            $script:State += [pscustomobject]@{
                Tweak = $Tweak; Path = $Path; Name = $Name
                Existed = [bool]$item; Value = $orig; Type = $Type
            }
        }
        Set-ItemProperty -Path $Path -Name $Name -Value $Value -Type $Type -Force
    } catch {
        Log "   Aviso: no se pudo cambiar $Name ($($_.Exception.Message))" 'Yellow'
    }
}

# Restaura todos los valores guardados de un ajuste
function Restore-Reg([string]$Tweak) {
    foreach ($e in ($script:State | Where-Object { $_.Tweak -eq $Tweak -and $_.Path -ne 'powercfg' })) {
        try {
            if ($e.Existed) { Set-ItemProperty -Path $e.Path -Name $e.Name -Value $e.Value -Type $e.Type -Force }
            else { Remove-ItemProperty -Path $e.Path -Name $e.Name -ErrorAction SilentlyContinue }
        } catch { Log "   Aviso: no se pudo restaurar $($e.Name)" 'Yellow' }
    }
    $script:State = @($script:State | Where-Object { $_.Tweak -ne $Tweak })
}

function Get-FreeGB { [math]::Round((Get-PSDrive C).Free / 1GB, 2) }
$TieneBateria = [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)

# ---------------- Definicion de ajustes ----------------
$Tweaks = @(
    @{ Id='energia'; Nombre='Plan de energia "Maximo rendimiento"'; Riesgo='Bajo'
       Desc = $(if ($TieneBateria) { 'Quita el ahorro de energia. OJO: es una laptop, gasta bateria y calienta mas.' } else { 'CPU siempre lista, sin ahorro de energia. Mas consumo y calor.' })
       Default = (-not $TieneBateria); Reinicio = $false
       Apply = {
           $act = (powercfg /getactivescheme) -join ' '
           $prev = [regex]::Match($act, '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}').Value
           $out = (powercfg -duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61) -join ' '
           $nuevo = [regex]::Match($out, '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}').Value
           if (-not $nuevo) { throw 'Este equipo no soporta el plan Maximo rendimiento.' }
           powercfg -setactive $nuevo | Out-Null
           $script:State += [pscustomobject]@{ Tweak='energia'; Path='powercfg'; Name='previo'; Existed=$true; Value=$prev; Type='' }
           $script:State += [pscustomobject]@{ Tweak='energia'; Path='powercfg'; Name='creado'; Existed=$true; Value=$nuevo; Type='' }
       }
       Undo = {
           $prev  = ($script:State | Where-Object { $_.Tweak -eq 'energia' -and $_.Name -eq 'previo' }).Value
           $creado = ($script:State | Where-Object { $_.Tweak -eq 'energia' -and $_.Name -eq 'creado' }).Value
           if ($prev)   { powercfg -setactive $prev | Out-Null }
           if ($creado) { powercfg -delete $creado | Out-Null }
           $script:State = @($script:State | Where-Object { $_.Tweak -ne 'energia' })
       } },

    @{ Id='gamemode'; Nombre='Activar Modo Juego'; Riesgo='Bajo'
       Desc='Prioriza recursos para el juego y evita que Windows Update interrumpa.'
       Default=$true; Reinicio=$false
       Apply = {
           Set-Reg 'gamemode' 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1
           Set-Reg 'gamemode' 'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' 1
       } },

    @{ Id='dvr'; Nombre='Desactivar captura en segundo plano (Game DVR)'; Riesgo='Bajo'
       Desc='Evita que Xbox Game Bar grabe en segundo plano. Perderas la grabacion con Win+G.'
       Default=$true; Reinicio=$false
       Apply = {
           Set-Reg 'dvr' 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0
           Set-Reg 'dvr' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0
       } },

    @{ Id='mouse'; Nombre='Desactivar precision del puntero (aceleracion)'; Riesgo='Bajo'
       Desc='Movimiento 1:1 del mouse, mejor para shooters. Se nota tras cerrar sesion.'
       Default=$true; Reinicio=$true
       Apply = {
           Set-Reg 'mouse' 'HKCU:\Control Panel\Mouse' 'MouseSpeed' '0' 'String'
           Set-Reg 'mouse' 'HKCU:\Control Panel\Mouse' 'MouseThreshold1' '0' 'String'
           Set-Reg 'mouse' 'HKCU:\Control Panel\Mouse' 'MouseThreshold2' '0' 'String'
       } },

    @{ Id='fondo'; Nombre='Bloquear apps en segundo plano'; Riesgo='Bajo'
       Desc='Las apps de la Tienda no corren en segundo plano. Dejas de recibir sus notificaciones.'
       Default=$true; Reinicio=$false
       Apply = {
           Set-Reg 'fondo' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled' 1
       } },

    @{ Id='animaciones'; Nombre='Quitar animaciones y transparencias'; Riesgo='Bajo'
       Desc='Interfaz mas ligera. Ayuda sobre todo en equipos viejos.'
       Default=$false; Reinicio=$true
       Apply = {
           Set-Reg 'animaciones' 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate' '0' 'String'
           Set-Reg 'animaciones' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations' 0
           Set-Reg 'animaciones' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' 0
       } },

    @{ Id='widgets'; Nombre='Quitar Widgets y boton de Copilot de la barra'; Riesgo='Bajo'
       Desc='Menos procesos y ruido. En algunas versiones de Windows el cambio puede ser bloqueado.'
       Default=$false; Reinicio=$true
       Apply = {
           Set-Reg 'widgets' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarDa' 0
           Set-Reg 'widgets' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ShowCopilotButton' 0
       } },

    @{ Id='hags'; Nombre='Programacion de GPU por hardware (HAGS)'; Riesgo='Medio'
       Desc='Resultados mixtos segun las pruebas. Mide tus juegos y revierte si ves caidas, tearing o fallos.'
       Default=$false; Reinicio=$true
       Apply = { Set-Reg 'hags' 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 2 } },

    @{ Id='vbs'; Nombre='Desactivar Integridad de memoria (VBS/HVCI)'; Riesgo='ALTO'
       Desc='Hasta ~15% mas FPS segun Tom''s Hardware, pero quitas una proteccion real contra malware. Windows puede reactivarla.'
       Default=$false; Reinicio=$true
       Apply = { Set-Reg 'vbs' 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' 'Enabled' 0 } },

    @{ Id='limpieza'; Nombre='Limpieza de temporales y cache'; Riesgo='Bajo'
       Desc='Borra temporales, cache de Windows Update y papelera. No se puede revertir (solo es basura).'
       Default=$true; Reinicio=$false; SinUndo=$true
       Apply = {
           $antes = Get-FreeGB
           Remove-Item "$env:TEMP\*" -Recurse -Force -ErrorAction SilentlyContinue
           Remove-Item "$env:SystemRoot\Temp\*" -Recurse -Force -ErrorAction SilentlyContinue
           Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue
           Remove-Item "$env:SystemRoot\SoftwareDistribution\Download\*" -Recurse -Force -ErrorAction SilentlyContinue
           Start-Service bits, wuauserv -ErrorAction SilentlyContinue
           Remove-Item "$env:ProgramData\Microsoft\Windows\WER\ReportQueue\*" -Recurse -Force -ErrorAction SilentlyContinue
           Clear-RecycleBin -Force -ErrorAction SilentlyContinue
           ipconfig /flushdns | Out-Null
           Log ("   Espacio libre en C: {0} GB -> {1} GB" -f $antes, (Get-FreeGB)) 'Cyan'
       } }
)

# ---------------- Punto de restauracion ----------------
function New-RestorePoint {
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
        Checkpoint-Computer -Description 'Mi Optimizador' -RestorePointType 'MODIFY_SETTINGS'
        Log 'Punto de restauracion creado.' 'Green'
        return $true
    } catch {
        Log "No se pudo crear el punto de restauracion: $($_.Exception.Message)" 'Yellow'
        Log '(Windows solo permite uno cada 24 h por defecto.)' 'DarkGray'
        $r = Read-Host 'Continuar de todos modos? (S/N)'
        return ($r -match '^[sS]')
    }
}

# ---------------- Menu ----------------
$sel = @{}
foreach ($t in $Tweaks) { $sel[$t.Id] = [bool]$t.Default }
$hayReinicio = $false

function Show-Menu {
    Clear-Host
    Write-Host '==============================================' -ForegroundColor Cyan
    Write-Host '   MI OPTIMIZADOR DE WINDOWS' -ForegroundColor Cyan
    Write-Host '==============================================' -ForegroundColor Cyan
    Write-Host ''
    $i = 1
    foreach ($t in $Tweaks) {
        $marca = if ($sel[$t.Id]) { 'X' } else { ' ' }
        $col = switch ($t.Riesgo) { 'Bajo' { 'Green' } 'Medio' { 'Yellow' } default { 'Red' } }
        $est = if (Is-Applied $t.Id) { ' (aplicado)' } else { '' }
        Write-Host ("[{0}] {1,2}. {2}{3}" -f $marca, $i, $t.Nombre, $est) -ForegroundColor $col
        Write-Host ("        Riesgo: {0}. {1}" -f $t.Riesgo, $t.Desc) -ForegroundColor DarkGray
        $i++
    }
    Write-Host ''
    Write-Host ' Numeros = marcar/desmarcar   A = aplicar marcados   R = revertir marcados' -ForegroundColor White
    Write-Host ' S = abrir programas de inicio   Q = salir' -ForegroundColor White
    Write-Host ''
}

while ($true) {
    Show-Menu
    $in = Read-Host 'Opcion'
    foreach ($tok in ($in -split '[ ,]+' | Where-Object { $_ })) {
        if ($tok -match '^\d+$') {
            $n = [int]$tok
            if ($n -ge 1 -and $n -le $Tweaks.Count) { $id = $Tweaks[$n-1].Id; $sel[$id] = -not $sel[$id] }
        } else {
            switch ($tok.ToUpper()) {
                'S' { Start-Process taskmgr.exe '/0 /startup'; Start-Sleep 1 }
                'Q' { Write-Host 'Hasta luego.'; return }
                'A' {
                    $lista = @($Tweaks | Where-Object { $sel[$_.Id] })
                    if ($lista.Count -eq 0) { Read-Host 'No hay nada marcado. Enter para volver' | Out-Null; break }
                    if ($lista | Where-Object { $_.Id -eq 'vbs' }) {
                        Write-Host 'Vas a desactivar una proteccion de seguridad (VBS/HVCI).' -ForegroundColor Red
                        if ((Read-Host 'Escribe SI para confirmar') -ne 'SI') { $sel['vbs'] = $false; $lista = @($lista | Where-Object { $_.Id -ne 'vbs' }) }
                    }
                    if ($lista.Count -eq 0) { break }
                    Write-Host ''
                    if (-not (New-RestorePoint)) { break }
                    foreach ($t in $lista) {
                        Log ("Aplicando: " + $t.Nombre) 'White'
                        try {
                            if ((-not $t.SinUndo) -and (Is-Applied $t.Id)) { Log '   Ya estaba aplicado.' 'DarkGray'; continue }
                            & $t.Apply
                            if ($t.Reinicio) { $hayReinicio = $true }
                            Save-State
                            Log '   Listo.' 'Green'
                        } catch { Log ("   Error: " + $_.Exception.Message) 'Red' }
                    }
                    if ($hayReinicio) { Log 'Algunos cambios necesitan reiniciar o cerrar sesion para verse.' 'Yellow' }
                    Read-Host 'Enter para volver al menu' | Out-Null
                }
                'R' {
                    $lista = @($Tweaks | Where-Object { $sel[$_.Id] -and -not $_.SinUndo })
                    foreach ($t in $lista) {
                        if (-not (Is-Applied $t.Id)) { continue }
                        Log ("Revirtiendo: " + $t.Nombre) 'White'
                        try {
                            if ($t.Id -eq 'energia') { & $t.Undo } else { Restore-Reg $t.Id }
                            Save-State
                            Log '   Revertido.' 'Green'
                        } catch { Log ("   Error: " + $_.Exception.Message) 'Red' }
                    }
                    Read-Host 'Enter para volver al menu' | Out-Null
                }
            }
        }
    }
}
