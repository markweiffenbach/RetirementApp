import Foundation
import ZIPFoundation
@testable import RetirementCore

/// Baut kleine, frei erfundene .xlsx-Dateien für Tests – nichts davon hat mit echten Finanzdaten zu tun.
struct TestWorkbook {
    struct Cell {
        var formula: String?
        var value: Value
        var style = 0
        var formulaAttributes = ""
    }

    var sheets: [(name: String, cells: [String: Cell], extra: String)] = []
    var names: [(String, String)] = []
    var charts: [(sheet: String, anchorRow: Int, xml: String)] = []

    mutating func sheet(_ name: String, _ cells: [String: Cell], extra: String = "") {
        sheets.append((name, cells, extra))
    }

    func data() throws -> Data {
        var sharedStrings: [String] = []
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        func cellXML(_ address: String, _ cell: Cell) -> String {
            let formula = cell.formula.map { "<f\(cell.formulaAttributes)>\(escape($0))</f>" }
                ?? (cell.formulaAttributes.isEmpty ? "" : "<f\(cell.formulaAttributes)/>")
            let style = cell.style == 0 ? "" : " s=\"\(cell.style)\""
            switch cell.value {
            case .number(let number): return "<c r=\"\(address)\"\(style)>\(formula)<v>\(number)</v></c>"
            case .string(let text):
                if cell.formula != nil || !cell.formulaAttributes.isEmpty {
                    return "<c r=\"\(address)\"\(style) t=\"str\">\(formula)<v>\(escape(text))</v></c>"
                }
                sharedStrings.append(text)
                return "<c r=\"\(address)\"\(style) t=\"s\"><v>\(sharedStrings.count - 1)</v></c>"
            case .bool(let flag): return "<c r=\"\(address)\"\(style) t=\"b\">\(formula)<v>\(flag ? 1 : 0)</v></c>"
            case .error(let error): return "<c r=\"\(address)\"\(style) t=\"e\">\(formula)<v>\(error.rawValue)</v></c>"
            case .empty: return "<c r=\"\(address)\"\(style)>\(formula)</c>"
            case .array: return ""
            }
        }
        func sheetXML(_ cells: [String: Cell], extra: String) -> String {
            let sorted = cells.keys.compactMap { key in CellAddress(key).map { (key, $0) } }
                .sorted { ($0.1.row, $0.1.column) < ($1.1.row, $1.1.column) }
            var rows: [Int: [String]] = [:]
            for (key, address) in sorted { rows[address.row, default: []].append(cellXML(key, cells[key]!)) }
            let body = rows.keys.sorted().map { "<row r=\"\($0)\">\(rows[$0]!.joined())</row>" }.joined()
            return "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>\(body)</sheetData>\(extra)</worksheet>"
        }

        var parts: [(String, String)] = []
        var sheetEntries = ""
        var relEntries = ""
        for (index, sheet) in sheets.enumerated() {
            sheetEntries += "<sheet name=\"\(escape(sheet.name))\" sheetId=\"\(index + 1)\" r:id=\"rId\(index + 1)\"/>"
            relEntries += "<Relationship Id=\"rId\(index + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(index + 1).xml\"/>"
            parts.append(("xl/worksheets/sheet\(index + 1).xml", sheetXML(sheet.cells, extra: sheet.extra)))
        }
        // Diagramme
        for (number, chart) in charts.enumerated() {
            guard let sheetNumber = sheets.firstIndex(where: { $0.name == chart.sheet }) else { continue }
            parts.append(("xl/worksheets/_rels/sheet\(sheetNumber + 1).xml.rels", """
            <?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing" Target="../drawings/drawing\(number + 1).xml"/></Relationships>
            """))
            parts.append(("xl/drawings/_rels/drawing\(number + 1).xml.rels", """
            <?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart" Target="../charts/chart\(number + 1).xml"/></Relationships>
            """))
            parts.append(("xl/drawings/drawing\(number + 1).xml", """
            <?xml version="1.0" encoding="UTF-8"?><xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><xdr:oneCellAnchor><xdr:from><xdr:col>1</xdr:col><xdr:row>\(chart.anchorRow - 1)</xdr:row></xdr:from><xdr:graphicFrame><a:graphic><a:graphicData><c:chart r:id="rId1"/></a:graphicData></a:graphic></xdr:graphicFrame></xdr:oneCellAnchor></xdr:wsDr>
            """))
            parts.append(("xl/charts/chart\(number + 1).xml", chart.xml))
        }

        let definedNames = names.map { "<definedName name=\"\($0.0)\">\(escape($0.1))</definedName>" }.joined()
        parts.append(("xl/workbook.xml", """
        <?xml version="1.0" encoding="UTF-8"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>\(sheetEntries)</sheets><definedNames>\(definedNames)</definedNames></workbook>
        """))
        parts.append(("xl/_rels/workbook.xml.rels", """
        <?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(relEntries)</Relationships>
        """))
        parts.append(("xl/sharedStrings.xml", "<?xml version=\"1.0\" encoding=\"UTF-8\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
            + sharedStrings.map { "<si><t>\(escape($0))</t></si>" }.joined() + "</sst>"))
        parts.append(("xl/styles.xml", """
        <?xml version="1.0" encoding="UTF-8"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0&quot; €&quot;"/></numFmts><fonts count="2"><font><sz val="10"/></font><font><b/><sz val="12"/></font></fonts><cellXfs count="4"><xf numFmtId="0" fontId="0"/><xf numFmtId="164" fontId="0" applyNumberFormat="1"/><xf numFmtId="9" fontId="0" applyNumberFormat="1"/><xf numFmtId="0" fontId="1"/></cellXfs></styleSheet>
        """))

        let archive = try Archive(data: Data(), accessMode: .create, pathEncoding: nil)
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

/// Erfundener Mini-Rentenplan: Startkapital, Sparrate bis Arbeitsende, danach Bedarf minus Rente.
enum SamplePlan {
    static let startYear = 2026
    static let endYear = 2065
    static let birthYear = 1970

    struct Inputs {
        var workStop = 2030.0
        var pension = "63 (mit Abschlag)"
        var realReturn = 0.03
        var need = 20_000.0
        var capital = 300_000.0
        var pensionAmount = 12_000.0
        var targetAge = 90.0
    }

    /// Erwartete Werte (gleiche Logik wie die Formeln unten).
    static func expected(_ inputs: Inputs) -> [(year: Int, pension: Double, need: Double, withdrawal: Double,
                                              saving: Double, depot: Double)] {
        let pensionStart = inputs.pension == "67 (ohne Abschlag)" ? 2037 : 2033
        var depot = inputs.capital
        var rows: [(Int, Double, Double, Double, Double, Double)] = []
        for year in startYear...endYear {
            let pension = year >= pensionStart ? inputs.pensionAmount * (inputs.pension == "63 (mit Abschlag)" ? 0.88 : 1) : 0
            let need = Double(year) < inputs.workStop ? 0 : inputs.need
            let withdrawal = max(0, need - pension)
            let saving: Double = Double(year) < inputs.workStop ? 10_000 : 0
            depot = max(0, (depot + saving - withdrawal) * (1 + inputs.realReturn))
            rows.append((year, pension, need, withdrawal, saving, depot))
        }
        return rows
    }

    static func workbook(_ inputs: Inputs = Inputs()) throws -> Data {
        var book = TestWorkbook()
        typealias C = TestWorkbook.Cell
        func text(_ value: String, style: Int = 0) -> C { C(formula: nil, value: .string(value), style: style) }
        func number(_ value: Double, style: Int = 0) -> C { C(formula: nil, value: .number(value), style: style) }

        // Eingaben
        let validation = """
        <dataValidations count="1"><dataValidation type="list" allowBlank="1" sqref="C12"><formula1>"Ja,Nein"</formula1></dataValidation></dataValidations>
        """
        book.sheet("Eingaben", [
            "A1": text("Eingaben"),
            "A5": text("Kategorie"), "B5": text("Parameter"), "C5": text("Wert"), "D5": text("Einheit"), "E5": text("Hinweis"),
            "A6": text("Zentrale Stellgrößen"),
            "B7": text("Arbeitsende"), "C7": number(inputs.workStop), "D7": text("Jahr"), "E7": text("Erstes Jahr ohne Gehalt"),
            "B8": text("Rente Alex: Beginn mit"), "C8": text(inputs.pension), "D8": text("Auswahl"),
            "B9": text("Rendite real"), "C9": number(inputs.realReturn, style: 2), "D9": text("%"),
            "B10": text("Jährlicher Bedarf"), "C10": number(inputs.need), "D10": text("€/Jahr"),
            "A11": text("Vermögen"),
            "B11": text("Startkapital"), "C11": number(inputs.capital), "D11": text("€"),
            "B12": text("Immobilie verkaufen?"), "C12": text("Nein"), "D12": text("Auswahl"),
            "B13": text("Rente pro Jahr"), "C13": number(inputs.pensionAmount), "D13": text("€/Jahr"),
            "B14": text("Zielalter"), "C14": number(inputs.targetAge), "D14": text("Jahre"),
            "B15": text("Rente ab (berechnet)"),
            "C15": C(formula: "PensionStart", value: .number(inputs.pension == "67 (ohne Abschlag)" ? 2037 : 2033))
        ], extra: validation)

        // Berechnung: benannte Zellen
        let pensionStart = inputs.pension == "67 (ohne Abschlag)" ? 2037.0 : 2033.0
        book.sheet("Berechnung", [
            "C2": C(formula: "Eingaben!C7", value: .number(inputs.workStop)),
            "C3": C(formula: "Eingaben!C9", value: .number(inputs.realReturn)),
            "C4": number(Double(startYear)),
            "C5": C(formula: "\(birthYear)+Eingaben!C14", value: .number(Double(birthYear) + inputs.targetAge)),
            "C6": number(Double(endYear)),
            "C7": C(formula: "Eingaben!C8", value: .string(inputs.pension)),
            "C8": C(formula: "IF(PensionAlex=\"67 (ohne Abschlag)\",2037,2033)", value: .number(pensionStart))
        ])
        book.names = [("WorkStopYear", "Berechnung!$C$2"), ("RealReturn", "Berechnung!$C$3"),
                      ("StartYear", "Berechnung!$C$4"), ("ZielJahr", "Berechnung!$C$5"), ("EndYear", "Berechnung!$C$6"),
                      ("PensionAlex", "Berechnung!$C$7"), ("PensionStart", "Berechnung!$C$8")]

        // Simulation
        let rows = expected(inputs)
        var simulation: [String: C] = [
            "A1": text("Jahr"), "B1": text("Alter Alex"), "C1": text("Rente"), "D1": text("Ausgaben"),
            "E1": text("Depot Jahresende (heutige €)"), "F1": text("Entnahme netto"), "G1": text("Einzahlung ins Depot")
        ]
        for (offset, row) in rows.enumerated() {
            let r = offset + 2
            // Spalte A als gemeinsame Formel (wie Excel/Google sie speichern)
            simulation["A\(r)"] = r == 2
                ? C(formula: "IF(ROW()=2,StartYear,IF(A1>=EndYear,\"\",A1+1))", value: .number(Double(row.year)),
                    formulaAttributes: " t=\"shared\" ref=\"A2:A\(rows.count + 1)\" si=\"0\"")
                : C(formula: nil, value: .number(Double(row.year)), formulaAttributes: " t=\"shared\" si=\"0\"")
            simulation["B\(r)"] = C(formula: "A\(r)-\(birthYear)", value: .number(Double(row.year - birthYear)))
            simulation["C\(r)"] = C(formula: "IF(A\(r)>=PensionStart,Eingaben!$C$13*IF(PensionAlex=\"63 (mit Abschlag)\",0.88,1),0)",
                                    value: .number(row.pension), style: 1)
            simulation["D\(r)"] = C(formula: "IF(A\(r)<WorkStopYear,0,Eingaben!$C$10)", value: .number(row.need), style: 1)
            simulation["F\(r)"] = C(formula: "MAX(0,D\(r)-C\(r))", value: .number(row.withdrawal), style: 1)
            simulation["G\(r)"] = C(formula: "IF(A\(r)<WorkStopYear,10000,0)", value: .number(row.saving), style: 1)
            simulation["E\(r)"] = C(formula: "MAX(0,(IF(ROW()=2,Eingaben!$C$11,E\(r - 1))+G\(r)-F\(r))*(1+RealReturn))",
                                    value: .number(row.depot), style: 1)
        }
        book.sheet("Simulation", simulation)

        // Datenblatt für Diagramme: Matrixformeln
        let last = rows.count + 1
        var data: [String: C] = [
            "A1": text("Jahr"), "B1": text("Depot real"),
            "A2": C(formula: "Simulation!A2:A\(last)", value: .number(Double(rows[0].year)),
                    formulaAttributes: " t=\"array\" ref=\"A2:A\(last)\""),
            "B2": C(formula: "Simulation!E2:E\(last)", value: .number(rows[0].depot),
                    formulaAttributes: " t=\"array\" ref=\"B2:B\(last)\"")
        ]
        for (offset, row) in rows.enumerated().dropFirst() {
            data["A\(offset + 2)"] = number(Double(row.year))
            data["B\(offset + 2)"] = number(row.depot)
        }
        book.sheet("Dashboard-Daten", data)

        // Dashboard
        let target = Int(Double(birthYear) + inputs.targetAge)
        let depotAtTarget = rows.first { $0.year == target }?.depot ?? 0
        book.sheet("Dashboard", [
            "B2": text("Plan — Dashboard", style: 3),
            "B4": text("1 · AUF EINEN BLICK"),
            "B5": text("Depot heute"),
            "D5": C(formula: "\"Depot \"&ZielJahr", value: .string("Depot \(target)")),
            "B6": C(formula: "Eingaben!C11", value: .number(inputs.capital), style: 1),
            "D6": C(formula: "INDEX(Simulation!$E$2:$E$\(last),MATCH(ZielJahr,Simulation!$A$2:$A$\(last),0))",
                    value: .number(depotAtTarget), style: 1),
            "B7": text("laut Datei"),
            "D7": C(formula: "IF(D6>0,\"Ja ✓\",\"Nein ✗\")", value: .string(depotAtTarget > 0 ? "Ja ✓" : "Nein ✗")),
            "B9": C(formula: "\"▸ Rendite \"&TEXT(RealReturn,\"0.0%\")&\" real, Ziel \"&ZielJahr",
                    value: .string("▸ Rendite \(NumberFormat.format(inputs.realReturn, code: "0.0%")) real, Ziel \(target)")),
            "B10": text("2 · VERLAUF")
        ])
        book.charts = [("Dashboard", 11, """
        <?xml version="1.0" encoding="UTF-8"?><c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><c:chart><c:title><c:tx><c:rich><a:p><a:r><a:t>Depotverlauf</a:t></a:r></a:p></c:rich></c:tx></c:title><c:plotArea><c:lineChart><c:grouping val="standard"/><c:ser><c:tx><c:strRef><c:f>'Dashboard-Daten'!$B$1</c:f></c:strRef></c:tx><c:spPr><a:ln w="28575"><a:solidFill><a:srgbClr val="2F5597"/></a:solidFill><a:prstDash val="dash"/></a:ln></c:spPr><c:cat><c:numRef><c:f>'Dashboard-Daten'!$A$2:$A$\(last)</c:f></c:numRef></c:cat><c:val><c:numRef><c:f>'Dashboard-Daten'!$B$2:$B$\(last)</c:f></c:numRef></c:val></c:ser><c:axId val="1"/><c:axId val="2"/></c:lineChart><c:catAx><c:axId val="1"/><c:axPos val="b"/></c:catAx><c:valAx><c:axId val="2"/><c:axPos val="l"/></c:valAx></c:plotArea></c:chart></c:chartSpace>
        """)]
        return try book.data()
    }
}
