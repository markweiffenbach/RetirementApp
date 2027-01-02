# Erzeugt die erfundene Beispiel-Rentenplanung plan.xlsx (keine echten Daten) für die Analysen: Dashboard, Monte Carlo, Zieljahr.
# Aufruf: python3 plan.py   (nur Standardbibliothek)
# Die Ergebnisse der Formeln rechnet dieses Skript unabhängig von der App aus und speichert sie mit –
# der Test „App rechnet jede Formel wie die Datei“ vergleicht beide Rechenwege.
import random
import zipfile
from xml.sax.saxutils import escape

START, END, PATHS = 2027, 2070, 30
E = {  # Zeile im Blatt „Eingaben“: Bereich, Parameter, Wert, Einheit, Hinweis, Format
    2: ('Zentrale Annahmen', 'Arbeitsende (Jahr)', 2032, '', 'Letztes Arbeitsjahr', 0),
    3: ('', 'Zielalter', 92, 'Jahre', 'So lange soll das Geld reichen', 0),
    4: ('', 'Rendite vor Inflation', 0.05, '%', '', 2),
    5: ('', 'Inflation', 0.02, '%', '', 2),
    6: ('', 'Ausgaben pro Jahr', 40000, '€', 'In heutigen Euro', 1),
    7: ('Vermögen', 'Depot heute', 400000, '€', '', 1),
    8: ('', 'Sparrate pro Jahr', 12000, '€', '', 1),
    9: ('', 'Haus verkaufen?', 'Nein', '', '', 0),
    10: ('', 'Erlös Hausverkauf', 150000, '€', 'Im Jahr 2040', 1),
    11: ('Rente', 'Geburtsjahr Alex', 1970, '', 'Feste Angabe', 0),
    12: ('', 'Rente Alex: Beginn mit', '67 (ohne Abschlag)', '', '', 0),
    13: ('', 'Rente pro Jahr (netto)', 21000, '€', 'Ohne Abschlag', 1),
}
v = {row: x[2] for row, x in E.items()}

sheets = []  # (Name, {(Zeile, Spalte): (Formel | None, Wert, Format)}, Zusatz-XML)
def letters(c):
    s = ''
    while c:
        c, r = divmod(c - 1, 26)
        s = chr(65 + r) + s
    return s

eing = {(1, i + 1): (None, t, 3) for i, t in enumerate(['Bereich', 'Parameter', 'Wert', 'Einheit', 'Hinweis'])}
for row, (area, label, value, unit, hint, style) in E.items():
    for col, x, st in [(1, area, 0), (2, label, 0), (3, value, style), (4, unit, 0), (5, hint, 0)]:
        if x != '':
            eing[(row, col)] = (None, x, st)
sheets.append(('Eingaben', eing, '<dataValidations count="2"><dataValidation type="list" sqref="C12"><formula1>"63 (mit Abschlag),67 (ohne Abschlag)"</formula1></dataValidation>'
               '<dataValidation type="list" sqref="C9"><formula1>"Ja,Nein"</formula1></dataValidation></dataValidations>'))

real = (1 + v[4]) / (1 + v[5]) - 1
early = v[12].startswith('63')
pension_year = v[11] + (63 if early else 67)
target = v[11] + v[3]
pension = v[13] * (0.856 if early else 1)
sheets.append(('Berechnung', {
    (1, 1): (None, 'Startjahr', 0), (1, 2): (None, START, 0),
    (2, 1): (None, 'Reale Rendite', 0), (2, 2): ('(1+Eingaben!C4)/(1+Eingaben!C5)-1', real, 2),
    (3, 1): (None, 'Rentenbeginn', 0), (3, 2): ('Eingaben!C11+IF(LEFT(Eingaben!C12,2)="63",63,67)', pension_year, 0),
    (4, 1): (None, 'Zieljahr', 0), (4, 2): ('Eingaben!C11+Eingaben!C3', target, 0),
    (5, 1): (None, 'Rente netto', 0), (5, 2): ('Eingaben!C13*IF(Eingaben!C12="63 (mit Abschlag)",0.856,1)', pension, 1),
    (6, 1): (None, 'Letztes Planjahr', 0), (6, 2): (None, END, 0),
}, ''))

sim = {(1, i + 1): (None, t, 3) for i, t in enumerate(
    ['Jahr', 'Alter Alex', 'Ausgaben', 'Renten Alex netto', 'Einzahlung', 'Einmalzahlungen netto', 'Entnahme netto', 'Depot Jahresende (heutige €)', 'Depot Jahresende (nominal)'])}
depot, rows = v[7], []
for i, year in enumerate(range(START, END + 1)):
    r = i + 2
    need = v[6] if year > v[2] else 0
    pens = pension if year >= pension_year else 0
    save = 0 if year > v[2] else v[8]
    lump = v[10] if v[9] == 'Ja' and year == 2040 else 0
    take = max(0, need - pens)
    prev = 'Eingaben!$C$7' if i == 0 else f'H{r - 1}'
    depot = max(0, depot * (1 + real) + save + lump - take)
    rows.append((year, save, lump, take, depot))
    for c, (f, x, st) in enumerate([
        (f'StartYear+{i}', year, 0), (f'A{r}-Eingaben!$C$11', year - v[11], 0),
        (f'IF(A{r}>WorkStopYear,Eingaben!$C$6,0)', need, 1), (f'IF(A{r}>=Berechnung!$B$3,Berechnung!$B$5,0)', pens, 1),
        (f'IF(A{r}>WorkStopYear,0,Eingaben!$C$8)', save, 1), (f'IF(AND(Eingaben!$C$9="Ja",A{r}=2040),Eingaben!$C$10,0)', lump, 1),
        (f'MAX(0,C{r}-D{r})', take, 1), (f'MAX(0,{prev}*(1+RealReturn)+E{r}+F{r}-G{r})', depot, 1),
        (f'H{r}*(1+Eingaben!$C$5)^(A{r}-StartYear+1)', depot * (1 + v[5]) ** (i + 1), 1)], start=1):
        sim[(r, c)] = (f, x, st)
sheets.append(('Simulation', sim, ''))

random.seed(7)
last = len(rows) + 1
noise = {(1, 1): (None, 'Abweichung der Rendite je Jahr und Pfad (erfunden)', 0)}
paths = {(1, 1): (None, 'Jahr', 3)}
state = [v[7]] * PATHS
values = []
for i, (year, save, lump, take, _) in enumerate(rows):
    r = i + 2
    paths[(r, 1)] = (f'Simulation!A{r}', year, 0)
    for p in range(PATHS):
        c = letters(p + 2)
        z = round(random.gauss(0, 0.12), 4)
        noise[(r, p + 2)] = (None, z, 0)
        state[p] = max(0, state[p] * (1 + real + z) + save + lump - take)
        prev = 'Eingaben!$C$7' if i == 0 else f'{c}{r - 1}'
        paths[(r, p + 2)] = (f"MAX(0,{prev}*(1+RealReturn+Zufall!{c}{r})+Simulation!$E{r}+Simulation!$F{r}-Simulation!$G{r})", state[p], 1)
    values.append(sorted(state))
sheets += [('Zufall', noise, ''), ('MC-Pfade', paths, '')]
end = letters(PATHS + 1)

def quantile(xs, q):
    x = q * (len(xs) - 1)
    i = int(x)
    return xs[i] + (xs[min(i + 1, len(xs) - 1)] - xs[i]) * (x - i)

mc = {(1, 1): (None, 'Monte Carlo (30 erfundene Pfade)', 3)}
for c, t in enumerate(['Jahr', 'Schlechteste 10 %', '25 %', 'Median', '75 %', 'Beste 10 %', 'Feste Rendite'], start=1):
    mc[(3, c)] = (None, t, 3)
for i, (year, *_, d) in enumerate(rows):
    if year > target:
        break
    r = i + 4
    mc[(r, 1)] = (f'Simulation!A{i + 2}', year, 0)
    for c, q in enumerate([0.1, 0.25, 0.5, 0.75, 0.9], start=2):
        mc[(r, c)] = (f"PERCENTILE('MC-Pfade'!B{i + 2}:{end}{i + 2},{q})", quantile(values[i], q), 1)
    mc[(r, 7)] = (f'Simulation!H{i + 2}', d, 1)
sheets.append(('Monte Carlo', mc, ''))

at_target = next(d for y, *_, d in rows if y == target)
success = sum(1 for x in values[target - START] if x > 0) / PATHS
at_stop = next(d for y, *_, d in rows if y == v[2])
sheets.append(('Dashboard', {
    (1, 1): (None, 'Rentenplanung (erfundenes Beispiel)', 3),
    (3, 1): (None, '1 · AUF EINEN BLICK', 3),
    (4, 1): (None, 'Depot bei Arbeitsende', 0), (4, 3): (None, 'Depot im Zieljahr', 0), (4, 5): (None, 'Erfolgswahrscheinlichkeit Monte Carlo', 0),
    (5, 1): (f'INDEX(Simulation!H2:H{last},MATCH(WorkStopYear,Simulation!A2:A{last},0))', at_stop, 1),
    (5, 3): (f'SUMIFS(Simulation!H2:H{last},Simulation!A2:A{last},ZielJahr)', at_target, 1),
    (5, 5): (f"SUMPRODUCT(('MC-Pfade'!A2:A{last}=ZielJahr)*('MC-Pfade'!B2:{end}{last}>0))/{PATHS}", success, 4),
    (6, 1): (None, 'heutige €', 0), (6, 3): (None, 'heutige €, feste Rendite', 0), (6, 5): (None, 'Anteil der Pfade, die reichen', 0),
}, ''))

names = {'StartYear': 'Berechnung!$B$1', 'WorkStopYear': 'Eingaben!$C$2', 'RealReturn': 'Berechnung!$B$2', 'ZielJahr': 'Berechnung!$B$4', 'EndYear': 'Berechnung!$B$6'}

def cell_xml(row, col, f, x, style):
    ref, st = f'{letters(col)}{row}', f' s="{style}"' if style else ''
    formula = f'<f>{escape(f)}</f>' if f else ''
    if isinstance(x, str):
        return f'<c r="{ref}"{st} t="str">{formula}<v>{escape(x)}</v></c>' if f else f'<c r="{ref}"{st} t="inlineStr"><is><t>{escape(x)}</t></is></c>'
    return f'<c r="{ref}"{st}>{formula}<v>{x!r}</v></c>'

NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'
REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
PKG = 'http://schemas.openxmlformats.org/package/2006'
HEAD = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
files = {
    '[Content_Types].xml': f'<Types xmlns="{PKG}/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
        + ''.join(f'<Override PartName="/xl/worksheets/sheet{i}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>' for i in range(1, len(sheets) + 1)) + '</Types>',
    '_rels/.rels': f'<Relationships xmlns="{PKG}/relationships"><Relationship Id="rId1" Type="{REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>',
    'xl/workbook.xml': f'<workbook xmlns="{NS}" xmlns:r="{REL}"><sheets>' + ''.join(f'<sheet name="{n}" sheetId="{i}" r:id="rId{i}"/>' for i, (n, _, _) in enumerate(sheets, 1))
        + '</sheets><definedNames>' + ''.join(f'<definedName name="{n}">{t}</definedName>' for n, t in sorted(names.items())) + '</definedNames></workbook>',
    'xl/_rels/workbook.xml.rels': f'<Relationships xmlns="{PKG}/relationships">' + ''.join(f'<Relationship Id="rId{i}" Type="{REL}/worksheet" Target="worksheets/sheet{i}.xml"/>' for i in range(1, len(sheets) + 1))
        + f'<Relationship Id="rId{len(sheets) + 1}" Type="{REL}/styles" Target="styles.xml"/></Relationships>',
    'xl/styles.xml': f'<styleSheet xmlns="{NS}"><numFmts count="2"><numFmt numFmtId="164" formatCode="#,##0&quot; €&quot;"/><numFmt numFmtId="165" formatCode="0.0%"/></numFmts>'
        '<fonts count="2"><font><sz val="10"/><name val="Arial"/></font><font><b/><sz val="12"/><name val="Arial"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>'
        '<borders count="1"><border/></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="5">'
        + ''.join(f'<xf numFmtId="{n}" fontId="{f}" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1"/>' for n, f in [(0, 0), (164, 0), (165, 0), (0, 1), (9, 0)]) + '</cellXfs></styleSheet>',
}
for i, (_, cells, extra) in enumerate(sheets, 1):
    data = ''
    for row in sorted({r for r, _ in cells}):
        data += f'<row r="{row}">' + ''.join(cell_xml(row, c, *cells[(row, c)]) for c in sorted(c for r, c in cells if r == row)) + '</row>'
    files[f'xl/worksheets/sheet{i}.xml'] = f'<worksheet xmlns="{NS}"><sheetData>{data}</sheetData>{extra}</worksheet>'
with zipfile.ZipFile('plan.xlsx', 'w', zipfile.ZIP_DEFLATED) as z:
    for name, text in files.items():
        z.writestr(zipfile.ZipInfo(name, (2026, 12, 1, 0, 0, 0)), HEAD + text, zipfile.ZIP_DEFLATED)
print(f'Depot {target}: {at_target:,.0f} · Erfolg {success:.0%}')
