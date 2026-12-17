# Snowpack 3D

Verformbare Schneedecke für **BeamNG.drive 0.41**. Diese Erweiterung setzt **Snow Anywhere! 1.3.1 von duckstz** voraus. Sie enthält nur den eigenen Lua- und UI-Code. Die Originalmod, BeamNG-Dateien, Spielstände und Referenzbilder bleiben außerhalb des Repositorys.

## Losfahren

1. Beide Archive `Snow_Anywhere_by_duckstz.zip` und `Snowpack_3D.zip` gepackt und jeweils nur einmal im Mods-Ordner aktivieren. Nach einem Austausch BeamNG neu starten.
2. Im Freien Fahren über **Esc → Mods → Snow Weather** die Mod und **Snow** einschalten.
3. **On the ground → Deep** und **Roads → Snow** auswählen. Für erste Reifenspuren eignen sich 15 cm, für den MD-Series Ram Plow 35–50 cm.
4. Zum Test einer bereits geräumten Strecke direkt unter dem Höhenregler **Pre-ploughed roads** einschalten. Auf der Fahrbahn bleiben verdichtete Spuren und ein höherer Mittelstreifen. Am Rand liegen verformbare Wälle.

## Einstellungen

| In Snow Weather | Wirkung |
| --- | --- |
| Snow depth (3D) | Mittlere Ausgangshöhe von 0 bis 100 cm. 0 schaltet die 3D-Schicht ab. Bis zur ersten manuellen Wahl folgt sie der Grundmod. |
| Pre-ploughed roads | Erzeugt auf erkannten Straßen ein Räumprofil. Die Straßenbreite ergibt sich aus dem Navigationsnetz. Auf Karten ohne passendes Netz kann die Straße ungeräumt bleiben. |
| AI tracks (3D) | Fahrzeuge in der Nähe können Schnee verdrängen. Anfangs gilt der Wert von „AI vehicles“. Danach wird die 3D-Auswahl separat gespeichert. |
| Snow accumulation | Neuschnee erhöht die mittlere Schicht während der Fahrt bis 200 cm. Pausieren, Abschalten oder „Snowfall → None“ stoppt den Zuwachs. |
| At full snowfall | 1–60 cm pro Minute simulierter Zeit bei maximaler Intensität. Leichter Schneefall bremst den Zuwachs. |
| Snow on wheels / Car grime | Aktivieren Ablagerungen an Reifen und Felgen bzw. an geeigneten Karosserieteilen des Spielerfahrzeugs. |
| Tracks fade after | Bestimmt, wie lange Spuren und Verdichtung im Höhenfeld erhalten bleiben. |

Die Erweiterung speichert die eigenen Optionen in `settings/snowpack3D.json` im BeamNG-Benutzerordner. Die aktuelle Neuschneehöhe und die Spuren gelten für die laufende Fahrt. Ein Wechsel der Grundhöhe, des Straßenprofils oder der Karte beginnt mit einem frischen Feld. Das laufende Wachstum erhält die Spuren. Lokale Verwehungen und aufgeschobene Wälle können die mittlere Höhe übersteigen.

## Was simuliert wird

- Reifenkontakt, Radlast, Reifenbreite und Schlupf beeinflussen Rillen und Widerstand. Liegt ein Rad auf einer Feder und damit leichter auf als sonst, gräbt es nicht tiefer als der Schnee, in dem es steht: Der verdrängte Schnee wird als Wall an der Kante der Spur abgelegt, statt unter dem Reifen zu verschwinden; der Wall ist mindestens 12 cm hoch und beginnt direkt am Reifenrand. Auf trocken gemeldeten, aber sichtbar verschneiten Flächen korrigiert die Erweiterung nach Möglichkeit die Reifenhaftung. Bereits geänderte Reibwerte haben Vorrang.
- Bis zu 40 tiefe JBeam-Punkte bilden Schild, Schweller und Unterboden ab. Das bewegte Schild schiebt einen Teil des Schnees vor sich her und verteilt ihn nach außen. Der Rest verdichtet sich. Die Volumenbilanz ist eine Näherung, vor allem bei wechselnder Schneehöhe.
- Für dynamische Objekte schätzt die Erweiterung die Auflagefläche und begrenzt die Stützkräfte. Die Karte behält ihre feste Kollisionsfläche. Die Tragwirkung hängt von Masse, Geometrie, Geschwindigkeit und verfügbaren Knoten ab. Statische Kartenobjekte bewegen sich nicht.
- Tiefschnee und Spritzschnee können Front, Haube, untere Scheibenkante, Schweller und Räder bedecken. Die Ablagerungen folgen passenden JBeam-Gruppen und nehmen bei Fahrt und Schmelze ab. Eine durchgehende Oberfläche auf allen Fahrzeugmods lässt sich nicht garantieren.
- Die feine Oberfläche folgt dem Auto mit einem Vorhalt in Fahrtrichtung (bis 8 m, abhängig von der Geschwindigkeit), damit die Spur auch bei 120 km/h und niedriger Bildrate nicht hinterherhängt. Ein Kontakt löst den Neuaufbau im selben Bild aus, höchstens eine Fläche pro Bild zusätzlich. Die grobe Umgebung und der weite Ring bleiben auf das Auto zentriert.
- Die Oberfläche wird im Umkreis von etwa 190 m um das Auto und bei Bedarf an der freien Kamera aufgebaut. In der Ferne bleibt die winterliche Darstellung der Grundmod. Brücken, schmale Überhänge und Dachkanten werden über die Kartenkollision geschätzt. Auf Bäumen wird die vorhandene Schneeschicht von Blättern und Rinde angepasst. Einzelne Äste haben keine eigene Lastsimulation.

## Leistung und Fehlersuche

Bei vielen Fahrzeugen zuerst **AI tracks (3D)** ausschalten. Es werden höchstens sechs zusätzliche Fahrzeuge oder bewegliche Objekte im Nahbereich berücksichtigt. Fahrzeuge werden innerhalb von 46 m aufgenommen und ab 52 m wieder freigegeben. Radlose Objekte können auch bei deaktiviertem KI-Verkehr reagieren. Bei hoher Last erhält die Oberfläche am Spielerfahrzeug Vorrang.

Reichweite und Diagnose lassen sich in der Konsole **GE Lua** für die laufende Sitzung ändern.

```lua
snowpackLayer.setRange(100)
snowpackLayer.setRange(190)
snowpackLayer.setDrag(0)
snowpackLayer.setDrag(1)
dump(snowpackLayer.status())
```

Der erste Befehl reduziert die Reichweite, der zweite stellt die Voreinstellung wieder her. Die beiden nächsten Befehle schalten den zusätzlichen Rollwiderstand aus und wieder ein. Die Diagnose zeigt unter anderem Schneehöhe, aktive Flächen und Kontaktmeldungen. Zum Entfernen bei geschlossenem Spiel nur `Snowpack_3D.zip` aus dem Mods-Ordner nehmen.

## Bauen und prüfen

PowerShell 7 im Projektordner verwenden. Der Build benötigt keine Spielinstallation. Er verpackt nur `src/`, kontrolliert alle Einträge über SHA-256 und erzeugt `dist/Snowpack_3D.zip`.

```powershell
./tools/Build.ps1
./tools/Test.ps1 -Standalone
./tools/Test.ps1 -Game 'D:/SteamLibrary/steamapps/common/BeamNG.drive'
```

Die Tests verwenden LuaJIT und für den Menütest Node.js. Die Pfade können über `-LuaJit`, alternativ `-LuaLibrary` für eine lokale LuaJIT-DLL, und `-Node` gesetzt werden. Der vollständige Lauf liest die Vektorbibliothek und das serienmäßige MD-Series-Schild aus der lokalen Installation. Er startet das Spiel nicht. Die drei eigenständigen Lua-Tests funktionieren ohne die Spieldaten.

## Entwicklung

[Geplant](https://github.com/kaskader-idk/BeamNG-Snowpack-3D/issues?q=is%3Aissue%20label%3ATodo) · [In Arbeit oder noch zu prüfen](https://github.com/kaskader-idk/BeamNG-Snowpack-3D/issues?q=is%3Aissue%20label%3AOpen) · [Erledigt](https://github.com/kaskader-idk/BeamNG-Snowpack-3D/issues?q=is%3Aissue%20label%3ADone)

Der Tag `v1.3.0` enthält den gesicherten Ausgangsstand. Für neue Aufgaben ein Issue mit **Todo** anlegen. Beim Arbeitsbeginn **Open** setzen und die Prüfschritte ergänzen. Nach erfolgreicher Abnahme das Issue mit **Done** schließen.
