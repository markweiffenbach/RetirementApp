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
| **Übersicht** | Ampel „Plan trägt?“, Kennzahlen, **alle Diagramme aus deinem Excel-Dashboard** (z. B. „Womit werden die Jahresausgaben bezahlt?“) nachgezeichnet, Meilensteine wie Arbeitsende, Erbe und Zieljahr als beschriftete Punkte, unter jedem Diagramm ein Satz, wie es zu lesen ist (aus dem Blatt *Dashboard-Daten*, benannter Bereich `DiagrammHinweise`), Zeitstrahl aller Ereignisse |
| **Was wäre wenn** | Regler für Arbeitsende, Rente mit 63/67 je Person, Planungshorizont („Geld soll reichen bis“), Erbe (Betrag und Jahr), Rendite, Inflation, Bedarf, Sparrate und Depotwert. Alles wird live neu berechnet und mit der Excel-Basis verglichen, inklusive des höchsten Monatsbedarfs bis zum Zieljahr. Szenarien lassen sich speichern. |
| **Analysen** | Frühestes machbares Arbeitsende (wie Blatt *RetirementFinder*), alle 4 Kombinationen 63/67, Stresstest Börsencrash (wie *Szenario-Vergleich*), Monte-Carlo-Simulation mit Erfolgswahrscheinlichkeit und Bandbreiten, gespeicherte Szenarien |
| **Jahre** | Jahr-für-Jahr-Tabelle mit Detailansicht (Einnahmen, Bedarf inkl. PKV, Entnahmen, Abgeltungsteuer, Gewinnanteil) |
| **Daten** | Renten-Bausteine, Updates-Log, alle Eingaben mit Hinweisen, Abgleich App ↔ Excel, neue Version importieren, alles löschen |

Alle Beträge lassen sich in **heutigen €** (real) oder **nominal** anzeigen.

### Diagramme

Die App liest die Diagramme direkt aus der Excel-Datei (Titel, Achsen, Farben, Strichart, gestapelte
Balken, zweite y-Achse) und zeichnet sie mit den dort gespeicherten Werten nach – in der Reihenfolge
wie auf dem Blatt. Neue Diagramme in Excel erscheinen nach dem nächsten Import automatisch in der App.
Antippen und Ziehen zeigt die Werte eines Jahres; der Pfeil oben rechts öffnet das Diagramm im Vollbild
(auch quer). Die Live-Grafiken unter „Was wäre wenn“ verwenden denselben Aufbau.

### Wie die App rechnet

Der Rechenkern (`Packages/RetirementCore`) bildet das Blatt **„Simulation (real)“** samt der
szenarioabhängigen Formeln aus **„Assumptions“** nach. Dazu gehören Entgeltpunkte, Zugangsfaktor,
Zeitwertkonto-Freistellung bzw. Störfall, AZK-Rentenpunkte, Betriebsrenten-Interpolation,
beitragsfreie Riester-/Rürup-Verträge, Besteuerungsanteil, PKV inkl. Zuschuss und Altersentlastung,
die Steuer auf die Direktversicherung nach §32a EStG (Splitting) sowie die Abgeltungsteuer mit
Teilfreistellung, Sparerpauschbetrag und real abschmelzendem Einstand. Seit November 2026 außerdem:
die Kaufkraft-Korrektur fester Vertragswerte (Schalter `KKFlag`), die Mehrbeiträge der SIGNAL-Dynamik
(benannte Bereiche `BAVYears` und `SignalMehrbeitragGlobal`), das Erbe (`ErbeAktiv`, `ErbeJahr`,
`ErbeNettoReal`) und der Planungshorizont (`ZielJahr`).

**Planungshorizont:** „Plan trägt“, das früheste Arbeitsende und die Erfolgswahrscheinlichkeit der
Monte-Carlo-Simulation beziehen sich auf das Zieljahr aus Excel (Eingaben „Planungshorizont“, z. B. Alter 95),
nicht mehr auf das Modell-Endjahr. Fehlt die Angabe in der Datei, gilt wie bisher das Modell-Endjahr.

**Inflationsregler:** Vertragswerte, die Excel schon in heutige Kaufkraft umgerechnet hat, rechnet die App
bei abweichender Inflation auf die neue Inflation um.

Die Werte liest die App über die **benannten Zellen** der Excel-Datei (z. B. `RealReturn`, `InitialCapital`).
Zeilen umzusortieren oder neue Einträge im Updates-Log sind also kein Problem.

Beim Import vergleicht die App ihr eigenes Ergebnis mit dem in Excel gespeicherten Endkapital jedes Jahres
(Reiter *Daten → „Rechnung stimmt mit Excel überein“*). Mit der aktuellen Datei liegt die Abweichung
unter 0,01 €.

> Hinweis: Die Excel-Nebenblätter „Sim … 67 kein Abschlag“ tauschen nur Rentenhöhe und Startjahr aus.
> Die App berechnet bei einem Szenarienwechsel zusätzlich Netto-Faktor, PKV-Zuschuss und
> Direktversicherungs-Steuer neu und ist dort deshalb etwas genauer als Excel.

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
  Sources/.../Engine/        Simulation, Steuer, RetirementFinder, Stresstest, Monte Carlo
  Tests/                     Unit-Tests mit erfundenen Daten
project.yml                  XcodeGen-Projektbeschreibung
.github/workflows/ci.yml     Automatischer Build + Tests (ohne echte Daten)
```

Tests lokal ausführen: `cd Packages/RetirementCore && swift test`

## Erwartete Struktur der Excel-Datei

Die App erwartet das bestehende Modell. Personen und Parameter erkennt sie automatisch an den
benannten Zellen (z. B. `…AZKPoints_63`, `…Statutory_63`, `PensionStart…_63`). Fehlt beim Import ein
benötigter Name, zeigt die App genau an, welcher es ist. Optional genutzte Blätter: **Eingaben**
(Anzeige der Annahmen), **Updates-Log** (Verlauf) und **Simulation (real)** (Abgleich).
