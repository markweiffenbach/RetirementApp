// Tests der Analysen mit der erfundenen Rentenplanung tests/fixtures/plan.xlsx (erzeugt mit plan.py).
// Die Erwartungen rechnet `model()` unabhängig vom Formel-Rechenkern aus.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  Goal, HISTORY_YEARS, goalRange, historyBands, historyRun, historySetup, meetsGoal, runVariations, shiftedReturns, solveGoal, variationSets,
} from '../src/core/analyses';
import { Calculation, numKey } from '../src/core/calc';
import { runConsistency } from '../src/core/consistency';
import { HISTORY } from '../src/core/history';
import { loadWorkbook } from '../src/core/loader';
import { CK, Workbook, keyString } from '../src/core/model';
import { InputItem, computeMetrics, inputItems, snapshot, successProbabilityCell } from '../src/core/plan';
import { traceCell } from '../src/core/trace';
import { Value, numberOf } from '../src/core/values';
import { parseAddress } from '../src/core/xlsx';

const tests: [string, () => void | Promise<void>][] = [];
const test = (name: string, fn: () => void | Promise<void>) => tests.push([name, fn]);

const wb: Workbook = await loadWorkbook(new Uint8Array(readFileSync('tests/fixtures/plan.xlsx')));
const items = inputItems(wb);
const by = (label: string): InputItem => { const i = items.find((x) => x.label === label); assert.ok(i, label); return i; };
const override = (label: string, v: Value) => { const k = by(label).key; return new Map<number, Value>([[numKey(k.sheet, k.row, k.column), v]]); };
const none = new Map<number, Value>();
const near = (a: number | null, b: number, tolerance = 0.01) => assert.ok(a !== null && Math.abs(a - b) <= tolerance, `${a} statt ${b}`);

interface Plan { stop: number; age: number; nominal: number; inflation: number; need: number; capital: number; saving: number; pension: number; early: boolean }
const PLAN: Plan = { stop: 2032, age: 92, nominal: 0.05, inflation: 0.02, need: 40000, capital: 400000, saving: 12000, pension: 21000, early: false };
/** Depot je Jahr – dieselbe Logik wie die Formeln, aber eigenständig gerechnet. */
function model(change: Partial<Plan> = {}, returns: (year: number) => number | null = () => null): Map<number, number> {
  const p = { ...PLAN, ...change };
  const real = (1 + p.nominal) / (1 + p.inflation) - 1;
  let depot = p.capital;
  const out = new Map<number, number>();
  for (let y = 2027; y <= 2070; y++) {
    const pension = y >= 1970 + (p.early ? 63 : 67) ? p.pension * (p.early ? 0.856 : 1) : 0;
    const take = Math.max(0, (y > p.stop ? p.need : 0) - pension);
    depot = Math.max(0, depot * (1 + (returns(y) ?? real)) + (y > p.stop ? 0 : p.saving) - take);
    out.set(y, depot);
  }
  return out;
}
const reaches = (change: Partial<Plan>) => {
  const p = { ...PLAN, ...change }, d = model(change);
  return [...d].filter(([y]) => y >= p.stop && y <= 1970 + p.age).every(([, v]) => v > 0);
};

test('Beispielplan: jede Formel wie in der Datei, Kennzahlen wie das Modell', () => {
  const report = runConsistency(wb);
  assert.ok(report.checkedCells > 1500);
  assert.deepEqual(report.mismatches, []);
  const m = computeMetrics(new Calculation(wb));
  assert.deepEqual([m.workStopYear, m.targetYear, m.endYear], [2032, 2062, 2070]);
  near(m.depotAtTarget, model().get(2062)!);
});

test('Was wirkt am stärksten: Varianten je Art der Eingabe', () => {
  const sets = variationSets(items, (i) => i.original);
  const of = (label: string) => sets.find((s) => s.label === label)?.variations.map((v) => [v.value, v.text]);
  assert.deepEqual(of('Rendite vor Inflation'), [[0.04, '−1 Prozentpunkt'], [0.06, '+1 Prozentpunkt']]);
  assert.deepEqual(of('Arbeitsende (Jahr)'), [[2031, '2031'], [2033, '2033']]);
  assert.deepEqual(of('Zielalter'), [[91, '91'], [93, '93']], 'kleine ganze Zahlen in ganzen Schritten');
  assert.deepEqual(of('Ausgaben pro Jahr'), [[36000, '−10 %'], [44000, '+10 %']]);
  assert.deepEqual(of('Rente Alex: Beginn mit'), [['63 (mit Abschlag)', '63 (mit Abschlag)']]);
  assert.equal(of('Geburtsjahr Alex'), undefined, 'feste Tatsachen bleiben');
  // Geänderte Eingaben sind der Ausgangspunkt
  const changed = variationSets(items, (i) => (i.label === 'Haus verkaufen?' ? 'Ja' : i.original));
  assert.deepEqual(changed.find((s) => s.label === 'Haus verkaufen?')!.variations.map((v) => v.value), ['Nein']);
});

test('Was wirkt am stärksten: Ergebnisse wie das Modell', () => {
  const sets = variationSets(items, (i) => i.original);
  const run = (label: string) => runVariations(wb, none, sets.find((s) => s.label === label)!);
  const need = run('Ausgaben pro Jahr');
  near(need[0].depotAtTarget, model({ need: 36000 }).get(2062)!);
  near(need[1].depotAtTarget, model({ need: 44000 }).get(2062)!);
  assert.equal(need[1].reaches, reaches({ need: 44000 }));
  near(run('Rendite vor Inflation')[0].depotAtTarget, model({ nominal: 0.04 }).get(2062)!);
  near(run('Rente Alex: Beginn mit')[0].depotAtTarget, model({ early: true }).get(2062)!);
  near(run('Zielalter')[1].depotAtTarget, model().get(2063)!);
  // Der Erlös wirkt nicht, solange das Haus nicht verkauft wird
  near(run('Erlös Hausverkauf')[0].depotAtTarget, model().get(2062)!);
});

test('Zielwertsuche: Grenzen in beide Richtungen, nur nachgerechnete Werte', async () => {
  const range = { min: 0, max: 100_000, step: 100 };
  const top = await solveGoal(30_000, range, async (v) => v <= 41_234);
  assert.deepEqual([top.currentMet, top.limits], [true, [{ value: 41_200, side: 'max' }]]);
  const fail = await solveGoal(50_050, range, async (v) => v <= 41_234);
  assert.deepEqual([fail.currentMet, fail.limits], [false, [{ value: 41_200, side: 'max' }]]);
  const both = await solveGoal(50_000, range, async (v) => v >= 20_050 && v <= 80_000);
  assert.deepEqual(both.limits, [{ value: 20_100, side: 'min' }, { value: 80_000, side: 'max' }]);
  assert.deepEqual((await solveGoal(5, range, async () => true)).limits, []);
  const never = await solveGoal(5, range, async () => false);
  assert.deepEqual([never.currentMet, never.limits], [false, []]);
  const year = await solveGoal(2030, { min: 2020, max: 2045, step: 1 }, async (v) => v >= 2033);
  assert.deepEqual(year.limits, [{ value: 2033, side: 'min' }]);
  const percent = await solveGoal(0.05, { min: 0, max: 0.1, step: 0.0005 }, async (v) => v >= 0.0312);
  assert.deepEqual(percent.limits, [{ value: 0.0315, side: 'min' }], 'keine Rechenreste im Ergebnis');
  assert.ok(top.evaluations <= 14);
});

test('Zielwertsuche mit der Datei: Ausgaben, Arbeitsende, Mindestdepot, Monte Carlo', async () => {
  const solve = async (label: string, goal: Goal) => {
    const item = by(label), range = goalRange(item, item.original)!;
    return { range, ...(await solveGoal(numberOf(item.original)!, range, async (v) => meetsGoal(wb, none, item.key, v, goal))) };
  };
  const need = await solve('Ausgaben pro Jahr', { type: 'reaches' });
  assert.equal(need.limits.length, 1);
  assert.equal(need.limits[0].side, 'max');
  assert.ok(reaches({ need: need.limits[0].value }) && !reaches({ need: need.limits[0].value + need.range.step }));
  const stop = await solve('Arbeitsende (Jahr)', { type: 'reaches' });
  const earliest = stop.limits.find((l) => l.side === 'min')!.value;
  assert.ok(reaches({ stop: earliest }) && !reaches({ stop: earliest - 1 }));
  const depot = await solve('Depot heute', { type: 'depot', minimum: 500_000 });
  assert.equal(depot.currentMet, false);
  const c = depot.limits[0].value;
  assert.ok(model({ capital: c }).get(2062)! >= 500_000 && model({ capital: c - depot.range.step }).get(2062)! < 500_000);
  const cell = successProbabilityCell(snapshot(wb, items, none).dashboard)!;
  const share = (v: number) => numberOf(new Calculation(wb, override('Ausgaben pro Jahr', v)).value(...(cell.split(':').map(Number) as [number, number, number])))!;
  const mc = await solve('Ausgaben pro Jahr', { type: 'probability', minimum: 0.8, cell });
  const limit = mc.limits[0].value;
  assert.ok(share(limit) >= 0.8 && share(limit + mc.range.step) < 0.8, `${share(limit)}`);
  assert.equal(goalRange(by('Haus verkaufen?'), 'Nein'), null, 'nur Zahlen');
  assert.equal(goalRange(by('Geburtsjahr Alex'), 1970), null);
});

test('Historie: Daten vollständig, Mittel genau die eigene Rendite', () => {
  assert.equal(HISTORY.length, 98);
  HISTORY.forEach((r, i) => assert.equal(r[0], 1928 + i));
  assert.deepEqual([...HISTORY.find((r) => r[0] === 2008)!], [2008, -36.55, 20.1]);
  for (const share of [0, 0.7, 1]) {
    const r = shiftedReturns(0.03, share);
    near(Math.exp(r.reduce((a, x) => a + Math.log(1 + x), 0) / r.length) - 1, 0.03, 1e-12);
  }
  assert.ok(shiftedReturns(0.03, 1)[HISTORY_YEARS.indexOf(1931)] < -0.4);
});

test('Historie: Verläufe wie das Modell, unvollständige werden gekennzeichnet', () => {
  const setup = historySetup(wb, none, false)!;
  assert.deepEqual([setup.firstYear, setup.rows[0], setup.rows.length], [2032, [2032, 7], 31]);
  const returns = shiftedReturns(setup.realReturn, 0.7);
  const at = (start: number) => (y: number) => (y >= 2032 && y <= 2062 ? returns[(HISTORY_YEARS.indexOf(start) + y - 2032) % returns.length] : null);
  for (const start of [1929, 1966, 2008]) {
    const run = historyRun(wb, none, setup, returns, start), expected = model({}, at(start));
    for (const [y, v] of run.metrics.depotByYear) near(v, expected.get(y)!);
  }
  assert.equal(historyRun(wb, none, setup, returns, 1995).complete, true, '1995–2025 sind genau 31 Jahre');
  assert.equal(historyRun(wb, none, setup, returns, 1996).complete, false);
  assert.equal(historySetup(wb, none, true)!.firstYear, 2027);
  const runs = HISTORY_YEARS.filter((y) => y <= 1995).map((y) => historyRun(wb, none, setup, returns, y));
  const bands = historyBands(runs, 2062);
  assert.equal(bands[bands.length - 1].year, 2062);
  assert.ok(bands.every((b) => b.low <= b.median && b.median <= b.high));
  near(bands[0].low, bands[0].high);
});

test('Herkunft: Formel, Quellen und Beschriftungen', () => {
  const calc = new Calculation(wb);
  const at = (sheet: string, address: string, c = calc) => { const p = parseAddress(address)!; return traceCell({ sheet: wb.sheetIndex(sheet)!, row: p.row, column: p.column }, c, items); };
  const depot = at('Simulation', 'H8');
  assert.equal(depot.label, 'Depot Jahresende (heutige €) · 2033');
  assert.equal(depot.formula, '=MAX(0; H7*(1+Berechnung!B2)+E8+F8-G8)');
  assert.deepEqual(depot.references.map((r) => [r.address, r.label, r.kind]), [
    ['Simulation!H7', 'Depot Jahresende (heutige €) · 2032', 'formula'], ['Berechnung!B2', 'Reale Rendite', 'formula'],
    ['Simulation!E8', 'Einzahlung · 2033', 'formula'], ['Simulation!F8', 'Einmalzahlungen netto · 2033', 'formula'], ['Simulation!G8', 'Entnahme netto · 2033', 'formula']]);
  const rate = at('Berechnung', 'B2');
  assert.equal(rate.formula, '=(1+Eingaben!C4)/(1+Eingaben!C5)-1');
  assert.deepEqual(rate.references.map((r) => [r.label, r.kind]), [['Rendite vor Inflation', 'input'], ['Inflation', 'input']]);
  const input = at('Eingaben', 'C6');
  assert.deepEqual([input.formula, input.input, input.text, input.hint], [null, true, '40.000 €', 'In heutigen Euro']);
  // Große Bereiche werden zusammengefasst
  const tile = at('Dashboard', 'E5');
  assert.ok(tile.formula!.startsWith("=SUMMENPRODUKT(('MC-Pfade'!A2:A45=Berechnung!B4)*('MC-Pfade'!B2:AE45>0))/30"), tile.formula!);
  assert.deepEqual(tile.references.map((r) => r.kind), ['area', 'formula', 'area']);
  // Geänderte Eingaben gelten auch hier
  assert.equal(at('Eingaben', 'C6', new Calculation(wb, override('Ausgaben pro Jahr', 50000))).text, '50.000 €');
});

test('Herkunft: jede Formelzelle der Datei lässt sich erklären', () => {
  const calc = new Calculation(wb);
  wb.sheets.forEach((sheet, si) => {
    for (const c of sheet.cells) {
      if (c.kind === CK.Const) continue;
      const t = traceCell({ sheet: si, row: c.row, column: c.column }, calc, items);
      assert.ok(t.formula && t.references.length, `${sheet.name}!${c.row}:${c.column}`);
      for (const r of t.references) if (r.key) assert.notEqual(r.key, keyString({ sheet: si, row: c.row, column: c.column }));
    }
  });
});

let failed = 0;
for (const [name, fn] of tests) {
  try { await fn(); console.log('✓', name); } catch (e) { failed++; console.error('✗', name, '\n ', e instanceof Error ? e.message : e); }
}
if (failed) { console.error(`${failed} Test(s) fehlgeschlagen`); process.exit(1); }
console.log(`Alle ${tests.length} Tests bestanden.`);
