# Rentenplanung – private App fürs iPhone

> Die **Gesundheits-App** (Impfungen, Blutwerte, Vorsorge) liegt im eigenen Repository
> [Gesundheit](https://github.com/markweiffenbach/Gesundheit).

Web-App (PWA) im Ordner `web/`, die eure Excel-Rentenplanung als Datengrundlage nutzt und daraus Dashboards,
Simulationen und Analysen macht. Sie läuft in Safari bzw. als App auf dem Home-Bildschirm, komplett **offline**,
ohne Ablaufdatum und ohne Developer-Account: Die Excel-Datei wird auf dem iPhone importiert und verlässt das Gerät nie.

> **Wichtig:** Dieses Repository enthält **keine** persönlichen Daten: keine Beträge, keine Namen,
> keine Vertragsnummern. Die Testdaten sind frei erfunden. `.gitignore` blockiert Excel-/CSV-Dateien
> (Ausnahme: die erfundene Test-Arbeitsmappe in `web/tests/fixtures/`).
> Für GitHub Pages muss das Repository öffentlich sein (oder GitHub Pro) – das ist unbedenklich,
> weil hier nur Programmcode liegt.

## Funktionen

| Reiter | Inhalt |
| --- | --- |
| **Übersicht** | Ampel „Plan trägt?“ und dein **Dashboard-Blatt** mit Kennzahl-Kacheln, wichtigsten Erkenntnissen und Diagrammen – immer mit den aktuellen Eingaben berechnet; geänderte Kacheln zeigen zusätzlich den Wert laut Datei; **„Übersicht drucken“**: der Plan auf höchstens zwei DIN-A4-Seiten (Ampel, Depotverlauf, „Woher kommt das Geld im Monat?“, Kennzahlen, Annahmen, Soll-Ist, Jahre im Überblick) über den Druckdialog bzw. als PDF |
| **Eingaben** | **Aktueller Depotstand** mit Datum (wirkt wie ein neuer Eintrag „InitialCapital“ im Updates-Log: die Rechnung startet ab diesem Datum mit dem neuen Stand; „Excel-Datei sichern“ schreibt ihn ins Updates-Log, `web/src/core/depot.ts`). **Alle Eingaben aus dem Blatt „Eingaben“** zum Ändern (Auswahllisten, Prozent, Jahre, Beträge). Übersicht, Analysen und Jahre rechnen sofort mit den Formeln deiner Datei neu. Geänderte Eingaben bleiben auch nach einem Neustart erhalten; Stände lassen sich speichern. |
| **Analysen** | Dein **Monte-Carlo-Blatt** (1.000 Renditepfade, neu gerechnet), frühestes machbares Arbeitsende, alle Kombinationen Rente mit 63/67, Stresstest Börsencrash, **Soll-Ist-Vergleich** (tatsächlicher Depotstand zum Jahresende gegen den Plan laut Datei, Abweichung in € und %, Grafik, „Plan mit Ist-Stand neu rechnen“; Ist-Werte in der Excel-Sicherung als Blatt „App-Ist-Werte“, `web/src/core/actuals.ts`), **Historische Verläufe**, **Was wirkt am stärksten?**, **Zielwertsuche**, gespeicherte Szenarien mit **Vergleich** von bis zu drei Ständen |
| **Jahre** | Jahr-für-Jahr-Tabelle aus dem Blatt „Simulation“ mit allen Spalten; ein Jahr öffnen und einen Wert antippen zeigt, wie er entsteht |
| **Daten** | Abgleich App ↔ Datei, Updates-Log, Anleitung, Change-Log, neue Version importieren, alles löschen |

### Analysen mit den Formeln der Datei

Diese Analysen rechnen das Modell mehrfach mit veränderten Eingaben durch (`web/src/core/analyses.ts`, `trace.ts`):

* **Wie entsteht der Wert?** Eine Kachel der Übersicht oder einen Jahreswert antippen: Formel mit deutschen Funktionsnamen
  und alle Zellen, aus denen sie rechnet, mit ihren Werten. Von dort geht es Schritt für Schritt weiter zurück.
* **Was wirkt am stärksten?** Jede Eingabe wird einzeln verändert (Prozentwerte ±1 Prozentpunkt, Jahre ±1, Beträge ±10 %,
  Auswahlfelder auf die anderen Möglichkeiten), sortiert nach der Wirkung auf das Depot im Zieljahr.
* **Zielwertsuche.** Welcher Wert einer Eingabe erfüllt ein Ziel gerade noch: Depot reicht, Mindestdepot im Zieljahr oder
  Erfolgswahrscheinlichkeit laut Monte Carlo. Angezeigt werden nur nachgerechnete Werte.
* **Historische Verläufe.** Statt Zufallsrenditen die echte Abfolge der Börsenjahre ab 1928 (S&P 500 mit Dividenden und
  10-jährige US-Staatsanleihen, Aswath Damodaran, NYU Stern, Stand Januar 2026; fest eingebaut in `history.ts`). Die Reihe wird auf
  die reale Rendite der Datei (`RealReturn`) verschoben, geprüft wird also nur, was die Reihenfolge ausmacht. Die damalige
  Inflation ist nicht enthalten. In die Quote zählen nur Startjahre, deren Geschichte bis zum Zieljahr reicht.
* **Szenarien vergleichen.** Datei, aktuelle Eingaben und gespeicherte Szenarien nebeneinander: Verlauf, Kennzahlen und die
  Eingaben, in denen sie sich unterscheiden.

### Diagramme

Die App liest die Diagramme direkt aus der Datei (Titel, Achsen, Farben, Strichart, gestapelte Balken,
zweite y-Achse) und zeichnet sie mit den selbst berechneten Werten nach – an der Stelle, an der sie auf
dem Blatt stehen. Antippen und Ziehen zeigt die Werte eines Jahres; der Pfeil oben rechts öffnet das
Diagramm im Vollbild (auch quer). Hast du Eingaben geändert, zeigen die Diagramme die Werte mit deinen Änderungen.

### Wie die App rechnet

Die App enthält **keinen nachgebauten Rechenweg** mehr. Sie liest beim Import **alle Formeln** der
Datei und rechnet sie selbst aus – mit einem eigenen Formel-Rechenkern (`web/src/core`), der
die in der Datei verwendeten Funktionen beherrscht (z. B. `WENN`, `LET`, `SUMMENPRODUKT`, `MINWENNS`,
`INDEX`/`VERGLEICH`, `QUANTIL`, `TEXT`, Matrixformeln). Unter „Eingaben“ ersetzt die App einzelne
Eingabezellen und rechnet alles Abhängige neu – genau wie Google Sheets, wenn man dort einen Wert ändert.

Daraus folgt: **Änderungen am Modell in Google Sheets kommen nach dem nächsten Import automatisch in
der App an** – neue Spalten, neue Eingaben, neue Kennzahlen im Dashboard, neue Diagramme.

Beim Import rechnet die App jede Formelzelle nach und vergleicht das Ergebnis mit dem Wert, den Google
Sheets gespeichert hat (Reiter *Daten → „App rechnet genau wie die Datei“*). Mit der aktuellen Datei
stimmen alle rund 122.000 Formelzellen überein. Nutzt eine künftige Version eine Funktion, die die App
noch nicht kennt, zeigt dieser Abgleich genau an, welche Zellen betroffen sind.

Für Entwickler: `cd web && npm run check -- <datei.xlsx> --details` macht denselben Abgleich lokal
(die Ausgabe bleibt auf dem Rechner).

## Excel-Datei aufs iPhone bringen

1. Die Datei liegt in deinem Google Drive (`Rentenplanung.xlsx`). Damit dein Partner bzw. deine Partnerin sie
   ebenfalls importieren kann, gib sie in Google Drive **nur für ihn bzw. sie** frei (nicht „Jeder mit dem Link“).
2. In der App **„Excel-Datei auswählen“** tippen → *Durchsuchen* → **Drive**.
   Falls Drive dort fehlt: in der Dateien-App unter *… → Bearbeiten* aktivieren.
3. Nach Änderungen in Excel die Datei speichern und in der App unter **Daten → Neue Version importieren** erneut laden.

Jedes iPhone hat seine eigene, lokal verschlüsselte Kopie. Es gibt keine Synchronisation über fremde Server.

## Erwartete Struktur der Excel-Datei

Die App liest jede .xlsx-Datei. Besonders nutzt sie diese Blätter, wenn es sie gibt:

| Blatt | Verwendung |
| --- | --- |
| **Eingaben** | Spalte B Beschriftung, C Wert, D Einheit, E Hinweis; Abschnittsnamen in Spalte A. Auswahllisten (Datenüberprüfung) werden zu Auswahlfeldern. |
| **Dashboard**, **Monte Carlo** | werden als Seiten dargestellt: Überschriften, Kachelreihen (Beschriftung / Wert / Erläuterung), Aufzählungen „▸ …“, Tabellen und Diagramme |
| **Simulation** | Jahr-für-Jahr-Tabelle (Kopfzeile mit „Jahr“) |
| **Updates-Log**, **Anleitung**, **Change-Log** | zum Nachlesen im Reiter „Daten“ |

Benannte Bereiche wie `WorkStopYear`, `ZielJahr`, `EndYear` und `RealReturn` nutzen die Analysen.

## Web-App (PWA)

Die App liegt in `web/` (TypeScript, ohne Server): Formel-Rechenkern, der alle Formeln der .xlsx liest und selbst
rechnet, Reiter Übersicht, Eingaben, Analysen, Jahre, Daten.
Mit der aktuellen Datei stimmen alle rund 122.000 Formelzellen mit Google Sheets überein (Reiter *Daten*).

**Datenschutz**

* Gehostet werden nur die Programmdateien (GitHub Pages). Die Excel-Datei wird auf dem Gerät gewählt und verlässt es nie.
  Die Seite verbietet per Content-Security-Policy jede Netzwerkverbindung (`connect-src 'none'`).
* Gespeichert wird in IndexedDB, verschlüsselt mit AES-256-GCM. Der Schlüssel wird mit **Face ID** entsperrt (Passkey mit
  WebAuthn-Erweiterung PRF, ab iOS 18) oder alternativ mit einem **Passwort** (PBKDF2, 600.000 Runden).
* Beim Verlassen der App wird sofort gesperrt: Schlüssel und entschlüsselte Daten werden aus dem Speicher entfernt,
  im App-Umschalter ist nichts zu sehen.
* Offline-fähig über einen Service Worker, der nur die Programmdateien zwischenspeichert.

**Szenario als Excel-Datei** (Reiter *Eingaben*, sobald etwas geändert ist)

Die App nimmt die importierte Datei und setzt die geänderten Eingaben als neue Zellwerte ein (`web/src/core/xlsxpatch.ts`).
Formeln, Formate, Diagramme und alle Blätter bleiben unverändert. Die Ergebnisse der Formelzellen schreibt die App mit
ihrem eigenen Rechenkern neu (so stimmen auch Vorschauen ohne Neuberechnung), und `fullCalcOnLoad` lässt Excel und Google
Tabellen beim Öffnen ohnehin neu rechnen. Die Datei wird im Hintergrund vorbereitet, weil Safari das Teilen-Menü nur
direkt im Tipp öffnet. Soll ein Szenario die neue Grundlage werden, ersetzt man damit die Datei in Google Drive.

**Auf dem iPhone einrichten**

1. In Safari die Adresse der Seite öffnen (GitHub Pages: `https://markweiffenbach.github.io/RetirementApp/`).
2. Teilen → **Zum Home-Bildschirm**. Ab jetzt die App über das Symbol öffnen (wichtig: Daten der Home-Bildschirm-App
   sind getrennt von Safari und werden nicht nach 7 Tagen gelöscht).
3. **Mit Face ID schützen** wählen und die Excel-Datei aus der Dateien-App importieren.

Wird das Symbol vom Home-Bildschirm gelöscht, sind die gespeicherten Daten weg – dann einfach neu importieren.

**Entwicklung**

```bash
cd web
npm ci
npm run build                      # baut nach web/dist
npm run check -- datei.xlsx --details   # Abgleich aller Formeln, Ausgabe bleibt lokal
npm test                           # Tests mit zwei erfundenen Arbeitsmappen (tests/fixtures/)
```

**Veröffentlichen:** Der Workflow `.github/workflows/pages.yml` baut bei jedem Push und veröffentlicht über GitHub Pages
(Einstellungen → Pages → Source: *GitHub Actions*). GitHub Pages braucht ein öffentliches Repository oder GitHub Pro.

## Frühere iPhone-App

Bis Dezember 2026 gab es zusätzlich eine native iPhone-App. Ihr Code liegt nur noch in der Git-Historie (Commit `8098f83`).

## Gemeinsame Bausteine

`web/src/shared/` ist in allen fünf Apps (Renten, Gesundheit, Notfall, Fristen, Versicherungen) identisch:
verschlüsselte Ablage (`vault.ts`), Austauschdatei (`sealed.ts`), Zusammenführen (`merge.ts`),
Excel-Schreiber (`xlsxwrite.ts`) und dauerhafter Speicher (`persist.ts`). Was jede App über sich angibt
(Name der Datenbank, Passkey-Kennung, Format der Austauschdatei), steht in `web/src/app/config.ts` und darf
sich nie ändern.

`npm test` prüft zuerst, dass `src/shared/` zur Prüfsummen-Liste passt. Bei einer gewollten Änderung:
`node tools/shared.mjs stamp`, dann `node tools/shared.mjs sync ../notfall ../fristen …` in die anderen Apps
kopieren und dort jeweils testen.
