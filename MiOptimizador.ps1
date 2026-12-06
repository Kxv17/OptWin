# ==========================================================
#  MI OPTIMIZADOR DE WINDOWS  (version con interfaz grafica)
#  - Todo es local: no descarga ni ejecuta nada de internet
#  - Cada ajuste guarda el valor original y se puede revertir
#  - Crea un punto de restauracion antes de aplicar
# ==========================================================

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

# ---- Pedir permisos de administrador ----
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    if ($PSCommandPath) {
        Start-Process powershell -Verb RunAs -ArgumentList "-NoProfile -STA -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    } else {
        [Windows.MessageBox]::Show("Necesitas abrir PowerShell como administrador.`n`nClic derecho en Inicio > Terminal (Administrador), y vuelve a pegar el comando.", 'Mi Optimizador', 'OK', 'Warning') | Out-Null
    }
    return
}

$StateDir  = Join-Path $env:ProgramData 'MiOptimizador'
$StateFile = Join-Path $StateDir 'estado.json'
$LogFile   = Join-Path $StateDir 'registro.log'
if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }

$script:LogBox = $null
$script:Window = $null

# ---------------- Utilidades ----------------
function Pump {
    if ($script:Window) { $script:Window.Dispatcher.Invoke([Action]{}, [Windows.Threading.DispatcherPriority]::Background) }
}

function Log([string]$msg, [string]$color = '') {
    Add-Content -Path $LogFile -Value ("{0}  {1}" -f (Get-Date -Format 's'), $msg)
    if ($script:LogBox) {
        $script:LogBox.AppendText($msg + "`r`n")
        $script:LogBox.ScrollToEnd()
        Pump
    }
}

function Msg([string]$text, [string]$title = 'Mi Optimizador', [string]$buttons = 'OK', [string]$icon = 'Information') {
    return [Windows.MessageBox]::Show($text, $title, $buttons, $icon)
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
        Log "   Aviso: no se pudo cambiar $Name ($($_.Exception.Message))"
    }
}

# Restaura todos los valores guardados de un ajuste
function Restore-Reg([string]$Tweak) {
    foreach ($e in ($script:State | Where-Object { $_.Tweak -eq $Tweak -and $_.Path -ne 'powercfg' })) {
        try {
            if ($e.Existed) { Set-ItemProperty -Path $e.Path -Name $e.Name -Value $e.Value -Type $e.Type -Force }
            else { Remove-ItemProperty -Path $e.Path -Name $e.Name -ErrorAction SilentlyContinue }
        } catch { Log "   Aviso: no se pudo restaurar $($e.Name)" }
    }
    $script:State = @($script:State | Where-Object { $_.Tweak -ne $Tweak })
}

function Get-FreeGB { [math]::Round((Get-PSDrive C).Free / 1GB, 2) }
$TieneBateria = [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)

# ---------------- Definicion de ajustes ----------------
$Tweaks = @(
    @{ Id='energia'; Nombre='Plan de energía "Máximo rendimiento"'; Riesgo='Bajo'
       Desc = $(if ($TieneBateria) { 'Quita el ahorro de energía. Ojo: es una laptop, gasta más batería y calienta más.' } else { 'CPU siempre lista, sin ahorro de energía. Más consumo y calor.' })
       Default = (-not $TieneBateria); Reinicio = $false
       Apply = {
           $act = (powercfg /getactivescheme) -join ' '
           $prev = [regex]::Match($act, '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}').Value
           $out = (powercfg -duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61) -join ' '
           $nuevo = [regex]::Match($out, '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}').Value
           if (-not $nuevo) { throw 'Este equipo no soporta el plan Máximo rendimiento.' }
           powercfg -setactive $nuevo | Out-Null
           $script:State += [pscustomobject]@{ Tweak='energia'; Path='powercfg'; Name='previo'; Existed=$true; Value=$prev; Type='' }
           $script:State += [pscustomobject]@{ Tweak='energia'; Path='powercfg'; Name='creado'; Existed=$true; Value=$nuevo; Type='' }
       }
       Undo = {
           $prev   = ($script:State | Where-Object { $_.Tweak -eq 'energia' -and $_.Name -eq 'previo' }).Value
           $creado = ($script:State | Where-Object { $_.Tweak -eq 'energia' -and $_.Name -eq 'creado' }).Value
           if ($prev)   { powercfg -setactive $prev | Out-Null }
           if ($creado) { powercfg -delete $creado | Out-Null }
           $script:State = @($script:State | Where-Object { $_.Tweak -ne 'energia' })
       } },

    @{ Id='gamemode'; Nombre='Activar Modo Juego'; Riesgo='Bajo'
       Desc='Prioriza recursos para el juego y evita interrupciones de Windows Update.'
       Default=$true; Reinicio=$false
       Apply = {
           Set-Reg 'gamemode' 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1
           Set-Reg 'gamemode' 'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' 1
       } },

    @{ Id='dvr'; Nombre='Desactivar captura en segundo plano (Game DVR)'; Riesgo='Bajo'
       Desc='Evita que Xbox Game Bar grabe en segundo plano. Perderás la grabación con Win+G.'
       Default=$true; Reinicio=$false
       Apply = {
           Set-Reg 'dvr' 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0
           Set-Reg 'dvr' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0
       } },

    @{ Id='mouse'; Nombre='Desactivar aceleración del mouse'; Riesgo='Bajo'
       Desc='Movimiento 1:1, mejor puntería en shooters. Se nota tras cerrar sesión.'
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
       Desc='Interfaz más ligera. Ayuda sobre todo en equipos viejos.'
       Default=$false; Reinicio=$true
       Apply = {
           Set-Reg 'animaciones' 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate' '0' 'String'
           Set-Reg 'animaciones' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations' 0
           Set-Reg 'animaciones' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' 0
       } },

    @{ Id='widgets'; Nombre='Quitar Widgets y botón de Copilot de la barra'; Riesgo='Bajo'
       Desc='Menos procesos y ruido. En algunas versiones de Windows el cambio puede ser bloqueado.'
       Default=$false; Reinicio=$true
       Apply = {
           Set-Reg 'widgets' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarDa' 0
           Set-Reg 'widgets' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ShowCopilotButton' 0
       } },

    @{ Id='hags'; Nombre='Programación de GPU por hardware (HAGS)'; Riesgo='Medio'
       Desc='Resultados mixtos según las pruebas. Mide tus juegos y revierte si ves caídas de FPS, tearing o fallos.'
       Default=$false; Reinicio=$true
       Apply = { Set-Reg 'hags' 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 2 } },

    @{ Id='vbs'; Nombre='Desactivar Integridad de memoria (VBS/HVCI)'; Riesgo='Alto'
       Desc='Hasta ~15% más FPS según Tom''s Hardware, pero quitas una protección real contra malware. Windows puede reactivarla.'
       Default=$false; Reinicio=$true
       Apply = { Set-Reg 'vbs' 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' 'Enabled' 0 } },

    @{ Id='limpieza'; Nombre='Limpieza de temporales y caché'; Riesgo='Bajo'
       Desc='Borra temporales, caché de Windows Update, reportes de errores, volcados de memoria, papelera y caché DNS. No se puede revertir (solo es basura).'
       Default=$true; Reinicio=$false; SinUndo=$true
       Apply = {
           $antes = Get-FreeGB
           Log '   Temporales del usuario y del sistema...'
           Remove-Item "$env:TEMP\*" -Recurse -Force -ErrorAction SilentlyContinue
           Remove-Item "$env:SystemRoot\Temp\*" -Recurse -Force -ErrorAction SilentlyContinue
           Log '   Caché de Windows Update...'
           Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue
           Remove-Item "$env:SystemRoot\SoftwareDistribution\Download\*" -Recurse -Force -ErrorAction SilentlyContinue
           Start-Service bits, wuauserv -ErrorAction SilentlyContinue
           Log '   Reportes de errores y volcados de memoria...'
           Remove-Item "$env:ProgramData\Microsoft\Windows\WER\ReportArchive\*" -Recurse -Force -ErrorAction SilentlyContinue
           Remove-Item "$env:ProgramData\Microsoft\Windows\WER\ReportQueue\*" -Recurse -Force -ErrorAction SilentlyContinue
           Remove-Item "$env:SystemRoot\MEMORY.DMP" -Force -ErrorAction SilentlyContinue
           Remove-Item "$env:SystemRoot\Minidump\*" -Recurse -Force -ErrorAction SilentlyContinue
           Log '   Papelera y caché DNS...'
           Clear-RecycleBin -Force -ErrorAction SilentlyContinue
           ipconfig /flushdns | Out-Null
           Log ("   Espacio libre en C: {0} GB -> {1} GB" -f $antes, (Get-FreeGB))
       } },

    @{ Id='dism'; Nombre='Limpieza de componentes antiguos de Windows (DISM)'; Riesgo='Bajo'
       Desc='Elimina versiones viejas de componentes tras las actualizaciones. Puede tardar varios minutos; la ventana sigue respondiendo.'
       Default=$true; Reinicio=$false; SinUndo=$true
       Apply = {
           $antes = Get-FreeGB
           Log '   Ejecutando DISM, esto puede tardar varios minutos...'
           $p = Start-Process dism.exe -ArgumentList '/online /Cleanup-Image /StartComponentCleanup' -WindowStyle Hidden -PassThru
           while (-not $p.HasExited) { Start-Sleep -Milliseconds 300; Pump }
           Log ("   Espacio libre en C: {0} GB -> {1} GB" -f $antes, (Get-FreeGB))
       } }
)

# ---------------- Interfaz (XAML) ----------------
$xamlText = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Mi Optimizador" Width="800" Height="780" MinWidth="660" MinHeight="560"
        WindowStartupLocation="CenterScreen" Background="#12141A" FontFamily="Segoe UI">
  <Window.Resources>
    <Style x:Key="Switch" TargetType="ToggleButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Grid Width="46" Height="26">
              <Border x:Name="Track" CornerRadius="13" Background="#3A3F4B"/>
              <Ellipse x:Name="Knob" Width="20" Height="20" Fill="White" HorizontalAlignment="Left" Margin="3,0,0,0"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Track" Property="Background" Value="#4C8DFF"/>
                <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/>
                <Setter TargetName="Knob" Property="Margin" Value="0,0,3,0"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="8" Padding="20,11">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.85"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <Grid Margin="26,22,26,22">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <DockPanel Grid.Row="0" Margin="0,0,0,16">
      <Border DockPanel.Dock="Right" Background="#1C1F28" CornerRadius="10" Padding="14,8" VerticalAlignment="Top">
        <TextBlock x:Name="Espacio" Foreground="#9AA3B2" FontSize="12.5"/>
      </Border>
      <StackPanel>
        <TextBlock Text="Mi Optimizador" Foreground="White" FontSize="28" FontWeight="Bold"/>
        <TextBlock Foreground="#9AA3B2" FontSize="13.5" Margin="0,4,0,0" TextWrapping="Wrap"
                   Text="Activa lo que quieras y pulsa Aplicar. Para deshacer un ajuste, actívalo y pulsa Revertir."/>
      </StackPanel>
    </DockPanel>

    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto">
      <StackPanel x:Name="Lista" Margin="0,0,8,0"/>
    </ScrollViewer>

    <Border Grid.Row="2" Background="#0D0F14" CornerRadius="10" Margin="0,8,0,14">
      <TextBox x:Name="Registro" Height="110" IsReadOnly="True" Background="Transparent" BorderThickness="0"
               Foreground="#9AA3B2" FontFamily="Consolas" FontSize="12" Padding="12,10"
               VerticalScrollBarVisibility="Auto" TextWrapping="Wrap"/>
    </Border>

    <DockPanel Grid.Row="3" LastChildFill="False">
      <Button x:Name="BtnAplicar" DockPanel.Dock="Left" Style="{StaticResource Btn}" Background="#4C8DFF" Content="Aplicar seleccionados"/>
      <Button x:Name="BtnRevertir" DockPanel.Dock="Left" Style="{StaticResource Btn}" Background="#3A3F4B" Content="Revertir seleccionados" Margin="10,0,0,0"/>
      <Button x:Name="BtnInicio" DockPanel.Dock="Right" Style="{StaticResource Btn}" Background="#3A3F4B" Content="Programas de inicio"/>
    </DockPanel>
  </Grid>
</Window>
'@

[xml]$xaml = $xamlText
$window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$script:Window = $window
$script:LogBox = $window.FindName('Registro')
$Lista        = $window.FindName('Lista')
$BtnAplicar   = $window.FindName('BtnAplicar')
$BtnRevertir  = $window.FindName('BtnRevertir')
$BtnInicio    = $window.FindName('BtnInicio')
$LblEspacio   = $window.FindName('Espacio')

function Brush([string]$hex) { (New-Object Windows.Media.BrushConverter).ConvertFromString($hex) }
function Update-Space { $LblEspacio.Text = "Espacio libre en C:  $(Get-FreeGB) GB" }

# ---------------- Tarjetas de ajustes ----------------
$toggles = @{}
$chips   = @{}

foreach ($t in $Tweaks) {
    $card = New-Object Windows.Controls.Border
    $card.Background   = Brush '#1C1F28'
    $card.CornerRadius = New-Object Windows.CornerRadius 12
    $card.Padding      = New-Object Windows.Thickness 16
    $card.Margin       = New-Object Windows.Thickness 0, 0, 0, 10

    $g = New-Object Windows.Controls.Grid
    $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = [Windows.GridLength]::Auto
    $c2 = New-Object Windows.Controls.ColumnDefinition; $c2.Width = New-Object Windows.GridLength 1, 'Star'
    $c3 = New-Object Windows.Controls.ColumnDefinition; $c3.Width = [Windows.GridLength]::Auto
    $g.ColumnDefinitions.Add($c1); $g.ColumnDefinitions.Add($c2); $g.ColumnDefinitions.Add($c3)

    # Interruptor
    $tg = New-Object Windows.Controls.Primitives.ToggleButton
    $tg.Style = $window.FindResource('Switch')
    $tg.IsChecked = [bool]$t.Default
    $tg.VerticalAlignment = 'Center'
    $tg.Margin = New-Object Windows.Thickness 0, 0, 16, 0
    [Windows.Controls.Grid]::SetColumn($tg, 0)
    $g.Children.Add($tg) | Out-Null
    $toggles[$t.Id] = $tg

    # Titulo y descripcion
    $sp = New-Object Windows.Controls.StackPanel
    $sp.VerticalAlignment = 'Center'
    $title = New-Object Windows.Controls.TextBlock
    $title.Text = $t.Nombre
    $title.Foreground = Brush '#FFFFFF'
    $title.FontSize = 15
    $title.FontWeight = [Windows.FontWeights]::SemiBold
    $title.TextWrapping = 'Wrap'
    $desc = New-Object Windows.Controls.TextBlock
    $desc.Text = $t.Desc
    $desc.Foreground = Brush '#9AA3B2'
    $desc.FontSize = 12.5
    $desc.TextWrapping = 'Wrap'
    $desc.Margin = New-Object Windows.Thickness 0, 3, 0, 0
    $sp.Children.Add($title) | Out-Null
    $sp.Children.Add($desc)  | Out-Null
    [Windows.Controls.Grid]::SetColumn($sp, 1)
    $g.Children.Add($sp) | Out-Null

    # Etiqueta de riesgo y estado
    $right = New-Object Windows.Controls.StackPanel
    $right.VerticalAlignment = 'Center'
    $right.Margin = New-Object Windows.Thickness 14, 0, 0, 0
    $badge = New-Object Windows.Controls.Border
    $badge.Background = Brush $(switch ($t.Riesgo) { 'Bajo' { '#1F7A4D' } 'Medio' { '#9A6B00' } default { '#A33A3A' } })
    $badge.CornerRadius = New-Object Windows.CornerRadius 6
    $badge.Padding = New-Object Windows.Thickness 9, 3, 9, 3
    $badge.HorizontalAlignment = 'Right'
    $bt = New-Object Windows.Controls.TextBlock
    $bt.Text = "Riesgo " + $t.Riesgo.ToLower()
    $bt.Foreground = Brush '#FFFFFF'
    $bt.FontSize = 11
    $badge.Child = $bt
    $chip = New-Object Windows.Controls.TextBlock
    $chip.Text = [string][char]0x2713 + ' Aplicado'
    $chip.Foreground = Brush '#4ADE80'
    $chip.FontSize = 11.5
    $chip.HorizontalAlignment = 'Right'
    $chip.Margin = New-Object Windows.Thickness 0, 6, 0, 0
    $chip.Visibility = 'Collapsed'
    $right.Children.Add($badge) | Out-Null
    $right.Children.Add($chip)  | Out-Null
    [Windows.Controls.Grid]::SetColumn($right, 2)
    $g.Children.Add($right) | Out-Null
    $chips[$t.Id] = $chip

    $card.Child = $g
    $Lista.Children.Add($card) | Out-Null
}

function Refresh-Chips {
    foreach ($t in $Tweaks) {
        if (Is-Applied $t.Id) { $chips[$t.Id].Visibility = 'Visible' } else { $chips[$t.Id].Visibility = 'Collapsed' }
    }
}

function Set-Busy([bool]$busy) {
    foreach ($b in @($BtnAplicar, $BtnRevertir, $BtnInicio)) { $b.IsEnabled = -not $busy }
    if ($busy) { $window.Cursor = [Windows.Input.Cursors]::Wait } else { $window.Cursor = $null }
    Pump
}

# ---------------- Punto de restauracion ----------------
function New-RestorePoint {
    Log 'Creando punto de restauración...'
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
        Checkpoint-Computer -Description 'Mi Optimizador' -RestorePointType 'MODIFY_SETTINGS'
        Log 'Punto de restauración creado.'
        return $true
    } catch {
        Log "No se pudo crear el punto de restauración: $($_.Exception.Message)"
        $r = Msg "No se pudo crear el punto de restauración.`n(Windows solo permite uno cada 24 horas por defecto.)`n`n¿Continuar de todos modos?" 'Punto de restauración' 'YesNo' 'Warning'
        return ($r -eq 'Yes')
    }
}

# ---------------- Acciones ----------------
function Invoke-Aplicar {
    $lista = @($Tweaks | Where-Object { $toggles[$_.Id].IsChecked })
    if ($lista.Count -eq 0) { Msg 'Activa al menos un ajuste.' | Out-Null; return }

    if ($lista | Where-Object { $_.Id -eq 'vbs' }) {
        $r = Msg "Vas a desactivar la Integridad de memoria (VBS/HVCI).`n`nEs una protección de seguridad real contra malware. ¿Seguro?" 'Confirmar ajuste de riesgo alto' 'YesNo' 'Warning'
        if ($r -ne 'Yes') { $toggles['vbs'].IsChecked = $false; $lista = @($lista | Where-Object { $_.Id -ne 'vbs' }) }
    }
    if ($lista.Count -eq 0) { return }

    Set-Busy $true
    try {
        if (-not (New-RestorePoint)) { Log 'Cancelado.'; return }
        $reinicio = $false
        foreach ($t in $lista) {
            Log ("Aplicando: " + $t.Nombre)
            try {
                if ((-not $t.SinUndo) -and (Is-Applied $t.Id)) { Log '   Ya estaba aplicado.'; continue }
                & $t.Apply
                if ($t.Reinicio) { $reinicio = $true }
                Save-State
                Log '   Listo.'
            } catch { Log ("   Error: " + $_.Exception.Message) }
        }
        Refresh-Chips
        Update-Space
        if ($reinicio) { Log 'Algunos cambios necesitan cerrar sesión o reiniciar para verse.' }
        Log 'Terminado.'
    } finally { Set-Busy $false }
}

function Invoke-Revertir {
    $lista = @($Tweaks | Where-Object { $toggles[$_.Id].IsChecked -and -not $_.SinUndo -and (Is-Applied $_.Id) })
    if ($lista.Count -eq 0) { Msg 'No hay ajustes aplicados entre los que activaste.' | Out-Null; return }
    Set-Busy $true
    try {
        foreach ($t in $lista) {
            Log ("Revirtiendo: " + $t.Nombre)
            try {
                if ($t.Id -eq 'energia') { & $t.Undo } else { Restore-Reg $t.Id }
                Save-State
                Log '   Revertido.'
            } catch { Log ("   Error: " + $_.Exception.Message) }
        }
        Refresh-Chips
        Log 'Terminado.'
    } finally { Set-Busy $false }
}

$BtnAplicar.Add_Click({  try { Invoke-Aplicar }  catch { Log ("Error inesperado: " + $_.Exception.Message); Set-Busy $false } })
$BtnRevertir.Add_Click({ try { Invoke-Revertir } catch { Log ("Error inesperado: " + $_.Exception.Message); Set-Busy $false } })
$BtnInicio.Add_Click({   Start-Process taskmgr.exe '/0 /startup' })

Refresh-Chips
Update-Space
Log 'Listo. Activa lo que quieras y pulsa "Aplicar seleccionados".'
$window.ShowDialog() | Out-Null
