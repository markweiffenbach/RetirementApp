"""Erzeugt ``Fixtures.swift`` und ``ParityTests.swift`` aus ``testdaten.py`` und der Nachrechnung in ``nachrechnung.py``.

Aufruf (im Ordner des Repositorys):  python3 Tools/nachrechnung/tests_erzeugen.py
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import nachrechnung as app  # noqa: E402
import testdaten as fx  # noqa: E402

OUT = os.path.normpath(os.path.join(HERE, '..', '..', 'Packages', 'RetirementCore', 'Tests', 'RetirementCoreTests'))


def sw(v):
    if isinstance(v, bool): return 'true' if v else 'false'
    if isinstance(v, int): return f'{v:_}' if abs(v) >= 10000 else str(v)
    return repr(float(v))


# ---------------------------------------------------------------- Fixtures.swift
lines = []
items = [f'"{k}": {sw(v)}' for k, v in fx.NUM.items()]
cur = '            '
for it in items:
    if len(cur) + len(it) + 2 > 118:
        lines.append(cur.rstrip()); cur = '            '
    cur += it + ', '
lines.append(cur.rstrip().rstrip(','))
numbers = '\n'.join(lines)
texts = '\n'.join(f'        result["{k}"] = .string("{v}")' for k, v in fx.TXT.items())
flows = ', '.join(f'{y}: {sw(v)}' for y, v in fx.EXTRA_FLOWS.items())
fixtures = '''import Foundation
import ZIPFoundation
@testable import RetirementCore

/// Rein synthetische Testdaten – haben nichts mit echten Finanzdaten zu tun.
/// Erzeugt von `Tools/nachrechnung/tests_erzeugen.py` aus `testdaten.py` – nicht von Hand ändern.
enum Fixtures {
    static let personA = "Alex"
    static let personB = "Kim"

    /// Versicherungs-Mehrbeiträge (negativ = Ausgabe) für Tests, die feste Zahlungen je Jahr brauchen.
    static let extraFlows: [Int: Double] = [%(flows)s]

    static func parameters(overrides: [String: CellValue] = [:]) -> [String: CellValue] {
        // Tarif: öffentliche Werte §32a EStG 2026. Die drei letzten Namen dienen nur der Personenerkennung.
        let numbers: [String: Double] = [
%(numbers)s
        ]
        var result = numbers.mapValues { CellValue.number($0) }
%(texts)s
        for (key, value) in overrides { result[key] = value }
        return result
    }

    static func plan(overrides: [String: CellValue] = [:], excelCapital: [Int: Double] = [:],
                     extraFlows: [Int: Double] = [:], updatesLog: [UpdateLogEntry] = []) -> PlanData {
        PlanData(personA: personA, personB: personB, parameters: parameters(overrides: overrides), inputs: [],
                 updatesLog: updatesLog, excelRealCapital: excelCapital, extraFlows: extraFlows,
                 importedAt: Date(timeIntervalSince1970: 0))
    }

    static func inputs(overrides: [String: CellValue] = [:], extraFlows: [Int: Double] = [:],
                       updatesLog: [UpdateLogEntry] = []) throws -> ModelInputs {
        try ModelInputs(plan: plan(overrides: overrides, extraFlows: extraFlows, updatesLog: updatesLog))
    }

    /// Updates-Log-Eintrag mit Datum (UTC), z. B. ein neuer PKV-Beitrag.
    static func update(_ parameter: String, year: Int, month: Int, day: Int, value: Double, row: Int = 5) -> UpdateLogEntry {
        let date = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(identifier: "UTC"),
                                  year: year, month: month, day: day).date!
        return UpdateLogEntry(row: row, date: date, parameter: parameter, value: value, source: "", note: "", isActive: false)
    }

    // MARK: - Synthetische .xlsx-Datei

    /// Kleinste Arbeitsmappe im Aufbau der Tabelle: Blatt „Berechnung“ mit benannten Zellen, „Updates-Log“
    /// und „Simulation“ mit der Spalte „Depot Jahresende (heutige €)“.
    static func xlsx(parameters: [String: CellValue]) throws -> Data {
        let sortedNames = parameters.keys.sorted()
        var sharedStrings: [String] = []
        func stringIndex(_ text: String) -> Int {
            if let index = sharedStrings.firstIndex(of: text) { return index }
            sharedStrings.append(text)
            return sharedStrings.count - 1
        }

        var valueRows = ""
        var definedNames = ""
        for (index, name) in sortedNames.enumerated() {
            let row = index + 2
            let cell: String
            switch parameters[name]! {
            case .number(let value): cell = "<c r=\\"C\\(row)\\"><f>1+1</f><v>\\(value)</v></c>"
            case .string(let text): cell = "<c r=\\"C\\(row)\\" t=\\"str\\"><f>X</f><v>\\(text)</v></c>"
            case .bool(let flag): cell = "<c r=\\"C\\(row)\\" t=\\"b\\"><v>\\(flag ? 1 : 0)</v></c>"
            case .error(let code): cell = "<c r=\\"C\\(row)\\" t=\\"e\\"><v>\\(code)</v></c>"
            }
            valueRows += "<row r=\\"\\(row)\\"><c r=\\"B\\(row)\\" t=\\"s\\"><v>\\(stringIndex(name))</v></c>\\(cell)</row>"
            definedNames += "<definedName name=\\"\\(name)\\">Berechnung!$C$\\(row)</definedName>"
        }

        // Updates-Log: zwei Einträge für denselben Parameter, der neuere ist aktiv
        let log = """
        <row r="5"><c r="A5"><v>45658</v></c><c r="B5" t="s"><v>\\(stringIndex("InitialCapital"))</v></c><c r="C5"><v>150000</v></c></row>
        <row r="6"><c r="A6"><v>46000</v></c><c r="B6" t="inlineStr"><is><t>InitialCapital</t></is></c><c r="C6"><v>200000</v></c></row>
        """

        // Simulation: Jahr in Spalte A, das Depot steht weit rechts und wird über die Kopfzeile gefunden.
        // Die nominale Spalte daneben darf nicht verwechselt werden; Zeilen nach dem Endjahr sind leer ("").
        func text(_ address: String, _ value: String) -> String {
            "<c r=\\"\\(address)\\" t=\\"inlineStr\\"><is><t>\\(value)</t></is></c>"
        }
        var simRows = "<row r=\\"1\\">" + text("A1", "Jahr") + text("BE1", "Depot Jahresende (heutige €)")
            + text("BG1", "Depot Jahresende (nominal)") + "</row>"
        for offset in 0..<3 {
            let row = offset + 2
            simRows += "<row r=\\"\\(row)\\"><c r=\\"A\\(row)\\"><v>\\(2026 + offset)</v></c>"
                + "<c r=\\"BE\\(row)\\"><v>\\(1000 * (offset + 1))</v></c><c r=\\"BG\\(row)\\"><v>\\(1111 * (offset + 1))</v></c></row>"
        }
        simRows += "<row r=\\"5\\">" + text("A5", "") + text("BE5", "") + "</row>"

        func sheetXML(_ rows: String) -> String {
            "<?xml version=\\"1.0\\" encoding=\\"UTF-8\\"?><worksheet xmlns=\\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\\"><sheetData>\\(rows)</sheetData></worksheet>"
        }

        let workbook = """
        <?xml version="1.0" encoding="UTF-8"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <sheets><sheet name="Berechnung" sheetId="1" r:id="rId1"/><sheet name="Updates-Log" sheetId="2" r:id="rId2"/><sheet name="Simulation" sheetId="3" r:id="rId3"/></sheets>
        <definedNames>\\(definedNames)<definedName name="LocalOnly" localSheetId="0">Berechnung!$C$2</definedName><definedName name="Range">Berechnung!$C$2:$C$5</definedName></definedNames>
        </workbook>
        """
        let rels = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="worksheet" Target="worksheets/sheet1.xml"/>
        <Relationship Id="rId2" Type="worksheet" Target="/xl/worksheets/sheet2.xml"/>
        <Relationship Id="rId3" Type="worksheet" Target="worksheets/sheet3.xml"/>
        </Relationships>
        """
        let shared = "<?xml version=\\"1.0\\" encoding=\\"UTF-8\\"?><sst xmlns=\\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\\">"
            + sharedStrings.map { "<si><t>\\($0)</t></si>" }.joined() + "</sst>"

        let archive = try Archive(data: Data(), accessMode: .create, pathEncoding: nil)
        let parts: [(String, String)] = [
            ("xl/workbook.xml", workbook),
            ("xl/_rels/workbook.xml.rels", rels),
            ("xl/sharedStrings.xml", shared),
            ("xl/worksheets/sheet1.xml", sheetXML(valueRows)),
            ("xl/worksheets/sheet2.xml", sheetXML(log)),
            ("xl/worksheets/sheet3.xml", sheetXML(simRows))
        ]
        for (path, content) in parts {
            let data = Data(content.utf8)
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count),
                                 compressionMethod: .deflate) { position, size in
                let start = Int(position)
                return data.subdata(in: start..<min(start + size, data.count))
            }
        }
        guard let data = archive.data else { throw XLSXError.notAnXLSX }
        return data
    }
}
''' % dict(flows=flows, numbers=numbers, texts=texts)
open(f'{OUT}/Fixtures.swift', 'w').write(fixtures)

# ---------------------------------------------------------------- ParityTests.swift
CASES = [
    ('Basis', 'Der Plan der Fixture, mit Versicherungs-Mehrbeiträgen', {}, fx.EXTRA_FLOWS, {}),
    ('LumpSumAndProperty', 'Arbeitsende vor dem Freistellungsalter (Zeitwertkonto auf einmal, Fünftelregelung), höhere Einkommen, '
     'andere Inflation und Rendite, Immobilienverkauf zum Euro-Preis, Erbe',
     {'AlexPersonalPoints2025': 60, 'AlexRentenwertAktuell': 45, 'KimBruttoGehalt': 70000, 'AZKAnnualSalaryBase': 120000, 'AZKCurrentBalance': 150000},
     fx.EXTRA_FLOWS,
     dict(workStopYear=2031, personA67=True, personB67=False, inflation=0.03, nominalReturn=0.06, sellProperty=True, propertySaleYear=2033,
          propertyPrice=350000.0, propertyPriceIsNominal=True, propertyMonthlyRent=1000.0, propertyMonthlyOwnerCosts=250.0,
          inheritanceAmount=80000.0, inheritanceYear=2050, monthlyNeed=3500.0, etfMonthly=800.0, initialCapital=150000.0, horizonYear=2070)),
    ('FifthRuleOnCapital', 'Versorgungskonten als einmaliges Kapital mit Fünftelregelung, ohne Kaufkraft-Korrektur, Start am 1. Januar',
     {'BAVMAVRaten': 1, 'BAVFuenftelAktiv': 1, 'KKFlag': 0, 'StartAnteil': 1, 'AlexSAPUAVKapital': 300000, 'AlexSAPMAVKapital': 120000},
     {}, dict(workStopYear=2036, inflation=0.025)),
    ('DepletedDepot', 'Das Depot wird leer; ein spätes Erbe füllt es wieder',
     {}, {}, dict(workStopYear=2030, monthlyNeed=6000.0, inheritanceAmount=100000.0, inheritanceYear=2060)),
    ('PKVUpdates', 'Neue PKV-Beiträge im Updates-Log (gültig ab dem Jahr ihres Datums, in Euro dieses Jahres), Ausgangswert aus '
     '„Eingaben“ in PKV…Startwert, Inflation 2,5 %',
     {'PKVAlexStartwert': 480, 'PKVAlexMonthly': 650}, fx.EXTRA_FLOWS, dict(inflation=0.025),
     [(2028, 1, 1, 'PKVAlexMonthly', 600.0), (2031, 7, 1, 'PKVAlexMonthly', 650.0), (2030, 1, 1, 'PKVKimMonthly', 520.0)]),
]
KEYMAP = dict(workStopYear='workStopYear', personA67='personA67', personB67='personB67', inflation='inflation', nominalReturn='nominalReturn',
              sellProperty='sellProperty', propertySaleYear='propertySaleYear', propertyPrice='propertyPrice',
              propertyPriceIsNominal='propertyPriceIsNominal', propertyMonthlyRent='propertyMonthlyRent',
              propertyMonthlyOwnerCosts='propertyMonthlyOwnerCosts', inheritanceAmount='inheritanceAmount', inheritanceYear='inheritanceYear',
              monthlyNeed='monthlyNeed', etfMonthly='etfMonthly', initialCapital='initialCapital', horizonYear='horizonYear')
body = []
summary = []
for case in CASES:
    name, desc, over, flows_, ch = case[:5]
    upd = sorted(case[5] if len(case) > 5 else [], key=lambda u: (u[0], u[1], u[2]))
    m = app.model_inputs(fx.named(over), fx.ranges(flows_), A='Alex', B='Kim', updates=[(y, p, v) for y, mo, d, p, v in upd])
    s = app.base_scenario(m); s.update(ch)
    rows, d = app.run(m, s)
    caps = [round(r['endCapital'], 4) for r in rows]
    cl = []; cur = '            '
    for c in caps:
        t = repr(c) + ', '
        if len(cur) + len(t) > 118:
            cl.append(cur.rstrip()); cur = '            '
        cur += t
    cl.append(cur.rstrip().rstrip(','))
    ov = ', '.join(f'"{k}": .number({sw(v)})' for k, v in over.items())
    fl = ', '.join(f'{y}: {sw(v)}' for y, v in flows_.items())
    args = []
    if ov: args.append(f'overrides: [{ov}]')
    if fl: args.append('extraFlows: Fixtures.extraFlows')
    if upd:
        args.append('updatesLog: [' + ', '.join(f'Fixtures.update("{p}", year: {y}, month: {mo}, day: {d}, value: {sw(v)})'
                                                for y, mo, d, p, v in upd) + ']')
    sets = '\n'.join(f'        s.{KEYMAP[k]} = {sw(v)}' for k, v in ch.items())
    tot = lambda key: sum(r[key] for r in rows)
    feas = app.feasible(m, s, rows)
    mx = app.max_monthly_need(m, s)
    body.append(f'''    /// {desc}.
    func test{name}() throws {{
        let m = try Fixtures.inputs({', '.join(args)})
        {'var' if sets else 'let'} s = m.baseScenario
{sets + chr(10) if sets else ''}        let result = Simulator.run(m, scenario: s)
        let expected: [Double] = [
{chr(10).join(cl)}
        ]
        XCTAssertEqual(result.rows.count, expected.count)
        for (row, capital) in zip(result.rows, expected) {{
            XCTAssertEqual(row.endCapital, capital, accuracy: 0.01, "Depot Ende \\(row.year)")
        }}
        XCTAssertEqual(result.rows.map(\\.totalIncome).reduce(0, +), {round(tot('income'), 3)!r}, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\\.spending).reduce(0, +), {round(tot('spending'), 3)!r}, accuracy: 0.05)
        XCTAssertEqual(result.totalIncomeTax, {round(tot('incomeTax'), 3)!r}, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\\.socialContributions).reduce(0, +), {round(tot('socialContributions'), 3)!r}, accuracy: 0.05)
        XCTAssertEqual(result.totalTaxPaid, {round(tot('taxPaid'), 3)!r}, accuracy: 0.05)
        XCTAssertEqual(result.totalShortfall, {round(tot('shortfall'), 3)!r}, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\\.azk).reduce(0, +), {round(tot('azk'), 3)!r}, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\\.pensionsA).reduce(0, +), {round(tot('pensionsA'), 3)!r}, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\\.pensionsB).reduce(0, +), {round(tot('pensionsB'), 3)!r}, accuracy: 0.05)
        XCTAssertEqual(result.rows.map(\\.oneOffPayments).reduce(0, +), {round(tot('oneOffPayments'), 3)!r}, accuracy: 0.05)
        XCTAssertEqual(result.isFeasible, {sw(feas)})
        XCTAssertEqual(SustainableSpending.maxMonthlyNeed(m, scenario: s), {round(mx, 3)!r}, accuracy: 0.01)
    }}
''')
    summary.append((name, round(rows[-1]['endCapital']), round(tot('incomeTax')), round(tot('taxPaid')), round(tot('shortfall')), feas, round(mx, 2),
                    round(tot('socialContributions'))))
parity = '''import XCTest
@testable import RetirementCore

/// Zahlenvergleich mit der Tabelle: Die Sollwerte stammen aus einer unabhängigen Nachrechnung desselben Rechenwegs
/// (`Tools/nachrechnung/nachrechnung.py`), die mit dem Blatt „Simulation“ der Tabelle Jahr für Jahr übereinstimmt.
/// Eingaben sind rein synthetisch. Erzeugt von `Tools/nachrechnung/tests_erzeugen.py` – nicht von Hand ändern.
final class ParityTests: XCTestCase {
''' + '\n'.join(body) + '}\n'
open(f'{OUT}/ParityTests.swift', 'w').write(parity)
print('geschrieben:', os.path.join(OUT, 'Fixtures.swift'))
print('geschrieben:', os.path.join(OUT, 'ParityTests.swift'))
for name, end, income_tax, capital_tax, shortfall, feasible, max_need, social in summary:
    print(f'  {name}: Depot am Ende {end}, Einkommensteuer {income_tax}, Abgeltungsteuer {capital_tax}, Lücke {shortfall}, '
          f'machbar {feasible}, höchster Monatsbedarf {max_need}')
