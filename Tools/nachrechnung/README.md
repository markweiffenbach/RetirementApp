# Nachrechnung

Eine zweite, unabhängige Fassung des Rechenwegs der App in Python. Sie liest – wie die App – nur die benannten
Zellen einer exportierten Rentenplanung und rechnet daraus Jahr für Jahr.

Wozu:

- **Die Tests des Rechenkerns bekommen ihre Sollwerte von hier.** `ParityTests.swift` vergleicht je Jahr das Depot
  sowie Steuern und Summen, die Swift rechnet, mit dem, was Python für dieselben erfundenen Eingaben rechnet.
- **Eine echte Datei lässt sich ohne Mac gegen den Rechenweg prüfen.** Stimmt die Nachrechnung mit dem Blatt
  „Simulation“ überein und sind die Tests grün, rechnet auch die App wie die Tabelle.

| Datei | Zweck |
|---|---|
| `nachrechnung.py` | der Rechenweg (Gegenstück zu `Scenario.swift` und `Simulator.swift`) |
| `testdaten.py` | erfundene Eingaben – einzige Quelle für `Fixtures.swift` |
| `tests_erzeugen.py` | schreibt `Fixtures.swift` und `ParityTests.swift` neu |
| `tabelle_pruefen.py` | vergleicht die Nachrechnung mit dem Blatt „Simulation“ einer exportierten Datei |

## Verwendung

```bash
pip install openpyxl                                          # einmalig, nur für tabelle_pruefen.py
python3 Tools/nachrechnung/tabelle_pruefen.py ~/Downloads/Rentenplanung.xlsx
python3 Tools/nachrechnung/tests_erzeugen.py                  # danach: cd Packages/RetirementCore && swift test
```

## Wenn sich der Rechenweg ändert

1. Tabelle ändern (Blatt „Simulation“ und „Berechnung“).
2. Dieselbe Änderung in `nachrechnung.py` nachziehen, bis `tabelle_pruefen.py` wieder Übereinstimmung meldet.
3. Dieselbe Änderung in Swift nachziehen. Kommt eine neue benannte Zelle hinzu, auch in `testdaten.py` eintragen.
4. `tests_erzeugen.py` ausführen und `swift test` laufen lassen.

## Datenschutz

Die exportierte Datei enthält eure Zahlen. Sie gehört nicht ins Repository – außerhalb ablegen. Die Skripte
enthalten keine persönlichen Werte; `*.xlsx` steht zusätzlich in der `.gitignore`.
