import Foundation
import ZIPFoundation
@testable import RetirementCore

/// Rein synthetische Testdaten – haben nichts mit echten Finanzdaten zu tun.
/// Erzeugt von `Tools/nachrechnung/tests_erzeugen.py` aus `testdaten.py` – nicht von Hand ändern.
enum Fixtures {
    static let personA = "Alex"
    static let personB = "Kim"

    /// Versicherungs-Mehrbeiträge (negativ = Ausgabe) für Tests, die feste Zahlungen je Jahr brauchen.
    static let extraFlows: [Int: Double] = [2027: -600.0, 2028: -620.0, 2029: -640.0]

    static func parameters(overrides: [String: CellValue] = [:]) -> [String: CellValue] {
        // Tarif: öffentliche Werte §32a EStG 2026. Die drei letzten Namen dienen nur der Personenerkennung.
        let numbers: [String: Double] = [
            "StartYear": 2026, "EndYear": 2070, "StartAnteil": 0.5, "WorkStopYear": 2035, "NominalReturn": 0.05,
            "Inflation": 0.02, "MonthlyNeedToday": 3000, "ETFMonthly": 500, "InitialCapital": 200_000,
            "InitialCostBasisRatio": 0.8, "EffTaxRate": 0.26375, "Teilfreistellung": 0.3,
            "SparerpauschbetragJahr": 2000, "SoliSurcharge": 0.055, "SoliFreigrenze": 40_700, "SoliMilderung": 0.119,
            "PunkteStandJahr": 2025, "AbschlagProMonat": 0.003, "IdxStatutory": 0.015, "PKVRealGrowth": 0.01,
            "PKVZuschussSatz": 0.07, "PKVStandJahr": 2026, "PKVAbzugsAnteil": 0.8, "AZKCurrentBalance": 10_000,
            "AZKAnnualSalaryBase": 60_000, "AZKContributionRate": 0.1, "AZKContribStartYear": 2027, "AZKYears": 3,
            "AZKFreistellungAbAlter": 58, "AZKPointsSwitch": 1, "RV_BBG": 100_000, "RV_Durchschnittsentgelt": 50_000,
            "AZKStoerfallSV": 0.02, "RVSatzAN": 0.093, "ALVSatzAN": 0.013, "ArbeitnehmerPauschbetrag": 1230,
            "Pauschbetraege": 276, "KimBruttoGehalt": 40_000, "KKFlag": 1, "AlexBirthYear": 1975,
            "KimBirthYear": 1976, "SalaryAlexMonthlyNet": 2500, "SalaryKimMonthlyNet": 2000,
            "AlexPersonalPoints2025": 30, "KimPersonalPoints2025": 25, "AlexPointsPerYear": 1.0,
            "KimPointsPerYear": 0.8, "AlexRentenwertAktuell": 40, "KimRentenwertAktuell": 40,
            "PensionStartAlex_63": 2038, "PensionStartAlex_67": 2042, "PensionStartKim_63": 2039,
            "PensionStartKim_67": 2043, "AlexRentenbeginnMonat": 9, "KimRentenbeginnMonat": 7, "PKVAlexMonthly": 500,
            "PKVKimMonthly": 450, "PKVEntlastungAlex": 100, "PKVEntlastungAlexStart": 2040,
            "IdxPKVEntlastungAlex": 0, "PKVEntlastungKim": 80, "PKVEntlastungKimStart": 2041,
            "IdxPKVEntlastungKim": 0, "AlexBAVEmployee": 100, "AlexBAVEmployer": 50, "IdxAlexBAV": 0.01,
            "TaxShareAlexBAV": 1.0, "FioneerAktiv": 1, "FioneerBasisMonat": 60, "FioneerZuwachsMonat": 5,
            "FioneerBeitragsjahreMax": 12, "FioneerStichjahr": 2025, "BAVUAVRaten": 1, "BAVMAVRaten": 3,
            "BAVFuenftelAktiv": 0, "SAPBAVStart": 2038, "SAPBAVFaktor": 0.95, "AlexSAPUAVKapital": 30_000,
            "AlexSAPMAVKapital": 12_000, "FioneerBAVStart": 2039, "FioneerBAVFaktor": 1.0, "FioneerKUBasis": 8000,
            "FioneerKUSlope": 500, "FioneerKMBasis": 6000, "FioneerKMSlope": 400, "AlexRiester": 100,
            "AlexRiesterDelta": 40, "AlexRiesterJahre": 15, "AlexRiesterStart": 2041, "AlexRiesterMonat": 1,
            "IdxAlexRiester": 0, "TaxShareAlexRiester": 1.0, "AlexRiesterRentenAnteil": 0.7,
            "AlexRiesterKapitalAnteil": 0.3, "AlexRiesterRentenfaktor": 30, "AlexRuerup": 80, "AlexRuerupDelta": 30,
            "AlexRuerupJahre": 16, "RuerupStart": 2042, "RuerupMonat": 5, "IdxAlexRuerup": 0,
            "TaxShareAlexRuerup": 0.92, "AlexDV2Eff": 50, "DV2Start": 2042, "DV2Monat": 9, "IdxAlexDV2": 0,
            "TaxShareAlexDV2": 0.17, "LumpYear": 2045, "LumpGross": 40_000, "AlexDV_SteuerpflichtigerAnteil": 10_000,
            "KimBAV_2025": 300, "KimBAV_2025_Jahr": 2025, "KimBAV_2044_Prognose": 500, "KimBAV_2044_Jahr": 2044,
            "IdxKimBAV": 0.01, "TaxShareKimBAV": 1.0, "VBLAbschlagMax": 0.108, "KimPrivate": 150,
            "KimPrivateStart": 2036, "SignalMonat": 12, "IdxKimPrivate": 0, "TaxShareKimPrivate": 0.18,
            "SignalKapitalReal": 20_000, "SignalRegulaerJahr": 2040, "SignalKapitalSteuerAnteil": 0.5,
            "KimRiester": 90, "KimLumpYear": 2041, "VBLdynMonat": 9, "IdxKimRiester": 0, "TaxShareKimRiester": 1.0,
            "VBLdynKapital": 5000, "ImmobilienVerkaufJN": 0, "ImmobilienVerkaufJahr": 2040,
            "ImmobilienWert": 300_000, "ImmobilienMieteMonatlich": 900, "ImmobilienEigentuemerkosten": 200,
            "ErbeAktiv": 0, "ErbeNettoReal": 0, "ErbeJahr": 2050, "ErbeBetrag": 50_000, "ErbeNetFactor": 1,
            "ZielJahr": 2065, "ESt_Grundfreibetrag": 12_348, "ESt_Zone1_Ende": 17_799, "ESt_Zone2_Ende": 69_878,
            "ESt_Zone3_Ende": 277_825, "ESt_Koeff_Z1a": 914.51, "ESt_Koeff_Z1b": 1400, "ESt_Koeff_Z2a": 173.1,
            "ESt_Koeff_Z2b": 2397, "ESt_Sockel_Z2": 1034.87, "ESt_Satz_Z4": 0.42, "ESt_Abzug_Z4": 11135.63,
            "ESt_Satz_Z5": 0.45, "ESt_Abzug_Z5": 19470.38, "AlexAZKPoints_63": 1, "AlexStatutory_63": 1,
            "KimStatutory_63": 1
        ]
        var result = numbers.mapValues { CellValue.number($0) }
        result["AlexPensionChoice"] = .string("63 (mit Abschlag)")
        result["KimPensionChoice"] = .string("67 (ohne Abschlag)")
        result["AZKStoerfallFuenftel"] = .string("Ja")
        result["ImmobilienPreisBasis"] = .string("heutiger Kaufkraft")
        result["ErbeBasis"] = .string("heutiger Kaufkraft")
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
            case .number(let value): cell = "<c r=\"C\(row)\"><f>1+1</f><v>\(value)</v></c>"
            case .string(let text): cell = "<c r=\"C\(row)\" t=\"str\"><f>X</f><v>\(text)</v></c>"
            case .bool(let flag): cell = "<c r=\"C\(row)\" t=\"b\"><v>\(flag ? 1 : 0)</v></c>"
            case .error(let code): cell = "<c r=\"C\(row)\" t=\"e\"><v>\(code)</v></c>"
            }
            valueRows += "<row r=\"\(row)\"><c r=\"B\(row)\" t=\"s\"><v>\(stringIndex(name))</v></c>\(cell)</row>"
            definedNames += "<definedName name=\"\(name)\">Berechnung!$C$\(row)</definedName>"
        }

        // Updates-Log: zwei Einträge für denselben Parameter, der neuere ist aktiv
        let log = """
        <row r="5"><c r="A5"><v>45658</v></c><c r="B5" t="s"><v>\(stringIndex("InitialCapital"))</v></c><c r="C5"><v>150000</v></c></row>
        <row r="6"><c r="A6"><v>46000</v></c><c r="B6" t="inlineStr"><is><t>InitialCapital</t></is></c><c r="C6"><v>200000</v></c></row>
        """

        // Simulation: Jahr in Spalte A, das Depot steht weit rechts und wird über die Kopfzeile gefunden.
        // Die nominale Spalte daneben darf nicht verwechselt werden; Zeilen nach dem Endjahr sind leer ("").
        func text(_ address: String, _ value: String) -> String {
            "<c r=\"\(address)\" t=\"inlineStr\"><is><t>\(value)</t></is></c>"
        }
        var simRows = "<row r=\"1\">" + text("A1", "Jahr") + text("BE1", "Depot Jahresende (heutige €)")
            + text("BG1", "Depot Jahresende (nominal)") + "</row>"
        for offset in 0..<3 {
            let row = offset + 2
            simRows += "<row r=\"\(row)\"><c r=\"A\(row)\"><v>\(2026 + offset)</v></c>"
                + "<c r=\"BE\(row)\"><v>\(1000 * (offset + 1))</v></c><c r=\"BG\(row)\"><v>\(1111 * (offset + 1))</v></c></row>"
        }
        simRows += "<row r=\"5\">" + text("A5", "") + text("BE5", "") + "</row>"

        func sheetXML(_ rows: String) -> String {
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>\(rows)</sheetData></worksheet>"
        }

        let workbook = """
        <?xml version="1.0" encoding="UTF-8"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <sheets><sheet name="Berechnung" sheetId="1" r:id="rId1"/><sheet name="Updates-Log" sheetId="2" r:id="rId2"/><sheet name="Simulation" sheetId="3" r:id="rId3"/></sheets>
        <definedNames>\(definedNames)<definedName name="LocalOnly" localSheetId="0">Berechnung!$C$2</definedName><definedName name="Range">Berechnung!$C$2:$C$5</definedName></definedNames>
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
