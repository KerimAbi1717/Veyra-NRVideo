# Modus „Schnell“ (fest eingebaut)

Werte: `include/veyra/engine/CaptureRecipe.h` (einzige Stelle). Anwendung: `src/ui/bridge/CaptureRecipe.cpp`.
Vorlage ist der gemessene Lauf vom 2026-12-29 (GTA 6 mit 30 FPS, UGREEN 25854, RTX 5070, 240 Hz,
SDR): rund 37,3 ms P95 von Capture-Callback bis Present, gleichmäßig 60 ausgegebene Bilder.
Das ist nicht die Verzögerung bis zum Bildschirm.

| Bereich | Wert | Herkunft |
| --- | --- | --- |
| Quelle | 1920x1080, 60 Hz, MJPEG, Farbe automatisch | Log |
| Doppelte Bilder | 60→30 mit Erkennung (`contentRate` 5) | Log |
| SR | RTX Video SR Stufe 2, Ziel 1440p, kein Zurückrechnen, Stärke 100 | Log, Stärke aus Preferences |
| NR | an, 1 Ebene hinter SR, SF-Laufzeit, schnelles Modell (Preset 2), intern 1080p | Log |
| NR-Regler | Standard (Intensität/Ton/Struktur 1, Korrektur aus) | gespeicherte Sitzung |
| NR-Stabilisierung | 0,8 / Toleranz 0,02, Wiederverwendung automatisch | Log |
| Optischer Fluss | NVIDIA, Qualität, Raster 4 | Log |
| FG | NVIDIA VFG 2X, Medium, DirectML-Engine, Fluss 864p | Log |
| FG-Zusätze | Flimmerschutz, Randreparatur, fgSmooth, Autoregelung, adaptiv, Pacing-Reparatur: aus | Preferences/Profil |
| HUD | statische HUD-Sperre an, `hudProtect` aus, dynamisch aus | Log |
| Rauschfilter, Farbe, Kantenglättung, Beauty | aus | Profil, keine Log-Zeile einer solchen Stufe |
| Ausgabe | Low Queue, Reflex an (ohne Boost), Latenzprofil „extrem niedrig“ | Log, Preferences |
| Synchronisation | Automatisch + VRR-Schalter (wirkt hier als VSync, 1 Bild Warteschlange) | Log |
| Bildratengrenze | eigene, 90 FPS (nie erreicht) | Preferences, Log `cap=0` |
| MJPEG-Dekoder | MMCSS „Pro Audio“ an, 4 Threads | Log |
| MJPEG-Bildnummern (`VEYRA_LATENCY_MJPEG_PHASE`) | aus | im Lauf keine „MJPEG pictures“-Zeile |
| GPU-Priorität | Echtzeit (Standard der App, nicht vom Modus gesetzt) | Log |

MMCSS kam im gemessenen Lauf aus einer Umgebungsvariablen des Startskripts. Es ist jetzt Standard;
`VEYRA_LATENCY_DECODE_MMCSS=0` schaltet es ab.

## Abgleich mit der gespeicherten Sitzung

Die Effektkette des Laufs (Sitzungsformat 31) wurde mit dem Lader des Projekts gelesen und Feld für Feld
mit `captureRecipe()` verglichen. SR, NR samt feinen Reglern (alle Standard), Stabilisierung, Fluss und FG
sind gleich. Es bleiben zwei Schalter, sie erklären auch die 6 Schritte im Log gegenüber 4 im Rezept:

- Schutzbereich an, aber ohne Bereich: der Shader rechnet mit Gewicht 0, das Bild ist identisch.
- RTX Video HDR an: auf einem SDR-Bildschirm wird weder ein Durchgang noch Speicher angelegt. Mit
  eingeschaltetem Windows-HDR liefe ein zusätzlicher, nicht gemessener Durchgang.

Beide bleiben im Rezept aus. Die Audioquelle ist nicht Teil des Modus; beim ersten Start wird der zur
Karte passende Eingang gewählt.

## Wann es gilt

- Neues Datenverzeichnis, oder eines ohne den Eintrag `captureRecipe`: einmal beim Programmstart.
- Bei jedem neuen Start der Capture-Karte. Nicht bei einer laufenden Sitzung (anderes Format) und
  nicht beim automatischen Neuverbinden nach einem GPU-Fehler, das die Bildgenerierung abschaltet.
- „Schnell · weniger Körnung“ ist dasselbe plus `captureDeblock` mit Stärke 0,7.

Einstellungen liegen in `chain-session.v1` (Effektkette) und `qml-preferences.v1.json` (Rest);
das Rezept schreibt beide. Erster Start: genau eine Karte (Webcams zählen nicht) und 1080p mit 60 FPS werden gewählt,
unkomprimiert vor MJPEG; sonst öffnet sich die Auswahl.
