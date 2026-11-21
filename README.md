# Rentenplanung – private iOS-App

Native iPhone-App (SwiftUI), die eure Excel-Rentenplanung als Datengrundlage nutzt und daraus
Dashboards, Simulationen und Analysen macht. Die App ist komplett **offline**: Die Excel-Datei wird
auf dem iPhone importiert und verlässt das Gerät nie.

> **Wichtig:** Dieses Repository enthält **keine** persönlichen Daten: keine Beträge, keine Namen,
> keine Vertragsnummern. Die Testdaten sind frei erfunden. `.gitignore` blockiert Excel-/CSV-Dateien.
> Trotzdem empfehle ich, das Repository auf **privat** zu stellen
> (GitHub → Settings → General → Danger Zone → *Change visibility*).

## Funktionen

| Reiter | Inhalt |
| --- | --- |
| **Übersicht** | Ampel „Plan trägt?“, Kennzahlen (Depot bei Arbeitsende, im Zieljahr, höchster Monatsbedarf, frühestes Arbeitsende), die beiden Diagramme des Dashboards live gerechnet („Wie entwickelt sich das Depot?“ mit Meilensteinen, „Womit werden die Jahresausgaben bezahlt?“), Zeitstrahl aller Ereignisse |
| **Eingaben** | Alle Stellgrößen an einer Stelle: Arbeitsende, Rente mit 63/67 je Person, Bedarf, Sparrate, Depotwert, Rendite, Inflation, Immobilie (verkaufen ja/nein, Jahr, Preis, Miete, wegfallende Eigentümerkosten), Planungshorizont und Erbe. Startwerte kommen aus der Excel-Datei; jede Änderung rechnet alles sofort neu und bleibt gespeichert. „Excel-Stand“ setzt alles zurück. |
| **Analysen** | Frühestes machbares Arbeitsende, alle 4 Kombinationen 63/67, Stresstest Börsencrash, Monte-Carlo-Simulation mit Erfolgswahrscheinlichkeit und Bandbreiten – jeweils für die aktuellen Eingaben |
| **Jahre** | Jahr-für-Jahr-Tabelle mit Detailansicht (Einnahmen vor und nach Steuern, Bedarf inkl. PKV und Miete, Einzahlung oder Entnahme, Abgeltungsteuer, Gewinnanteil) |
| **Daten** | Renten-Bausteine, Updates-Log, alle Eingaben der Tabelle mit Hinweisen, Abgleich App ↔ Tabelle, neue Version importieren, alles löschen |

Alle Beträge lassen sich in **heutigen €** (real) oder **nominal** anzeigen.

### Ein Plan statt Basis und Szenario

Die App kennt – wie die Tabelle seit dem 14.11.2026 – nur noch **einen Plan**. Es gibt keinen Vergleich
„Excel-Basis gegen Was-wäre-wenn“ und keine gespeicherten Szenarien mehr: Die Eingaben starten mit den
Werten der importierten Datei, lassen sich im Reiter *Eingaben* verstellen, und alle Reiter zeigen das
Ergebnis für genau diese Eingaben. Ein neuer Import setzt die Eingaben auf den Stand der neuen Datei.

### Diagramme

Die Diagramme werden nicht mehr aus der Datei gelesen, sondern aus der laufenden Rechnung erzeugt – im
selben Aufbau und mit denselben Farben wie im Dashboard der Tabelle. Antippen und Ziehen zeigt die Werte
eines Jahres; der Pfeil oben rechts öffnet das Diagramm im Vollbild (auch quer).

### Wie die App rechnet

Der Rechenkern (`Packages/RetirementCore`) rechnet denselben Weg wie das Blatt **„Simulation“** samt der
Herleitungen aus **„Berechnung“**, die von den Eingaben abhängen:

* **Start am Datum des Depotstands:** Vom Startjahr zählt nur der Rest (`StartAnteil`) – Rendite, Sparrate,
  Einnahmen und Ausgaben anteilig.
* **Einnahmen brutto:** Gehalt (netto), Zeitwertkonto (Freistellung oder Auszahlung auf einmal), Renten je
  Vertrag – im Startjahr anteilig ab dem Monat des Rentenbeginns –, Kapitalauszahlungen, Erbe und
  Immobilienverkauf. Die Rentenanpassung der gesetzlichen Rente wirkt ab heute.
* **Einkommensteuer nach Tarif** (§32a EStG, Splitting, Soli mit Freigrenze und Milderungszone,
  Fünftelregelung für einmaliges Kapital der Versorgungskonten und die Auszahlung des Zeitwertkontos auf
  einmal): Steuer auf alle Einkünfte des Jahres minus Steuer auf die Gehälter allein. Abgezogen werden der
  absetzbare Teil der PKV-Beiträge und Pauschbeträge.
* **PKV-Beiträge:** Ausgangswert aus „Eingaben“ (`PKV<Name>Startwert`, Stand-Jahr `PKVStandJahr`); neue
  Beiträge kommen aus dem Updates-Log (Parameter `PKV<Name>Monthly`, Datum = gültig ab). Je Jahr gilt der
  jüngste Eintrag aus diesem oder einem früheren Jahr; er wird in heutige Kaufkraft umgerechnet und ab dort mit
  der realen PKV-Steigerung fortgeschrieben – Jahre vor dem Update bleiben unverändert.
* **Ausgaben:** bis zum Arbeitsende Netto-Gehälter minus Sparrate, danach Bedarf plus PKV (abzüglich
  Zuschuss der Rentenversicherung, der der Rente folgt); nach einem Immobilienverkauf zusätzlich Miete
  minus wegfallende Eigentümerkosten; dazu die Mehrbeiträge der SIGNAL-Dynamik.
* **Depot:** Was über die Ausgaben hinaus hereinkommt, fließt ins Depot; was fehlt, wird entnommen – mit
  Abgeltungsteuer auf den Gewinnanteil (Teilfreistellung, Sparerpauschbetrag, real abschmelzender Einstand).

**Immobilie:** Verkaufsjahr und Preis sind frei wählbar (Preis in heutiger Kaufkraft oder als Euro-Betrag
zum Verkaufszeitpunkt). Der Erlös fließt im Verkaufsjahr ins Depot.

**Planungshorizont:** „Plan trägt“, das früheste Arbeitsende und die Erfolgswahrscheinlichkeit der
Monte-Carlo-Simulation beziehen sich auf das Zieljahr (Eingabe „Geld soll reichen bis“), nicht auf das
Modell-Endjahr.

**Inflationsregler:** Vertragswerte, die die Tabelle schon in heutige Kaufkraft umgerechnet hat, rechnet die
App bei abweichender Inflation auf die neue Inflation um.

Die Werte liest die App über die **benannten Zellen** der Datei (z. B. `InitialCapital`, `WorkStopYear`,
`ImmobilienVerkaufJahr`). Zeilen umzusortieren oder neue Einträge im Updates-Log sind also kein Problem.
Vertragswerte, Auszahlungsformen und Steuerwerte ändert ihr in der Tabelle und importiert sie neu.

Beim Import rechnet die App den Stand der Tabelle nach und vergleicht ihr Ergebnis mit dem dort gespeicherten
Depot jedes Jahres (Reiter *Daten → „Rechnung stimmt mit der Tabelle überein“*). Mit der aktuellen Datei liegt
die Abweichung unter 0,01 €. Die Tests des Rechenkerns prüfen dieselbe Rechnung mit erfundenen Zahlen gegen
eine unabhängige Nachrechnung (`ParityTests.swift`, erzeugt aus `Tools/nachrechnung`).

## Datenschutz & Sicherheit

* **Kein Server, keine Cloud, kein Tracking.** Die App enthält keinerlei Netzwerk-Code.
* **Verschlüsselt auf dem Gerät:** Gespeichert wird mit `NSFileProtectionComplete`. Ist das iPhone
  gesperrt, kann niemand die Daten lesen, auch kein anderer Prozess.
* **Kein Backup:** Der Datenordner ist vom iCloud-/Computer-Backup ausgeschlossen. Nach einem
  Gerätewechsel einfach neu importieren.
* **App-Sperre:** Bei jedem Öffnen ist Face ID, Touch ID oder der Gerätecode nötig. Beim Wechsel in
  den Hintergrund sperrt die App sofort, und im App-Umschalter erscheint ein Sichtschutz.
* **Kein Zugriff für Fremde:** Die App verteilt ihr selbst (siehe unten), sie steht nicht im
  öffentlichen App Store. Und selbst wer die App hätte, sieht ohne eure Excel-Datei nichts.

## Einrichtung (einmalig, am Mac)

Voraussetzungen: Mac mit **Xcode 16** oder neuer, Apple-ID.

```bash
brew install xcodegen          # einmalig
git clone https://github.com/markweiffenbach/RetirementApp.git
cd RetirementApp
xcodegen                       # erzeugt Rentenplanung.xcodeproj
open Rentenplanung.xcodeproj
```

In Xcode:

1. Target **Rentenplanung** → *Signing & Capabilities* → **Team** wählen.
2. **Bundle Identifier** auf etwas Eigenes ändern, z. B. `de.<nachname>.rentenplanung`. Am besten auch
   in `project.yml` eintragen, damit es beim nächsten `xcodegen` erhalten bleibt.

## Auf eure beiden iPhones bringen

**Variante A – TestFlight (empfohlen, hält 90 Tage pro Build, Updates per Klick)**

1. Apple Developer Program (99 €/Jahr) für eine Apple-ID abschließen.
2. In App Store Connect eine neue App mit dem Bundle Identifier anlegen.
3. In Xcode: *Product → Archive → Distribute App → TestFlight & App Store*.
4. In App Store Connect unter **TestFlight → Interne Tester** beide Apple-IDs hinzufügen.
   Für interne Tester gibt es **keine App-Review** und **keinen öffentlichen Link**: Nur eingeladene
   Personen können installieren.
5. Auf beiden iPhones die App **TestFlight** installieren und die Einladung annehmen.

**Variante B – direkt per Kabel (kostenlos)**

iPhone per USB anschließen, in Xcode als Ziel wählen und auf ▶ drücken (am iPhone einmalig
*Einstellungen → Datenschutz & Sicherheit → Entwicklermodus* aktivieren). Mit einer kostenlosen
Apple-ID läuft die Installation nach **7 Tagen** ab und muss dann neu aufgespielt werden. Mit
Developer-Account hält sie ein Jahr.

### Automatisch jede Woche erneuern (kostenlose Apple-ID)

Mit kostenloser Apple-ID läuft die Installation nach 7 Tagen ab. Das Skript in `Tools/auto-deploy/`
erneuert sie automatisch: Stündlich prüft der Mac (solange er an ist und du angemeldet bist), ob ein
gekoppeltes iPhone seit mindestens 6 Tagen nicht erneuert wurde und im selben WLAN erreichbar ist.
Dann baut er die App mit einem frischen 7-Tage-Profil und installiert sie neu. Die Daten in der App
bleiben erhalten. Nach jeder Erneuerung erscheint eine Mitteilung.

Einmalig einrichten (vorher in Xcode das Team gesetzt und jedes iPhone einmal per Kabel verbunden haben):

```bash
cd ~/RetirementApp
Tools/auto-deploy/install-auto-deploy.sh
```

- Sofort testen: `Tools/auto-deploy/rente-deploy.sh --force`
- Protokoll: `~/Library/Logs/RenteAutoDeploy.log`
- Wieder entfernen: `Tools/auto-deploy/uninstall-auto-deploy.sh`
- Ein Gerät ausschließen: seinen Namen (wie im Protokoll) als eigene Zeile in
  `~/Library/Application Support/RenteAutoDeploy/ignore-devices.txt` eintragen

**Xcode geschlossen lassen.** Solange Xcode läuft, hält es eine Entwicklerverbindung zu den iPhones
offen. Das iPhone zeigt dann „… beobachtet und steuert iPhone“, und Banking-Apps verweigern den Start.
Die Automatik braucht Xcode nicht geöffnet. Auf dem iPhone **nicht** „Sitzung stoppen“ tippen: Das
entkoppelt den Mac, und das iPhone muss danach erst wieder per Kabel verbunden werden.

Beim ersten automatischen Lauf fragt macOS eventuell, ob `codesign` auf den Schlüsselbund zugreifen
darf – dort **„Immer erlauben“** wählen. Ist ein iPhone gesperrt, schlägt die Installation fehl; das
Skript versucht es dann eine Stunde später erneut.

## Excel-Datei aufs iPhone bringen

1. Maßgeblich ist das Google Sheet **„Rentenplanung“** in deinem Google Drive – immer von dort frisch als
   Excel exportieren (siehe unten). Eine ältere Datei `Rentenplanung.xlsx` im Drive ist nicht mehr aktuell.
   Damit dein Partner bzw. deine Partnerin ebenfalls importieren kann, gib die Tabelle in Google Drive
   **nur für ihn** frei (nicht „Jeder mit dem Link“).
2. In der App **„Excel-Datei auswählen“** tippen → *Durchsuchen* → **Drive** (bzw. iCloud Drive).
   Falls Drive dort fehlt: in der Dateien-App unter *… → Bearbeiten* aktivieren.
3. Nach Änderungen in Excel die Datei speichern und in der App unter **Daten → Neue Version
   importieren** erneut laden.

**Direkt aus Google Sheets:** In der Google-Sheets-App die Tabelle öffnen → **⋮ → Teilen und
exportieren → Kopie senden → Microsoft Excel (.xlsx)** → im Teilen-Menü **Rente** wählen. Die App
importiert die Datei nach dem Entsperren und löscht die temporäre Kopie wieder.

Jedes iPhone hat seine eigene, lokal verschlüsselte Kopie. Es gibt keine Synchronisation über
fremde Server.

## Projektstruktur

```
App/                         SwiftUI-App (Views, App-Sperre, verschlüsselte Ablage)
Packages/RetirementCore/     Rechenkern + Excel-Leser (Swift Package, plattformunabhängig getestet)
  Sources/.../XLSX/          Minimaler .xlsx-Leser (ZIP + XML, rein lokal)
  Sources/.../Model/         Import: benannte Zellen, Eingaben, Updates-Log
  Sources/.../Engine/        Simulation, Steuer nach Tarif, frühestes Arbeitsende, Stresstest, Monte Carlo
  Tests/                     Unit-Tests mit erfundenen Daten
Tools/auto-deploy/           Wöchentliches Erneuern der App auf den iPhones
Tools/nachrechnung/          Unabhängige Nachrechnung in Python: Sollwerte der Tests, Abgleich mit der Tabelle
project.yml                  XcodeGen-Projektbeschreibung
.github/workflows/ci.yml     Automatischer Build + Tests (ohne echte Daten)
```

Tests lokal ausführen: `cd Packages/RetirementCore && swift test`

Ob der Rechenweg noch zur Tabelle passt, zeigt `python3 Tools/nachrechnung/tabelle_pruefen.py <exportierte Datei>` –
Näheres in [Tools/nachrechnung/README.md](Tools/nachrechnung/README.md).

## Erwartete Struktur der Excel-Datei

Die App erwartet die Tabelle im Stand ab dem 14.11.2026 (ein Modell: Blätter *Eingaben*, *Updates-Log*,
*Berechnung*, *Simulation*). Personen und Parameter erkennt sie automatisch an den benannten Zellen
(z. B. `…AZKPoints_63`, `…Statutory_63`, `PensionStart…_63`). Fehlt beim Import ein benötigter Name, zeigt die
App genau an, welcher es ist – eine ältere Datei mit pauschalen Netto-Faktoren lässt sich nicht mehr
importieren. Optional genutzte Blätter: **Eingaben** (Anzeige der Annahmen), **Updates-Log** (Verlauf) und
**Simulation** (Abgleich über die Spalte „Depot Jahresende (heutige €)“).
