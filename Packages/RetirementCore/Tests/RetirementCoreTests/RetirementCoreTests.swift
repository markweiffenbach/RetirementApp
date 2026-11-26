import XCTest
@testable import RetirementCore

/// Wertet eine einzelne Formel aus (Zellen der Hilfstabelle „S“ optional vorbelegt).
private func evaluate(_ formula: String, _ cells: [String: Value] = [:]) -> Value {
    var models: [CellModel] = cells.map { address, value in
        let cell = CellAddress(address)!
        return CellModel(row: cell.row, column: cell.column, content: .constant(value), style: 0, cached: value)
    }
    let parser = FormulaParser(sheetIndex: { $0 == "S" ? 0 : nil }, definedName: { _ in nil })
    let compiled: CompiledFormula
    do {
        compiled = try parser.parse(formula, row: 50, column: 10)
    } catch {
        return .error(.name)
    }
    models.append(CellModel(row: 50, column: 10, content: .formula(0), style: 0, cached: .empty))
    let workbook = WorkbookModel(sheets: [SheetModel(name: "S", cells: models, validations: [])], formulas: [compiled],
                                 formulaTexts: [formula], names: [], styles: [.standard], charts: [], importedAt: Date())
    return Calculation(workbook: workbook).value(sheet: 0, row: 50, column: 10)
}

private func number(_ formula: String, _ cells: [String: Value] = [:], file: StaticString = #filePath,
                    line: UInt = #line) -> Double {
    guard case .number(let value) = evaluate(formula, cells) else {
        XCTFail("Keine Zahl: \(formula) → \(evaluate(formula, cells))", file: file, line: line)
        return .nan
    }
    return value
}

final class FormulaTests: XCTestCase {
    func testOperatorPrecedenceLikeExcel() {
        XCTAssertEqual(number("1+2*3"), 7)
        XCTAssertEqual(number("-2^2"), 4) // Negation bindet stärker als ^
        XCTAssertEqual(number("2^3^2"), 64) // ^ links-assoziativ
        XCTAssertEqual(number("50%*4"), 2)
        XCTAssertEqual(number("(1+2)/4"), 0.75)
        XCTAssertEqual(evaluate("1/0"), .error(.div0))
    }

    func testComparisonsAndText() {
        XCTAssertEqual(evaluate("\"abc\"=\"ABC\""), .bool(true))
        XCTAssertEqual(evaluate("2<\"a\""), .bool(true)) // Zahl < Text
        XCTAssertEqual(evaluate("A1=\"\"", [:]), .bool(true)) // leere Zelle = ""
        XCTAssertEqual(evaluate("A1=0"), .bool(true))
        XCTAssertEqual(evaluate("\"Jahr \"&2034&\": \"&0.5"), .string("Jahr 2034: 0,5"))
    }

    func testIfIsLazyAndIfErrorCatches() {
        XCTAssertEqual(number("IF(TRUE,1,1/0)"), 1)
        XCTAssertEqual(number("IFERROR(1/0,7)"), 7)
        XCTAssertEqual(evaluate("IFERROR(NA(),\"x\")"), .string("x"))
        XCTAssertEqual(evaluate("IF(1>2,\"a\")"), .bool(false))
    }

    func testLetWithAndWithoutExcelPrefixes() {
        XCTAssertEqual(number("LET(a,2,b,a*3,a+b)"), 8)
        XCTAssertEqual(number("_xlfn.LET(_xlpm.x,5,_xlpm.x*_xlpm.x)"), 25)
    }

    func testRangesArraysAndSumproduct() {
        let cells: [String: Value] = ["A1": .number(1), "A2": .number(2), "A3": .number(3),
                                      "B1": .string("x"), "B2": .string("y"), "B3": .string("x")]
        XCTAssertEqual(number("SUM(A1:A3)", cells), 6)
        XCTAssertEqual(number("SUMPRODUCT((B1:B3=\"x\")*A1:A3)", cells), 4)
        XCTAssertEqual(number("MAX((B1:B3=\"y\")*A1:A3)", cells), 2)
        XCTAssertEqual(number("SUMPRODUCT(IFERROR(A1:A3/(A1:A3-2),0))", cells), -1 + 3)
        XCTAssertEqual(number("INDEX(A1:A3,MATCH(\"y\",B1:B3,0))", cells), 2)
        XCTAssertEqual(number("MATCH(TRUE,INDEX(A1:A3>1,0),0)", cells), 2)
        XCTAssertEqual(number("ROWS(A1:A3)+ROW(A2)", cells), 5)
    }

    func testConditionalAggregates() {
        let cells: [String: Value] = ["A1": .number(2030), "A2": .number(2031), "A3": .number(2032),
                                      "B1": .number(10), "B2": .number(-5), "B3": .number(7)]
        XCTAssertEqual(number("COUNTIF(A1:A3,\">=\"&2031)", cells), 2)
        XCTAssertEqual(number("SUMIF(A1:A3,\"<2032\",B1:B3)", cells), 5)
        XCTAssertEqual(number("MINIFS(B1:B3,A1:A3,\">=2031\")", cells), -5)
        XCTAssertEqual(number("SUMIFS(B1:B3,A1:A3,\">2030\",B1:B3,\">0\")", cells), 7)
        XCTAssertEqual(number("COUNTIFS(A1:A3,\"<=2031\")", cells), 2)
    }

    func testStatistics() {
        let cells: [String: Value] = ["A1": .number(1), "A2": .number(2), "A3": .number(3), "A4": .number(4),
                                      "A5": .string("Text")]
        XCTAssertEqual(number("MEDIAN(A1:A5)", cells), 2.5)
        XCTAssertEqual(number("PERCENTILE(A1:A4,0.1)", cells), 1.3, accuracy: 1e-12)
        XCTAssertEqual(number("COUNT(A1:A5)", cells), 4)
        XCTAssertEqual(number("AVERAGE(A1:A4)", cells), 2.5)
        XCTAssertEqual(number("STDEV(A1:A4)", cells), 1.2909944487358056, accuracy: 1e-12)
    }

    func testRoundingAndMath() {
        XCTAssertEqual(number("ROUND(2.675,2)"), 2.68)
        XCTAssertEqual(number("ROUND(-2.5,0)"), -3)
        XCTAssertEqual(number("ROUNDDOWN(1234.56,-1)"), 1230)
        XCTAssertEqual(number("EXP(LN(5))"), 5, accuracy: 1e-12)
        XCTAssertEqual(number("SQRT(16)+ABS(-1)+MOD(-1,3)"), 7)
    }

    func testDatesAndTextFormats() {
        XCTAssertEqual(number("YEAR(DATE(2026,9,28))"), 2026)
        XCTAssertEqual(number("DATE(2026,1,1)"), 46023)
        XCTAssertEqual(evaluate("TEXT(DATE(2026,9,28),\"dd.mm.yyyy\")"), .string("28.09.2026"))
        XCTAssertEqual(evaluate("TEXT(1234567.891,\"#,##0\")"), .string("1.234.568"))
        XCTAssertEqual(evaluate("TEXT(0.0625,\"0.0%\")"), .string("6,3%"))
        XCTAssertEqual(evaluate("TEXT(0.319,\"0%\")"), .string("32%"))
        XCTAssertEqual(evaluate("FIXED(149287.4,0)"), .string("149.287"))
        XCTAssertEqual(NumberFormat.format(-1234.5, code: "#,##0\" €\""), "-1.235 €")
        XCTAssertEqual(NumberFormat.format(430, code: "#,##0\" €/Mon.\""), "430 €/Mon.")
    }

    func testArrayFormulaShapes() {
        let cells: [String: Value] = ["A1": .number(1), "A2": .number(2), "B1": .number(10), "B2": .number(20)]
        // Eine Zelle zeigt das erste Element; einzelne Elemente über INDEX
        XCTAssertEqual(number("TRANSPOSE(A1:B2)", cells), 1)
        XCTAssertEqual(number("INDEX(TRANSPOSE(A1:B2),1,2)", cells), 2)
        XCTAssertEqual(number("INDEX(TRANSPOSE(A1:B2),2,1)", cells), 10)
        XCTAssertEqual(number("SUM(A1:A2*B1:B2)", cells), 50)
    }

    func testUnknownFunctionGivesNameError() {
        XCTAssertEqual(evaluate("FOOBAR(1)"), .error(.name))
    }

    func testTokenizerReferences() throws {
        let tokens = try FormulaTokenizer.tokenize("'MC-Rechnung'!$C$4:BE4+Sheet1!A1")
        XCTAssertEqual(tokens.first, .reference(sheet: "MC-Rechnung",
                                               start: .init(row: 4, column: 3, rowAbsolute: true, columnAbsolute: true),
                                               end: .init(row: 4, column: 57, rowAbsolute: false, columnAbsolute: false)))
        XCTAssertNil(FormulaTokenizer.parseCell("InitialCapital"))
        XCTAssertNotNil(FormulaTokenizer.parseCell("$XFD$1"))
    }

    func testRelativeKeysMatchForCopiedFormulas() {
        // Gleiche Formel eine Zeile tiefer → gleicher Schlüssel
        XCTAssertEqual(FormulaParser.relativeKey("A1+$B$2*\"A1\"", row: 1, column: 3),
                       FormulaParser.relativeKey("A2+$B$2*\"A1\"", row: 2, column: 3))
        XCTAssertNotEqual(FormulaParser.relativeKey("A1+1", row: 1, column: 3),
                          FormulaParser.relativeKey("A1+1", row: 2, column: 3))
    }
}

final class WorkbookTests: XCTestCase {
    func testLoadsSampleWorkbookAndMatchesStoredValues() throws {
        let model = try WorkbookLoader.load(data: SamplePlan.workbook())
        XCTAssertEqual(model.sheets.map(\.name), ["Eingaben", "Berechnung", "Simulation", "Dashboard-Daten", "Dashboard"])
        XCTAssertEqual(model.charts.count, 1)
        let report = ConsistencyCheck.run(model)
        XCTAssertTrue(report.matches, report.mismatches.prefix(5).map { "\($0.sheetName)!\($0.address): \($0.appText) vs \($0.fileText)" }.joined(separator: "; "))
        XCTAssertGreaterThan(report.checkedCells, 200)
        // Heruntergezogene Formeln werden nur einmal übersetzt
        XCTAssertLessThan(model.formulas.count, 40)
    }

    func testOverridesRecalculateEverything() throws {
        let model = try WorkbookLoader.load(data: SamplePlan.workbook())
        let inputs = PlanInputs.items(in: model)
        let workStop = try XCTUnwrap(inputs.first { $0.label == "Arbeitsende" })
        let calculation = Calculation(workbook: model, overrides: [workStop.key: .number(2035)])
        var changed = SamplePlan.Inputs()
        changed.workStop = 2035
        let expected = SamplePlan.expected(changed)
        let simulation = try XCTUnwrap(model.sheetIndex("Simulation"))
        for (offset, row) in expected.enumerated() {
            XCTAssertEqual(calculation.value(sheet: simulation, row: offset + 2, column: 5).number ?? -1, row.depot,
                           accuracy: 0.005, "Jahr \(row.year)")
        }
        // Auch die Matrixformel im Datenblatt und das Diagramm folgen der Änderung
        XCTAssertEqual(calculation.value("Dashboard-Daten", "B12").number ?? -1, expected[10].depot, accuracy: 0.005)
        let chart = model.charts[0].chart(using: calculation)
        XCTAssertEqual(chart.series.first?.values[10] ?? -1, expected[10].depot, accuracy: 0.005)
        XCTAssertEqual(chart.series.first?.name, "Depot real")
        XCTAssertEqual(chart.series.first?.dash, .dashed)
    }

    func testInputsAreDetectedWithControls() throws {
        let model = try WorkbookLoader.load(data: SamplePlan.workbook())
        let items = PlanInputs.items(in: model)
        func control(_ label: String) -> InputItem.Control? { items.first { $0.label == label }?.control }
        XCTAssertEqual(items.first?.section, "Zentrale Stellgrößen")
        XCTAssertEqual(control("Arbeitsende"), .year(minimum: nil, maximum: nil))
        XCTAssertEqual(control("Rendite real"), .percent(minimum: nil, maximum: nil))
        XCTAssertEqual(control("Jährlicher Bedarf"), .amount(unit: "€/Jahr", minimum: nil, maximum: nil))
        XCTAssertEqual(control("Immobilie verkaufen?"), .choice(["Ja", "Nein"]))
        XCTAssertEqual(control("Zielalter"), .number(unit: "Jahre", minimum: nil, maximum: nil))
        XCTAssertEqual(control("Rente ab (berechnet)"), .computed)
        // Keine Auswahlliste – Optionen stammen aus den Vergleichen in den Formeln
        XCTAssertEqual(control("Rente Alex: Beginn mit"), .choice(["63 (mit Abschlag)", "67 (ohne Abschlag)"]))
        XCTAssertEqual(items.first { $0.label == "Startkapital" }?.section, "Vermögen")
        XCTAssertEqual(PlanInputs.inputCell(forName: "WorkStopYear", in: model)?.a1, "C7")
    }

    func testDashboardReportBlocks() throws {
        let model = try WorkbookLoader.load(data: SamplePlan.workbook())
        let blocks = SheetReport.blocks(sheet: "Dashboard", calculation: Calculation(workbook: model))
        XCTAssertEqual(blocks.first, .title("Plan — Dashboard"))
        guard case .section(let section) = blocks[1] else { return XCTFail("Abschnitt erwartet") }
        XCTAssertEqual(section, "1 · AUF EINEN BLICK")
        guard case .tiles(let tiles) = blocks[2] else { return XCTFail("Kacheln erwartet") }
        XCTAssertEqual(tiles.count, 2)
        XCTAssertEqual(tiles[0].value.text, "300.000 €")
        XCTAssertEqual(tiles[1].label, "Depot 2060")
        XCTAssertTrue(blocks.contains(.bullet("Rendite 3,0% real, Ziel 2060")))
        // Diagramm erscheint nach dem Abschnitt, über dem es verankert ist
        guard case .chart(let chart) = blocks.last else { return XCTFail("Diagramm am Ende erwartet") }
        XCTAssertEqual(chart.title, "Depotverlauf")
        XCTAssertEqual(chart.categories.first, "2026")
    }

    func testYearTableAndMetrics() throws {
        let model = try WorkbookLoader.load(data: SamplePlan.workbook())
        let calculation = Calculation(workbook: model)
        let table = try XCTUnwrap(YearTable.build(calculation: calculation))
        XCTAssertEqual(table.rows.count, SamplePlan.endYear - SamplePlan.startYear + 1)
        XCTAssertEqual(table.persons, ["Alex"])
        XCTAssertEqual(table.realDepotColumn, 4)
        let metrics = PlanMetrics.compute(calculation)
        let expected = SamplePlan.expected(SamplePlan.Inputs())
        XCTAssertEqual(metrics.targetYear, 2060)
        XCTAssertEqual(metrics.depotAtTarget ?? -1, expected.first { $0.year == 2060 }!.depot, accuracy: 0.005)
        XCTAssertEqual(metrics.reachesTarget, expected.filter { $0.year >= 2030 && $0.year <= 2060 }.allSatisfy { $0.depot > 0 })
    }

    func testAnalyses() throws {
        let model = try WorkbookLoader.load(data: SamplePlan.workbook())
        let document = PlanDocument(workbook: model)
        let candidates = PlanAnalyses.workStopCandidates(model, overrides: [:])
        XCTAssertEqual(candidates.first?.year, 2027)
        // Später aufhören hilft nie
        let depots = candidates.map { $0.metrics.depotAtTarget ?? 0 }
        XCTAssertEqual(depots, depots.sorted())

        let combinations = PlanAnalyses.pensionCombinations(model, items: document.inputs, overrides: [:])
        XCTAssertEqual(combinations.count, 2)

        let stress = try XCTUnwrap(PlanAnalyses.stressTest(model, overrides: [:], startYear: 2030, years: 3,
                                                           crashReturn: -0.3))
        XCTAssertLessThan(stress.stressed.depotAtTarget ?? 0, stress.base.depotAtTarget ?? 0)
        XCTAssertEqual(stress.stressed.depotByYear[2029] ?? -1, stress.base.depotByYear[2029] ?? -2, accuracy: 0.005)
    }

    func testScenarioChangesSurviveReimport() throws {
        let document = PlanDocument(workbook: try WorkbookLoader.load(data: SamplePlan.workbook()))
        let need = try XCTUnwrap(document.inputs.first { $0.label == "Jährlicher Bedarf" })
        let changes = document.changes(for: [need.key: .number(25_000)])
        XCTAssertEqual(changes, [ScenarioChange(sheet: "Eingaben", address: "C10", label: "Jährlicher Bedarf",
                                                value: .number(25_000))])
        let encoded = try JSONEncoder().encode(SavedScenario(name: "Test", changes: changes))
        let decoded = try JSONDecoder().decode(SavedScenario.self, from: encoded)
        let reloaded = PlanDocument(workbook: try WorkbookLoader.load(data: SamplePlan.workbook()))
        XCTAssertEqual(reloaded.overrides(for: decoded.changes), [need.key: .number(25_000)])
    }

    func testSnapshotContainsEverything() throws {
        let document = PlanDocument(workbook: try WorkbookLoader.load(data: SamplePlan.workbook()))
        let snapshot = document.snapshot()
        XCTAssertFalse(snapshot.dashboard.isEmpty)
        XCTAssertEqual(snapshot.years?.rows.count, 40)
        XCTAssertEqual(snapshot.inputValues.count, document.inputs.count)
    }

    func testTimelineFromSimulationSheet() throws {
        let document = PlanDocument(workbook: try WorkbookLoader.load(data: SamplePlan.workbook()))
        let timeline = document.snapshot().timeline
        XCTAssertEqual(timeline.first { $0.kind == .workStop }?.year, 2030)
        XCTAssertEqual(timeline.last?.kind, .target)
        XCTAssertEqual(timeline.last?.year, 2060)
        XCTAssertEqual(PlanTimeline.cleanName("Zeitwertkonto brutto"), "Zeitwertkonto")
        XCTAssertEqual(PlanTimeline.compact(149_287), "149 Tsd. €")
    }

    func testProbabilityHelpersAndMissingNames() throws {
        XCTAssertEqual(PlanAnalyses.probabilityValue(.string("39%")) ?? -1, 0.39, accuracy: 1e-12)
        XCTAssertEqual(PlanAnalyses.probabilityValue(.number(0.8)) ?? -1, 0.8, accuracy: 1e-12)
        let model = try WorkbookLoader.load(data: SamplePlan.workbook())
        XCTAssertEqual(PlanAnalyses.missingNames(in: model), [])
        let plan = try XCTUnwrap(PlanAnalyses.workStopYears(model, overrides: [:]))
        XCTAssertEqual(plan.years.first, 2027)
        let candidate = PlanAnalyses.workStopCandidate(model, overrides: [:], input: plan.input, year: 2032)
        XCTAssertEqual(candidate.metrics.workStopYear, 2032)
        XCTAssertNil(candidate.probability)
    }

    func testChartDataFromSnapshot() throws {
        func cell(_ number: Double) -> DisplayValue { DisplayValue(text: "", number: number) }
        let header = ["Jahr", "Alter Alex", "Schlechteste 10 %", "25 %", "Median", "75 %", "Beste 10 %", "Feste Rendite"]
        let rows = [[2030, 55, 10, 20, 30, 40, 50, 33].map { cell(Double($0)) },
                    [2031, 56, -5, 15, 25, 35, 60, 28].map { cell(Double($0)) }]
        let fan = PlanChartData.fanPoints([.text("x"), .table(header: header, rows: rows)])
        XCTAssertEqual(fan.count, 2)
        XCTAssertEqual(fan[1].p10, -5)
        XCTAssertEqual(fan[1].median, 25)
        XCTAssertEqual(fan[0].fixed, 33)

        let document = PlanDocument(workbook: try WorkbookLoader.load(data: SamplePlan.workbook()))
        let charts = document.snapshot().charts
        XCTAssertEqual(charts.workStopYear, 2030)
        XCTAssertEqual(charts.ages[2030], [60])
        // Bedarf je Monat ab Arbeitsende: 20.000 € / 12, gedeckt aus dem Depot
        let point = try XCTUnwrap(charts.income.first { $0.year == 2031 })
        XCTAssertEqual(point.need, 20_000 / 12, accuracy: 0.01)
        XCTAssertEqual(point.fromDepot, 20_000 / 12, accuracy: 0.01)
        // Ohne Spalte „Depot Jahresanfang“ gibt es keine Entnahmequote (statt einer falschen)
        XCTAssertTrue(charts.withdrawalRate.isEmpty)
    }

    func testFixedFactsAreNotEditable() {
        XCTAssertTrue(PlanInputs.isFixedFact("Geburtsjahr Alex"))
        XCTAssertTrue(PlanInputs.isFixedFact("Alex: Rentenbeginn mit 63 (Jahr, mit Abschlag)"))
        XCTAssertFalse(PlanInputs.isFixedFact("Kim: Monat des Rentenbeginns"))
        XCTAssertFalse(PlanInputs.isFixedFact("Gesetzliche Rente Alex: Beginn mit"))
        XCTAssertFalse(PlanInputs.isFixedFact("Arbeitsende"))
    }

    func testListOptionsWithCommasInParentheses() {
        XCTAssertEqual(WorkbookLoader.splitListOptions("2045 (67 J., Regelbeginn),2044 (66 J.),Kapital"),
                       ["2045 (67 J., Regelbeginn)", "2044 (66 J.)", "Kapital"])
    }

    func testRejectsNonXLSX() {
        XCTAssertThrowsError(try WorkbookLoader.load(data: Data("kein zip".utf8)))
    }

    func testLargeSingleLineSheetIsReadWithoutXMLParserLimits() throws {
        // Google Sheets schreibt große Blätter in eine einzige Zeile
        var book = TestWorkbook()
        var cells: [String: TestWorkbook.Cell] = [:]
        for row in 1...3000 {
            cells["A\(row)"] = .init(formula: nil, value: .number(Double(row)))
            cells["B\(row)"] = .init(formula: "A\(row)*2", value: .number(Double(row * 2)))
        }
        book.sheet("Gross", cells)
        let model = try WorkbookLoader.load(data: book.data())
        XCTAssertTrue(ConsistencyCheck.run(model).matches)
        XCTAssertEqual(model.formulas.count, 1)
    }

    func testCalculationWorkerHandlesDeepChains() async throws {
        // 5.000 Zellen, die jeweils auf die vorige verweisen → sehr tiefe Rekursion (echte Dateien: ~100)
        var cells: [CellModel] = [CellModel(row: 1, column: 1, content: .constant(.number(1)), style: 0, cached: .number(1))]
        let formula = try FormulaParser(sheetIndex: { _ in nil }, definedName: { _ in nil }).parse("A1+1", row: 2, column: 1)
        for row in 2...5_000 {
            cells.append(CellModel(row: row, column: 1, content: .formula(0), style: 0, cached: .empty))
        }
        let model = WorkbookModel(sheets: [SheetModel(name: "Kette", cells: cells, validations: [])], formulas: [formula],
                                  formulaTexts: ["A1+1"], names: [], styles: [.standard], charts: [], importedAt: Date())
        let worker = CalculationWorker()
        let result = await worker.run { Calculation(workbook: model).value(sheet: 0, row: 5_000, column: 1) }
        XCTAssertEqual(result, .number(5_000))
    }
}
