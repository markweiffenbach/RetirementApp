// Plan-Übersicht zum Ausdrucken oder als PDF – höchstens zwei DIN-A4-Seiten (src/shared/print.ts).
import { compare, defaultColumn, planColumns } from '../core/actuals';
import type { InputItem, PlanChartData, PlanSnapshot, YearTable } from '../core/plan';
import { block, columns, el, facts, note, pairs, sheet, table } from '../shared/print';
import { Fmt } from './dom';
import { store } from './store';
import { inputText } from './views';

const isEditable = (i: InputItem) => i.control.type !== 'computed' && i.control.type !== 'fixed';
const ok = (s: PlanSnapshot) => (s.metrics.minimumAfterWorkStop ?? 0) > 0;
const euro = (v: number | null | undefined) => (v === null || v === undefined ? '–' : Fmt.compact(v));

/** Achsenschritt mit 3 bis 5 Linien (1, 2, 2,5 oder 5 × Zehnerpotenz). */
function niceTick(range: number): number {
  const step = Math.pow(10, Math.floor(Math.log10(range || 1)) - 1);
  return [1, 2, 2.5, 5, 10, 20, 25, 50].map((m) => m * step).find((t) => range / t <= 5) ?? step * 100;
}

const PALETTE = ['#257DE0', '#F47230', '#00B894', '#F2A600', '#EE7FAC', '#008A17', '#6A4CE2'];

/** „Woher kommt das Geld im Monat?“ wie in der App: gestapelte Säulen je Jahr (Gehalt, Renten, Einmalzahlungen,
 *  aus dem Depot, nicht gedeckt) und der Bedarf als Stufenlinie – heutige €, je Monat. */
function incomeChart(data: PlanChartData): HTMLElement | null {
  const pts = data.income;
  if (pts.length < 2) return null;
  const NS = 'http://www.w3.org/2000/svg';
  const names = [...data.incomeSources, 'Einmalzahlungen', 'aus dem Depot', 'nicht gedeckt'];
  const colors: Record<string, string> = {};
  data.incomeSources.forEach((n, i) => { colors[n] = PALETTE[i % 5]; });
  colors['Einmalzahlungen'] = PALETTE[4]; colors['aus dem Depot'] = PALETTE[6]; colors['nicht gedeckt'] = '#DC3C3D';
  const values = (p: (typeof pts)[number]) => [...p.incomes, p.fromLumpSums, p.fromDepot, p.uncovered];
  const used = names.filter((_, i) => pts.some((p) => values(p)[i] > 0.5));
  const top = Math.max(1, ...pts.map((p) => p.need)) * 1.6;
  const W = 680, H = 140, L = 52, R = 14, T = 8, B = 20;
  const n = pts.length, slot = (W - L - R) / n, bw = Math.max(1, slot * 0.8);
  const x = (i: number) => L + i * slot;
  const y = (v: number) => T + (1 - Math.min(v, top) / top) * (H - T - B);
  const svg = document.createElementNS(NS, 'svg');
  svg.setAttribute('viewBox', `0 0 ${W} ${H}`);
  svg.setAttribute('style', 'width:100%;height:auto;display:block');
  const add = (tag: string, a: Record<string, string | number>, text?: string) => {
    const e = document.createElementNS(NS, tag);
    for (const [k, v] of Object.entries(a)) e.setAttribute(k, String(v));
    if (text) e.textContent = text;
    svg.append(e);
  };
  const tick = niceTick(top);
  for (let v = 0; v <= top; v += tick) {
    add('line', { x1: L, x2: W - R, y1: y(v), y2: y(v), stroke: '#ddd', 'stroke-width': 0.6 });
    add('text', { x: L - 4, y: y(v) + 3, 'font-size': 9, 'text-anchor': 'end', fill: '#555' }, Fmt.axis(v));
  }
  const every = n > 30 ? 10 : 5;
  pts.forEach((p, i) => { if (p.year % every === 0) add('text', { x: x(i) + slot / 2, y: H - 6, 'font-size': 9, 'text-anchor': 'middle', fill: '#555' }, String(p.year)); });
  let clipped = false;
  pts.forEach((p, i) => {
    let acc = 0;
    values(p).forEach((v, k) => {
      if (v <= 0.5) return;
      const y0 = y(acc), y1 = y(acc + v);
      if (acc + v > top) clipped = true;
      if (y0 - y1 > 0.1) add('rect', { x: x(i) + (slot - bw) / 2, y: y1, width: bw, height: y0 - y1, fill: colors[names[k]] });
      acc += v;
    });
  });
  const marks = [[data.workStopYear, 'Arbeitsende'], [data.pensionStartYear, 'Rente']] as [number | null, string][];
  for (const [yr, label] of marks) {
    const i = pts.findIndex((p) => p.year === yr);
    if (yr === null || i < 0) continue;
    const xm = x(i) + slot / 2;
    add('line', { x1: xm, x2: xm, y1: T, y2: H - B, stroke: '#999', 'stroke-dasharray': '3 3', 'stroke-width': 0.8 });
    const right = xm > W - R - 60;
    add('text', { x: xm + (right ? -3 : 3), y: T + 9, 'font-size': 9, fill: '#333', 'text-anchor': right ? 'end' : 'start' }, label);
  }
  // Bedarf als Stufenlinie
  const d = pts.map((p, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(p.need).toFixed(1)} L${(x(i) + slot).toFixed(1)},${y(p.need).toFixed(1)}`).join(' ');
  add('path', { d, fill: 'none', stroke: '#1c1c1e', 'stroke-width': 1.6 });
  const legend = el('div', { class: 'ps-legend' },
    el('span', null, el('i', { style: 'background:#1c1c1e;height:2px;vertical-align:middle' }), 'Bedarf'),
    ...used.map((nm) => el('span', null, el('i', { style: `background:${colors[nm]}` }), nm)));
  return el('div', null, svg as unknown as HTMLElement, legend,
    clipped ? note('Einzelne Jahre mit hohen Auszahlungen sind oben abgeschnitten.') : null);
}

/** Depotverlauf als einfache Linie (SVG, druckt scharf). `base` gestrichelt: Plan laut Datei, wenn Eingaben geändert sind. */
function depotChart(series: [number, number][], base: [number, number][] | null, marks: { year: number; label: string }[]): SVGElement {
  const NS = 'http://www.w3.org/2000/svg';
  const W = 680, H = 140, L = 52, R = 14, T = 8, B = 20;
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
  const tick = niceTick(yMax - yMin);
  for (let v = Math.ceil(yMin / tick) * tick; v <= yMax; v += tick) {
    add('line', { x1: L, x2: W - R, y1: y(v), y2: y(v), stroke: '#ddd', 'stroke-width': 0.6 });
    add('text', { x: L - 4, y: y(v) + 3, 'font-size': 9, 'text-anchor': 'end', fill: '#555' }, Fmt.axis(v));
  }
  const every = x1 - x0 > 30 ? 10 : 5;
  for (let yr = Math.ceil(x0 / every) * every; yr <= x1; yr += every) add('text', { x: x(yr), y: H - 6, 'font-size': 9, 'text-anchor': x(yr) > W - R - 12 ? 'end' : 'middle', fill: '#555' }, String(yr));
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
  const income = incomeChart(cur.charts);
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
  income ? block('Woher kommt das Geld im Monat? (heutige €)', income,
    note('Bedarf inkl. Krankenversicherung je Monat (Linie) und womit er bezahlt wird. Einnahmen über dem Bedarf fließen ins Depot.')) : null,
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
