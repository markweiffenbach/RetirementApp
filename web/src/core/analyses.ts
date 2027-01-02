// Analysen, die das Modell der Datei mehrfach durchrechnen: Was wirkt am stärksten, Zielwertsuche, historische Verläufe.
// Alles rechnet mit den Formeln der Datei – hier steht kein eigener Rechenweg für die Rentenplanung.
import { Calculation, ContextualOverride, numKey } from './calc';
import { HISTORY } from './history';
import type { CellKey, Workbook } from './model';
import { InputItem, PlanMetrics, buildYearTable, computeMetrics, isEditable, probabilityValue, reachesTarget } from './plan';
import { StoredValue, Value, concatText, numberOf } from './values';

const clamp = (v: number, min: number | null, max: number | null) => Math.min(max ?? Infinity, Math.max(min ?? -Infinity, v));
/** Rechenreste wie 0,07000000000000001 entfernen. */
const tidy = (v: number) => Number(v.toPrecision(12));
const cellId = (k: CellKey) => numKey(k.sheet, k.row, k.column);

/** Kleine ganze Zahlen wie „Zielalter 90“ oder „Anzahl Jahre“: in ganzen Schritten verändern, nicht in Prozent. */
const isSmallInteger = (item: InputItem, v: number) => item.control.type === 'number' && Number.isInteger(v) && Math.abs(v) <= 120;

// ---------- Was wirkt am stärksten? ----------

export interface Variation { value: StoredValue; text: string }
export interface VariationSet { id: string; input: CellKey; label: string; section: string; variations: Variation[] }

/** Je verstellbarer Eingabe die Werte, mit denen sie probeweise ersetzt wird. */
export function variationSets(items: InputItem[], current: (item: InputItem) => Value): VariationSet[] {
  return items.flatMap((item) => {
    if (!isEditable(item)) return [];
    const value = current(item), n = numberOf(value), c = item.control;
    let variations: Variation[] = [];
    const around = (step: number, min: number | null, max: number | null, text: (v: number, sign: string) => string) => {
      if (n === null) return;
      for (const [v, sign] of [[n - step, '−'], [n + step, '+']] as [number, string][]) {
        const x = tidy(clamp(v, min, max));
        if (x !== n) variations.push({ value: x, text: text(x, sign) });
      }
    };
    switch (c.type) {
      case 'percent': around(0.01, c.min, c.max, (_, s) => `${s}1 Prozentpunkt`); break;
      case 'year': around(1, c.min, c.max, (v) => String(v)); break;
      case 'amount': case 'number':
        if (!n) break;
        if (isSmallInteger(item, n)) around(1, c.min, c.max, (v) => String(v));
        else around(Math.abs(n) * 0.1, c.min, c.max, (_, s) => `${s}10 %`);
        break;
      case 'choice': {
        const now = concatText(value);
        const others = c.options.filter((o) => o !== now);
        if (others.length <= 3) variations = others.map((o) => ({ value: o, text: o }));
        break;
      }
    }
    return variations.length ? [{ id: item.id, input: item.key, label: item.label, section: item.section, variations }] : [];
  });
}

export interface VariationResult { text: string; depotAtTarget: number | null; reaches: boolean; depletionYear: number | null }

/** Rechnet die Varianten einer Eingabe durch (feste Rendite). */
export function runVariations(wb: Workbook, overrides: Map<number, Value>, set: VariationSet): VariationResult[] {
  return set.variations.map((v) => {
    const changed = new Map(overrides);
    changed.set(cellId(set.input), v.value as Value);
    const m = computeMetrics(new Calculation(wb, changed));
    return { text: v.text, depotAtTarget: m.depotAtTarget, reaches: reachesTarget(m), depletionYear: m.depletionYear };
  });
}

// ---------- Zielwertsuche ----------

export type Goal =
  | { type: 'reaches' }
  | { type: 'depot'; minimum: number }
  | { type: 'probability'; minimum: number; cell: string };

/** Ist das Ziel erfüllt, wenn die Eingabe diesen Wert hat? */
export function meetsGoal(wb: Workbook, overrides: Map<number, Value>, input: CellKey, value: number, goal: Goal): boolean {
  const changed = new Map(overrides);
  changed.set(cellId(input), value);
  const calc = new Calculation(wb, changed);
  if (goal.type === 'probability') {
    const [s, r, c] = goal.cell.split(':').map(Number);
    return (probabilityValue(calc.value(s, r, c)) ?? 0) >= goal.minimum - 1e-9;
  }
  const m = computeMetrics(calc);
  return goal.type === 'reaches' ? reachesTarget(m) : (m.depotAtTarget ?? -Infinity) >= goal.minimum;
}

export interface GoalRange { min: number; max: number; step: number }

/** Suchbereich und Schrittweite einer Eingabe; null, wenn sie keine Zahl ist. */
export function goalRange(item: InputItem, current: Value): GoalRange | null {
  const n = numberOf(current);
  if (!isEditable(item) || n === null) return null;
  const c = item.control;
  switch (c.type) {
    case 'percent': return { min: tidy(c.min ?? Math.min(n, Math.max(0, n - 0.05))), max: tidy(c.max ?? n + 0.05), step: 0.0005 };
    case 'year': return { min: c.min ?? n - 15, max: c.max ?? n + 15, step: 1 };
    case 'amount': case 'number': {
      if (isSmallInteger(item, n)) return { min: c.min ?? Math.min(0, n), max: c.max ?? Math.max(10, n * 2), step: 1 };
      const min = c.min ?? Math.min(0, n * 3), max = c.max ?? Math.max(1000, n * 3);
      const span = max - min;
      return { min, max, step: span <= 3000 ? 1 : span <= 30_000 ? 10 : span <= 3_000_000 ? 100 : 1000 };
    }
  }
  return null;
}

export interface GoalLimit { value: number; side: 'min' | 'max' }
export interface GoalOutcome {
  /** Ist das Ziel mit dem jetzigen Wert erfüllt? */
  currentMet: boolean;
  /** Grenzen, jeweils ein nachgerechneter Wert, der das Ziel erfüllt („mindestens“ / „höchstens“). */
  limits: GoalLimit[];
  evaluations: number;
}

/**
 * Sucht vom jetzigen Wert aus in beide Richtungen, wo das Ziel kippt (Intervallhalbierung auf einem Raster).
 * Es werden nur Grenzen gefunden, an denen sich das Ergebnis zwischen dem jetzigen Wert und dem Rand ändert.
 */
export async function solveGoal(current: number, range: GoalRange, test: (v: number) => Promise<boolean>): Promise<GoalOutcome> {
  let evaluations = 0;
  const check = (v: number) => { evaluations++; return test(v); };
  const currentMet = await check(current);
  const limits: GoalLimit[] = [];
  for (const end of [range.min, range.max]) {
    if (end === current || (end < current) !== (end === range.min)) continue;
    if ((await check(end)) === currentMet) continue;
    let met = currentMet ? current : end, failed = currentMet ? end : current;
    while (Math.abs(failed - met) > range.step * 1.000001) {
      const middle = tidy(Math.round((met + failed) / 2 / range.step) * range.step);
      if (middle <= Math.min(met, failed) || middle >= Math.max(met, failed)) break;
      if (await check(middle)) met = middle; else failed = middle;
    }
    limits.push({ value: met, side: met > failed ? 'min' : 'max' });
  }
  return { currentMet, limits, evaluations };
}

// ---------- Historische Verläufe ----------

export const HISTORY_YEARS = HISTORY.map((r) => r[0]);

/**
 * Historische Renditen einer Mischung aus Aktien (`stockShare`) und Anleihen, so verschoben, dass sie über die ganze
 * Historie im geometrischen Mittel genau `realReturn` ergeben. Übrig bleibt die Reihenfolge guter und schlechter Jahre.
 */
export function shiftedReturns(realReturn: number, stockShare: number): number[] {
  const logs = HISTORY.map(([, stocks, bonds]) => Math.log(1 + (stockShare * stocks + (1 - stockShare) * bonds) / 100));
  const shift = Math.log(1 + realReturn) - logs.reduce((a, b) => a + b, 0) / logs.length;
  return logs.map((l) => Math.exp(l + shift) - 1);
}

export interface HistorySetup {
  realReturn: number; target: CellKey; simulationSheet: number;
  /** Planjahre ab `firstYear` bis zum Zieljahr mit ihrer Zeile im Blatt „Simulation“. */
  rows: [year: number, sheetRow: number][];
  firstYear: number;
  /** Verlauf mit fester Rendite zum Vergleich. */
  base: PlanMetrics;
}

/** Vorbereitung; `fromStart` = Historie schon ab dem ersten Planjahr statt ab Arbeitsende. */
export function historySetup(wb: Workbook, overrides: Map<number, Value>, fromStart: boolean): HistorySetup | null {
  const area = wb.definedName('RealReturn')?.area;
  const simulation = wb.sheetIndex('Simulation');
  if (!area || simulation === null) return null;
  const calc = new Calculation(wb, overrides);
  const realReturn = numberOf(calc.value(area.sheet, area.top, area.left));
  const table = buildYearTable(calc);
  if (realReturn === null || !table?.rows.length) return null;
  const base = computeMetrics(calc, table);
  const firstYear = fromStart ? table.rows[0].year : base.workStopYear ?? table.rows[0].year;
  const last = base.targetYear ?? Infinity;
  const rows = table.rows.filter((r) => r.year >= firstYear && r.year <= last).map((r) => [r.year, r.sheetRow] as [number, number]);
  if (!rows.length) return null;
  return { realReturn, target: { sheet: area.sheet, row: area.top, column: area.left }, simulationSheet: simulation, rows, firstYear, base };
}

export interface HistoryRun {
  /** Historisches Jahr, das auf das erste Planjahr fällt. */
  start: number;
  /** Reicht die Historie bis zum Zieljahr? Sonst wurde sie von vorn (1928) fortgesetzt. */
  complete: boolean;
  metrics: PlanMetrics;
}

export function historyRun(wb: Workbook, overrides: Map<number, Value>, setup: HistorySetup, returns: number[], start: number): HistoryRun {
  const from = HISTORY_YEARS.indexOf(start);
  let complete = true;
  const rules = setup.rows.map(([year, row]): ContextualOverride => {
    const i = from + year - setup.firstYear;
    if (i >= returns.length) complete = false;
    return { target: setup.target, contextSheet: setup.simulationSheet, contextRows: new Set([row]), value: returns[i % returns.length] };
  });
  return { start, complete, metrics: computeMetrics(new Calculation(wb, overrides, rules)) };
}

export interface HistoryBand { year: number; low: number; median: number; high: number }

/** Je Jahr schlechteste 10 %, Median und beste 10 % der Verläufe. */
export function historyBands(runs: HistoryRun[], until: number | null): HistoryBand[] {
  const byYear = new Map<number, number[]>();
  for (const r of runs) for (const [y, v] of r.metrics.depotByYear) {
    if (until !== null && y > until) continue;
    const list = byYear.get(y);
    if (list) list.push(v); else byYear.set(y, [v]);
  }
  return [...byYear].sort((a, b) => a[0] - b[0]).map(([year, list]) => {
    list.sort((a, b) => a - b);
    const q = (p: number) => {
      const x = p * (list.length - 1), i = Math.floor(x);
      return list[i] + (list[Math.min(i + 1, list.length - 1)] - list[i]) * (x - i);
    };
    return { year, low: q(0.1), median: q(0.5), high: q(0.9) };
  });
}
