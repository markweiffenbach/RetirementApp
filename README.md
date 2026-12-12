# Rentenplanung – private App fürs iPhone

> Im selben Repository liegt auch die **Gesundheits-App** (Impfungen, Blutwerte, Vorsorge) – siehe
> [Gesundheit (PWA)](#gesundheit-pwa) weiter unten.

Es gibt zwei Varianten mit denselben Funktionen und demselben Rechenkern-Verhalten:

* **Web-App (PWA, empfohlen)** im Ordner `web/`: läuft in Safari bzw. als App auf dem Home-Bildschirm, offline, ohne
  Ablaufdatum und ohne Developer-Account. Siehe [Web-App](#web-app-pwa).
* **Native iOS-App** (SwiftUI): muss mit kostenloser Apple-ID alle 7 Tage neu aufgespielt werden.

Native iPhone-App (SwiftUI), die eure Excel-Rentenplanung als Datengrundlage nutzt und daraus
Dashboards, Simulationen und Analysen macht. Die App ist komplett **offline**: Die Excel-Datei wird
auf dem iPhone importiert und verlässt das Gerät nie.

> **Wichtig:** Dieses Repository enthält **keine** persönlichen Daten: keine Beträge, keine Namen,
> keine Vertragsnummern. Die Testdaten sind frei erfunden. `.gitignore` blockiert Excel-/CSV-Dateien.
> Für GitHub Pages (Web-App) muss das Repository öffentlich sein (oder GitHub Pro) – das ist unbedenklich,
> weil hier nur Programmcode liegt.

## Funktionen

| Reiter | Inhalt |
| --- | --- |
| **Übersicht** | Ampel „Plan trägt?“ und dein **Dashboard-Blatt** mit Kennzahl-Kacheln, wichtigsten Erkenntnissen und Diagrammen – immer mit den aktuellen Eingaben berechnet; geänderte Kacheln zeigen zusätzlich den Wert laut Datei |
| **Eingaben** | **Alle Eingaben aus dem Blatt „Eingaben“** zum Ändern (Auswahllisten, Prozent, Jahre, Beträge). Übersicht, Analysen und Jahre rechnen sofort mit den Formeln deiner Datei neu. Geänderte Eingaben bleiben auch nach einem Neustart erhalten; Stände lassen sich speichern. |
| **Analysen** | Dein **Monte-Carlo-Blatt** (1.000 Renditepfade, neu gerechnet), frühestes machbares Arbeitsende, alle Kombinationen Rente mit 63/67, Stresstest Börsencrash, gespeicherte Szenarien |
| **Jahre** | Jahr-für-Jahr-Tabelle aus dem Blatt „Simulation“ mit allen Spalten |
| **Daten** | Abgleich App ↔ Datei, Updates-Log, Anleitung, Change-Log, neue Version importieren, alles löschen |

### Diagramme

Die App liest die Diagramme direkt aus der Datei (Titel, Achsen, Farben, Strichart, gestapelte Balken,
zweite y-Achse) und zeichnet sie mit den selbst berechneten Werten nach – an der Stelle, an der sie auf
dem Blatt stehen. Antippen und Ziehen zeigt die Werte eines Jahres; der Pfeil oben rechts öffnet das
Diagramm im Vollbild (auch quer). Hast du Eingaben geändert, zeigen die Diagramme die Werte mit deinen Änderungen.

### Wie die App rechnet

Die App enthält **keinen nachgebauten Rechenweg** mehr. Sie liest beim Import **alle Formeln** der
Datei und rechnet sie selbst aus – mit einem eigenen Formel-Rechenkern (`Packages/RetirementCore`), der
die in der Datei verwendeten Funktionen beherrscht (z. B. `WENN`, `LET`, `SUMMENPRODUKT`, `MINWENNS`,
`INDEX`/`VERGLEICH`, `QUANTIL`, `TEXT`, Matrixformeln). Unter „Eingaben“ ersetzt die App einzelne
Eingabezellen und rechnet alles Abhängige neu – genau wie Google Sheets, wenn man dort einen Wert ändert.

Daraus folgt: **Änderungen am Modell in Google Sheets kommen nach dem nächsten Import automatisch in
der App an** – neue Spalten, neue Eingaben, neue Kennzahlen im Dashboard, neue Diagramme.

Beim Import rechnet die App jede Formelzelle nach und vergleicht das Ergebnis mit dem Wert, den Google
Sheets gespeichert hat (Reiter *Daten → „App rechnet genau wie die Datei“*). Mit der aktuellen Datei
stimmen alle rund 122.000 Formelzellen überein. Nutzt eine künftige Version eine Funktion, die die App
noch nicht kennt, zeigt dieser Abgleich genau an, welche Zellen betroffen sind.

Für Entwickler: `swift run -c release RetirementCheck <datei.xlsx> --details` macht denselben Abgleich
lokal am Mac (die Ausgabe bleibt auf dem Rechner).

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

1. Die Datei liegt bereits in deinem Google Drive (`Rentenplanung.xlsx`). Damit dein Partner bzw. deine Partnerin sie
   ebenfalls importieren kann, gib sie in Google Drive **nur für ihn** frei (nicht „Jeder mit dem Link“).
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

Die App liest jede .xlsx-Datei. Besonders nutzt sie diese Blätter, wenn es sie gibt:

| Blatt | Verwendung |
| --- | --- |
| **Eingaben** | Spalte B Beschriftung, C Wert, D Einheit, E Hinweis; Abschnittsnamen in Spalte A. Auswahllisten (Datenüberprüfung) werden zu Auswahlfeldern. |
| **Dashboard**, **Monte Carlo** | werden als Seiten dargestellt: Überschriften, Kachelreihen (Beschriftung / Wert / Erläuterung), Aufzählungen „▸ …“, Tabellen und Diagramme |
| **Simulation** | Jahr-für-Jahr-Tabelle (Kopfzeile mit „Jahr“) |
| **Updates-Log**, **Anleitung**, **Change-Log** | zum Nachlesen im Reiter „Daten“ |

Benannte Bereiche wie `WorkStopYear`, `ZielJahr`, `EndYear` und `RealReturn` nutzen die Analysen.

## Web-App (PWA)

Die Web-App (`web/`) ist ein Nachbau der iOS-App in TypeScript: gleicher Formel-Rechenkern (liest alle Formeln der
.xlsx und rechnet sie selbst), gleiche Reiter (Übersicht, Eingaben, Analysen, Jahre, Daten), gleiche Analysen.
Mit der aktuellen Datei stimmen alle rund 122.000 Formelzellen mit Google Sheets überein (Reiter *Daten*).

**Datenschutz**

* Gehostet werden nur die Programmdateien (GitHub Pages). Die Excel-Datei wird auf dem Gerät gewählt und verlässt es nie.
  Die Seite verbietet per Content-Security-Policy jede Netzwerkverbindung (`connect-src 'none'`).
* Gespeichert wird in IndexedDB, verschlüsselt mit AES-256-GCM. Der Schlüssel wird mit **Face ID** entsperrt (Passkey mit
  WebAuthn-Erweiterung PRF, ab iOS 18) oder alternativ mit einem **Passwort** (PBKDF2, 600.000 Runden).
* Beim Verlassen der App wird sofort gesperrt: Schlüssel und entschlüsselte Daten werden aus dem Speicher entfernt,
  im App-Umschalter ist nichts zu sehen.
* Offline-fähig über einen Service Worker, der nur die Programmdateien zwischenspeichert.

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
```

**Veröffentlichen:** Der Workflow `.github/workflows/pages.yml` baut bei jedem Push und veröffentlicht über GitHub Pages
(Einstellungen → Pages → Source: *GitHub Actions*). GitHub Pages braucht ein öffentliches Repository oder GitHub Pro.

## Gesundheit (PWA)

Zweite Web-App im Ordner `health/`, gebaut wie die Renten-Web-App: Impfungen, Blut- und Messwerte sowie
Vorsorgeuntersuchungen für mehrere Personen erfassen, verständlich auswerten und aktualisieren.

| Reiter | Inhalt |
| --- | --- |
| **Übersicht** | je Person: Impfstatus, Vorsorge, letzter Laborbefund, Blutdruck/Gewicht/BMI und eine Liste „Zu erledigen“ |
| **Impfungen** | Status je Krankheit nach den STIKO-Empfehlungen für Erwachsene (fällig, bald fällig, aktuell, geplant), mit Erklärung und allen eingetragenen Impfungen; Kombinationsimpfstoffe zählen für alle enthaltenen Krankheiten |
| **Werte** | aktuelle Blut- und Messwerte mit Bewertung, Bereichsbalken, Verlauf als Diagramm und Erklärung „Was bedeutet der Wert?“; Befunde als Ganzes; Erfassung von Hand, mit Vorlagen (Check-up, Blutbild) oder **aus einem Foto des Befunds** (Live Text kopieren → einfügen → „Werte erkennen“) |
| **Vorsorge** | Check-up, Hautkrebs-Screening, Darmkrebs-Vorsorge, Prostata/Mammographie usw. mit Fälligkeit; ärztlich empfohlene Termine haben Vorrang |
| **Daten** | Personen (Geburtsdatum, Geschlecht für Referenzbereiche, Größe für BMI, besondere Umstände), Austausch, Datenschutz, Hinweise |

**Excel-Import (wie bei der Renten-App):** *Daten → Aus Excel-Datei übernehmen* liest eine .xlsx-Datei, z. B. `Gesundheit.xlsx`
aus Google Drive (Dateien-App → Durchsuchen → Drive). Erkannt werden die Blätter **Personen** (Name, Geburtsdatum, Geschlecht,
Größe, ja/nein für chronische Erkrankung, FSME-Gebiet, Fernreisen), **Impfungen** (Person, Datum, Impfung gegen, Impfstoff, Charge,
Arzt/Ort, Hinweis), **Blutwerte** (Person, Datum, Wert, Ergebnis, Einheit, Referenz von/bis, Labor, Hinweis – eine Zeile je Wert)
und **Vorsorge** (Person, Datum, Untersuchung, Ergebnis, nächster Termin, Hinweis). Spaltenreihenfolge und Überschriftenzeile sind frei.
Die App zeigt vorher, was neu, geändert oder entfernt wird. Jede Zeile bekommt eine feste ID – erneutes Übernehmen erzeugt keine
Doppelungen, in der Datei gelöschte Zeilen verschwinden auch in der App, direkt in der App erfasste Einträge bleiben unberührt
(`health/src/core/xlsximport.ts`). Die Datei wird nur auf dem iPhone gelesen.

**Bewertung:** Steht ein Referenzbereich auf dem Befund, nutzt die App diesen; sonst übliche Richtwerte (`health/src/core/analytes.ts`).
Für Blutdruck, Blutzucker, HbA1c, Cholesterin, Vitamin D, eGFR, BMI gelten medizinische Stufen. Gängige Einheiten werden
umgerechnet (z. B. mmol/l ↔ mg/dl). Impfregeln: `health/src/core/vaccines.ts`, Vorsorge: `health/src/core/checkups.ts`.
Die App ersetzt keine ärztliche Beratung.

**Datenschutz** – wie bei der Renten-App:

* Kein Server, keine Cloud, kein Tracking; Content-Security-Policy `connect-src 'none'`.
* Gespeichert in IndexedDB, verschlüsselt mit AES-256-GCM; entsperrt mit **Face ID** (Passkey/PRF) oder Passwort.
  Beim Verlassen sofort gesperrt, Sichtschutz im App-Umschalter.
* **Austausch zwischen den beiden iPhones** ohne Server: *Daten → Austausch* erzeugt eine mit einem gemeinsamen
  Austausch-Passwort verschlüsselte Datei (AES-256-GCM, PBKDF2 mit 600.000 Runden), die per **AirDrop** direkt ans andere
  iPhone geht. Beim Empfangen werden beide Stände zusammengeführt (neuere Änderung gewinnt, Löschungen werden übertragen).
  So haben beide jederzeit Zugriff auf alle Daten, und jedes iPhone hat eine vollständige Kopie.

**Einrichten:** In Safari `https://markweiffenbach.github.io/RetirementApp/gesundheit/` öffnen → Teilen → **Zum Home-Bildschirm**
→ App öffnen → *Mit Face ID schützen*. Auf dem ersten iPhone die Personen anlegen; auf dem zweiten iPhone stattdessen
„Daten vom anderen iPhone übernehmen“ wählen. (Erscheint beim allerersten Aufruf in Safari die Renten-App, einmal neu laden.)

**Entwicklung**

```bash
cd health
npm ci
npm test            # Rechenkern-Tests (nur erfundene Daten)
npm run build       # baut nach health/dist
```

Der Pages-Workflow baut beide Apps und legt die Gesundheits-App unter `gesundheit/` ab.
