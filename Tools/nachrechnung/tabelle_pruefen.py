"""Prüft, ob die Nachrechnung (und damit der Rechenweg der App) mit dem Blatt „Simulation“ einer Datei übereinstimmt.

Aufruf:  python3 Tools/nachrechnung/tabelle_pruefen.py /pfad/zur/Rentenplanung.xlsx

Die Datei ist ein Export der Tabelle (Datei → Herunterladen → Microsoft Excel). Sie enthält persönliche Zahlen und
gehört nicht ins Repository – außerhalb ablegen (``*.xlsx`` steht zusätzlich in der .gitignore).
Verglichen werden alle Jahre und die Spalten, die auch die App anzeigt; die Spalten werden über ihre Kopfzeile gefunden.
"""
import os
import sys

import openpyxl

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import nachrechnung as app  # noqa: E402

# Wert der Nachrechnung → Kopfzeile der Spalte im Blatt „Simulation“ ({A}, {B} = Namen der beiden Personen)
SPALTEN = {
    'salary': 'Gehalt netto (beide)',
    'azkGross': 'Zeitwertkonto brutto',
    'pensionsAGross': 'Renten {A} brutto',
    'pensionsBGross': 'Renten {B} brutto',
    'lumpsGross': 'Einmalzahlungen brutto',
    'pkvSubsidy': 'DRV-Zuschuss zur PKV',
    'incomeTax': 'Zusätzliche Steuer (ESt + Soli)',
    'socialContributions': 'Sozialabgaben Zeitwertkonto',
    'income': 'Einnahmen netto',
    'spending': 'Ausgaben',
    'deposit': 'Einzahlung ins Depot',
    'withdrawal': 'Entnahme netto',
    'beginCapital': 'Depot Jahresanfang',
    'costBasis': 'Einstand Jahresanfang',
    'gainRatio': 'Gewinnanteil',
    'requiredGross': 'Entnahme brutto (inkl. Abgeltungsteuer)',
    'endCapital': 'Depot Jahresende (heutige €)',
    'azk': 'Zeitwertkonto netto',
    'pensionsA': 'Renten {A} netto',
    'pensionsB': 'Renten {B} netto',
    'oneOffPayments': 'Einmalzahlungen netto',
}
WEITERE = {'nominal': 'Depot Jahresende (nominal)', 'pkvA': 'PKV {A}', 'pkvB': 'PKV {B}'}
TOLERANZ = 0.005  # Euro


def main(path):
    named, ranges = app.read_named(path)
    person_a, person_b = app.detect_persons(named)
    m = app.model_inputs(named, ranges, person_a, person_b, app.read_updates(path))
    s = app.base_scenario(m)
    rows, _ = app.run(m, s)

    ws = openpyxl.load_workbook(path, data_only=True)['Simulation']
    kopf = {str(ws.cell(1, c).value).strip(): c for c in range(1, ws.max_column + 1) if ws.cell(1, c).value is not None}

    def spalte(vorlage):
        titel = vorlage.replace('{A}', person_a).replace('{B}', person_b)
        if titel not in kopf:
            sys.exit(f'Spalte „{titel}“ fehlt im Blatt „Simulation“ – Kopfzeile geändert? Dann SPALTEN in diesem Skript anpassen.')
        return kopf[titel]

    spalten = {key: spalte(titel) for key, titel in SPALTEN.items()}
    weitere = {key: spalte(titel) for key, titel in WEITERE.items()}

    groesste = {}

    def merke(key, jahr, tabelle, rechnung):
        abweichung = abs(tabelle - rechnung) if isinstance(tabelle, (int, float)) else float('inf')
        if abweichung > groesste.get(key, (0,))[0]:
            groesste[key] = (abweichung, jahr, tabelle, rechnung)

    for k, r in enumerate(rows):
        zeile = k + 2
        if ws.cell(zeile, 1).value != r['year']:
            sys.exit(f'Zeile {zeile}: Jahr {ws.cell(zeile, 1).value} in der Tabelle, {r["year"]} in der Nachrechnung.')
        for key, c in spalten.items():
            merke(key, r['year'], ws.cell(zeile, c).value, r[key])
        merke('nominal', r['year'], ws.cell(zeile, weitere['nominal']).value, r['endCapital'] * r['nominalCapitalFactor'])
        pkv = (ws.cell(zeile, weitere['pkvA']).value or 0) + (ws.cell(zeile, weitere['pkvB']).value or 0)
        merke('pkv', r['year'], pkv, r['pkvPremiums'])

    abweichend = {key: wert for key, wert in groesste.items() if wert[0] > TOLERANZ}
    print(f'{len(rows)} Jahre ({rows[0]["year"]}–{rows[-1]["year"]}), {len(spalten) + 2} Spalten verglichen.')
    print(f'Größte Abweichung beim Depot am Jahresende: {groesste.get("endCapital", (0,))[0]:.4f} €')
    if abweichend:
        print(f'{len(abweichend)} Spalten weichen um mehr als {TOLERANZ} € ab:')
        for key, (abweichung, jahr, tabelle, rechnung) in abweichend.items():
            print(f'  {key}: {abweichung:.4f} € im Jahr {jahr} (Tabelle {tabelle}, Nachrechnung {rechnung})')
        return 1
    print('Nachrechnung und Tabelle stimmen überein.')
    return 0


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1]))
