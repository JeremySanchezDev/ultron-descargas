# Runs on a clean GitHub Windows machine: the same steps a new user follows,
# then checks of the server, the free AI, the voice and the update button.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$repo = 'https://github.com/JeremySanchezDev/ultron-descargas'
$logs = Join-Path $PWD 'registros'
New-Item -ItemType Directory -Force $logs | Out-Null
$app = "$env:LOCALAPPDATA\Ultron"
$script:bad = 0
function Check([string] $what, [bool] $ok, [string] $detail = '') {
    if (-not $ok) { $script:bad++ }
    Write-Host ('{0} {1} {2}' -f $(if ($ok) { 'OK ' } else { 'MAL' }), $what, $detail)
}
function Wait-For([scriptblock] $test, [int] $seconds) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) {
        try { if (& $test) { return $true } } catch {}
        Start-Sleep 5
    }
    return $false
}
function Get-Shot([string] $name) {
    try {
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        $b = [Windows.Forms.SystemInformation]::VirtualScreen
        $img = New-Object Drawing.Bitmap $b.Width, $b.Height
        [Drawing.Graphics]::FromImage($img).CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size)
        $img.Save((Join-Path $logs "$name.png"))
    } catch { Write-Host "sin captura: $($_.Exception.Message)" }
}
function Get-Mine { Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match 'Ultron' -and $_.Name -match '^(python|pythonw|ultron)\.exe$' } }

# A new PC has none of these developer tools.
$env:PATH = ($env:PATH -split ';' | Where-Object { $_ -and $_ -notmatch 'Git|Python|hostedtoolcache|nodejs|npm|cargo|Rust|mingw|vcpkg|msys|LLVM|chocolatey' }) -join ';'
Check 'PC sin Git/Python/Node en PATH' (-not (Get-Command git, python, node -ErrorAction SilentlyContinue))
Write-Host "Windows: $((Get-CimInstance Win32_OperatingSystem).Caption)"

# 1. Download and double click, pressing Yes like a user.
$exe = Join-Path $env:USERPROFILE 'Downloads\Ultron.exe'
New-Item -ItemType Directory -Force (Split-Path $exe) | Out-Null
Invoke-WebRequest "$repo/releases/latest/download/Ultron.exe" -OutFile $exe -UseBasicParsing
$started = Get-Date
Start-Process $exe
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class Box {
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
}
'@
$clicked = Wait-For { $h = [Box]::FindWindow('#32770', 'Ultron'); if ($h -ne [IntPtr]::Zero) { Get-Shot '1-pregunta'; [Box]::PostMessage($h, 0x0111, [IntPtr]6, [IntPtr]::Zero) } } 60
Check 'Ultron.exe pregunta y acepta' $clicked

# 2. The installation finishes by itself.
$installed = Wait-For { Test-Path "$app\version.txt" } 2400
Check 'instalacion terminada' $installed ('en {0:N1} min' -f ((Get-Date) - $started).TotalMinutes)
if (Test-Path "$app\instalacion.log") { Copy-Item "$app\instalacion.log" $logs; Get-Content "$app\instalacion.log" -Tail 15 }
if (-not $installed) { Get-Shot '2-fallo'; exit 1 }
$version = (Get-Content "$app\version.txt" -Raw).Trim()
Check 'acceso directo en el escritorio' (Test-Path (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Ultron.lnk'))
Check 'arranque con Windows' ([bool](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run').Ultron)

# 3. It starts by itself and the server answers.
$api = 'http://127.0.0.1:8000'
$up = Wait-For { (Invoke-RestMethod "$api/health" -TimeoutSec 5).status -eq 'ok' } 300
Check 'Ultron arranca solo y el servidor responde' $up
Check 'programa de escritorio en marcha' ([bool](Get-Mine | Where-Object CommandLine -match 'ultron_desktop'))
try { Check 'interfaz servida' ((Invoke-WebRequest "$api/ultron" -UseBasicParsing).Content -match '<title>Ultron</title>') }
catch { Check 'interfaz servida' $false $_.Exception.Message }
Start-Sleep 30
Get-Shot '3-abierto'
Check 'la ventana no se abre sola' (-not (Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match '--app=http://localhost' }))
Check 'aparece en Aplicaciones instaladas' ([bool](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Ultron' -ErrorAction SilentlyContinue))
$mem = (Get-Process | Where-Object { $_.Path -like "$app\*" -or $_.Name -like 'ultron-motor*' } | Measure-Object WorkingSet64 -Sum).Sum / 1MB
Write-Host ('RAM de Ultron en reposo: {0:N0} MB' -f $mem)

# 4. One question to the free AI (no key, no account).
try {
    $body = '{"conversation_id":"prueba","messages":[{"role":"user","content":"Cuanto es doce por doce? Responde solo con el numero."}]}'
    $t = Get-Date
    $answer = (Invoke-WebRequest "$api/v1/ultron/reply/stream" -Method Post -ContentType 'application/json' -Body $body -UseBasicParsing -TimeoutSec 240).Content
    Check 'la IA gratis responde' ($answer -match '144|ciento cuarenta') ('en {0:N0} s: {1}' -f ((Get-Date) - $t).TotalSeconds, $answer.Trim())
} catch { Check 'la IA gratis responde' $false $_.Exception.Message }

# 5. The update button, against the real published release.
try {
    $status = Invoke-RestMethod "$api/v1/ultron/update/status"
    Check 'Actualizar: al dia' (-not $status.available -and $status.current -eq $version) "$($status.error)"
    Set-Content "$app\version.txt" '0' -Encoding ascii
    $status = Invoke-RestMethod "$api/v1/ultron/update/status"
    Check 'Actualizar: ve la version nueva' ([bool]$status.available)
    $before = @((Get-Mine).ProcessId)
    $result = Invoke-RestMethod "$api/v1/ultron/update/apply" -Method Post -ContentType 'application/json' -Body '{}' -TimeoutSec 600
    Check 'Actualizar: descarga y verifica' ([bool]$result.updated) $result.message
    $done = Wait-For { (Test-Path "$app\version.txt") -and (Get-Content "$app\version.txt" -Raw).Trim() -eq $version } 1200
    Check 'Actualizar: reinstala' $done
    $again = Wait-For { (Invoke-RestMethod "$api/health" -TimeoutSec 5).status -eq 'ok' -and (Get-Mine | Where-Object { $_.ProcessId -notin $before }) } 300
    Check 'Actualizar: vuelve a arrancar' $again
} catch { Check 'Actualizar' $false $_.Exception.Message }
Copy-Item "$app\instalacion.log" "$logs\actualizacion.log" -ErrorAction SilentlyContinue

# 6. Closing the desktop app (even by force) leaves nothing running.
Get-Mine | Where-Object CommandLine -match 'ultron_desktop' | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -Confirm:$false -ErrorAction SilentlyContinue }
$gone = Wait-For { -not (Get-Process | Where-Object { $_.Path -like "$app\*" -or $_.Name -like 'ultron-motor*' }) } 30
Check 'al cerrar Ultron no queda nada abierto' $gone ((Get-Process | Where-Object { $_.Path -like "$app\*" -or $_.Name -like 'ultron-motor*' }).Name -join ', ')
Get-Mine | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -Confirm:$false -ErrorAction SilentlyContinue }

# 6b. Voice, with a simulated microphone (these machines have none).
Start-Sleep 5
$python = "$app\.venv\Scripts\python.exe"
$env:PYTHONUTF8 = '1'
$ErrorActionPreference = 'Continue'
$voz = & $python "$PSScriptRoot\voz_test.py" 2>&1 | ForEach-Object { "$_" }
$voz | Set-Content "$logs\voz.log" -Encoding utf8
$voz | Select-String 'voz Ultron|^OK|^MAL|Error'
Check 'voz y reconocimiento' (-not ($voz -match '^MAL|Traceback') -and ($voz -match '^OK'))
$desk = & $python "$PSScriptRoot\desk_test.py" 2>&1 | ForEach-Object { "$_" }
$desk | Set-Content "$logs\escritorio.log" -Encoding utf8
$desk
Check 'oye Ultron y responde hablando' ([bool]($desk -match 'respuesta hablada: primera frase'))
Check 'al abrirlo no salta ninguna ventana' ([bool]($desk -match 'abrio la ventana: False'))
Check 'Ultron abre tu interfaz: la abre' ([bool]($desk -match 'ventana pedida a los'))
$ErrorActionPreference = 'Stop'

# 7. The Microsoft component that a freshly formatted PC may lack.
try {
    $zip = Join-Path $env:TEMP 'paquete.zip'
    Invoke-WebRequest "$repo/releases/latest/download/ultron-paquete.zip" -OutFile $zip -UseBasicParsing
    Expand-Archive $zip (Join-Path $env:TEMP 'paquete') -Force
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $env:TEMP 'paquete\install.ps1'), [ref]$null, [ref]$null)
    $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -like '*VcRuntime' }, $false) |
        ForEach-Object { Invoke-Expression $_.Extent.Text }
    $empty = New-Item -ItemType Directory -Force (Join-Path $env:TEMP 'vacio')
    Check 'detecta que falta Visual C++' (-not (Test-VcRuntime $empty.FullName))
    Install-VcRuntime
    Check 'instala Visual C++ desde Microsoft' $true
} catch { Check 'instala Visual C++ desde Microsoft' $false $_.Exception.Message }

Get-ChildItem "$env:USERPROFILE\.openjarvis\*.log" -ErrorAction SilentlyContinue | Copy-Item -Destination $logs

# 8. Uninstalling removes the program and keeps the user's data.
Get-Mine | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -Confirm:$false -ErrorAction SilentlyContinue }
& powershell -NoProfile -ExecutionPolicy Bypass -File "$app\uninstall.ps1" -Quiet
Check 'desinstalar quita el programa' (Wait-For { -not (Test-Path $app) } 90)
Check 'desinstalar quita accesos y arranque' (-not (Test-Path (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Ultron.lnk')) -and -not (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run').Ultron)
Check 'desinstalar conserva tus datos' (Test-Path "$env:USERPROFILE\.openjarvis")
Write-Host "fallos: $script:bad"
exit $script:bad
