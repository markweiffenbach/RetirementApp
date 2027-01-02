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
import { depotSlot } from './core/depot';
import { Goal, HistorySetup, VariationSet, goalRange, historyRun, historySetup, meetsGoal, runVariations, shiftedReturns, variationSets } from './core/analyses';
import { traceCell } from './core/trace';
import { a1 } from './core/xlsx';

let workbook: Workbook | null = null;
let inputs: InputItem[] = [];
/** Zuletzt für „Wie entsteht der Wert?“ benutzte Rechnung – beim Weitertippen muss nicht alles neu gerechnet werden. */
let traceCalc: { key: string; calc: Calculation } | null = null;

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
    traceCalc = null;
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
      depot: depotSlot(wb, new Calculation(wb)),
    };
  },
  snapshot(p: { overrides: Overrides; monteCarlo?: boolean }) {
    return snapshot(need(), inputs, toMap(p.overrides), p.monteCarlo !== false);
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
  variationSets(p: { overrides: Overrides }) {
    const changed = toMap(p.overrides);
    return variationSets(inputs, (i) => changed.get(numKey(i.key.sheet, i.key.row, i.key.column)) ?? i.original);
  },
  runVariations(p: { overrides: Overrides; set: VariationSet }) {
    return runVariations(need(), toMap(p.overrides), p.set);
  },
  goalRange(p: { id: string; current: StoredValue }) {
    const item = inputs.find((i) => i.id === p.id);
    return item ? goalRange(item, loadValue(p.current)) : null;
  },
  meetsGoal(p: { overrides: Overrides; id: string; value: number; goal: Goal }) {
    return meetsGoal(need(), toMap(p.overrides), parseKey(p.id), p.value, p.goal);
  },
  historySetup(p: { overrides: Overrides; fromStart: boolean }) {
    return historySetup(need(), toMap(p.overrides), p.fromStart);
  },
  historyRuns(p: { overrides: Overrides; setup: HistorySetup; stockShare: number; starts: number[] }) {
    const wb = need(), overrides = toMap(p.overrides), returns = shiftedReturns(p.setup.realReturn, p.stockShare);
    return p.starts.map((start) => historyRun(wb, overrides, p.setup, returns, start));
  },
  trace(p: { overrides: Overrides; key: string }) {
    const key = JSON.stringify(p.overrides);
    if (traceCalc?.key !== key) traceCalc = { key, calc: new Calculation(need(), toMap(p.overrides)) };
    return traceCell(parseKey(p.key), traceCalc.calc, inputs);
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
    traceCalc = null;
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
