import Foundation
import ZIPFoundation
@testable import RetirementCore

/// Rein synthetische Testdaten – haben nichts mit echten Finanzdaten zu tun.
enum Fixtures {
    static let personA = "Alex"
    static let personB = "Kim"

    static func parameters(overrides: [String: CellValue] = [:]) -> [String: CellValue] {
        let numbers: [String: Double] = [
            "StartYear": 2026, "EndYear": 2070, "WorkStopYear": 2035,
            "NominalReturn": 0.05, "Inflation": 0.02, "MonthlyNeedToday": 3000, "AnnualNeedWorkPhase": 30000,
            "ETFMonthly": 500, "InitialCapital": 200_000, "InitialCostBasisRatio": 0.8,
            "EffTaxRate": 0.26375, "Teilfreistellung": 0.3, "SparerpauschbetragJahr": 2000, "SoliSurcharge": 0.055,
            "RetireeTaxRate": 0.2, "AbschlagProMonat": 0.003, "IdxStatutory": 0.015, "PKVRealGrowth": 0.01,
            "PKVZuschussSatz": 0.07, "VBLAbschlagMax": 0.108,
            "AZKCurrentBalance": 10_000, "AZKAnnualSalaryBase": 60_000, "AZKContributionRate": 0.1,
            "AZKContribStartYear": 2027, "AZKYears": 3, "AZKNetFactor": 0.6, "AZKFreistellungAbAlter": 58,
            "AZKPointsSwitch": 1, "RV_BBG": 100_000, "RV_Durchschnittsentgelt": 50_000,
            "AlexRentenbeginnMonat": 9,
            "AlexBirthYear": 1975, "KimBirthYear": 1976,
            "SalaryAlexMonthlyNet": 2500, "SalaryKimMonthlyNet": 2000,
            "AlexPersonalPoints2025": 30, "KimPersonalPoints2025": 25,
            "AlexPointsPerYear": 1.0, "KimPointsPerYear": 0.8,
            "AlexRentenwertAktuell": 40, "KimRentenwertAktuell": 40,
            "PensionStartAlex_63": 2038, "PensionStartAlex_67": 2042,
            "PensionStartKim_63": 2039, "PensionStartKim_67": 2043,
            "PKVAlexMonthly": 500, "PKVKimMonthly": 450,
            "PKVEntlastungAlex": 100, "PKVEntlastungAlexStart": 2040, "IdxPKVEntlastungAlex": 0,
            "PKVEntlastungKim": 80, "PKVEntlastungKimStart": 2041, "IdxPKVEntlastungKim": 0,
            "AlexBAVEmployee": 100, "AlexBAVEmployer": 50, "IdxAlexBAV": 0.01, "NetFactorAlexBAV": 0.8,
            "AlexRiester": 100, "AlexRiesterDelta": 40, "AlexRiesterJahre": 15, "AlexRiesterStart": 2041,
            "IdxAlexRiester": 0, "NetFactorAlexRiester": 0.8,
            "AlexRuerup": 80, "AlexRuerupDelta": 30, "AlexRuerupJahre": 16, "RuerupStart": 2042,
            "IdxAlexRuerup": 0, "NetFactorAlexRuerup": 0.8,
            "AlexDV2": 50, "DV2Start": 2042, "IdxAlexDV2": 0, "NetFactorAlexDV2": 0.95,
            "LumpYear": 2045, "LumpGross": 40_000, "AlexDV_SteuerpflichtigerAnteil": 10_000,
            "KimBAV_2025": 300, "KimBAV_2025_Jahr": 2025, "KimBAV_2044_Prognose": 500, "KimBAV_2044_Jahr": 2044,
            "IdxKimBAV": 0.01, "NetFactorKimBAV": 0.8,
            "KimPrivate": 150, "KimPrivateStart": 2036, "IdxKimPrivate": 0, "NetFactorKimPrivate": 0.95,
            "KimRiester": 90, "KimLumpYear": 2041, "IdxKimRiester": 0, "NetFactorKimRiester": 0.8, "KimLumpNet": 0,
            "ESt_Grundfreibetrag": 12_348, "ESt_Zone1_Ende": 17_799, "ESt_Zone2_Ende": 69_878,
            "ESt_Zone3_Ende": 277_825, "ESt_Koeff_Z1a": 914.51, "ESt_Koeff_Z1b": 1400, "ESt_Koeff_Z2a": 173.1,
            "ESt_Koeff_Z2b": 2397, "ESt_Sockel_Z2": 1034.87, "ESt_Abzug_Z4": 11_135.63, "ESt_Abzug_Z5": 19_470.38,
            // Tarif: öffentliche Werte §32a EStG 2026. Für die Personenerkennung (Werte irrelevant)
            "AlexAZKPoints_63": 1, "AlexStatutory_63": 1, "KimStatutory_63": 1
        ]
        var result = numbers.mapValues { CellValue.number($0) }
        result["AlexPensionChoice"] = .string("63 (mit Abschlag)")
        result["KimPensionChoice"] = .string("67 (ohne Abschlag)")
        for (key, value) in overrides { result[key] = value }
        return result
    }

    static func plan(overrides: [String: CellValue] = [:], excelCapital: [Int: Double] = [:]) -> PlanData {
        PlanData(personA: personA, personB: personB, parameters: parameters(overrides: overrides), inputs: [],
                 updatesLog: [], excelRealCapital: excelCapital, importedAt: Date(timeIntervalSince1970: 0))
    }

    static func inputs(overrides: [String: CellValue] = [:]) throws -> ModelInputs {
        try ModelInputs(plan: plan(overrides: overrides))
    }

    // MARK: - Synthetische .xlsx-Datei

    static func xlsx(parameters: [String: CellValue]) throws -> Data {
        let sortedNames = parameters.keys.sorted()
        var sharedStrings: [String] = []
        func stringIndex(_ text: String) -> Int {
            if let index = sharedStrings.firstIndex(of: text) { return index }
            sharedStrings.append(text)
            return sharedStrings.count - 1
        }

        var assumptionRows = ""
        var definedNames = ""
        for (index, name) in sortedNames.enumerated() {
            let row = index + 2
            let cell: String
            switch parameters[name]! {
            case .number(let value): cell = "<c r=\"C\(row)\"><f>1+1</f><v>\(value)</v></c>"
            case .string(let text): cell = "<c r=\"C\(row)\" t=\"str\"><f>X</f><v>\(text)</v></c>"
            case .bool(let flag): cell = "<c r=\"C\(row)\" t=\"b\"><v>\(flag ? 1 : 0)</v></c>"
            case .error(let code): cell = "<c r=\"C\(row)\" t=\"e\"><v>\(code)</v></c>"
            }
            assumptionRows += "<row r=\"\(row)\"><c r=\"B\(row)\" t=\"s\"><v>\(stringIndex(name))</v></c>\(cell)</row>"
            definedNames += "<definedName name=\"\(name)\">Assumptions!$C$\(row)</definedName>"
        }

        // Updates-Log: zwei Einträge für denselben Parameter, der neuere ist aktiv
        let log = """
        <row r="5"><c r="A5"><v>45658</v></c><c r="B5" t="s"><v>\(stringIndex("InitialCapital"))</v></c><c r="C5"><v>150000</v></c></row>
        <row r="6"><c r="A6"><v>46000</v></c><c r="B6" t="inlineStr"><is><t>InitialCapital</t></is></c><c r="C6"><v>200000</v></c></row>
        """

        let simRows = (0..<3).map { offset in
            "<row r=\"\(offset + 2)\"><c r=\"A\(offset + 2)\"><v>\(2026 + offset)</v></c><c r=\"P\(offset + 2)\"><v>\(1000 * (offset + 1))</v></c></row>"
        }.joined()

        func sheetXML(_ rows: String) -> String {
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>\(rows)</sheetData></worksheet>"
        }

        let workbook = """
        <?xml version="1.0" encoding="UTF-8"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <sheets><sheet name="Assumptions" sheetId="1" r:id="rId1"/><sheet name="Updates-Log" sheetId="2" r:id="rId2"/><sheet name="Simulation (real)" sheetId="3" r:id="rId3"/></sheets>
        <definedNames>\(definedNames)<definedName name="LocalOnly" localSheetId="0">Assumptions!$C$2</definedName><definedName name="Range">Assumptions!$C$2:$C$5</definedName></definedNames>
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
        let shared = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
            + sharedStrings.map { "<si><t>\($0)</t></si>" }.joined() + "</sst>"

        let archive = try Archive(data: Data(), accessMode: .create, pathEncoding: nil)
        let parts: [(String, String)] = [
            ("xl/workbook.xml", workbook),
            ("xl/_rels/workbook.xml.rels", rels),
            ("xl/sharedStrings.xml", shared),
            ("xl/worksheets/sheet1.xml", sheetXML(assumptionRows)),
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
