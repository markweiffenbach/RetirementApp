# Erzeugt die erfundene Test-Arbeitsmappe beispiel.xlsx (keine echten Daten).
# Aufruf: python3 beispiel.py && soffice --headless --convert-to xlsx:"Calc MS Excel 2007 XML" --outdir out roh.xlsx && mv out/roh.xlsx beispiel.xlsx
# LibreOffice rechnet dabei alle Formeln und speichert die Ergebnisse – die Tests vergleichen die App damit.
import openpyxl
from openpyxl.worksheet.datavalidation import DataValidation
from openpyxl.workbook.defined_name import DefinedName

wb = openpyxl.Workbook()
e = wb.active
e.title = 'Eingaben'
e.append(['Bereich', 'Parameter', 'Wert', 'Einheit', 'Hinweis'])
rows = [
    ['Zentrale Annahmen', 'Arbeitsende (Jahr)', 2032, '', 'Letztes Arbeitsjahr'],
    ['', 'Rendite Depot', 0.05, '%', 'Jährliche Rendite vor Inflation'],
    ['', 'Inflation', 0.02, '%', ''],
    ['', 'Depot heute', 250000, '€', ''],
    ['', 'Ausgaben pro Jahr', 36000, '€', ''],
    ['Rente', 'Rente ab', 'mit 67', '', 'Auswahl'],
    ['', 'Rente pro Jahr', 24000, '€', ''],
    ['', 'Geburtsjahr', 1970, '', 'Feste Angabe'],
]
for r in rows:
    e.append(r)
e['C3'].number_format = '0.0%'
e['C4'].number_format = '0.0%'
dv = DataValidation(type='list', formula1='"mit 63,mit 67"', allow_blank=False)
e.add_data_validation(dv)
dv.add('C7')
wb.defined_names['WorkStopYear'] = DefinedName('WorkStopYear', attr_text='Eingaben!$C$2')
wb.defined_names['RealReturn'] = DefinedName('RealReturn', attr_text='Rechnung!$B$2')

r = wb.create_sheet('Rechnung')
calc = [
    ('Rentenbeginn', '=C8+IF(Eingaben!C7="mit 63",63,67)'.replace('C8', 'Eingaben!C9')),
    ('Reale Rendite', '=(1+Eingaben!C3)/(1+Eingaben!C4)-1'),
    ('Jahre bis Arbeitsende', '=MAX(0,WorkStopYear-2026)'),
    ('Depot bei Arbeitsende', '=ROUND(Eingaben!C5*(1+Eingaben!C3)^B3,2)'),
    ('Lücke pro Jahr', '=MAX(0,Eingaben!C6-IF(B1<=WorkStopYear,Eingaben!C8,0))'),
    ('Text', '=TEXT(B5,"0")&" € bei "&Eingaben!C7'),
    ('Summe Simulation', '=SUM(Simulation!C2:C11)'),
    ('Jahre mit Lücke', '=COUNTIF(Simulation!C2:C11,">0")'),
    ('Erstes Jahr leer', '=IFERROR(INDEX(Simulation!A2:A11,MATCH(0,Simulation!D2:D11,0)),"nie")'),
    ('Durchschnitt', '=AVERAGE(Simulation!D2:D11)'),
    ('Minimum ab 2030', '=_xlfn.MINIFS(Simulation!D2:D11,Simulation!A2:A11,">=2030")'),
    ('Summenprodukt', '=SUMPRODUCT((Simulation!A2:A11>=2030)*Simulation!C2:C11)'),
    ('Nachschlagen', '=VLOOKUP(2031,Simulation!A2:D11,4,FALSE)'),
    ('Quantil', '=PERCENTILE(Simulation!D2:D11,0.1)'),
    ('Datum', '=DATE(B1,1,1)'),
    ('Jahr', '=YEAR(B15)+0'),
    ('Und/Oder', '=AND(B3>0,OR(Eingaben!C7="mit 63",B2>0))'),
    ('Rundung', '=ROUNDUP(B4/7,-2)+ROUNDDOWN(B2*100,1)'),
    ('Bedingte Summe', '=SUMIFS(Simulation!C2:C11,Simulation!A2:A11,">=2034",Simulation!B2:B11,"<66")'),
    ('Monat', '=MONTH(EDATE(B15,14))+MOD(B1,7)+INT(SQRT(B4))'),
]
for i, (label, f) in enumerate(calc, start=1):
    r.cell(i, 1, label)
    r.cell(i, 2, f)

s = wb.create_sheet('Simulation')
s.append(['Jahr', 'Alter', 'Lücke', 'Depot Ende'])
for i in range(10):
    row = i + 2
    s.cell(row, 1, f'=2027+{i}')
    s.cell(row, 2, f'=A{row}-Eingaben!$C$9')
    s.cell(row, 3, f'=IF(A{row}>WorkStopYear,Eingaben!$C$6-IF(A{row}>=Rechnung!$B$1,Eingaben!$C$8,0),0)')
    prev = 'Eingaben!$C$5' if row == 2 else f'D{row - 1}'
    s.cell(row, 4, f'=MAX(0,ROUND({prev}*(1+Eingaben!$C$3)-C{row},2))')
wb.save('roh.xlsx')
