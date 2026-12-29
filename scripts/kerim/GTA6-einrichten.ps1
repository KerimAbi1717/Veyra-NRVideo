<#
.SYNOPSIS
  Richtet die eigene App "GTA 6 Capture Card" ein oder aktualisiert sie.

.DESCRIPTION
  Programm, Oberfläche und Shader kommen aus dem ZIP des GitHub-Laufs.
  NVIDIA-, Intel- und AMD-Laufzeitdateien kommen aus der eigenen Vollkopie (-Quelle).
  Die Vollkopie und die Testkopie werden nur gelesen. Administratorrechte sind nicht nötig.

  Die neue Version entsteht neben der App ("<Ziel>.neu") und wird erst getauscht, wenn sie
  vollständig ist. Bis dahin bleibt die alte Version als "<Ziel>.alt" erhalten.
  Eigene Daten der App (runtime_local, logs, GameSub) bleiben bei einem Update erhalten.

.PARAMETER ZipName
  Genauer Name der Datei von GitHub. Gesucht wird in Downloads, auch als "Name (1).zip".
  Die neueste Datei mit passender Prüfsumme wird genommen.

.PARAMETER Pruefsumme
  SHA-256 der heruntergeladenen Datei. Ohne passende Prüfsumme wird nichts verändert.

.PARAMETER MeineEinstellungen
  Übernimmt Einstellungen, Presets und LUTs aus der Testkopie. Bei einem Update bleiben die
  bisherigen Einstellungen der App als runtime_local\user-data-2.0.0.vorher liegen.

.EXAMPLE
  .\GTA6-einrichten.cmd -MeineEinstellungen
#>
[CmdletBinding()]
param(
    [string]$ZipName = '',
    [string]$Pruefsumme = '',
    [string]$CiZip = '',
    [string]$Downloads = '',
    [string]$Desktop = (Join-Path $HOME 'Desktop'),
    [string]$Quelle = (Join-Path $Desktop 'Veyra Kerim Version'),
    [string]$Testkopie = (Join-Path $Desktop 'Veyra Kerim Test'),
    [string]$Original = (Join-Path $Desktop 'Veyra-2.2.5-NVIDIA-win64-portable'),
    [string]$Ziel = (Join-Path $Desktop 'GTA 6 Capture Card'),
    [switch]$MeineEinstellungen
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$AppName = 'GTA 6 Capture Card'
$StarterName = "$AppName.exe"
$MarkerName = 'GTA6-CAPTURE-CARD.txt'
$MarkerKopf = 'GTA6_CAPTURE_CARD_V1'
$DatenName = 'user-data-2.0.0'
$Trenner = [IO.Path]::DirectorySeparatorChar
$OhneGross = [StringComparison]::OrdinalIgnoreCase
$IstWindows = ($Trenner -eq '\')
$Latin1 = [Text.Encoding]::GetEncoding(28591)
$Utf8 = New-Object Text.UTF8Encoding($false)

function Get-Vollpfad([string]$Pfad) {
    if ($Pfad -match '^\\\\[?.]\\') { throw "Gerätepfade sind nicht erlaubt: $Pfad" }
    $voll = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Pfad)
    $voll = [IO.Path]::GetFullPath($voll)
    if ($voll.Length -gt 3) { $voll = $voll.TrimEnd('\', '/') }
    if ($IstWindows -and $voll -match '~\d') { throw "Bitte den langen Pfad angeben, keinen Kurznamen: $voll" }
    return $voll
}

function Test-Darin([string]$Pfad, [string]$Ordner) {
    # Wahr, wenn Pfad gleich Ordner ist oder darin liegt.
    return $Pfad.Equals($Ordner, $OhneGross) -or $Pfad.StartsWith($Ordner.TrimEnd($Trenner) + $Trenner, $OhneGross)
}

function Test-Verweis([IO.FileSystemInfo]$Eintrag) {
    # Junctions und symbolische Links. Cloud-Platzhalter (OneDrive) zählen nicht dazu.
    if (($Eintrag.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) { return $false }
    $art = (Get-Item -LiteralPath $Eintrag.FullName -Force).LinkType
    return [bool]($art -eq 'Junction' -or $art -eq 'SymbolicLink')
}

function Get-Baum([string]$Wurzel) {
    # Alle Dateien und Ordner, ohne Verweisen zu folgen.
    $offen = New-Object 'Collections.Generic.Stack[string]'
    $offen.Push($Wurzel)
    while ($offen.Count) {
        foreach ($e in (New-Object IO.DirectoryInfo($offen.Pop())).GetFileSystemInfos()) {
            $verweis = Test-Verweis $e
            $ordner = $e -is [IO.DirectoryInfo]
            [pscustomobject]@{ Info = $e; Rel = $e.FullName.Substring($Wurzel.Length + 1).Replace('\', '/')
                               Ordner = $ordner; Verweis = $verweis }
            if ($ordner -and -not $verweis) { $offen.Push($e.FullName) }
        }
    }
}

function Get-Sha([string]$Datei) {
    $strom = [IO.File]::Open($Datei, 'Open', 'Read', 'ReadWrite')
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($strom)).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose(); $strom.Dispose() }
}

function Get-DateiVersion([string]$Datei) {
    if (-not [IO.File]::Exists($Datei)) { return $null }
    $v = [Diagnostics.FileVersionInfo]::GetVersionInfo($Datei)
    $version = New-Object Version($v.FileMajorPart, $v.FileMinorPart, $v.FileBuildPart, $v.FilePrivatePart)
    if ($version -eq [Version]'0.0.0.0') { return $null }
    return $version
}

function Get-Importe([string]$Datei) {
    # Liest die Namen der fest eingebundenen DLLs aus der PE-Importtabelle.
    $b = [IO.File]::ReadAllBytes($Datei)
    if ($b.Length -lt 256 -or $b[0] -ne 0x4D -or $b[1] -ne 0x5A) { return }
    $pe = [BitConverter]::ToInt32($b, 0x3C)
    if ($pe -lt 0 -or $pe + 264 -gt $b.Length -or [BitConverter]::ToUInt32($b, $pe) -ne 0x4550) { return }
    $anzahl = [BitConverter]::ToUInt16($b, $pe + 6)
    $optional = $pe + 24
    if ([BitConverter]::ToUInt16($b, $optional) -ne 0x20B) { return }   # nur 64 Bit
    $tabelle = $optional + [BitConverter]::ToUInt16($b, $pe + 20)
    $rva = [BitConverter]::ToUInt32($b, $optional + 120)
    if ($rva -eq 0) { return }
    $abschnitte = @(for ($i = 0; $i -lt $anzahl; $i++) {
        $s = $tabelle + 40 * $i
        [pscustomobject]@{ Va = [BitConverter]::ToUInt32($b, $s + 12); Raw = [BitConverter]::ToUInt32($b, $s + 20)
                           Ende = [BitConverter]::ToUInt32($b, $s + 12) + [BitConverter]::ToUInt32($b, $s + 16) }
    })
    $versatz = {
        param($r)
        foreach ($a in $abschnitte) { if ($r -ge $a.Va -and $r -lt $a.Ende) { return [int]($r - $a.Va + $a.Raw) } }
        return -1
    }
    $pos = & $versatz $rva
    while ($pos -ge 0 -and $pos + 20 -le $b.Length) {
        $name = [BitConverter]::ToUInt32($b, $pos + 12)
        if ($name -eq 0) { break }
        $start = & $versatz $name
        if ($start -lt 0) { break }
        $ende = [Array]::IndexOf($b, [byte]0, $start)
        if ($ende -lt 0) { break }
        [Text.Encoding]::ASCII.GetString($b, $start, $ende - $start)
        $pos += 20
    }
}

function Assert-NichtGestartet([string]$Ordner) {
    foreach ($p in Get-Process) {
        $pfad = $null
        try { $pfad = $p.Path } catch { $pfad = $null }
        if ($pfad -and (Test-Darin $pfad $Ordner)) {
            throw "Aus '$Ordner' läuft noch ein Programm: $($p.ProcessName) (PID $($p.Id)). Bitte zuerst schließen."
        }
    }
    # Der Starter hält diese Datei exklusiv offen, solange die App läuft.
    $sperre = Join-Path $Ordner '.veyra-running.lock'
    if ([IO.File]::Exists($sperre)) {
        try { ([IO.File]::Open($sperre, 'Open', 'Read', 'None')).Dispose() }
        catch { throw "Die App in '$Ordner' läuft noch oder ihre Sperrdatei ist nicht lesbar. Bitte zuerst schließen." }
    }
}

function Assert-Erlaubt([string]$Ordner) {
    # Letzte Sicherung vor jedem Anlegen, Verschieben oder Löschen.
    if (@($Ziel, $NeuOrdner, $AltOrdner) -notcontains $Ordner) { throw "Interner Fehler: '$Ordner' gehört nicht zur App." }
    foreach ($t in $tabu) {
        if ((Test-Darin $t $Ordner) -or (Test-Darin $Ordner $t)) { throw "'$Ordner' überschneidet sich mit dem geschützten Ordner '$t'. Es wird nichts geändert." }
    }
}

function Test-Marker([string]$Ordner) {
    # Wahr, wenn der Ordner von diesem Skript für genau dieses Ziel angelegt wurde.
    if (Test-Verweis (New-Object IO.DirectoryInfo($Ordner))) { return $false }
    $marker = Join-Path $Ordner $MarkerName
    if (-not [IO.File]::Exists($marker)) { return $false }
    $zeilen = @([IO.File]::ReadAllLines($marker, $Utf8))
    return $zeilen.Count -ge 2 -and $zeilen[0] -ceq $MarkerKopf -and $zeilen[1].Equals("Ziel=$Ziel", $OhneGross)
}

function Remove-EigenenOrdner([string]$Ordner) {
    Assert-Erlaubt $Ordner
    if (-not (Test-Marker $Ordner)) { throw "'$Ordner' hat keine passende Markierungsdatei. Der Ordner wird nicht gelöscht." }
    foreach ($e in @(Get-Baum $Ordner)) {
        if (-not $e.Verweis -and ($e.Info.Attributes -band [IO.FileAttributes]::ReadOnly)) {
            $e.Info.Attributes = $e.Info.Attributes -band (-bnot [IO.FileAttributes]::ReadOnly)
        }
        # Nur den Verweis selbst entfernen, nie den Inhalt dahinter.
        if ($e.Verweis) { if ($e.Ordner) { [IO.Directory]::Delete($e.Info.FullName, $false) } else { [IO.File]::Delete($e.Info.FullName) } }
    }
    # Die Markierung geht zuletzt, damit ein abgebrochenes Löschen wiederholbar ist.
    foreach ($e in (New-Object IO.DirectoryInfo($Ordner)).GetFileSystemInfos()) {
        if ($e -is [IO.DirectoryInfo]) { [IO.Directory]::Delete($e.FullName, $true) }
        elseif ($e.Name -ne $MarkerName) { $e.Delete() }
    }
    [IO.File]::Delete((Join-Path $Ordner $MarkerName))
    [IO.Directory]::Delete($Ordner, $false)
}

function Move-EigenenOrdner([string]$Von, [string]$Nach) {
    Assert-Erlaubt $Von
    Assert-Erlaubt $Nach
    # Virenscanner und Explorer halten Ordner manchmal kurz fest.
    for ($i = 1; ; $i++) {
        try { [IO.Directory]::Move($Von, $Nach); return }
        catch { if ($i -ge 6) { throw }; Start-Sleep -Milliseconds 700 }
    }
}

function Copy-Datei([string]$Von, [string]$Nach) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Nach))
    [IO.File]::Copy($Von, $Nach, $false)
    if ([IO.File]::GetAttributes($Nach) -band [IO.FileAttributes]::ReadOnly) { [IO.File]::SetAttributes($Nach, [IO.FileAttributes]::Normal) }
}

function Get-Downloads {
    if ($IstWindows) {
        # Der Ordner kann verschoben sein. Diese Kennung steht für "Downloads".
        $wert = $null
        try { $wert = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders').'{374DE290-123F-4565-9164-39C4925E467B}' }
        catch { $wert = $null }
        if ($wert) { return [Environment]::ExpandEnvironmentVariables($wert) }
    }
    return (Join-Path $HOME 'Downloads')
}

function Find-CiZip {
    # Liefert die neueste Datei mit dem genauen Namen und der richtigen Prüfsumme.
    if ($CiZip) { $treffer = @(New-Object IO.FileInfo((Get-Vollpfad $CiZip))) }
    else {
        if ($ZipName -notmatch '^[A-Za-z0-9._-]+\.zip$' -or $ZipName -match '^__') { throw 'Der Name der GitHub-Datei ist in GTA6-einrichten.cmd noch nicht eingetragen.' }
        if (-not $Downloads) { $Downloads = Get-Downloads }
        $Downloads = Get-Vollpfad $Downloads
        if (-not [IO.Directory]::Exists($Downloads)) { throw "Der Ordner Downloads fehlt: $Downloads" }
        $muster = '^' + [regex]::Escape($ZipName.Substring(0, $ZipName.Length - 4)) + '( ?\(\d+\))?\.zip$'
        $treffer = @((New-Object IO.DirectoryInfo($Downloads)).GetFiles('*.zip') | Where-Object { $_.Name -match $muster } | Sort-Object LastWriteTimeUtc -Descending)
        if (-not $treffer.Count) { throw "Die Datei von GitHub liegt noch nicht in Downloads: $(Join-Path $Downloads $ZipName)" }
    }
    foreach ($t in $treffer) {
        if (-not $t.Exists) { throw "ZIP nicht gefunden: $($t.FullName)" }
        if ((Get-Sha $t.FullName) -eq $Pruefsumme.ToLowerInvariant()) { return $t.FullName }
        Write-Host "Prüfsumme stimmt nicht: $($t.Name)" -ForegroundColor Yellow
    }
    throw 'Die heruntergeladene Datei ist unvollständig oder verändert. Bitte neu herunterladen.'
}

function Open-CiZip([string]$Datei, [string]$TempOrdner) {
    # GitHub verpackt das eigentliche ZIP samt SHA256SUMS.txt noch einmal.
    $zip = [IO.Compression.ZipFile]::OpenRead($Datei)
    try {
        $innen = @($zip.Entries | Where-Object { $_.FullName -notmatch '[\\/]' -and $_.Name -like '*.zip' })
        if ($innen.Count -eq 0) { $offen = $zip; $zip = $null; return $offen }
        if ($innen.Count -ne 1) { throw 'Das Artefakt enthält mehrere ZIP-Dateien. Bitte das richtige einzeln angeben.' }
        $inneresZip = Join-Path $TempOrdner 'ci.zip'
        [IO.Compression.ZipFileExtensions]::ExtractToFile($innen[0], $inneresZip, $true)
        $summen = $zip.Entries | Where-Object { $_.FullName -eq 'SHA256SUMS.txt' } | Select-Object -First 1
        if ($summen) {
            $leser = New-Object IO.StreamReader($summen.Open(), $Utf8)
            try { $text = $leser.ReadToEnd() } finally { $leser.Dispose() }
            if ($text -notmatch ('(?im)^\s*([0-9a-f]{64})\s+\*?' + [regex]::Escape($innen[0].Name) + '\s*$')) {
                throw 'SHA256SUMS.txt nennt das innere ZIP nicht.'
            }
            if ($Matches[1].ToLowerInvariant() -ne (Get-Sha $inneresZip)) { throw 'Die Prüfsumme des inneren ZIP stimmt nicht. Bitte neu herunterladen.' }
            Write-Host 'Prüfsumme des CI-ZIP stimmt.'
        }
        return [IO.Compression.ZipFile]::OpenRead($inneresZip)
    } finally { if ($zip) { $zip.Dispose() } }
}

function Get-CiEintraege($Zip) {
    $exe = @($Zip.Entries | Where-Object { $_.FullName.Replace('\', '/') -match '^([^/]+/)?veyra_qml_ui\.exe$' })
    if ($exe.Count -ne 1) { throw 'Das ZIP ist kein CI-Paket dieser App (veyra_qml_ui.exe nicht eindeutig gefunden).' }
    $wurzel = $exe[0].FullName.Replace('\', '/')
    $wurzel = $wurzel.Substring(0, $wurzel.Length - 'veyra_qml_ui.exe'.Length)
    $gesehen = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($e in $Zip.Entries) {
        $name = $e.FullName.Replace('\', '/')
        if ($name.EndsWith('/')) { continue }
        if (-not $name.StartsWith($wurzel, [StringComparison]::Ordinal)) { throw "Unerwartete Datei im ZIP: $name" }
        $rel = $name.Substring($wurzel.Length)
        if ($rel -match '[:*?"<>|\x00-\x1f]' -or $rel -match '(^|/)(\.{0,2}|[^/]*[ .])(/|$)' -or -not $gesehen.Add($rel)) {
            throw "Unsicherer oder doppelter Pfad im ZIP: $name"
        }
        [pscustomobject]@{ Rel = $rel; Eintrag = $e }
    }
}

function Get-Auslassung([string]$Rel) {
    # Grund, warum eine Datei der Vollkopie nicht übernommen wird. Leer = übernehmen.
    if ($Rel -match '^(rollback|rollback\.old|versions|app\.failed|\.veyra-update)/') { return 'Alte Programmversionen' }
    if ($Rel -match '^logs/' -or $Rel -match '(^|/)[^/]+\.(log|dmp)$') { return 'Alte Protokolle' }
    if ($Rel -match '^(app/)?(runtime|runtime_local)/(.+/)?rife[^/]*(/|$)') {
        # Ohne eigene DirectML-Dateien würde die Zwischenbild-Berechnung auf die von RIFE zurückgreifen.
        # Die Vollkopie muss runtime\vfg-dml enthalten (oben geprüft), darum kann RIFE ganz entfallen.
        return 'RIFE'
    }
    if ($Rel -match '^app/(runtime|licenses|services)/(remoteplay|psn|moonlight|xbox|webview2)[^/]*(/|$)') { return 'PS5-, Xbox- und Moonlight-Teile' }
    if ($Rel -match '^runtime_local/' -or $Rel -match '^app/runtime_local/(user-data|cache|logs|luts|components)') { return 'Einstellungen und Zwischenspeicher der Vollkopie' }
    if ($Rel -match '(^|/)(\.veyra-[^/]*|download\.lock)$') { return 'Laufzeitspuren' }
    if ($Rel -match '^app/(runtime|runtime_local|agility|licenses|GameSub|virtualcam)/.' -or $Rel -match '^GameSub/.') { return '' }
    if ($Rel -match '^app/(qt\.conf|GPU-PACKAGE\.txt|vfg-runtime-manifest\.json|release-runtime-manifest\.json)$') { return '' }
    return 'Programmdateien, die aus dem neuen Bau kommen'
}

function Update-Pfade([string]$Wurzel, [string]$Alt, [string]$NeuerPfad) {
    # Absolute Pfade in übernommenen Einstellungen auf die neue App umstellen, sonst
    # könnte sie in einen fremden Ordner schreiben. Latin-1 lässt alle Bytes unverändert.
    $paare = foreach ($form in @({ param($p) $p }, { param($p) $p.Replace('\', '\\') }, { param($p) $p.Replace('\', '/') },
                                 { param($p) $p.Replace('\', '/').Replace(' ', '%20') })) {
        [pscustomobject]@{ Alt = $Latin1.GetString($Utf8.GetBytes((& $form $Alt))); Neu = $Latin1.GetString($Utf8.GetBytes((& $form $NeuerPfad))) }
    }
    $paare = @($paare | Sort-Object Alt -Unique)
    $dateien = 0
    foreach ($e in @(Get-Baum $Wurzel)) {
        if ($e.Ordner -or $e.Verweis -or $e.Rel -notmatch '^runtime_local/user-data[^/]*/.+\.(json|ini|txt|v1)$' -or
            $e.Info.Length -gt 8MB) { continue }
        $text = $Latin1.GetString([IO.File]::ReadAllBytes($e.Info.FullName))
        if ($text.IndexOf([char]0) -ge 0) { continue }
        $fertig = $text
        foreach ($p in $paare) {
            $fertig = [regex]::Replace($fertig, [regex]::Escape($p.Alt) + '(?=[\\/"'';,|\r\n]|$)', $p.Neu.Replace('$', '$$'), 'IgnoreCase')
        }
        if ($fertig -cne $text) { [IO.File]::WriteAllBytes($e.Info.FullName, $Latin1.GetBytes($fertig)); $dateien++ }
    }
    return $dateien
}

function Set-Verknuepfung([string]$Lnk, [string]$Programm, [string]$Symbol) {
    # Liefert einen Hinweis, wenn die Verknüpfung nicht angelegt wurde.
    $shell = New-Object -ComObject WScript.Shell
    try {
        if ([IO.Directory]::Exists($Lnk)) { return "Unter '$Lnk' liegt ein Ordner. Es wurde keine Verknüpfung angelegt." }
        if ([IO.File]::Exists($Lnk)) {
            $altZiel = [string]$shell.CreateShortcut($Lnk).TargetPath
            if (-not $altZiel -or -not (Test-Darin $altZiel $Ziel)) { return "Die Verknüpfung '$Lnk' zeigt auf etwas anderes und bleibt unverändert." }
        }
        $v = $shell.CreateShortcut($Lnk)
        $v.TargetPath = $Programm
        $v.WorkingDirectory = $Ziel
        $v.IconLocation = "$Symbol,0"
        $v.Description = $AppName
        $v.Save()
        return ''
    } finally { if ($IstWindows) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) } }
}

$temp = $null
$zipArchiv = $null
$neuAngelegt = $false
$update = $false
$getauscht = $false
$warnungen = @()
try {
    # --- Prüfen, noch ohne etwas zu schreiben ---------------------------------
    $Desktop = Get-Vollpfad $Desktop
    $Quelle = Get-Vollpfad $Quelle
    $Testkopie = Get-Vollpfad $Testkopie
    $Original = Get-Vollpfad $Original
    $Ziel = Get-Vollpfad $Ziel
    $NeuOrdner = "$Ziel.neu"
    $AltOrdner = "$Ziel.alt"
    $tabu = @($Quelle, $Testkopie, $Original)
    foreach ($o in $Ziel, $NeuOrdner, $AltOrdner) { Assert-Erlaubt $o }

    if ($PSScriptRoot) {
        foreach ($o in $Ziel, $NeuOrdner, $AltOrdner) {
            if (Test-Darin $PSScriptRoot $o) { throw 'Dieses Skript liegt im Ordner der App. Bitte zuerst woanders ablegen, zum Beispiel in Downloads.' }
        }
    }
    $eltern = [IO.Path]::GetDirectoryName($Ziel)
    if (-not $eltern -or -not [IO.Directory]::Exists($eltern)) { throw "Der übergeordnete Ordner fehlt: $eltern" }
    $lauf = New-Object IO.DirectoryInfo($eltern)
    while ($lauf) {
        if ($lauf.Parent -and (Test-Verweis $lauf)) { throw "Der Zielpfad führt über einen Verweis: $($lauf.FullName)" }
        if ([IO.File]::Exists((Join-Path $lauf.FullName 'portable-package.txt')) -or [IO.File]::Exists((Join-Path $lauf.FullName 'veyra_qml_ui.exe'))) {
            throw "Das Ziel liegt in einer Veyra-Installation: $($lauf.FullName)"
        }
        $lauf = $lauf.Parent
    }
    foreach ($o in $Ziel, $NeuOrdner, $AltOrdner) {
        if ([IO.File]::Exists($o)) { throw "Unter diesem Pfad liegt eine Datei: $o" }
        if ([IO.Directory]::Exists($o) -and -not (Test-Marker $o)) {
            # Ein leerer .neu-Ordner entsteht, wenn ein Lauf ganz am Anfang abbricht.
            if ($o -eq $NeuOrdner -and -not (Test-Verweis (New-Object IO.DirectoryInfo($o))) -and
                -not (New-Object IO.DirectoryInfo($o)).GetFileSystemInfos().Count) { [IO.Directory]::Delete($o, $false); continue }
            throw "Den Ordner '$o' gibt es schon, er stammt aber nicht von diesem Skript. Er bleibt unverändert. Bitte umbenennen oder verschieben."
        }
    }

    if ($Pruefsumme -notmatch '^[0-9a-fA-F]{64}$') { throw 'Die Prüfsumme der GitHub-Datei ist in GTA6-einrichten.cmd noch nicht eingetragen.' }
    foreach ($noetig in 'Veyra.exe', 'portable-package.txt', 'current-version.txt', 'app/veyra_qml_ui.exe',
                        'app/runtime/vfg-dml/DirectML.dll', 'app/runtime/vfg-dml/onnxruntime.dll',
                        'app/runtime/nvidia-vfg/nvVFXVideoFrameGeneration.dll', 'app/runtime/nvidia-vfg/nvngx_vsr.dll',
                        'app/runtime/experimental/nvngx_dlss.dll', 'app/runtime/experimental/nr-ampere/nvngx_dlssnr.dll') {
        if (-not [IO.File]::Exists((Join-Path $Quelle $noetig))) { throw "Die Quelle ist keine vollständige Vollkopie, es fehlt: $noetig" }
    }
    $datenTest = Join-Path $Testkopie "runtime_local/$DatenName"
    if ($MeineEinstellungen) {
        if (-not [IO.Directory]::Exists($datenTest)) { throw "In der Testkopie gibt es keine Einstellungen: $datenTest" }
        Assert-NichtGestartet $Testkopie
    }

    # Einen abgebrochenen Tausch zuerst zu Ende bringen.
    if ([IO.Directory]::Exists($AltOrdner) -and -not [IO.Directory]::Exists($Ziel)) {
        Write-Host 'Der letzte Lauf wurde beim Tauschen unterbrochen. Die vorige Version wird wiederhergestellt.'
        Move-EigenenOrdner $AltOrdner $Ziel
    }
    $update = [IO.Directory]::Exists($Ziel)
    if ($update) { Assert-NichtGestartet $Ziel }

    $CiZip = Find-CiZip
    Write-Host "Prüfsumme stimmt: $CiZip"
    foreach ($o in $Ziel, $NeuOrdner, $AltOrdner) { if (Test-Darin $CiZip $o) { throw 'Das ZIP liegt im Ordner der App. Bitte zuerst woanders ablegen.' } }

    $temp = Join-Path ([IO.Path]::GetTempPath()) ('gta6-einrichten-' + [Guid]::NewGuid().ToString('N'))
    foreach ($t in $tabu) { if (Test-Darin $temp $t) { $temp = $null; throw "Der Temp-Ordner liegt in '$t'." } }
    [void][IO.Directory]::CreateDirectory($temp)
    $zipArchiv = Open-CiZip $CiZip $temp
    $ci = @(Get-CiEintraege $zipArchiv)
    $ciNamen = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($c in $ci) { [void]$ciNamen.Add($c.Rel) }
    foreach ($noetig in 'qml/Veyra/Main.qml', 'qml/Veyra/qmldir', 'Qt6Core.dll', 'Qt6Quick.dll', 'platforms/qwindows.dll', 'avcodec-63.dll') {
        if (-not $ciNamen.Contains($noetig)) { throw "Das ZIP ist unvollständig, es fehlt: $noetig" }
    }
    if (-not ($ci | Where-Object { $_.Rel -like 'shaders/*.dxil' })) { throw 'Das ZIP enthält keine Shader.' }

    # --- Auswählen, was aus der Vollkopie kommt ---------------------------------
    Write-Host "Lese Vollkopie: $Quelle"
    $ausQuelle = @()
    $weg = @{}
    $quelleMenge = [long]0
    foreach ($e in @(Get-Baum $Quelle)) {
        if ($e.Verweis) { $warnungen += "Verweis in der Vollkopie wird nicht kopiert: $($e.Rel)"; continue }
        if ($e.Ordner) { continue }
        $quelleMenge += $e.Info.Length
        $grund = Get-Auslassung $e.Rel
        # Die VC-Laufzeit ist abwärtskompatibel: die neuere gewinnt weiter unten.
        if ($e.Rel -match '^app/(msvcp140|vcruntime140|concrt140|vccorlib140)[^/]*\.dll$') { $grund = '' }
        elseif (-not $grund -and $update -and $e.Rel -match '^(app/)?GameSub/' -and
                ([IO.Directory]::Exists((Join-Path $Ziel 'GameSub')) -or [IO.Directory]::Exists((Join-Path $Ziel 'app/GameSub')))) { continue }
        if ($grund) {
            if (-not $weg.ContainsKey($grund)) { $weg[$grund] = [long]0 }
            $weg[$grund] += $e.Info.Length
        } else { $ausQuelle += $e }
    }
    # --- Eigene Dateien der App, die ein Update behält ---------------------------
    $eigene = @()
    if ($update) {
        $programm = '^(app|rollback|rollback\.old|versions|app\.failed|\.veyra-update)(/|$)|^(portable-package\.txt|current-version\.txt|' +
            '\.veyra-running\.lock|launcher-last-error\.txt|' + [regex]::Escape($StarterName) + '(\.old|\.staged)?|' + [regex]::Escape($MarkerName) + ')$'
        foreach ($e in @(Get-Baum $Ziel)) {
            if ($e.Rel -match $programm -and $e.Rel -notmatch '^app/GameSub(/|$)') { continue }
            if ($e.Rel -match '(^|/)(\.veyra-instance\.v1|\.veyra-exit-request\.v1)$') { continue }
            if ($e.Verweis) { throw "In der App liegt ein Verweis, der ein Update nicht übersteht: $($e.Rel). Bitte zuerst woanders ablegen." }
            $eigene += $e
        }
    }
    $menge = [long]0
    foreach ($d in $ausQuelle) { $menge += $d.Info.Length }
    foreach ($d in $eigene) { if (-not $d.Ordner) { $menge += $d.Info.Length } }
    foreach ($c in $ci) { $menge += $c.Eintrag.Length }
    if ($IstWindows -and $Ziel -match '^[A-Za-z]:') {
        $frei = (New-Object IO.DriveInfo($Ziel.Substring(0, 1))).AvailableFreeSpace
        if ($frei -lt $menge + 500MB) { throw ('Zu wenig Platz: {0:N1} GB nötig, {1:N1} GB frei.' -f (($menge + 500MB) / 1GB), ($frei / 1GB)) }
    }

    # --- Neue Version daneben bauen ----------------------------------------------
    foreach ($o in $NeuOrdner, $AltOrdner) {
        if ([IO.Directory]::Exists($o)) { Write-Host "Räume Rest eines früheren Laufs weg: $o"; Remove-EigenenOrdner $o }
    }
    [void][IO.Directory]::CreateDirectory($NeuOrdner)
    $neuAngelegt = $true
    [IO.File]::WriteAllText((Join-Path $NeuOrdner $MarkerName),
        "$MarkerKopf`r`nZiel=$Ziel`r`nZIP=$([IO.Path]::GetFileName($CiZip))`r`nSHA256=$($Pruefsumme.ToLowerInvariant())`r`nErstellt=$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')`r`n" +
        "An dieser Datei erkennt GTA6-einrichten.ps1 den eigenen Ordner. Bitte nicht löschen.`r`n", $Utf8)
    $app = Join-Path $NeuOrdner 'app'

    Write-Host ('Entpacke {0} Dateien aus dem neuen Bau ...' -f $ci.Count)
    $starterCi = @($ci | Where-Object { $_.Rel -match '^launcher/[^/]+\.exe$' })
    if ($starterCi.Count -gt 1) { throw 'Das ZIP enthält mehrere Starter.' }
    $kameraDa = [IO.File]::Exists((Join-Path $Quelle 'app/virtualcam/veyra-virtualcam64.dll'))
    foreach ($c in $ci) {
        if ($c.Rel -match '^launcher/') { continue }
        # Laufzeitdateien kommen nur aus der Vollkopie, auch die virtuelle Kamera: Eine dort
        # installierte Kamera gilt sonst als veraltet.
        if ($c.Rel -match '^(runtime|runtime_local|GameSub|agility)/' -or $c.Rel -match '(^|/)(nvngx|nvcuda|cudart|nvofapi|nvapi)[^/]*\.dll$') { continue }
        if ($kameraDa -and $c.Rel -match '^virtualcam/') { continue }
        $nach = Join-Path $app $c.Rel
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($nach))
        [IO.Compression.ZipFileExtensions]::ExtractToFile($c.Eintrag, $nach, $false)
    }

    Write-Host ('Kopiere {0} Laufzeitdateien aus der Vollkopie ...' -f $ausQuelle.Count)
    $nr = 0
    foreach ($d in $ausQuelle) {
        if ((++$nr % 25) -eq 0) { Write-Progress -Activity 'Kopiere Laufzeitdateien' -PercentComplete (100 * $nr / $ausQuelle.Count) }
        $nach = Join-Path $NeuOrdner $d.Rel
        if ([IO.File]::Exists($nach)) {
            # Der neue Bau hat Vorrang. Ausnahme ist eine neuere VC-Laufzeit.
            if ($d.Rel -notmatch '^app/[^/]+140[^/]*\.dll$') { continue }
            $altV = Get-DateiVersion $d.Info.FullName; $neuV = Get-DateiVersion $nach
            if (-not $altV -or -not $neuV -or $altV -le $neuV) { continue }
            [IO.File]::Delete($nach)
        }
        Copy-Datei $d.Info.FullName $nach
    }
    Write-Progress -Activity 'Kopiere Laufzeitdateien' -Completed

    # Der Starter erkennt den Ordner an diesen zwei Dateien. Sein eigener Dateiname ist ihm egal.
    [IO.File]::Copy((Join-Path $Quelle 'portable-package.txt'), (Join-Path $NeuOrdner 'portable-package.txt'), $false)
    # Hier steht die Veyra-Basisversion, nicht die eigene Nummer der App.
    $stand = (@([IO.File]::ReadAllText((Join-Path $Quelle 'current-version.txt')) -split "`n")[0].Trim() -split '-')[0]
    if ($stand -notmatch '^\d{1,5}\.\d{1,5}\.\d{1,5}$') { throw "Unlesbare Versionsnummer: $stand" }
    # Ohne Vorgängerversion kann der Starter bei einem Absturz nicht still zurückwechseln.
    [IO.File]::WriteAllText((Join-Path $NeuOrdner 'current-version.txt'), "$stand`n`n", $Utf8)
    $starterNeu = Join-Path $NeuOrdner $StarterName
    if ($starterCi.Count) { [IO.Compression.ZipFileExtensions]::ExtractToFile($starterCi[0].Eintrag, $starterNeu, $false) }
    else { Copy-Datei (Join-Path $Quelle 'Veyra.exe') $starterNeu }

    $programmMenge = [long]0
    foreach ($e in @(Get-Baum $NeuOrdner)) { if (-not $e.Ordner) { $programmMenge += $e.Info.Length } }

    # --- Einstellungen -------------------------------------------------------------
    [void][IO.Directory]::CreateDirectory((Join-Path $NeuOrdner 'runtime_local'))
    foreach ($e in $eigene) {
        $nach = Join-Path $NeuOrdner $e.Rel
        if ($e.Ordner) { [void][IO.Directory]::CreateDirectory($nach) } else { Copy-Datei $e.Info.FullName $nach }
    }
    if ($MeineEinstellungen) {
        $datenNeu = Join-Path $NeuOrdner "runtime_local/$DatenName"
        if ([IO.Directory]::Exists($datenNeu)) {
            if ([IO.Directory]::Exists("$datenNeu.vorher")) { [IO.Directory]::Delete("$datenNeu.vorher", $true) }
            [IO.Directory]::Move($datenNeu, "$datenNeu.vorher")
        }
        $anzahl = 0
        foreach ($teil in $DatenName, 'luts') {
            $von = Join-Path $Testkopie "runtime_local/$teil"
            if (-not [IO.Directory]::Exists($von)) { continue }
            foreach ($e in @(Get-Baum $von)) {
                if ($e.Ordner -or $e.Verweis -or $e.Rel -match '(^|/)(\.veyra-[^/]*|download\.lock)$|^(driver-profiles|logs|cache)/|\.(log|dmp)$' -or
                    $e.Rel -match '^[^/]*(remote-?play|psn|xbox|moonlight)') { continue }
                $nach = Join-Path $NeuOrdner "runtime_local/$teil/$($e.Rel)"
                if ([IO.File]::Exists($nach)) { continue }
                Copy-Datei $e.Info.FullName $nach
                $anzahl++
            }
        }
        foreach ($alt in $Testkopie, $Quelle) { [void](Update-Pfade $NeuOrdner $alt $Ziel) }
        Write-Host "Einstellungen aus der Testkopie übernommen: $anzahl Dateien"
    }

    # --- Prüfen, bevor getauscht wird ------------------------------------------------
    foreach ($c in @($ci | Where-Object { $_.Rel -match '^(veyra_qml_ui\.exe|Qt6Core\.dll|qml/Veyra/Main\.qml)$' })) {
        $probe = Join-Path $temp 'probe.tmp'
        [IO.Compression.ZipFileExtensions]::ExtractToFile($c.Eintrag, $probe, $true)
        $da = Join-Path $app $c.Rel
        if (-not [IO.File]::Exists($da) -or (Get-Sha $probe) -ne (Get-Sha $da)) { throw "$($c.Rel) fehlt oder wurde verändert (Virenscanner?)." }
    }
    foreach ($d in $ausQuelle) {
        $da = New-Object IO.FileInfo((Join-Path $NeuOrdner $d.Rel))
        if (-not $da.Exists -or ($d.Rel -match '^app/runtime/' -and $da.Length -ne $d.Info.Length)) { throw "$($d.Rel) fehlt oder ist unvollständig (Virenscanner?)." }
    }
    if (-not [IO.File]::Exists($starterNeu)) { throw "$StarterName fehlt (Virenscanner?)." }
    # Alles, was das Programm selbst zum Start braucht, muss da sein.
    $offen = New-Object 'Collections.Generic.Queue[string]'
    $gesehen = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $offen.Enqueue('veyra_qml_ui.exe')
    while ($offen.Count) {
        $datei = $offen.Dequeue()
        foreach ($dll in @(Get-Importe (Join-Path $app $datei))) {
            if ($dll -match '^(api|ext)-ms-' -or -not $gesehen.Add($dll)) { continue }
            if ([IO.File]::Exists((Join-Path $app $dll))) { $offen.Enqueue($dll) }
            elseif (-not $IstWindows -or -not [IO.File]::Exists((Join-Path ([Environment]::SystemDirectory) $dll))) { throw "$datei braucht $dll, die Datei fehlt." }
        }
    }

    # --- Tauschen ----------------------------------------------------------------------
    if ($update) {
        Assert-NichtGestartet $Ziel
        Move-EigenenOrdner $Ziel $AltOrdner
        try { Move-EigenenOrdner $NeuOrdner $Ziel }
        catch {
            Move-EigenenOrdner $AltOrdner $Ziel
            throw
        }
    } else { Move-EigenenOrdner $NeuOrdner $Ziel }
    $getauscht = $true
    if ($update) {
        try { Remove-EigenenOrdner $AltOrdner }
        catch { $warnungen += "Die vorige Version ließ sich nicht ganz löschen: $AltOrdner. Der nächste Lauf räumt sie weg." }
    }

    $starter = Join-Path $Ziel $StarterName
    $symbol = $starter
    if (-not $starterCi.Count) { $symbol = Join-Path $Ziel 'app/veyra_qml_ui.exe' }   # Der alte Starter trägt noch das alte Symbol.
    if ($IstWindows) { $symbol = $symbol.Replace('/', '\') }
    try {
        $hinweis = Set-Verknuepfung (Join-Path $Desktop "$AppName.lnk") $starter $symbol
        if ($hinweis) { $warnungen += $hinweis }
    } catch { $warnungen += "Die Verknüpfung auf dem Desktop ließ sich nicht anlegen: $($_.Exception.Message)" }

    # --- Bericht -----------------------------------------------------------------------
    Write-Host ''
    Write-Host '=== Ergebnis ===' -ForegroundColor Cyan
    Write-Host ('Vollkopie: {0:N0} MB, neue App ohne eigene Daten: {1:N0} MB, gespart: {2:N0} MB' -f ($quelleMenge / 1MB), ($programmMenge / 1MB), (($quelleMenge - $programmMenge) / 1MB))
    Write-Host 'Nicht aus der Vollkopie übernommen:'
    foreach ($k in @($weg.Keys | Sort-Object)) { Write-Host ('  {0}: {1:N1} MB' -f $k, ($weg[$k] / 1MB)) }
    if ($starterCi.Count) { Write-Host 'Starter: aus dem neuen Bau' } else { Write-Host 'Starter: aus der Vollkopie. Ein zweiter Start meldet dann nur, dass die App schon läuft.' }
    if ($MeineEinstellungen) { Write-Host 'Einstellungen: aus der Testkopie' }
    elseif ($update) { Write-Host 'Einstellungen: die bisherigen der App' }
    else { Write-Host 'Einstellungen: frisch' }
    Write-Host ''
    foreach ($w in $warnungen) { Write-Warning $w }
    if ($update) { $was = 'aktualisiert' } else { $was = 'eingerichtet' }
    if ($warnungen.Count) { Write-Host "$AppName ist $was, mit $($warnungen.Count) Hinweis(en): $Ziel" -ForegroundColor Yellow; $ergebnis = 2 }
    else { Write-Host "$AppName ist fertig ${was}: $Ziel" -ForegroundColor Green; $ergebnis = 0 }
} catch {
    Write-Host "FEHLER: $($_.Exception.Message)" -ForegroundColor Red
    Write-Verbose $_.ScriptStackTrace
    if ($neuAngelegt -and -not $getauscht) {
        try { if ([IO.Directory]::Exists($NeuOrdner)) { Remove-EigenenOrdner $NeuOrdner } }
        catch { Write-Host "Ein unfertiger Ordner blieb liegen: $NeuOrdner. Der nächste Lauf räumt ihn weg." }
    }
    if ($getauscht) { Write-Host "Die neue Version liegt trotzdem vollständig in: $Ziel" }
    elseif ($neuAngelegt -and $update -and -not [IO.Directory]::Exists($Ziel)) { Write-Host "Die vorige Version liegt vollständig in: $AltOrdner. Der nächste Lauf stellt sie wieder her." }
    else { Write-Host 'Es wurde nichts eingerichtet. Eine vorhandene App ist unverändert.' }
    $ergebnis = 1
} finally {
    if ($zipArchiv) { $zipArchiv.Dispose() }
    if ($temp -and [IO.Directory]::Exists($temp)) { [IO.Directory]::Delete($temp, $true) }
}
exit $ergebnis
