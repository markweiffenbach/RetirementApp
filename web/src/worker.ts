// Rechen-Worker: hält die übersetzte Arbeitsmappe im Speicher und rechnet auf Anfrage.
// Enthält keinerlei Netzwerk-Code.
import { Calculation, numKey } from './core/calc';
import { consistencySummary, runConsistency } from './core/consistency';
import { loadWorkbook } from './core/loader';
import { CK, Workbook, parseKey } from './core/model';
import {
  CHANGELOG_SHEET, GUIDE_SHEET, InputItem, MONTE_CARLO_SHEET, DASHBOARD_SHEET, inputItems, isEditable, missingNames, paragraphs,
  pensionCombinations, snapshot, stressTest, updatesLog, workStopCandidate, workStopYears,
} from './core/plan';
import { StoredValue, Value, loadValue, storeValue } from './core/values';
import { readScenarios } from './core/scenariosheet';
import { readActuals } from './core/actuals';
import { a1 } from './core/xlsx';

let workbook: Workbook | null = null;
let inputs: InputItem[] = [];

type Overrides = [string, StoredValue][];

function toMap(list: Overrides): Map<number, Value> {
  const out = new Map<number, Value>();
  for (const [id, v] of list) { const k = parseKey(id); out.set(numKey(k.sheet, k.row, k.column), loadValue(v)); }
  return out;
}

function need(): Workbook {
  if (!workbook) throw new Error('Keine Datei geladen.');
  return workbook;
}

const handlers: Record<string, (p: any) => unknown | Promise<unknown>> = {
  async load(p: { bytes: ArrayBuffer }) {
    workbook = null;
    workbook = await loadWorkbook(new Uint8Array(p.bytes), (message) => (self as any).postMessage({ progress: message }));
    inputs = inputItems(workbook);
    const wb = workbook;
    return {
      info: {
        sheetCount: wb.sheets.length,
        sheetNames: wb.sheets.map((s) => s.name),
        editableInputs: inputs.filter(isEditable).length,
        hasDashboard: wb.sheetIndex(DASHBOARD_SHEET) !== null,
        hasMonteCarlo: wb.sheetIndex(MONTE_CARLO_SHEET) !== null,
        missingNames: missingNames(wb),
      },
      inputs,
      scenarios: readScenarios(wb),
      actuals: readActuals(wb),
    };
  },
  snapshot(p: { overrides: Overrides }) {
    return snapshot(need(), inputs, toMap(p.overrides));
  },
  extras() {
    const wb = need();
    const calc = new Calculation(wb);
    const report = runConsistency(wb, calc);
    return {
      consistency: { checkedCells: report.checkedCells, mismatchCount: report.mismatches.length, summary: consistencySummary(report),
        mismatches: report.mismatches.slice(0, 200) },
      log: updatesLog(calc),
      guide: paragraphs(calc, GUIDE_SHEET),
      changeLog: paragraphs(calc, CHANGELOG_SHEET),
    };
  },
  workStopYears(p: { overrides: Overrides }) {
    return workStopYears(need(), toMap(p.overrides));
  },
  workStopCandidate(p: { overrides: Overrides; input: { sheet: number; row: number; column: number }; year: number; probabilityCell: string | null }) {
    return workStopCandidate(need(), toMap(p.overrides), p.input, p.year, p.probabilityCell);
  },
  pensionCombinations(p: { overrides: Overrides }) {
    return pensionCombinations(need(), inputs, toMap(p.overrides));
  },
  stressTest(p: { overrides: Overrides; startYear: number; years: number; crashReturn: number }) {
    return stressTest(need(), toMap(p.overrides), p.startYear, p.years, p.crashReturn);
  },
  /** Ergebnisse aller Formelzellen mit den Änderungen (für den Szenario-Export). */
  formulaResults(p: { overrides: Overrides }) {
    const wb = need();
    const calc = new Calculation(wb, toMap(p.overrides));
    const out: { sheet: string; address: string; value: StoredValue }[] = [];
    wb.sheets.forEach((sheet, si) => {
      for (const cell of sheet.cells) {
        if (cell.kind === CK.Const) continue;
        out.push({ sheet: sheet.name, address: a1(cell.row, cell.column), value: storeValue(calc.value(si, cell.row, cell.column)) });
      }
    });
    return out;
  },
  clear() {
    workbook = null;
    inputs = [];
    return true;
  },
};

self.onmessage = async (event: MessageEvent) => {
  const { id, type, payload } = event.data;
  try {
    const result = await handlers[type](payload);
    (self as any).postMessage({ id, result });
  } catch (error) {
    (self as any).postMessage({ id, error: error instanceof Error ? error.message : String(error) });
  }
};
