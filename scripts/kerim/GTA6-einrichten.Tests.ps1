# Prüft GTA6-einrichten.ps1 an einem künstlichen Ordnerbaum. Läuft mit PowerShell 7, auch unter Linux:
#   pwsh -NoProfile -File scripts/kerim/GTA6-einrichten.Tests.ps1
# Verknüpfungen (WScript.Shell) werden nachgebildet, echte Ordner des Nutzers nie angefasst.
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$skript = Join-Path $PSScriptRoot 'GTA6-einrichten.ps1'
$basis = Join-Path ([IO.Path]::GetTempPath()) ('gta6-test-' + [Guid]::NewGuid().ToString('N'))
$script:fehler = 0

# Nachbildung von WScript.Shell: Die "Verknüpfung" ist eine Textdatei mit Ziel und Symbol.
function global:New-Object {
    param([Parameter(Position = 0)][string]$TypeName, [Parameter(Position = 1)][object[]]$ArgumentList, [string]$ComObject)
    if (-not $ComObject) {
        if ($null -eq $ArgumentList) { return , (Microsoft.PowerShell.Utility\New-Object -TypeName $TypeName) }
        return , (Microsoft.PowerShell.Utility\New-Object -TypeName $TypeName -ArgumentList $ArgumentList)
    }
    $shell = [pscustomobject]@{}
    $shell | Add-Member ScriptMethod CreateShortcut {
        param($Pfad)
        $v = [pscustomobject]@{ Pfad = $Pfad; TargetPath = ''; WorkingDirectory = ''; IconLocation = ''; Description = '' }
        if ([IO.File]::Exists($Pfad)) { $z = [IO.File]::ReadAllLines($Pfad); $v.TargetPath = $z[0]; $v.IconLocation = $z[1] }
        $v | Add-Member ScriptMethod Save { [IO.File]::WriteAllText($this.Pfad, "$($this.TargetPath)`n$($this.IconLocation)`n") }
        return $v
    }
    return $shell
}

function Set-Datei([string]$Pfad, [string]$Inhalt) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Pfad)); [IO.File]::WriteAllText($Pfad, $Inhalt)
}
function Get-Abdruck([string]$Ordner) {
    (Get-ChildItem -LiteralPath $Ordner -Recurse -Force -File | Sort-Object FullName | ForEach-Object {
        $_.FullName.Substring($Ordner.Length) + ' ' + (Get-FileHash -LiteralPath $_.FullName).Hash + ' ' + $_.LastWriteTimeUtc.Ticks }) -join "`n"
}
function Test-Wahr([string]$Name, [bool]$Ok) {
    if ($Ok) { Write-Host "  ok      $Name" } else { Write-Host "  FEHLER  $Name" -ForegroundColor Red; $script:fehler++ }
}
function New-Bau([string]$Datei, [string]$Kennung, [string]$Ohne = '') {
    # Äußeres Artefakt mit innerem ZIP und SHA256SUMS.txt wie bei GitHub.
    $b = Join-Path $basis ('bau-' + [Guid]::NewGuid().ToString('N')); $w = "$b/innen/gta6-capture-card-test"
    foreach ($f in 'veyra_qml_ui.exe', 'Qt6Core.dll', 'Qt6Quick.dll', 'platforms/qwindows.dll', 'avcodec-63.dll', 'qml/Veyra/Main.qml',
                   'qml/Veyra/qmldir', 'shaders/Neu.dxil', 'virtualcam/veyra-virtualcam64.dll', 'licenses/LICENSE.txt',
                   'runtime/boese.dll', 'launcher/GTA 6 Capture Card.exe') {
        if ($f -ne $Ohne) { Set-Datei "$w/$f" "ci-$Kennung-$f" }
    }
    [void][IO.Directory]::CreateDirectory("$b/aussen")
    [IO.Compression.ZipFile]::CreateFromDirectory("$b/innen", "$b/aussen/innen.zip")
    Set-Datei "$b/aussen/SHA256SUMS.txt" ((Get-FileHash "$b/aussen/innen.zip").Hash.ToLowerInvariant() + "  innen.zip`n")
    if ([IO.File]::Exists($Datei)) { [IO.File]::Delete($Datei) }
    [IO.Compression.ZipFile]::CreateFromDirectory("$b/aussen", $Datei)
    return (Get-FileHash $Datei).Hash
}
function Invoke-Skript([hashtable]$Mehr) {
    $p = @{ Desktop = $desk; Downloads = $down; ZipName = 'gta6-capture-card-abc123.zip' }
    foreach ($k in $Mehr.Keys) { $p[$k] = $Mehr[$k] }
    $script:ausgabe = (& $skript @p *>&1 | Out-String)
    return $LASTEXITCODE
}

try {
    $desk = "$basis/Desktop"; $down = "$basis/Downloads"
    $voll = "$desk/Veyra Kerim Version"; $test = "$desk/Veyra Kerim Test"; $orig = "$desk/Veyra-2.2.5-NVIDIA-win64-portable"
    $app = "$desk/GTA 6 Capture Card"; $lnk = "$desk/GTA 6 Capture Card.lnk"; $zip = "$down/gta6-capture-card-abc123.zip"
    [void][IO.Directory]::CreateDirectory($down)
    foreach ($f in 'Veyra.exe', 'app/veyra_qml_ui.exe', 'app/package-manifest.json', 'app/qt.conf', 'app/Qt6Alt.dll', 'app/qml/Veyra/Alt.qml', 'app/shaders/Alt.dxil',
                   'app/runtime/vfg-dml/DirectML.dll', 'app/runtime/vfg-dml/onnxruntime.dll', 'app/runtime/nvidia-vfg/nvVFXVideoFrameGeneration.dll',
                   'app/runtime/nvidia-vfg/nvngx_vsr.dll', 'app/runtime/experimental/nvngx_dlss.dll', 'app/runtime/experimental/nr-ampere/nvngx_dlssnr.dll',
                   'app/runtime/rife/rife_v4.26.onnx', 'app/runtime_local/intel/experimental/libxell.dll', 'app/virtualcam/veyra-virtualcam64.dll',
                   'app/licenses/remoteplay/x.txt', 'app/licenses/nvidia-vfg/x.txt', 'rollback/veyra_qml_ui.exe', 'logs/alt.log',
                   'runtime_local/components/rife/rife-v4.26/rife_v4.26.onnx', 'runtime_local/user-data-2.0.0/presets.v1.cfg', '.veyra-running.lock') { Set-Datei "$voll/$f" "voll-$f" }
    Set-Datei "$voll/portable-package.txt" "VEYRA_PORTABLE_V1`nNVIDIA`n"
    Set-Datei "$voll/current-version.txt" "2.2.7`n2.2.6`n"
    Set-Datei "$test/runtime_local/user-data-2.0.0/qml-preferences.v1.json" "{`"pfad`":`"$test/runtime_local/luts/a.cube`"}"
    Set-Datei "$test/runtime_local/user-data-2.0.0/presets.v1.cfg" 'test-presets'
    Set-Datei "$test/runtime_local/luts/a.cube" 'lut'
    Set-Datei "$orig/Veyra.exe" 'original'
    $vorher = (Get-Abdruck $voll) + (Get-Abdruck $test) + (Get-Abdruck $orig)
    $sha = New-Bau $zip 'eins'

    Write-Host '1. Sperren vor jeder Änderung'
    Test-Wahr 'Platzhalter nicht ausgefüllt: Abbruch' ((Invoke-Skript @{ ZipName = '__ZIP_NAME__'; Pruefsumme = '__ZIP_SHA256__' }) -eq 1)
    Test-Wahr 'falsche Prüfsumme: Abbruch' ((Invoke-Skript @{ Pruefsumme = ('0' * 64) }) -eq 1 -and $ausgabe -match 'unvollständig oder verändert' -and -not (Test-Path $app))
    foreach ($g in $voll, $test, $orig, "$voll/app/neu") {
        Test-Wahr "geschütztes Ziel $([IO.Path]::GetFileName($g)): Abbruch" ((Invoke-Skript @{ Pruefsumme = $sha; Ziel = $g }) -eq 1 -and $ausgabe -match 'geschützt')
    }
    Set-Datei "$app/fremd.txt" 'fremd'
    Test-Wahr 'fremder Ordner: Abbruch, Inhalt unverändert' ((Invoke-Skript @{ Pruefsumme = $sha }) -eq 1 -and $ausgabe -match 'stammt aber nicht' -and @(Get-ChildItem $app -Recurse).Count -eq 1)
    [IO.Directory]::Delete($app, $true)

    Write-Host '2. Neu einrichten'
    Set-Datei "$down/gta6-capture-card-abc123 (1).zip" 'kaputt'          # neuer, aber beschädigt
    Set-Datei "$down/gta6-capture-card-anders.zip" 'anders'
    Test-Wahr 'läuft durch' ((Invoke-Skript @{ Pruefsumme = $sha }) -eq 0)
    if ($fehler) { Write-Host $ausgabe }
    Test-Wahr 'Programm, Oberfläche, Shader und Starter aus dem Bau' ((Get-Content -Raw "$app/app/veyra_qml_ui.exe") -match '^ci-eins' -and (Test-Path "$app/app/shaders/Neu.dxil") -and (Get-Content -Raw "$app/GTA 6 Capture Card.exe") -match '^ci-eins')
    Test-Wahr 'nichts Altes aus der Vollkopie' (-not (@('qml/Veyra/Alt.qml', 'shaders/Alt.dxil', 'Qt6Alt.dll', 'package-manifest.json', 'runtime/rife', 'runtime/boese.dll', 'licenses/remoteplay', 'launcher') | Where-Object { Test-Path "$app/app/$_" }))
    Test-Wahr 'Laufzeiten aus der Vollkopie' ((Get-Content -Raw "$app/app/runtime/vfg-dml/DirectML.dll") -match '^voll-' -and (Test-Path "$app/app/runtime_local/intel/experimental/libxell.dll") -and (Get-Content -Raw "$app/app/virtualcam/veyra-virtualcam64.dll") -match '^voll-')
    Test-Wahr 'frische Daten, kein Rollback' (-not @(Get-ChildItem "$app/runtime_local" -Force).Count -and -not (Test-Path "$app/rollback") -and -not (Test-Path "$app/logs"))
    Test-Wahr 'Versionsdatei ohne Vorgänger' ([IO.File]::ReadAllText("$app/current-version.txt") -ceq "2.2.7`n`n" -and [IO.File]::ReadAllText("$app/portable-package.txt") -ceq "VEYRA_PORTABLE_V1`nNVIDIA`n")
    Test-Wahr 'Verknüpfung zeigt auf die App' ((Get-Content $lnk)[0] -eq "$app/GTA 6 Capture Card.exe")

    Write-Host '3. Aktualisieren'
    Set-Datei "$app/runtime_local/user-data-2.0.0/presets.v1.cfg" 'meine-presets'
    Set-Datei "$app/logs/veyra-qml.log" 'protokoll'
    Set-Datei "$app/app/alter-rest.dll" 'rest'
    $appVorher = Get-Abdruck $app
    $shaKaputt = New-Bau "$down/gta6-capture-card-def456.zip" 'kaputt' 'Qt6Quick.dll'
    Test-Wahr 'unvollständiger Bau: App unverändert' ((Invoke-Skript @{ Pruefsumme = $shaKaputt; ZipName = 'gta6-capture-card-def456.zip' }) -eq 1 -and (Get-Abdruck $app) -ceq $appVorher)
    $sha2 = New-Bau "$down/gta6-capture-card-def456.zip" 'zwei'
    $zwei = @{ Pruefsumme = $sha2; ZipName = 'gta6-capture-card-def456.zip' }
    Set-Datei "$app/.veyra-running.lock" ''
    $sperre = [IO.File]::Open("$app/.veyra-running.lock", 'Open', 'ReadWrite', 'None')
    try { Test-Wahr 'App läuft (Sperrdatei): Abbruch' ((Invoke-Skript $zwei) -eq 1 -and $ausgabe -match 'läuft noch') } finally { $sperre.Dispose() }
    if (-not $IsWindows) {
        Copy-Item /bin/sleep "$app/app/laeuft"
        $proz = Start-Process "$app/app/laeuft" 60 -PassThru
        try { Test-Wahr 'App läuft (Prozess): Abbruch' ((Invoke-Skript $zwei) -eq 1 -and $ausgabe -match 'läuft noch ein Programm') } finally { $proz.Kill(); $proz.WaitForExit() }
    }
    Test-Wahr 'läuft durch' ((Invoke-Skript $zwei) -eq 0)
    Test-Wahr 'neues Programm, alte Reste weg' ((Get-Content -Raw "$app/app/veyra_qml_ui.exe") -match '^ci-zwei' -and -not (Test-Path "$app/app/alter-rest.dll"))
    Test-Wahr 'eigene Daten und Protokolle behalten' ((Get-Content -Raw "$app/runtime_local/user-data-2.0.0/presets.v1.cfg") -eq 'meine-presets' -and (Test-Path "$app/logs/veyra-qml.log"))
    Test-Wahr 'keine Reste neben der App' (-not (Test-Path "$app.neu") -and -not (Test-Path "$app.alt"))

    Write-Host '4. Eigene Einstellungen und unterbrochener Tausch'
    [IO.Directory]::Move($app, "$app.alt")
    [void][IO.Directory]::CreateDirectory("$app.neu")
    Test-Wahr 'läuft nach Abbruch durch' ((Invoke-Skript ($zwei + @{ MeineEinstellungen = $true })) -eq 0)
    $daten = "$app/runtime_local/user-data-2.0.0"
    Test-Wahr 'Einstellungen aus der Testkopie, bisherige aufgehoben' ((Get-Content -Raw "$daten/presets.v1.cfg") -eq 'test-presets' -and (Get-Content -Raw "$daten.vorher/presets.v1.cfg") -eq 'meine-presets' -and (Test-Path "$app/runtime_local/luts/a.cube"))
    Test-Wahr 'Pfade zeigen auf die neue App' ((Get-Content -Raw "$daten/qml-preferences.v1.json") -match [regex]::Escape("$app/runtime_local/luts") -and (Get-Content -Raw "$daten/qml-preferences.v1.json") -notmatch 'Kerim Test')

    Write-Host '5. Fremde Verknüpfung, alter Starter'
    Set-Datei $lnk "/woanders/x.exe`nsymbol`n"
    $sha3 = New-Bau "$down/gta6-capture-card-789.zip" 'drei' 'launcher/GTA 6 Capture Card.exe'
    Test-Wahr 'Hinweis statt Überschreiben' ((Invoke-Skript @{ Pruefsumme = $sha3; ZipName = 'gta6-capture-card-789.zip' }) -eq 2 -and (Get-Content $lnk)[0] -eq '/woanders/x.exe')
    Test-Wahr 'Starter aus der Vollkopie' ((Get-Content -Raw "$app/GTA 6 Capture Card.exe") -eq 'voll-Veyra.exe')

    Write-Host '6. Geschützte Ordner'
    Test-Wahr 'Vollkopie, Testkopie und Original unverändert (SHA-256 und Zeit)' (((Get-Abdruck $voll) + (Get-Abdruck $test) + (Get-Abdruck $orig)) -ceq $vorher)
    Test-Wahr 'kein Temp-Rest' (-not @(Get-ChildItem ([IO.Path]::GetTempPath()) -Filter 'gta6-einrichten-*').Count)
} finally {
    Remove-Item function:global:New-Object -ErrorAction SilentlyContinue
    if ([IO.Directory]::Exists($basis)) { [IO.Directory]::Delete($basis, $true) }
}
if ($fehler) { Write-Host "$fehler Prüfung(en) fehlgeschlagen" -ForegroundColor Red; exit 1 }
Write-Host 'Alle Prüfungen bestanden.' -ForegroundColor Green
