import Foundation

public enum WorkbookLoadError: Error, LocalizedError {
    case noSheets

    public var errorDescription: String? {
        switch self {
        case .noSheets: return "Die Excel-Datei enthält keine Tabellenblätter."
        }
    }
}

/// Liest eine .xlsx-Datei vollständig ein und übersetzt alle Formeln.
public enum WorkbookLoader {
    public static func load(url: URL) throws -> WorkbookModel {
        try load(data: Data(contentsOf: url))
    }

    public static func load(data: Data) throws -> WorkbookModel {
        let package = try XLSXPackage(data: data)
        guard !package.sheetNames.isEmpty else { throw WorkbookLoadError.noSheets }
        let styles = (try? readStyles(package)) ?? [.standard]

        // 1. Rohdaten aller Blätter
        var rawSheets: [(cells: [RawCellData], validations: [RawValidation])] = []
        for name in package.sheetNames {
            let parsed = try SheetStreamParser.parse(package.sheetData(named: name))
            rawSheets.append((parsed.cells, parsed.validations))
        }
        let sheetNames = package.sheetNames
        func sheetIndex(_ name: String) -> Int? {
            sheetNames.firstIndex(of: name) ?? sheetNames.firstIndex { $0.caseInsensitiveCompare(name) == .orderedSame }
        }

        // 2. Benannte Bereiche
        let nameParser = FormulaParser(sheetIndex: sheetIndex, definedName: { _ in nil })
        var names: [DefinedName] = []
        var nameExpressions: [String: Expression] = [:]
        for (name, text) in package.definedNameTexts {
            guard let compiled = try? nameParser.parse(text, row: 1, column: 1) else { continue }
            switch compiled.expression {
            case .cell(let target) where target.sheet >= 0:
                let absolute = CellTarget.absolute(sheet: target.sheet, row: target.row, column: target.column)
                nameExpressions[name.uppercased()] = .cell(absolute)
                names.append(DefinedName(name: name, area: CellArea(sheet: target.sheet, top: target.row,
                                                                    left: target.column, bottom: target.row,
                                                                    right: target.column), constant: nil))
            case .area(let start, let end) where start.sheet >= 0:
                nameExpressions[name.uppercased()] = .area(
                    .absolute(sheet: start.sheet, row: start.row, column: start.column),
                    .absolute(sheet: end.sheet < 0 ? start.sheet : end.sheet, row: end.row, column: end.column))
                names.append(DefinedName(name: name, area: CellArea(sheet: start.sheet, top: start.row,
                                                                    left: start.column, bottom: end.row,
                                                                    right: end.column), constant: nil))
            case .number(let number):
                nameExpressions[name.uppercased()] = .number(number)
                names.append(DefinedName(name: name, area: nil, constant: .number(number)))
            case .string(let text):
                nameExpressions[name.uppercased()] = .string(text)
                names.append(DefinedName(name: name, area: nil, constant: .string(text)))
            default:
                continue
            }
        }

        // 3. Formeln übersetzen; gleiche Formeln (in R1C1-Form) werden nur einmal übersetzt
        let parser = FormulaParser(sheetIndex: sheetIndex, definedName: { nameExpressions[$0.uppercased()] })
        var formulas: [CompiledFormula] = []
        var formulaTexts: [String] = []
        var formulaIndex: [String: Int] = [:]

        var fastIndex: [[UInt8]: Int] = [:]
        func compile(_ text: String, row: Int, column: Int) -> Int {
            let fastKey = FormulaParser.relativeKey(text, row: row, column: column)
            if let existing = fastIndex[fastKey] { return existing }
            let id: Int
            if let tokens = try? FormulaTokenizer.tokenize(text) {
                let key = FormulaParser.canonicalKey(tokens: tokens, row: row, column: column)
                if let existing = formulaIndex[key] {
                    id = existing
                } else {
                    let compiled = (try? parser.parse(tokens: tokens, row: row, column: column))
                        ?? CompiledFormula(expression: .error(.name), localCount: 0)
                    formulas.append(compiled)
                    formulaTexts.append(text)
                    id = formulas.count - 1
                    formulaIndex[key] = id
                }
            } else {
                formulas.append(CompiledFormula(expression: .error(.name), localCount: 0))
                formulaTexts.append(text)
                id = formulas.count - 1
            }
            fastIndex[fastKey] = id
            return id
        }

        var sheets: [SheetModel] = []
        for (sheetNumber, raw) in rawSheets.enumerated() {
            var sharedMasters: [String: Int] = [:]
            var cells: [CellModel] = []
            cells.reserveCapacity(raw.cells.count)
            var spillAreas: [(area: CellArea, row: Int, column: Int)] = []

            for data in raw.cells {
                let cached = cachedValue(data, sharedStrings: package.sharedStrings)
                var content: CellContent = .constant(cached)
                switch data.formulaKind {
                case .normal?:
                    if let text = data.formula { content = .formula(compile(text, row: data.row, column: data.column)) }
                case .shared(let index, _)?:
                    if let text = data.formula {
                        let id = compile(text, row: data.row, column: data.column)
                        sharedMasters[index] = id
                        content = .formula(id)
                    } else if let id = sharedMasters[index] {
                        content = .formula(id)
                    }
                case .array(let ref)?:
                    if let text = data.formula {
                        let id = compile(text, row: data.row, column: data.column)
                        let area = parseArea(ref, sheet: sheetNumber)
                            ?? CellArea(sheet: sheetNumber, top: data.row, left: data.column,
                                        bottom: data.row, right: data.column)
                        content = .arrayFormula(id, rows: area.rows, columns: area.columns)
                        if area.rows > 1 || area.columns > 1 {
                            spillAreas.append((area, data.row, data.column))
                        }
                    }
                case nil:
                    break
                }
                cells.append(CellModel(row: data.row, column: data.column, content: content,
                                       style: styles.indices.contains(data.style) ? data.style : 0, cached: cached))
            }

            // Zellen im Ergebnisbereich von Matrixformeln (dort stehen nur gespeicherte Werte)
            if !spillAreas.isEmpty {
                var lookup: [Int: Int] = [:]
                for (index, cell) in cells.enumerated() { lookup[cell.row << 16 | cell.column] = index }
                for spill in spillAreas {
                    for row in spill.area.top...spill.area.bottom {
                        for column in spill.area.left...spill.area.right where !(row == spill.row && column == spill.column) {
                            let content = CellContent.spill(row: spill.row, column: spill.column)
                            if let index = lookup[row << 16 | column] {
                                if case .constant = cells[index].content { cells[index].content = content }
                            } else {
                                cells.append(CellModel(row: row, column: column, content: content, style: 0,
                                                       cached: .empty))
                            }
                        }
                    }
                }
            }

            let validations = raw.validations.compactMap { makeValidation($0, sheet: sheetNumber) }
            sheets.append(SheetModel(name: sheetNames[sheetNumber], cells: cells, validations: validations))
        }

        let charts = ExcelChartReader.charts(in: package, sheetIndex: sheetIndex)
        return WorkbookModel(sheets: sheets, formulas: formulas, formulaTexts: formulaTexts, names: names,
                             styles: styles, charts: charts, importedAt: Date())
    }

    // MARK: - Hilfen

    static func cachedValue(_ data: RawCellData, sharedStrings: [String]) -> Value {
        switch data.type {
        case "s":
            guard let raw = data.value, let index = Int(raw.trimmingCharacters(in: .whitespaces)),
                  sharedStrings.indices.contains(index) else { return .empty }
            return .string(sharedStrings[index])
        case "str":
            return data.value.map(Value.string) ?? .string("")
        case "inlineStr":
            return .string(data.inlineText ?? data.value ?? "")
        case "b":
            return .bool(data.value?.trimmingCharacters(in: .whitespaces) == "1")
        case "e":
            return .error(FormulaError(code: data.value ?? "#VALUE!"))
        default:
            guard let raw = data.value?.trimmingCharacters(in: .whitespacesAndNewlines), let number = Double(raw) else {
                return .empty
            }
            return .number(number)
        }
    }

    /// `B71:B125` → Bereich. Einzelzelle `D71` → 1×1.
    static func parseArea(_ text: String, sheet: Int) -> CellArea? {
        let parts = text.replacingOccurrences(of: "$", with: "").split(separator: ":").map(String.init)
        guard let first = parts.first, let start = CellAddress(first) else { return nil }
        let end = parts.count > 1 ? CellAddress(parts[1]) ?? start : start
        return CellArea(sheet: sheet, top: start.row, left: start.column, bottom: end.row, right: end.column)
    }

    private static func makeValidation(_ raw: RawValidation, sheet: Int) -> DataValidation? {
        let areas = raw.sqref.split(separator: " ").compactMap { parseArea(String($0), sheet: sheet) }
        guard !areas.isEmpty else { return nil }
        switch raw.type {
        case "list":
            var options: [String] = []
            if let formula = raw.formula1?.trimmingCharacters(in: .whitespaces), formula.hasPrefix("\"") {
                let inner = formula.dropFirst().dropLast(formula.hasSuffix("\"") ? 1 : 0)
                options = splitListOptions(String(inner))
            }
            return DataValidation(kind: .list, options: options, minimum: nil, maximum: nil, prompt: raw.prompt,
                                  areas: areas)
        case "decimal", "whole", "date":
            return DataValidation(kind: raw.type == "decimal" ? .decimal : (raw.type == "whole" ? .whole : .date),
                                  options: [], minimum: raw.formula1.flatMap { Value.parseNumber($0) },
                                  maximum: raw.formula2.flatMap { Value.parseNumber($0) }, prompt: raw.prompt,
                                  areas: areas)
        default:
            return DataValidation(kind: .other, options: [], minimum: nil, maximum: nil, prompt: raw.prompt, areas: areas)
        }
    }

    /// Trennt „A,B (x, y),C“ an Kommas außerhalb von Klammern (Google Sheets erlaubt Kommas in Einträgen).
    static func splitListOptions(_ text: String) -> [String] {
        var options: [String] = []
        var current = ""
        var depth = 0
        for char in text {
            switch char {
            case "(", "[": depth += 1; current.append(char)
            case ")", "]": depth = max(0, depth - 1); current.append(char)
            case "," where depth == 0:
                options.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            default: current.append(char)
            }
        }
        options.append(current.trimmingCharacters(in: .whitespaces))
        return options.filter { !$0.isEmpty }
    }

    /// Zahlenformate und Schrift (fett, Größe) je Zellformat-Index.
    static func readStyles(_ package: XLSXPackage) throws -> [CellStyle] {
        guard let data = try package.part("xl/styles.xml") else { return [.standard] }
        let root = try XMLTreeBuilder.parse(data)
        var customFormats: [Int: String] = [:]
        for format in root.child("numFmts")?.children("numFmt") ?? [] {
            if let id = format.attribute("numFmtId").flatMap(Int.init), let code = format.attribute("formatCode") {
                customFormats[id] = code
            }
        }
        let fonts: [(bold: Bool, italic: Bool, size: Double)] = (root.child("fonts")?.children("font") ?? []).map { font in
            let bold = font.child("b").map { $0.attribute("val") != "0" && $0.attribute("val") != "false" } ?? false
            let italic = font.child("i").map { $0.attribute("val") != "0" && $0.attribute("val") != "false" } ?? false
            let size = font.child("sz")?.attribute("val").flatMap(Double.init) ?? 10
            return (bold, italic, size)
        }
        let formats = root.child("cellXfs")?.children("xf") ?? []
        guard !formats.isEmpty else { return [.standard] }
        return formats.map { xf in
            let id = xf.attribute("numFmtId").flatMap(Int.init) ?? 0
            let code = customFormats[id] ?? NumberFormat.builtIn(id)
            let font = xf.attribute("fontId").flatMap(Int.init).flatMap { fonts.indices.contains($0) ? fonts[$0] : nil }
            return CellStyle(numberFormat: code, bold: font?.bold ?? false, fontSize: font?.size ?? 10,
                             italic: font?.italic ?? false)
        }
    }
}
