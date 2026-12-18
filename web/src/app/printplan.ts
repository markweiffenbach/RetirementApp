// Plan-Übersicht zum Ausdrucken oder als PDF – höchstens zwei DIN-A4-Seiten (src/shared/print.ts).
import { compare, defaultColumn, planColumns } from '../core/actuals';
import type { InputItem, PlanSnapshot, YearTable } from '../core/plan';
import { block, columns, el, facts, note, pairs, sheet, table } from '../shared/print';
import { Fmt } from './dom';
import { store } from './store';
import { inputText } from './views';

const isEditable = (i: InputItem) => i.control.type !== 'computed' && i.control.type !== 'fixed';
const ok = (s: PlanSnapshot) => (s.metrics.minimumAfterWorkStop ?? 0) > 0;
const euro = (v: number | null | undefined) => (v === null || v === undefined ? '–' : Fmt.compact(v));

/** Depotverlauf als einfache Linie (SVG, druckt scharf). `base` gestrichelt: Plan laut Datei, wenn Eingaben geändert sind. */
function depotChart(series: [number, number][], base: [number, number][] | null, marks: { year: number; label: string }[]): SVGElement {
  const NS = 'http://www.w3.org/2000/svg';
  const W = 680, H = 170, L = 52, R = 8, T = 8, B = 20;
  const all = [...series, ...(base ?? [])];
  const x0 = Math.min(...all.map(([y]) => y)), x1 = Math.max(...all.map(([y]) => y));
  const yMax = Math.max(1, ...all.map(([, v]) => v)), yMin = Math.min(0, ...all.map(([, v]) => v));
  const x = (y: number) => L + ((y - x0) / Math.max(1, x1 - x0)) * (W - L - R);
  const y = (v: number) => T + (1 - (v - yMin) / (yMax - yMin)) * (H - T - B);
  const svg = document.createElementNS(NS, 'svg');
  svg.setAttribute('viewBox', `0 0 ${W} ${H}`);
  svg.setAttribute('style', 'width:100%;height:auto;display:block');
  const add = (tag: string, a: Record<string, string | number>, text?: string) => {
    const e = document.createElementNS(NS, tag);
    for (const [k, v] of Object.entries(a)) e.setAttribute(k, String(v));
    if (text) e.textContent = text;
    svg.append(e);
  };
  const step = Math.pow(10, Math.floor(Math.log10(yMax - yMin || 1)));
  const tick = [1, 2, 5].map((m) => m * step).find((s) => (yMax - yMin) / s <= 5) ?? step * 10;
  for (let v = Math.ceil(yMin / tick) * tick; v <= yMax; v += tick) {
    add('line', { x1: L, x2: W - R, y1: y(v), y2: y(v), stroke: '#ddd', 'stroke-width': 0.6 });
    add('text', { x: L - 4, y: y(v) + 3, 'font-size': 9, 'text-anchor': 'end', fill: '#555' }, Fmt.axis(v));
  }
  const every = x1 - x0 > 30 ? 10 : 5;
  for (let yr = Math.ceil(x0 / every) * every; yr <= x1; yr += every) add('text', { x: x(yr), y: H - 6, 'font-size': 9, 'text-anchor': 'middle', fill: '#555' }, String(yr));
  for (const m of marks) {
    if (m.year < x0 || m.year > x1) continue;
    add('line', { x1: x(m.year), x2: x(m.year), y1: T, y2: H - B, stroke: '#999', 'stroke-dasharray': '3 3', 'stroke-width': 0.8 });
    const right = x(m.year) > W - R - 60;
    add('text', { x: x(m.year) + (right ? -3 : 3), y: T + 9, 'font-size': 9, fill: '#333', 'text-anchor': right ? 'end' : 'start' }, m.label);
  }
  const path = (s: [number, number][]) => s.map(([a, b], i) => `${i ? 'L' : 'M'}${x(a).toFixed(1)},${y(b).toFixed(1)}`).join(' ');
  if (yMin < 0) add('line', { x1: L, x2: W - R, y1: y(0), y2: y(0), stroke: '#b71c1c', 'stroke-width': 0.8 });
  if (base) add('path', { d: path(base), fill: 'none', stroke: '#888', 'stroke-width': 1.4, 'stroke-dasharray': '5 3' });
  add('path', { d: path(series), fill: 'none', stroke: '#0062cc', 'stroke-width': 2 });
  return svg;
}

/** Jahre im 5er-Raster plus Arbeitsende und Zieljahr. */
function yearRows(t: YearTable, keep: Set<number>): (string | HTMLElement)[][] {
  const lower = t.headers.map((h) => h.toLowerCase());
  const depot = (() => { const i = lower.findIndex((h) => h.includes('depot') && h.includes('jahresende') && h.includes('heutige')); return i >= 0 ? i : lower.findIndex((h) => h.includes('depot')); })();
  const out = lower.findIndex((h) => h.includes('entnahme'));
  const ages = lower.flatMap((h, i) => (h.startsWith('alter') ? [i] : []));
  return t.rows.filter((r) => keep.has(r.year)).map((r) => [
    el('strong', null, String(r.year)),
    ages.map((i) => r.cells[i]?.text).filter(Boolean).join(' / ') || '–',
    depot >= 0 ? euro(r.cells[depot]?.number) : '–',
    out >= 0 ? euro(r.cells[out]?.number) : '–',
  ]);
}

export function planSheet(): HTMLElement {
  const cur = store.current!, base = store.base!;
  const m = cur.metrics;
  const tiles = cur.dashboard.flatMap((b) => (b.type === 'tiles' ? b.tiles : [])).slice(0, 12);
  const changed = store.changedItems;
  const inputs = store.inputs.filter(isEditable);
  const shown = inputs.slice(0, 24);
  const years = cur.years;
  const keep = new Set<number>();
  if (years) {
    for (const r of years.rows) if (r.year % 5 === 0) keep.add(r.year);
    for (const y of [years.rows[0]?.year, m.workStopYear, m.targetYear, m.depletionYear]) if (y) keep.add(y);
  }
  const yr = years ? yearRows(years, keep) : [];
  const head = years ? ['Jahr', 'Alter', 'Depot (heutige €)', 'Entnahme'] : [];
  // Soll-Ist
  const cols = base.years ? planColumns(base.years) : [];
  const col = cols.find((c) => c.header === store.actualColumn) ?? defaultColumn(cols);
  const ist = base.years && col && store.actuals.length ? compare(base.years, col.index, store.actuals).slice(-6) : [];
  const half = Math.ceil(shown.length / 2);
  const inputPairs = (list: InputItem[]) => pairs(list.map((i) => [i.label + (store.isChanged(i) ? ' *' : ''), inputText(store.valueOf(i), i)]));

  return sheet({ app: 'Rentenplanung', title: 'Unser Plan auf einen Blick',
    subtitle: changed.length ? `Mit ${changed.length} geänderten ${changed.length === 1 ? 'Eingabe' : 'Eingaben'} (mit * markiert) – nicht der Stand der Datei` : 'Stand der Excel-Datei',
    date: Fmt.date(Date.now()) },
  facts([
    [ok(cur) ? 'Der Plan trägt' : 'Das Geld reicht nicht', ok(cur) ? `bis ${m.targetYear ?? '–'}` : m.depletionYear ? `leer ab ${m.depletionYear}` : 'vor dem Zieljahr', ok(cur) ? 'good' : 'bad'],
    ['Arbeitsende', m.workStopYear ? String(m.workStopYear) : '–'],
    [`Depot im Zieljahr ${m.targetYear ?? ''} (heutige €)`, euro(m.depotAtTarget)],
    ['Niedrigster Stand nach Arbeitsende', euro(m.minimumAfterWorkStop), (m.minimumAfterWorkStop ?? 0) > 0 ? '' : 'bad'],
  ]),
  m.depotByYear.length > 2 ? block('Depotverlauf (heutige €)',
    depotChart(m.depotByYear, changed.length ? base.metrics.depotByYear : null,
      [...(m.workStopYear ? [{ year: m.workStopYear, label: 'Arbeitsende' }] : []), ...(m.targetYear ? [{ year: m.targetYear, label: 'Ziel' }] : [])]),
    changed.length ? note('Blau: mit den geänderten Eingaben · grau gestrichelt: laut Datei.') : null) : null,
  columns(
    tiles.length ? block('Kennzahlen aus der Datei', pairs(tiles.map((t) => [t.label, t.value.text]))) : null,
    cur.timeline.length ? block('Zeitstrahl', table(['Jahr', 'Ereignis'], cur.timeline.slice(0, 12).map((e) => [String(e.year), e.title]))) : null),
  shown.length ? block('Wichtigste Annahmen', columns(inputPairs(shown.slice(0, half)), inputPairs(shown.slice(half))),
    inputs.length > shown.length ? note(`… und ${inputs.length - shown.length} weitere Eingaben (in der App bzw. in der Datei).`) : null) : null,
  ist.length ? block('Soll-Ist-Vergleich (Depot zum Jahresende)',
    table(['Jahr', 'Ist', 'Plan', 'Abweichung'], ist.map((r) => [String(r.year), Fmt.euro(r.actual), r.plan === null ? '–' : Fmt.euro(r.plan),
      r.diff === null ? '–' : el('span', { class: r.diff >= 0 ? 'ps-good' : 'ps-bad' }, `${r.diff >= 0 ? '+' : '−'}${Fmt.euro(Math.abs(r.diff))} (${r.pct === null ? '' : `${r.pct >= 0 ? '+' : '−'}${Fmt.percent(Math.abs(r.pct))}`})`)]), [1, 2, 3]),
    note(`Plan: Spalte „${col!.header}“ laut Datei.`)) : null,
  yr.length ? block('Jahre im Überblick', table(head, yr, [2, 3])) : null,
  note('Erstellt mit der Renten-App aus eurer Excel-Datei. Modellrechnung mit festen Annahmen – keine Anlage- oder Steuerberatung.'));
}
