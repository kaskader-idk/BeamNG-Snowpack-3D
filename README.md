# Snowpack 3D 1.5.0

Verformbare Schneedecke für **BeamNG.drive 0.41**. Diese Erweiterung setzt **Snow Anywhere! 1.3.1 von duckstz** voraus. Sie enthält nur den eigenen Lua- und UI-Code. Die Originalmod, BeamNG-Dateien, Spielstände und Referenzbilder bleiben außerhalb des Repositorys.

## Losfahren

1. Die Grundmod `Snow_Anywhere_by_duckstz.zip` und die Erweiterung `Snowpack_3D.zip` im Mods-Ordner aktivieren. Heißt die Erweiterung bereits `betterSnow.zip`, diese Datei ersetzen. Nur eine Kopie der Erweiterung aktivieren. Beide Archive bleiben gepackt. Nach einem Austausch BeamNG neu starten.
2. Im Freien Fahren über **Esc → Mods → Snow Weather** die Mod und **Snow** einschalten.
3. **On the ground → Deep** und **Roads → Snow** auswählen. Für erste Reifenspuren eignen sich 15 cm, für den MD-Series Ram Plow 35–50 cm.
4. Zum Test einer bereits geräumten Strecke direkt unter dem Höhenregler **Pre-ploughed roads** einschalten. Auf der Fahrbahn bleiben verdichtete Spuren und ein höherer Mittelstreifen. Am Rand liegen verformbare Wälle.

## Einstellungen

| In Snow Weather | Wirkung |
| --- | --- |
| Snow depth (3D) | Mittlere Ausgangshöhe von 0 bis 100 cm. 0 schaltet die 3D-Schicht ab. Bis zur ersten manuellen Wahl folgt sie der Grundmod. |
| Pre-ploughed roads | Erzeugt auf erkannten Straßen ein Räumprofil. Die Straßenbreite ergibt sich aus dem Navigationsnetz. Auf Karten ohne passendes Netz kann die Straße ungeräumt bleiben. |
| Snow poles | Setzt bei aktiver 3D-Schneedecke schwarz-gelbe Schneestangen an den Straßenrand. Standardmäßig eingeschaltet, unabhängig von „Pre-ploughed roads“. |
| AI tracks (3D) | Fahrzeuge in der Nähe können Schnee verdrängen. Anfangs gilt der Wert von „AI vehicles“. Danach wird die 3D-Auswahl separat gespeichert. |
| Snow accumulation | Neuschnee erhöht die mittlere Schicht während der Fahrt bis 200 cm. Pausieren, Abschalten oder „Snowfall → None“ stoppt den Zuwachs. |
| At full snowfall | 1–60 cm pro Minute simulierter Zeit bei maximaler Intensität. Leichter Schneefall bremst den Zuwachs. |
| Snow on wheels / Car grime | Aktivieren Ablagerungen an Reifen und Felgen bzw. an geeigneten Karosserieteilen des Spielerfahrzeugs. |
| Tracks fade after | Bestimmt, wie lange Spuren und Verdichtung im Höhenfeld erhalten bleiben. |

Die Erweiterung speichert die eigenen Optionen in `settings/snowpack3D.json` im BeamNG-Benutzerordner. Die aktuelle Neuschneehöhe und die Spuren gelten für die laufende Fahrt. Ein Wechsel der Grundhöhe, des Straßenprofils oder der Karte beginnt mit einem frischen Feld. Das laufende Wachstum erhält die Spuren. Lokale Verwehungen und aufgeschobene Wälle können die mittlere Höhe übersteigen.

## Was simuliert wird

### Schneestangen außerorts (#26)

Auf Landstraßen und befahrbaren Schotterwegen steht ungefähr alle 20 m eine Stange, abwechselnd links und rechts. Damit liegen auf derselben Seite etwa 40 m zwischen den Stangen. Die Mod folgt dem Straßenverlauf über Kartensegmente hinweg. Auf geteilten Straßen sucht sie die beiden äußeren Ränder. An Abzweigungen, in Tunneln und an ungeeigneten Böschungen können größere Lücken entstehen.

Die Mod nutzt die Ortsgrenzen der Karte und die Dichte der Kreuzungen. Unvollständige Kartendaten können zu einzelnen Stangen im Ort oder fehlenden Stangen auf dem Land führen. Ohne Navigationsnetz bleiben die Stangen aus. Die 2,10 m hohen Stangen sind rein optisch. Die Mod lädt sie in Gruppen um die Kamera. Mit `dump(snowpackLayer.status().poles)` lassen sich die geplanten Positionen und die Zahl der geladenen Stangen und Gruppen prüfen.

### Aktualisierung bei der Fahrt (#18)

Während der Fahrt erfasst die Mod Räder, Unterboden und Pflug des Spielerfahrzeugs mit einem Zielwert von 60 Hz. Bei weniger als 60 Bildern pro Simulationssekunde liefert BeamNG seltener neue Fahrzeugpositionen. Die Mod bearbeitet dann den ganzen Weg zwischen zwei Messungen. Der lose Schnee rutscht in festen Schritten von 1/60 s nach. Pro Bild holt die Simulation höchstens acht Schritte nach.

Frische Spuren haben Vorrang. Beim Fahren nutzt die Grafik für verformte Flächen meist ein 16-cm-Raster. Die Physik behält ihre 8-cm-Auflösung. Im Stand kehrt die Grafik am Fahrzeug zu 8 cm zurück. Die Mod bündelt Änderungen an nachrutschenden Wällen und verschiebt bei schneller Fahrt die Verfeinerung ebener Hintergrundflächen. Die Zähler `reports` und `bodyReports` in `snowpackLayer.status()` zeigen die eingegangenen Rad- und Karosseriemeldungen.

Bei verspäteten Fahrzeugdaten gleicht die Mod die Kontakte des Spielerfahrzeugs direkt vor der Bildausgabe mit seiner aktuellen Position ab. Bis die neue Schneeoberfläche sichtbar ist, verlängert die Grafik jede Reifenspur in der zuletzt gemessenen Bewegungsrichtung um bis zu zwei Bilder, höchstens drei Meter. Bei einem Richtungswechsel, fehlendem Kontakt oder großen Zeitsprüngen entfällt diese Vorschau. Die dauerhafte Spur und der Fahrwiderstand folgen den gemessenen Kontakten. Bei sehr niedriger Bildrate kann eine Lücke bleiben.

### Schneestau und Durchdrehen (#22, #23)

Bei niedriger Bildrate bewegt die Mod die Stoßstange und den Pflug in bis zu vier Zwischenschritten entlang der gemessenen Strecke. So nimmt die Vorderkante den Wall auch zwischen zwei Bildern wieder auf. Die Schritte verwenden dieselben Bodenmessungen. Der Fahrwiderstand berücksichtigt die über die gesamte Strecke verschobene Menge.

Der Schnee staut sich beim Vorwärtsfahren vor der Stoßstange, beim Rückwärtsfahren am Heck. Die Mod reserviert dafür Kontaktpunkte an beiden Fahrzeugenden. Sie schätzt den zusätzlichen Fahrwiderstand aus dem pro Meter verschobenen Schnee und der Geschwindigkeit. Bei gleichem Fahrzeug kostet eine tiefe, frische Schicht dadurch mehr Kraft als eine geräumte Spur. Der Anteil für das Schieben ist auf 2,35 m/s² begrenzt. `snowpackLayer.setDrag(0)` schaltet auch diesen Anteil aus.

An den Schwellern bleibt der Schnee dicht am Fahrzeug. Solange die tiefen Karosseriepunkte des Spielerfahrzeugs die Spur belegen, halten sie das seitliche Nachrutschen auf. Hinter dem Heck läuft lockerer Schnee von beiden Seiten in die Spur. Die Mod schätzt den Umriss aus den aktiven JBeam-Punkten. Bei ungewöhnlichen oder stark verformten Karosserien kann der Abstand zum sichtbaren Blech abweichen.

Ein durchdrehendes Rad gräbt sich mit der Zeit tiefer ein. Ein Teil des Aushubs landet fächerförmig entgegen der Antriebsrichtung. Ist die Stelle ausgeräumt, muss erst neuer Schnee nachrutschen. Blockierte und abgehobene Räder lösen keinen zusätzlichen Auswurf aus.

In **GE Lua** schreibt `snowpackLayer.diagnose()` eine Zusammenfassung ins Log. `frontVolume` summiert den in die Bugwelle geschobenen Schnee in m³, einschließlich mehrfach verschobener Mengen. `ploughArea` gibt den zuletzt verschobenen Querschnitt in m² an. `tyreVolume.thrown` ist der ausgeworfene Anteil von `tyreVolume.banks`. In **Vehicle Lua** enthält `snowpackWheels.tyreStatus()` pro Rad den Schubwiderstand `push` in Newton. Er ist in `drag` enthalten.

### Fahren auf der Schneedecke (#21)

Am Spielerfahrzeug kann die Schneedecke die Räder tragen, wenn sie den festen Untergrund bereits verlassen haben. Als Ausgangswert verteilt die Mod die Masse der Fahrzeugknoten auf die Achsen. Aus Radlast, Reifenbreite und Radius schätzt sie anschließend den Bodendruck. Ein breiter Reifen sinkt bei gleicher Last weniger ein. Beim Durchdrehen gräbt er sich tiefer ein. Vor einem Reifen kostet das Verschieben von frischem Schnee mehr Kraft als die Fahrt in einer bereits verdichteten Spur.

Die Mod prüft die Lage der Radnaben im Physiktakt bis zu 500-mal pro Sekunde. Eine gedämpfte Feder begrenzt das Einsinken. Aus Raddrehzahl, Lenkwinkel und Nabengeschwindigkeit berechnet die Mod die Reibkräfte und das Gegenmoment am Rad. Dadurch kann das Fahrzeug im Schnee anfahren, lenken und bremsen. Die Reibkraft ist durch die tatsächlich vom Schnee getragene Last begrenzt. Ohne gültige neue Oberflächendaten laufen die Zusatzkräfte nach 215 ms Simulationszeit aus.

Für einen Vergleich auf **Grid, Small, Pure** mit 50 cm Schnee auf zwei frischen Streifen ausrollen lassen. Anschließend auf der eigenen Spur zurückfahren. In der Fahrzeugkonsole **Vehicle Lua** zeigt `dump(snowpackWheels.tyreStatus())` je Rad die geschätzte Ruhelast (`load`), aktuelle Stützkraft (`normal`), Längskraft am Profil (`traction`) und den zusätzlichen Rollwiderstand (`drag`) in Newton. `bed` ist die Höhe der verdichteten Schicht in Weltkoordinaten. In **GE Lua** zeigt `dump(snowpackLayer.status().tyreVolume)` die kumulierten Mengen für Reifenspuren, Wälle, Verdichtung und am Fahrzeug aufgefangenen Schnee in Kubikmetern. Mehrmals bewegter Schnee wird mehrmals gezählt.

Die Tragfähigkeit ist eine Näherung für lockeren Schnee. Die Grundmod bestimmt weiterhin den Untergrund. KI-Fahrzeuge und Räder ohne geeignete Physikdaten verwenden das einfachere Kontaktmodell. Bei tiefen Spuren, hoher Beladung oder zu viel Gas kann ein Fahrzeug stecken bleiben.

### Schneebewegung und Ablagerungen (#20)

Im Nahbereich rechnet die Erweiterung mit 8 cm breiten Schneesäulen. Über einer verdichteten Basis liegt eine bewegliche Schicht. Wo ein Reifen, ein Pflug oder ein Objekt Schnee verdrängt, kann lockeres Material von steilen Kanten in die Spur zurückrutschen. Benachbarte Säulen tauschen dabei dasselbe Volumen aus, auch bei unterschiedlicher Ausgangshöhe. Die Simulation verarbeitet bei 60 Hz pro Schritt bis zu 18 Bereiche mit je 5 × 5 Säulen. Bei hoher Last setzen sich einzelne Wälle deshalb später.

Ein Teil der verdrängten Menge bleibt am Spielerfahrzeug hängen. Bei Schneefall können sich auch im Stand Ablagerungen bilden. Statische Hindernisse schirmen die geprüften Karosserieflächen ab. Abgelöster Schnee folgt einer geschätzten Flugbahn und kann in der geladenen Schneedecke landen. Geschmolzener Schnee oder Schnee außerhalb des aktiven Felds geht verloren. Die Simulation bildet keine frei schwebenden Überhänge oder einzelnen Schneekörner ab.

Zum Prüfen eignen sich der Tunneleingang am Alder Drag Strip auf West Coast USA und eine diagonale Fahrt mit 80 cm Schnee auf Grid, Small, Pure. Mit `dump(snowpackLayer.status())` zeigt die GE-Konsole die wartenden Bereiche (`flowBlocks`), den kumulierten Volumenaustausch (`flowVolume`) und die Mengen am Auto und in der Luft (`attached`, `airborne`) in Kubikmetern. Mehrfach verschobener Schnee zählt bei `flowVolume` mehrfach.

### Kontakte und Darstellung

- Reifenkontakt, Radlast, Reifenbreite und Schlupf beeinflussen Rillen und Widerstand. Ein entlastetes Rad hinterlässt eine flachere Spur. Das Modell verteilt den abgetragenen Schnee auf die Welle vor dem Reifen, die beiden Seitenwälle und die verdichtete Spur. Die Last wird pro Rad und Fahrzeug gespeichert. Auf trocken gemeldeten, aber sichtbar verschneiten Flächen korrigiert die Erweiterung nach Möglichkeit die Reifenhaftung. Bereits geänderte Reibwerte haben Vorrang.
- Bei aufrechter Fahrt erfasst die Mod Schild, Schweller und Unterboden. Bei starker Neigung wählt sie die aktuell tiefsten Kollisionspunkte der Fahrzeughülle aus. Dadurch hinterlassen auch Türen, Dach und Fahrzeugenden beim Überschlag Spuren (#25). Für Karosserie und Pflug zusammen gilt ein Limit von 40 Punkten pro Meldung. Die Genauigkeit hängt vom JBeam-Modell ab. Rein optische Teile ohne Kollisionspunkte erhalten keinen eigenen Abdruck.
- Das bewegte Schild schiebt einen Teil des Schnees vor sich her und verteilt ihn nach außen. Der Rest verdichtet sich. Die Volumenbilanz ist eine Näherung, vor allem bei wechselnder Schneehöhe.
- An möglichen Mauerkanten prüft die Mod in der Ferne auf zwei Höhen, wo die Wand liegt (#24). Stimmen die Treffer überein, kann sie die Flächen am Mauerfuß und oberhalb der Mauer getrennt zeichnen. Trifft ein einzelner Messpunkt etwa ein Schild, prüft sie den Boden auf beiden Seiten, damit dort kein großer Schneehügel entsteht. Sehr schmale Objekte zwischen zwei Messpunkten können weiterhin erst aus der Nähe sichtbar werden.
- Für dynamische Objekte schätzt die Erweiterung die Auflagefläche und begrenzt die Stützkräfte. Die Karte behält ihre feste Kollisionsfläche. Die Tragwirkung hängt von Masse, Geometrie, Geschwindigkeit und verfügbaren Knoten ab. Statische Kartenobjekte bewegen sich nicht.
- Tiefschnee und Spritzschnee können Front, Haube, untere Scheibenkante, Schweller und Räder bedecken. Die Ablagerungen folgen passenden JBeam-Gruppen. Das Muster an Felgen und Radkästen bleibt während der Fahrt stabil. Neigung, Bremsung, Fahrtwind und Schmelze beeinflussen den Übergang von der unteren Scheibenkante über die Haube zum Stoßfänger. Aufgeklappte oder zu weit entfernte Teile unterbrechen den Weg. Eine durchgehende Oberfläche auf allen Fahrzeugmods lässt sich nicht garantieren.
- Bei Schneefall wächst auch im Stand eine Schicht auf Dach und Motorhaube (#15). Dafür muss der Karosserieschnee der Grundmod eingeschaltet sein. Die Schicht folgt den JBeam-Dreiecken des jeweiligen Bauteils. Sie nutzt gemeinsame Kanten und läuft am Rand aus. Die Mod baut die Geometrie einmal auf und verschiebt sie je nach Füllstand. An der Frontscheibe bleibt die Ablagerung auf den unteren Rand begrenzt.
- Bei schneller Fahrt lädt die Erweiterung Details in Fahrtrichtung vor. Der Zielpunkt liegt bis zu 8 m voraus. Die neun Flächen um das Fahrzeug behalten Vorrang. Frische Kontakte werden bevorzugt an die Grafik übergeben. Die letzte vollständige Oberfläche bleibt während des Austauschs noch zwei Bilder sichtbar. Bei geringer Bildrate kann eine neue Spur deshalb kurz verzögert erscheinen.
- Die Oberfläche wird im Umkreis von etwa 190 m um das Auto und bei Bedarf an der freien Kamera aufgebaut. In der Ferne bleibt die winterliche Darstellung der Grundmod. Bei Höhensprüngen grenzt die Erweiterung die Kante über zusätzliche Kollisionsabfragen ein.
- An Brückengeländern (#8) misst die Mod die Höhe des Bordsteins unter dem Geländer oder knapp davor. An schrägen Enden prüft sie die Kante auch von der Fahrbahn aus. Die Messungen erfolgen beim Aufbau der Fläche und werden für Reifenspuren wiederverwendet. Unter schmalen Überführungen kann weniger Schnee liegen. Wo die Kollisionsform von der sichtbaren Geometrie abweicht, können kleine Lücken bleiben.
- Schneehöhe, Niederschlag, Wind und Tauwetter bestimmen den Belag auf Laub und Rinde. Bei Sättigung kann sich an einem Baum in Kameranähe eine kleine Schneewolke lösen. Die Position wird aus den Abmessungen des Baums geschätzt. Einzelne Äste haben keine eigene Lastsimulation.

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

Der erste Befehl reduziert die Reichweite, der zweite stellt die Voreinstellung wieder her. Die beiden nächsten Befehle schalten den zusätzlichen Rollwiderstand aus und wieder ein. Die Diagnose zeigt unter anderem Schneehöhe, aktive Flächen und Kontaktmeldungen. `panels` enthält den Belag und die Weitergabe zwischen Fahrzeugteilen. `canopy` zeigt den Baumbelag und die Zahl der Schneeabwürfe. Zum Entfernen bei geschlossenem Spiel nur das Archiv der Erweiterung (`Snowpack_3D.zip` oder `betterSnow.zip`) aus dem Mods-Ordner nehmen.

## Bauen und prüfen

PowerShell 7 im Projektordner verwenden. Der Build benötigt keine Spielinstallation. Er verpackt nur `src/`, kontrolliert alle Einträge über SHA-256 und erzeugt `dist/Snowpack_3D.zip`.

```powershell
./tools/Build.ps1
./tools/Test.ps1 -Standalone
./tools/Test.ps1 -Game 'D:/SteamLibrary/steamapps/common/BeamNG.drive'
```

Die Tests verwenden LuaJIT und für den Menütest Node.js. Die Pfade können über `-LuaJit`, alternativ `-LuaLibrary` für eine lokale LuaJIT-DLL, und `-Node` gesetzt werden. Der vollständige Lauf liest die Vektorbibliothek und das serienmäßige MD-Series-Schild aus der lokalen Installation. Er startet das Spiel nicht. Die 16 eigenständigen Lua-Tests funktionieren ohne Spieldaten. Alternativ sucht `sh tools/lua5.1-test.sh` nach LuaJIT oder Lua 5.1. Mit gesetztem `BEAMNG_HOME` führt es auch die Tests mit der Vektorbibliothek aus. Die konkrete Seriengeometrie des Pflugs und das Menü prüft der PowerShell-Lauf.

## Entwicklung

[Geplant](https://github.com/kaskader-idk/BeamNG-Snowpack-3D/issues?q=is%3Aissue%20label%3ATodo) · [In Arbeit oder noch zu prüfen](https://github.com/kaskader-idk/BeamNG-Snowpack-3D/issues?q=is%3Aissue%20label%3AOpen) · [Erledigt](https://github.com/kaskader-idk/BeamNG-Snowpack-3D/issues?q=is%3Aissue%20label%3ADone)

Der Tag `v1.3.0` enthält den gesicherten Ausgangsstand. In `v1.5.0` sind die Arbeiten aus `abacus/all-fixes` und `Astra` zusammengeführt. Für neue Aufgaben ein Issue mit **Todo** anlegen. Beim Arbeitsbeginn **Open** setzen und die Prüfschritte ergänzen. Nach erfolgreicher Abnahme das Issue mit **Done** schließen.
