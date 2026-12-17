# survey_env.ps1 - READ-ONLY environment survey for eBay automation project
# This script only reads information. It does not install, modify, or delete anything,
# does not open the Excel files, and does not read any credentials.
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File .\survey_env.ps1

function Section($t) { Write-Output ""; Write-Output "=== $t ===" }

function Get-AppPath($exe) {
    foreach ($root in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths',
                      'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths') {
        $k = Join-Path $root $exe
        if (Test-Path $k) { return (Get-ItemProperty $k).'(default)' }
    }
    return $null
}

function Show-File($p) {
    if (Test-Path -LiteralPath $p -PathType Leaf) {
        $f = Get-Item -LiteralPath $p
        Write-Output ("FOUND     {0}  ({1:N0} bytes, modified {2})" -f $f.FullName, $f.Length, $f.LastWriteTime)
    } else {
        Write-Output "NOT FOUND $p"
    }
}

Section "OS"
$os = Get-CimInstance Win32_OperatingSystem
Write-Output "$($os.Caption) $($os.Version) $($os.OSArchitecture)"
Write-Output "PowerShell $($PSVersionTable.PSVersion)"

Section "Python"
foreach ($c in 'python','python3','py') {
    $cmd = Get-Command $c -ErrorAction SilentlyContinue
    if ($cmd) {
        $note = ''
        if ($cmd.Source -like '*\WindowsApps\*') { $note = '  (may be Microsoft Store alias stub)' }
        $v = & $c --version 2>&1
        Write-Output "$c -> $($cmd.Source) : $v$note"
    } else { Write-Output "$c -> not on PATH" }
}
if (Get-Command py -ErrorAction SilentlyContinue) { Write-Output "py -0p:"; & py -0p 2>&1 }

Section "Playwright (Python)"
$pyCmd = $null
foreach ($c in 'py','python') { if (Get-Command $c -ErrorAction SilentlyContinue) { $pyCmd = $c; break } }
if ($pyCmd) {
    $r = & $pyCmd -m pip show playwright 2>&1
    if ($LASTEXITCODE -eq 0) { $r | Select-String '^(Name|Version|Location):' } else { Write-Output "playwright: not installed for $pyCmd" }
} else { Write-Output "no python found" }
$pwDir = Join-Path $env:LOCALAPPDATA 'ms-playwright'
if (Test-Path $pwDir) { Write-Output "Playwright browsers dir: $pwDir"; Get-ChildItem $pwDir -Directory | ForEach-Object { "  $($_.Name)" } }
else { Write-Output "Playwright browsers dir not found ($pwDir)" }
if (Get-Command node -ErrorAction SilentlyContinue) { Write-Output "node: $(node --version)" } else { Write-Output "node: not on PATH" }

Section "Google Chrome"
$chrome = Get-AppPath 'chrome.exe'
if (-not $chrome) {
    foreach ($p in "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
                   "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
                   "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe") {
        if (Test-Path $p) { $chrome = $p; break }
    }
}
if ($chrome -and (Test-Path $chrome)) { Write-Output "FOUND $chrome  version $((Get-Item $chrome).VersionInfo.ProductVersion)" }
else { Write-Output "Chrome not found" }

Section "Power Automate Desktop"
$padFound = $false
foreach ($p in "${env:ProgramFiles(x86)}\Power Automate Desktop\PAD.Console.Host.exe",
               "$env:ProgramFiles\Power Automate Desktop\PAD.Console.Host.exe") {
    if (Test-Path $p) { $padFound = $true; Write-Output "FOUND (installer) $p  version $((Get-Item $p).VersionInfo.ProductVersion)" }
}
$appx = Get-AppxPackage -Name '*PowerAutomateDesktop*' -ErrorAction SilentlyContinue
foreach ($a in $appx) { $padFound = $true; Write-Output "FOUND (Store) $($a.Name) $($a.Version)" }
if (-not $padFound) { Write-Output "PAD not found" }
$svc = Get-Service -Name 'UIFlowService' -ErrorAction SilentlyContinue
if ($svc) { Write-Output "UIFlowService: $($svc.Status)" }
# Only list folder names (no file contents) to see where PAD keeps local data
foreach ($d in "$env:LOCALAPPDATA\Microsoft\Power Automate Desktop",
               "$env:LOCALAPPDATA\Microsoft\Power Automate Desktop\Console\Scripts") {
    if (Test-Path $d) { Write-Output "Local PAD dir exists: $d (items: $((Get-ChildItem $d -ErrorAction SilentlyContinue | Measure-Object).Count))" }
}

Section "Microsoft Excel"
$excel = Get-AppPath 'excel.exe'
if ($excel -and (Test-Path $excel)) { Write-Output "FOUND $excel  version $((Get-Item $excel).VersionInfo.ProductVersion)" }
else { Write-Output "Excel not found via App Paths" }
$ctr = 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration'
if (Test-Path $ctr) {
    $c = Get-ItemProperty $ctr
    Write-Output "Office C2R: $($c.VersionToReport)  products: $($c.ProductReleaseIds)  platform: $($c.Platform)"
}

Section "Target files (existence only, not opened)"
Show-File 'C:\eBay_benchmark.xlsx'
$desk = [Environment]::GetFolderPath('Desktop')
Write-Output "Desktop folder: $desk"
foreach ($n in 'Check02.xlsx','eBay_profit_test.xlsx') {
    Show-File (Join-Path $desk $n)
    $alt = Join-Path $env:USERPROFILE "Desktop\$n"
    if ($alt -ne (Join-Path $desk $n)) { Show-File $alt }
}

Write-Output ""
Write-Output "=== done (nothing was changed) ==="
