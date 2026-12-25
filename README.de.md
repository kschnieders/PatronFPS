<p align="center"><img src="assets/banner.svg" alt="PatronFPS - Deadlock FPS Boost" width="100%"></p>

# PatronFPS

FPS-Presets für **Deadlock** unter Windows, mit einem einzigen Befehl installiert.

*English version: [README.md](README.md)*

PatronFPS findet deine Deadlock-Installation, legt ein Backup an und spielt eines von zwei Presets ein. Mit demselben Befehl kannst du jederzeit das Preset wechseln oder alles rückgängig machen.

## Installation

1. Deadlock schließen.
2. `Win + X` drücken und **Terminal** (oder **Windows PowerShell**) wählen.
3. Diese Zeile einfügen und Enter drücken:

```powershell
irm https://raw.githubusercontent.com/kschnieders/PatronFPS/main/install.ps1 | iex
```

4. Mit den Pfeiltasten und Enter ein Preset wählen, das [Sichtfeld](#sichtfeld-fov) festlegen, danach Deadlock starten.

Der erste Start nach der Installation kann länger dauern als sonst. Falls sich das Spiel dabei einmal schließt, einfach erneut starten.

## Die zwei Presets

| Preset | Für wen | Worauf du verzichtest |
| --- | --- | --- |
| **Normal** | Die meisten PCs. Deutlich mehr FPS, das Spiel sieht weiterhin nach Deadlock aus. | Schatten, Nebel, Bloom, Umgebungsverdeckung, Gras und Kleinkram, Stoff- und Haarsimulation, die meisten Glow-Effekte. Texturen sind sichtbar weicher. |
| **Extreme** | Schwache PCs, die jedes Bild brauchen. | Alles aus Normal, zusätzlich: kein Post-Processing (das Bild wird dunkler und flacher), keine Decals, Low-Poly-Modelle schon auf kurze Distanz, kürzere Sichtweite, deutlich unschärfere Texturen, kein HDR-Framebuffer. |

Beide Presets enthalten den [Lichter-Fix](#der-lichter-fix).

Wie viel du gewinnst, hängt davon ab, was deinen PC bremst. Die Presets nehmen vor allem der Grafikkarte Arbeit ab. Ein PC mit schwacher oder ausgelasteter Grafikkarte gewinnt deshalb am meisten. Ein PC mit starker Grafikkarte bei niedriger Auflösung hängt am Prozessor und gewinnt wenig. PatronFPS wurde bisher nicht gebenchmarkt.

Für einen Vergleich mit dem Originalspiel vorher **Uninstall** ausführen. Steams *Dateien auf Fehler überprüfen* setzt nur die `gameinfo.gi` zurück; die `video.txt` behält die Preset-Werte.

### Was PatronFPS nicht anfasst

Das bleibt genau so, wie du es im Spiel eingestellt hast:

- Auflösung, Fenstermodus, Monitor, Bildwiederholrate
- V-Sync, FPS-Limit, NVIDIA Reflex
- Kantenglättung, Render-Skalierung, FSR / DLSS
- Helligkeit
- Sichtfeld (FOV) und Seitenverhältnis, außer du wählst im Installer eines aus
- Kamera, HUD, Eingabe, Netcode und Audio

## Sichtfeld (FOV)

Nach dem Preset fragt der Installer nach dem Sichtfeld: **Standard** (das des Spiels), **90**, **100** oder ein eigener Wert. Es lässt sich auch direkt angeben, zum Beispiel `-Fov 100`.

PatronFPS ändert das Sichtfeld über `r_aspectratio`: Das Bild wird für einen breiteren Bildschirm berechnet und auf deinen gestaucht. Du siehst links und rechts mehr, dafür wirkt alles schmaler, etwa 17 % bei 90 und etwa 29 % bei 100 auf einem 16:9-Bildschirm. Die Gradangaben sind Näherungen (80 = 1.75, 90 = 2.15, 100 = 2.49). Mit **Standard** wird es wieder entfernt.

## Setup speichern und laden

Wenn das Spiel so läuft, wie es dir gefällt, im Menü **Save setup** wählen und einen Namen vergeben. PatronFPS packt die aktuelle `gameinfo.gi`, jede `video.txt` und die Dateien aus `game\citadel\addons` in eine ZIP-Datei unter `%LOCALAPPDATA%\PatronFPS\saves` und zeigt dir den vollständigen Pfad an. Das Speichern ändert nichts am Spiel.

**Load setup** listet deine gespeicherten Setups auf und spielt das gewählte wieder ein. Vorher wird ein Backup der aktuellen `gameinfo.gi` und `video.txt` angelegt. Addon-Dateien, die nicht zum gespeicherten Setup gehören, bleiben liegen. Uninstall funktioniert danach weiterhin, weil die Rückgängig-Informationen mit im Setup gespeichert sind.

Ein Setup, das vor einem Deadlock-Update gespeichert wurde, enthält die alte `gameinfo.gi`. Der Installer warnt, wenn sich die Spielversion geändert hat; dann ist es sicherer, das Preset neu zu installieren und ein neues Setup zu speichern.

### Ein Setup teilen

Die ZIP-Datei funktioniert auch auf anderen PCs und mit anderen Steam-Accounts, du kannst sie also einfach verschicken. Sie enthält keine Dateipfade, Benutzernamen oder Account-Nummern.

Die andere Person startet den Installer, wählt **Load setup**, dann **From a file**, und zieht die ZIP ins Fenster (oder nutzt `-Load "C:\Pfad\setup.zip"`). Auf ihrem PC macht der Installer Folgendes:

- Er übernimmt die `gameinfo.gi` und die Qualitätseinstellungen aus der `video.txt`.
- Er behält ihre eigene Auflösung, Fenstermodus, Monitor, V-Sync, FPS-Limit, Helligkeit, Kantenglättung, Upscaling und die Grafikkarten-IDs.
- Er baut den Lichter-Fix aus ihren eigenen Spieldateien neu.
- Er kopiert die Addon-Dateien aus der ZIP und sichert vorher jede eigene Datei, die dabei ersetzt wird.

**Uninstall** bringt sie zurück zu ihren eigenen Dateien: ihre `gameinfo.gi` und ihre `video.txt`-Werte, ohne die Addon-Dateien, die das Setup mitgebracht hat.

Ein Setup ersetzt Spieldateien, und Addon-Dateien sind Mods. Lade nur Setups von Leuten, denen du vertraust.

## Deinstallation

Den Installationsbefehl erneut ausführen und **Uninstall** wählen. PatronFPS entfernt seine Zeilen aus der `gameinfo.gi`, setzt jeden geänderten Wert in der `video.txt` auf den Stand von vorher zurück und löscht den Lichter-Fix, falls einer gebaut wurde.

## Nach einem Deadlock-Update

Steam ersetzt die `gameinfo.gi` bei manchen Updates, dann sind die Tweaks weg. Den Installationsbefehl erneut ausführen und das Preset wählen. Dein früheres Backup und die Rückgängig-Informationen bleiben erhalten.

## Ohne Menü

Repository herunterladen oder klonen und das Skript mit Parametern starten:

```powershell
.\install.ps1 -Preset normal      # oder: extreme
.\install.ps1 -Uninstall
.\install.ps1 -Status             # zeigt nur an, ändert nichts
.\install.ps1 -Preset extreme -GamePath "D:\SteamLibrary\steamapps\common\Deadlock"
```

Falls Windows das Skript nicht ausführen will:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

Dieselben Parameter funktionieren auch ohne Download:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/kschnieders/PatronFPS/main/install.ps1))) -Preset extreme
```

| Parameter | Bedeutung |
| --- | --- |
| `-Preset normal\|extreme` | Dieses Preset installieren oder darauf wechseln. |
| `-Uninstall` | PatronFPS entfernen. |
| `-Uninstall -FromBackup` | Stattdessen die gesicherten Originaldateien zurückkopieren. Nur für den Notfall: Nach einem Spiel-Update kann die gesicherte `gameinfo.gi` veraltet sein. |
| `-Status` | Zeigt Spielordner, gefundene Dateien und das installierte Preset. |
| `-GamePath <Ordner>` | Deadlock-Ordner, falls er nicht automatisch gefunden wird. |
| `-SteamPath <Ordner>` | Steam-Ordner, falls er nicht in der Registry steht. |
| `-NoLightFix` | Den Lichter-Fix nicht bauen. Die Textur-Unschärfe bleibt dann aus. |
| `-Force` | Überspringt die Prüfung, ob Deadlock geschlossen ist. |
| `-Fov <Wert>` | Sichtfeld: `default`, `80` bis `100` (Grad, Näherung) oder ein `r_aspectratio`-Wert von `1.0` bis `4.0`. Ohne Angabe bleibt die letzte Wahl erhalten. |
| `-Save <Name>` | Speichert das aktuelle Setup als ZIP-Datei. Ändert nichts am Spiel. |
| `-Load <Name oder ZIP>` | Lädt ein gespeichertes Setup, per Name oder per Pfad der ZIP-Datei. |

## So funktioniert es

Deadlock liest zwei Dateien, die die Grafik steuern:

- `game\citadel\gameinfo.gi` enthält Engine-Einstellungen und Konsolenvariablen.
- `video.txt` enthält die Grafikeinstellungen aus dem Optionsmenü. Sie liegt in `Steam\userdata\<Account>\1422450\local\cfg\`, bei älteren Setups in `game\citadel\cfg\`. PatronFPS passt jede gefundene Kopie an.

Die meisten FPS-Configs verlangen, die `gameinfo.gi` durch ihre eigene Kopie zu ersetzen. Diese Kopie veraltet, sobald Valve die Datei ändert, und sie überschreibt, was ein Mod-Manager hineingeschrieben hat. PatronFPS **setzt stattdessen einzelne Schlüssel in der Datei, die du bereits hast**:

- Ein vorhandener Schlüssel wird auskommentiert, der neue Wert steht direkt darunter:

  ```
  // [PatronFPS:orig] CSMCascadeResolution 2048
  "CSMCascadeResolution"		"0"	// [PatronFPS]
  ```

- Ein noch nicht vorhandener Schlüssel wird am Ende seines Abschnitts ergänzt, markiert mit `// [PatronFPS]`.

Weil jede Zeile markiert ist, stellt die Deinstallation die Datei exakt wieder her, und andere Änderungen an der Datei (Spiel-Updates, Suchpfade des Deadlock Mod Managers) bleiben unberührt.

Vor jeder Änderung werden beide Dateien nach `%LOCALAPPDATA%\PatronFPS\backups\<Datum-Uhrzeit>\` kopiert.

### Der Lichter-Fix

Beide Presets machen Texturen unschärfer (`r_texture_stream_mip_bias` 4 bei Normal, 6 bei Extreme). Dadurch können die Lichter an Sinner's Sacrifice verschwinden, weil auch die kleine Textur unscharf wird, die sie steuert. Das wurde schon bei 4 gemeldet, deshalb wird der Fix für jedes Preset gebaut, das Texturen unschärfer macht.

Der Installer baut den Fix **auf deinem PC, aus deinen eigenen Spieldateien**. Es wird nichts heruntergeladen, und das Repository enthält keine Spiel-Assets:

1. Er liest die Lichter-Textur aus dem `pak01`-Archiv des Spiels und prüft sie gegen die Prüfsumme des Archivs.
2. Er ändert zwei Dinge an dieser Datei: Das „no LOD"-Flag wird gesetzt, und nur die größte Mip-Stufe bleibt erhalten. Die Engine verwendet für diese eine Textur dann immer das Bild in voller Größe.
3. Er schreibt das Ergebnis als kleines VPK (rund 0,5 MB) in die erste freie `game\citadel\addons\pakNN_dir.vpk`, zusammen mit einer Textnotiz, die erklärt, was es ist.
4. Er trägt den Suchpfad `citadel/addons` in die `gameinfo.gi` ein, sofern das nicht schon ein Mod-Manager getan hat.

Weil der Fix bei jeder Installation aus den aktuellen Spieldateien neu gebaut wird, passt er zu deiner Spielversion. Lässt sich die Textur nicht finden oder lesen, wird kein Fix gebaut und der Installer lässt die Textur-Unschärfe stattdessen aus (0), die keinen braucht. Bei der Deinstallation wird das VPK wieder gelöscht; andere Mods in `addons` werden nie angefasst.

## Presets anpassen

Die Presets sind einfache Textdateien:

```
presets/
  common/   gameinfo.cfg, video.cfg   Werte, die beide Presets teilen
  normal/   gameinfo.cfg, video.cfg   Werte nur für Normal
  extreme/  gameinfo.cfg, video.cfg   Werte nur für Extreme
```

Ein Preset besteht aus `common` plus seinem eigenen Ordner; die eigenen Werte gewinnen. Wert ändern, dann aus deiner Kopie des Repositorys `.\install.ps1 -Preset <Name>` ausführen.

So prüfst du, ob der Installer nach einer Änderung noch funktioniert:

```powershell
powershell -ExecutionPolicy Bypass -File tests\run-tests.ps1
```

Die Tests arbeiten mit einem nachgebauten Steam-Ordner im Temp-Verzeichnis und fassen das echte Spiel nie an.

## Problemlösung

**„Deadlock was not found“**: In Steam Rechtsklick auf Deadlock, *Verwalten > Lokale Dateien durchsuchen*, den Ordnerpfad kopieren und einfügen, wenn der Installer danach fragt.

**„No video.txt found“**: Deadlock einmal starten, wieder schließen und den Installer erneut ausführen.

**Das Spiel sieht falsch aus oder stürzt wiederholt ab**: Installer starten und Uninstall wählen. Hilft das nicht, die Datei von Steam reparieren lassen: *Deadlock > Eigenschaften > Installierte Dateien > Dateien auf Fehler überprüfen*.

**Die Tweaks sind weg**: Ein Spiel-Update hat die `gameinfo.gi` ersetzt, oder du hast in den Spieloptionen das Grafik-Preset geändert. Installer erneut ausführen.

**Der Installer meldet „Installed: partly“**: Steam hat die `gameinfo.gi` zurückgesetzt (Spiel-Update oder Dateiprüfung), die `video.txt` enthält aber noch die Preset-Werte. Ein Preset wählen, um es erneut anzuwenden, oder Uninstall, um auch die `video.txt` zurückzusetzen.

**Extreme ist zu dunkel**: Extreme schaltet das Post-Processing ab, dadurch wird das Bild dunkler. Helligkeit in den Deadlock-Grafikoptionen erhöhen oder Normal verwenden.

**Ich habe die `gameinfo.gi` vorher durch eine andere FPS-Config ersetzt**: Zuerst die originale `gameinfo.gi` über *Dateien auf Fehler überprüfen* wiederherstellen, dann den Installer starten.

## Credits

Installer, Patch-Verfahren und Preset-Aufbau stammen von PatronFPS. Die anfänglichen Tweak-Werte sind aus [OptiLock](https://github.com/dacooderr/OptiLock) 6.1b von dacooderr und Mitwirkenden (GPL-3.0) übernommen und wurden im Dezember 2026 reduziert und neu geordnet.

## Lizenz und Haftungsausschluss

GPL-3.0. Siehe [LICENSE](LICENSE).

PatronFPS steht in keiner Verbindung zu Valve. Das Bearbeiten der `gameinfo.gi` ist der übliche Weg, Deadlock-Mods zu installieren, wird von Valve aber nicht offiziell unterstützt. Nutzung auf eigene Gefahr.
