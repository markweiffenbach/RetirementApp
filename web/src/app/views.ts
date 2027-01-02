// Seiten der App: Übersicht, Eingaben, Analysen, Jahre, Daten.
import type {
  ChartModel, Control, DisplayValue, InputItem, PlanMetrics, PlanSnapshot, ReportBlock, ReportTile, TimelineEvent, WorkStopCandidate,
  ChoiceOutcome, YearRow, YearTable,
} from '../core/plan';
import { formatNumber, serialDate, dateComponents } from '../core/numfmt';
import { Value, concatText, numberOf } from '../core/values';
import {
  chartCard, depotDeltaChartCard, fanChartCard, incomeGapChartCard, simpleBarChart, sparkline, withdrawalRateChartCard,
} from './charts';
import { Fmt, h, icon, parseGerman } from './dom';
import { ExportKind, store } from './store';
import { daysSinceBackup } from '../core/backup';
import { compare, defaultColumn, depotInput, planColumns, planPath } from '../core/actuals';
import { planSheet } from './printplan';
import { preview, printSheet } from '../shared/print';
import { canCompare, comparePage, effectsPage, goalPage, historyPage, resetAnalyses, tracePage, traceRow } from './analyses';
import { device } from '../shared/device';

export interface Page { id: string; title: string; render: () => HTMLElement; large?: boolean; toolbar?: () => HTMLElement[] }
export type Navigate = (page: Page) => void;
export let navigate: Navigate = () => {};
export let rerender: () => void = () => {};
export function setNavigator(fn: Navigate, refresh: () => void) { navigate = fn; rerender = refresh; }

export const reachesTarget = (m: PlanMetrics) => (m.minimumAfterWorkStop ?? 0) > 0;
export const isEditable = (i: InputItem) => i.control.type !== 'computed' && i.control.type !== 'fixed';
const chartHasBars = (c: ChartModel) => c.series.some((s) => s.kind === 'bar');

export function card(...children: (Node | null | false)[]): HTMLElement { return h('div', { class: 'card' }, ...children); }
export function spinner(text?: string): HTMLElement { return h('div', { class: 'progress' }, h('span', { class: 'spinner' }), text ? h('span', null, text) : null); }
export function section(title: string | null, ...children: (Node | null | false)[]): HTMLElement {
  return h('section', { class: 'group' }, title ? h('h2', { class: 'group-title' }, title) : null, h('div', { class: 'group-body' }, ...children));
}
export function row(label: string, value: string, cls = ''): HTMLElement {
  return h('div', { class: 'row ' + cls }, h('span', { class: 'row-label' }, label), h('span', { class: 'row-value' }, value));
}
function chartSubtitle(): string {
  return store.hasChanges ? 'mit deinen Eingaben' : `berechnet aus deiner Datei · Stand ${Fmt.date(store.importedAt ?? Date.now())}`;
}

// ---------- Übersicht ----------

export const dashboardPage = (): Page => ({
  id: 'dashboard', title: 'Übersicht', large: true,
  render() {
    const current = store.current, base = store.base;
    if (!current || !base) return h('div', { class: 'page' }, store.isLoading ? spinner(store.progress || 'Datei wird gelesen und berechnet …') : null);
    const split = (() => {
      const i = current.dashboard.findIndex((b) => b.type === 'section' && b.text.toUpperCase().includes('HINWEIS'));
      return i < 0 ? current.dashboard.length : i;
    })();
    const comparison = store.hasChanges ? tileMap(base.dashboard) : new Map<string, DisplayValue>();
    const blocks = store.hasChanges ? addingFileLines(current.dashboard, base.dashboard) : current.dashboard;
    const replace = current.charts.fan.length > 0 || current.charts.income.length > 0;
    const sheetCharts = blocks.flatMap((b) => (b.type === 'chart' ? [b.chart] : []));
    const barCharts = replace ? sheetCharts.filter(chartHasBars) : [];
    const otherCharts = replace ? sheetCharts.filter((c) => !chartHasBars(c)) : [];
    const strip = (list: ReportBlock[]) => (replace ? list.filter((b) => b.type !== 'chart') : list);
    const sub = chartSubtitle();
    return h('div', { class: 'page stack' },
      statusBanner(current.metrics),
      store.hasChanges ? changesBanner() : null,
      backupBanner(),
      current.charts.fan.length ? fanChartCard(current.charts) : null,
      ...barCharts.map((c) => chartCard(c, sub, c.categories.length > 12 ? 320 : 260)),
      current.charts.income.length ? incomeGapChartCard(current.charts) : null,
      store.hasChanges && current.metrics.depotByYear.length ? depotDeltaChartCard(current.metrics.depotByYear, base.metrics.depotByYear, current.charts.ages) : null,
      current.charts.withdrawalRate.length ? withdrawalRateChartCard(current.charts) : null,
      reportView(strip(blocks.slice(0, split)), comparison, sub),
      otherCharts.length ? disclosure('Diagramme aus dem Sheet', () => otherCharts.map((c) => chartCard(c, sub, c.categories.length > 12 ? 320 : 260))) : null,
      current.timeline.length ? timelineCard(current.timeline) : null,
      reportView(strip(blocks.slice(split)), comparison, sub),
      h('button', { class: 'nav-row', onclick: () => navigate(printPage()) }, icon('doc', 'icon accent big'),
        h('div', { class: 'grow' }, h('div', { class: 'headline small' }, 'Übersicht drucken'), h('div', { class: 'caption' }, 'Der Plan auf zwei Seiten, auch als PDF')), icon('back', 'icon chevron')),
    );
  },
});

function tileMap(blocks: ReportBlock[]): Map<string, DisplayValue> {
  const m = new Map<string, DisplayValue>();
  for (const b of blocks) if (b.type === 'tiles') for (const t of b.tiles) if (t.value.key) m.set(t.value.key, t.value);
  return m;
}

/** Ergänzt Liniendiagramme um den Verlauf laut Datei (grau gestrichelt). */
function addingFileLines(blocks: ReportBlock[], base: ReportBlock[]): ReportBlock[] {
  const baseCharts = new Map<string, ChartModel>();
  for (const b of base) if (b.type === 'chart' && !baseCharts.has(b.chart.id)) baseCharts.set(b.chart.id, b.chart);
  return blocks.map((b) => {
    if (b.type !== 'chart' || chartHasBars(b.chart)) return b;
    const original = baseCharts.get(b.chart.id);
    if (!original) return b;
    const lines = original.series.filter((s) => s.kind === 'line' && s.values.filter((v) => v !== null).length * 2 >= Math.max(1, s.values.length));
    if (!lines.length) return b;
    return { type: 'chart', chart: { ...b.chart, series: [...b.chart.series, ...lines.map((s) => ({
      ...s, id: s.id + '|datei', name: `${s.name} laut Datei`, kind: 'line' as const, colorHex: '9E9E9E', lineWidth: 1.5, dash: 'dashed' as const,
    }))] } };
  });
}

function disclosure(title: string, content: () => Node[], open = false): HTMLElement {
  const details = h('details', { class: 'card disclosure' }, h('summary', null, title)) as HTMLDetailsElement;
  let filled = false;
  const fill = () => { if (!filled && details.open) { filled = true; details.append(...content()); } };
  details.addEventListener('toggle', fill);
  if (open) { details.open = true; fill(); }
  return details;
}

function statusBanner(m: PlanMetrics): HTMLElement {
  const ok = reachesTarget(m);
  const target = m.targetYear !== null ? String(m.targetYear) : '–';
  let detail: string;
  if (ok) detail = `Das Depot reicht bis zum Zieljahr ${target}${m.depotAtTarget !== null ? ` – dann noch ${Fmt.compact(m.depotAtTarget)} (heutige €)` : ''}.`;
  else if (m.depletionYear !== null) detail = `Das Depot ist ab ${m.depletionYear} leer – vor dem Zieljahr ${target}.`;
  else detail = `Das Depot wird vor dem Zieljahr ${target} aufgebraucht.`;
  return h('div', { class: `banner ${ok ? 'ok' : 'bad'}` },
    icon(ok ? 'check' : 'warn', 'icon big'),
    h('div', { class: 'grow' }, h('div', { class: 'headline' }, ok ? 'Der Plan trägt' : 'Achtung: Das Geld reicht nicht'), h('div', { class: 'sub' }, detail)),
    m.depotByYear.length > 2 ? sparkline(m.depotByYear, m.targetYear) : null);
}

function changesBanner(): HTMLElement {
  const n = store.changedItems.length;
  const parts = [n === 1 ? '1 Eingabe geändert' : n ? `${n} Eingaben geändert` : '', store.activeDepot ? 'Depotstand eingetragen' : ''].filter(Boolean);
  return h('div', { class: 'banner changes' },
    store.isCalculating ? h('span', { class: 'spinner' }) : icon('sliders', 'icon orange'),
    h('div', { class: 'grow' },
      h('div', { class: 'headline small' }, parts.join(' · ')),
      h('div', { class: 'caption' }, store.isCalculating ? 'Rechnet neu …' : '„Datei:“ zeigt den Wert ohne deine Änderungen.')),
    h('button', { class: 'pill', onclick: () => store.resetAll() }, 'Zurücksetzen'));
}

const TIMELINE_ICONS: Record<TimelineEvent['kind'], string> = {
  workStop: 'briefcase', pension: 'person', workAccount: 'clock', capital: 'bank', inheritance: 'gift', property: 'house', target: 'target', depleted: 'warn',
};

function timelineCard(events: TimelineEvent[]): HTMLElement {
  return card(h('div', { class: 'card-title big' }, 'Zeitstrahl'),
    h('div', { class: 'timeline' }, ...events.map((e) => h('div', { class: `tl-row ${e.kind === 'depleted' ? 'red' : ''}` },
      h('span', { class: 'tl-year' }, String(e.year)), icon(TIMELINE_ICONS[e.kind], 'icon accent'), h('span', null, e.title)))));
}

export function reportView(blocks: ReportBlock[], comparison: Map<string, DisplayValue>, subtitle: string | null, showTitle = false): HTMLElement {
  return h('div', { class: 'stack' }, ...blocks.map((b): Node | null => {
    switch (b.type) {
      case 'title': return showTitle ? h('h2', { class: 'report-title' }, b.text) : null;
      case 'section': return h('h3', { class: 'report-section' }, b.text);
      case 'tiles': return h('div', { class: 'tiles' }, ...b.tiles.map((t) => tileView(t, t.value.key ? comparison.get(t.value.key) : undefined)));
      case 'bullet': return h('div', { class: 'bullet' }, h('span', { class: 'accent' }, '▸'), h('span', null, b.text));
      case 'text': return h('p', { class: 'note' }, b.text);
      case 'table': return tableView(b.header, b.rows);
      case 'chart': return chartCard(b.chart, subtitle, chartHasBars(b.chart) && b.chart.categories.length > 12 ? 320 : 260);
    }
  }));
}

function tileView(t: ReportTile, previous: DisplayValue | undefined): HTMLElement {
  const color = t.value.text.includes('✓') ? 'green' : t.value.text.includes('✗') ? 'red' : '';
  let delta: HTMLElement | null = null;
  if (previous && previous.text !== t.value.text) {
    const up = t.value.number !== null && previous.number !== null ? t.value.number >= previous.number : null;
    delta = h('div', { class: `tile-delta ${up === null ? 'orange' : up ? 'green' : 'red'}` }, `Datei: ${previous.text}`);
  }
  const key = t.value.key;
  return h(key ? 'button' : 'div', { class: 'tile', onclick: key ? () => navigate(tracePage(key, t.label)) : null },
    h('div', { class: 'tile-label' }, t.label),
    h('div', { class: `tile-value ${color}` }, t.value.text),
    delta,
    t.detail ? h('div', { class: 'tile-detail' }, t.detail) : null);
}

function tableView(header: string[], rows: DisplayValue[][]): HTMLElement {
  if (header.length <= 3 && rows.length <= 20) {
    return card(...rows.map((r) => h('div', { class: 'kv' },
      h('div', { class: 'kv-line' }, h('span', null, r[0]?.text ?? ''), r.length > 1 ? h('strong', { class: 'num' }, r[1].text) : null),
      r.length > 2 && r[2].text ? h('div', { class: 'caption' }, r[2].text) : null)));
  }
  return disclosure(`Tabelle (${rows.length} Zeilen)`, () => [h('div', { class: 'table-scroll' },
    h('table', { class: 'grid' },
      h('thead', null, h('tr', null, ...header.map((t) => h('th', null, t)))),
      h('tbody', null, ...rows.map((r) => h('tr', null, ...r.map((c) => h('td', null, c.text)))))))]);
}

// ---------- Eingaben ----------

let inputSearch = '';
const openSections = new Set<string>();

export const inputsPage = (): Page => ({
  id: 'inputs', title: 'Eingaben', large: true,
  toolbar: () => [
    h('button', { class: 'text-button', disabled: !store.hasChanges, onclick: () => store.resetAll() }, 'Zurücksetzen'),
    h('button', { class: 'text-button strong', disabled: !store.hasChanges, onclick: saveScenarioDialog }, 'Speichern'),
  ],
  render() {
    const base = store.base;
    if (!base) return h('div', { class: 'page' }, h('p', { class: 'note center' }, 'Keine Daten'));
    const current = store.current ?? base;
    const search = h('input', { type: 'search', class: 'search', placeholder: 'Eingabe suchen', value: inputSearch,
      oninput: (e: Event) => { inputSearch = (e.target as HTMLInputElement).value; renderList(); } }) as HTMLInputElement;
    const list = h('div', { class: 'stack' });
    const renderList = () => {
      list.replaceChildren(...inputSections(current, base));
    };
    renderList();
    return h('div', { class: 'page stack' }, search, list);
  },
});

function inputSections(current: PlanSnapshot, base: PlanSnapshot): Node[] {
  const q = inputSearch.trim().toLowerCase();
  const filtered = store.inputs.filter((i) => !q || i.label.toLowerCase().includes(q) || i.section.toLowerCase().includes(q) || i.hint.toLowerCase().includes(q));
  const order: string[] = [];
  const groups = new Map<string, InputItem[]>();
  for (const i of filtered) {
    if (!groups.has(i.section)) { order.push(i.section); groups.set(i.section, []); }
    groups.get(i.section)!.push(i);
  }
  const central = store.inputs[0]?.section;
  const out: Node[] = [];
  if (!q) {
    out.push(section(null, scenarioSummary(base.metrics, current.metrics)));
    const depot = depotSection();
    if (depot) out.push(depot);
    if (store.hasChanges) {
      const entry = store.activeDepot, slot = store.depotSlot;
      out.push(section('Geändert',
        entry && slot ? h('div', { class: 'row changed' },
          h('div', { class: 'grow' }, h('div', null, 'Aktueller Depotstand'),
            h('div', { class: 'caption' }, `Datei: ${slot.current ? `${Fmt.euro(slot.current.value)} (${serialText(slot.current.date)})` : '–'} → ${Fmt.euro(entry.value)} (${serialText(entry.date)})`)),
          h('button', { class: 'icon-button', 'aria-label': 'Depotstand zurücksetzen', onclick: () => { void store.clearDepot(); } }, icon('undo'))) : null,
        ...store.changedItems.map((item) => h('div', { class: 'row changed' },
        h('div', { class: 'grow' }, h('div', null, item.label),
          h('div', { class: 'caption' }, `Datei: ${inputText(item.original, item)} → ${inputText(store.valueOf(item), item)}`)),
        h('button', { class: 'icon-button', 'aria-label': 'Zurücksetzen', onclick: () => store.reset(item) }, icon('undo'))))));
      out.push(scenarioExportSection());
    }
  }
  order.forEach((name, index) => {
    const items = groups.get(name)!;
    if (index === 0 || q) {
      out.push(section(name || 'Eingaben', ...items.map((item) => (name === central && isEditable(item) ? centralRow(item) : inputRow(item)))));
    } else {
      const changed = items.filter((i) => store.isChanged(i)).length;
      const details = h('details', { class: 'group disclosure-group' },
        h('summary', null, h('span', { class: 'grow' }, name), changed ? h('span', { class: 'orange small' }, `${changed} geändert`) : null)) as HTMLDetailsElement;
      details.open = openSections.has(name);
      const body = h('div', { class: 'group-body' });
      const fill = () => { if (details.open && !body.childElementCount) body.append(...items.map(inputRow)); };
      details.addEventListener('toggle', () => { if (details.open) openSections.add(name); else openSections.delete(name); fill(); });
      details.append(body);
      fill();
      out.push(details);
    }
  });
  return out;
}

// ---------- Aktueller Depotstand ----------

const serialText = (serial: number) => formatNumber(serial, 'dd.mm.yyyy');
const todayIso = () => { const d = new Date(); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
function isoToSerial(iso: string): number | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso);
  return m ? serialDate(+m[1], +m[2], +m[3]) : null;
}

/**
 * Karte „Aktueller Depotstand“: neuen Stand mit Datum eintragen. Wirkt wie ein neuer Eintrag im Updates-Log
 * (Parameter InitialCapital) – die Formeln der Datei nehmen den jüngsten Eintrag als Startkapital und Startdatum.
 */
function depotSection(): HTMLElement | null {
  const slot = store.depotSlot;
  if (!slot) return null;
  const entry = store.activeDepot;
  const form = { value: null as number | null, date: todayIso() };
  const valueInput = h('input', { type: 'text', inputmode: 'decimal', class: 'number', placeholder: 'z. B. 985.000', 'aria-label': 'Depotstand in Euro',
    onkeydown: (e: KeyboardEvent) => { if (e.key === 'Enter') (e.target as HTMLInputElement).blur(); } }) as HTMLInputElement;
  const dateInput = h('input', { type: 'date', class: 'search', value: form.date, max: todayIso(), 'aria-label': 'Stand vom',
    onchange: (e: Event) => { form.date = (e.target as HTMLInputElement).value; } }) as HTMLInputElement;
  const save = () => {
    const value = parseGerman(valueInput.value);
    const date = isoToSerial(dateInput.value || form.date);
    if (value === null || value < 0) { alert('Bitte den Depotstand in Euro eingeben.'); return; }
    if (date === null) { alert('Bitte das Datum angeben.'); return; }
    if (slot.current && date <= slot.current.date) {
      alert(`Die Datei hat schon einen Depotstand vom ${serialText(slot.current.date)}. Das Datum muss danach liegen – sonst gilt weiter der Wert aus der Datei.`);
      return;
    }
    void store.setDepot({ value, date });
  };
  return section('Aktueller Depotstand',
    slot.current ? row('Laut Datei', `${Fmt.euro(slot.current.value)} · ${serialText(slot.current.date)}`) : null,
    entry ? h('div', { class: 'row changed' },
      h('div', { class: 'grow' }, h('div', { class: 'strong' }, `In der App: ${Fmt.euro(entry.value)}`),
        h('div', { class: 'caption' }, `Stand ${serialText(entry.date)}${store.isCalculating ? ' · rechnet …' : ' · Übersicht, Analysen und Jahre rechnen damit'}`)),
      h('button', { class: 'icon-button', 'aria-label': 'Depotstand zurücksetzen', onclick: () => { void store.clearDepot(); } }, icon('undo'))) : null,
    store.depotNotice ? h('div', { class: 'row caption orange' }, store.depotNotice) : null,
    h('div', { class: 'input-row' }, h('div', { class: 'input-label' }, h('span', null, entry ? 'Neuer Stand' : 'Depotstand heute')),
      h('div', { class: 'number-field' }, valueInput, h('span', { class: 'unit' }, '€'))),
    h('div', { class: 'input-row' }, h('div', { class: 'input-label' }, h('span', null, 'Stand vom')), dateInput),
    h('button', { class: 'row link', onclick: save }, icon('check', 'icon accent'), ' Depotstand übernehmen'),
    h('div', { class: 'row caption' }, 'Wirkt wie ein neuer Eintrag „InitialCapital“ im Updates-Log: Die Rechnung startet ab diesem Datum mit dem neuen Stand. „Excel-Datei sichern“ schreibt den Eintrag ins Updates-Log; dauerhaft gehört er auch in eure Google-Tabelle.'));
}

function scenarioSummary(base: PlanMetrics, current: PlanMetrics): HTMLElement {
  const ok = reachesTarget(current);
  const headline = ok ? 'Reicht bis zum Zieljahr' : current.depletionYear !== null ? `Depot leer ab ${current.depletionYear}` : 'Reicht nicht bis zum Zieljahr';
  const delta = (current.depotAtTarget ?? 0) - (base.depotAtTarget ?? 0);
  return h('div', { class: 'summary' },
    h('div', { class: 'summary-head' }, icon(ok ? 'check' : 'warn', `icon ${ok ? 'green' : 'red'}`), h('strong', { class: 'grow' }, headline),
      store.isCalculating ? h('span', { class: 'spinner' }) : null),
    h('div', { class: 'summary-main' },
      h('div', null, h('div', { class: 'caption' }, `Depot im Zieljahr ${current.targetYear ?? ''}`), h('div', { class: 'big-number' }, Fmt.compact(current.depotAtTarget ?? 0))),
      store.hasChanges ? h('div', { class: 'right' }, h('div', { class: 'caption' }, 'vs. Datei'),
        h('div', { class: `headline ${delta >= 0 ? 'green' : 'red'}` }, (delta >= 0 ? '+' : '') + Fmt.compact(delta))) : null),
    h('div', { class: 'caption' }, `Niedrigster Stand ab Arbeitsende: ${Fmt.compact(current.minimumAfterWorkStop ?? 0)} · Depot ${current.endYear ?? ''}: ${Fmt.compact(current.depotAtEnd ?? 0)}`),
    !store.hasChanges ? h('div', { class: 'caption' }, 'Ändere unten eine Eingabe – alles wird sofort mit denselben Formeln wie in deiner Datei neu berechnet.') : null);
}

export function inputText(v: Value, item: InputItem): string {
  const n = numberOf(v);
  switch (item.control.type) {
    case 'percent': return n !== null ? Fmt.percent(n, 2) : concatText(v);
    case 'year': return n !== null ? String(Math.trunc(n)) : concatText(v);
    case 'date': return n !== null ? formatNumber(n, 'dd.mm.yyyy') : concatText(v);
    case 'amount': case 'number': {
      if (n === null) return concatText(v);
      const digits = Math.round(n) === n ? 0 : Math.abs(n) < 10 ? 4 : 2;
      const f = Fmt.number(n, digits);
      const unit = item.control.unit;
      return !unit || unit === '-' ? f : `${f} ${unit}`;
    }
  }
  return concatText(v);
}

function hintToggle(item: InputItem, target: HTMLElement): HTMLElement | null {
  if (!item.hint) return null;
  const hint = h('div', { class: 'caption hint', hidden: true }, item.hint);
  target.append(hint);
  return h('button', { class: 'icon-button small', 'aria-label': 'Hinweis', onclick: () => { hint.hidden = !hint.hidden; } }, icon('info'));
}

function inputRow(item: InputItem): HTMLElement {
  const wrap = h('div', { class: `input-row ${store.isChanged(item) ? 'changed' : ''}` });
  const label = h('div', { class: 'input-label' }, h('span', null, item.label));
  const c = item.control;
  const value = store.valueOf(item);
  const reset = store.isChanged(item) ? h('button', { class: 'icon-button small', 'aria-label': 'Zurücksetzen', onclick: () => store.reset(item) }, icon('undo')) : null;
  let editor: HTMLElement;
  switch (c.type) {
    case 'choice': {
      const current = concatText(value);
      const options = c.options.includes(current) ? c.options : [current, ...c.options];
      editor = h('select', { class: 'select', onchange: (e: Event) => {
        const v = (e.target as HTMLSelectElement).value;
        store.setValue(item, v === 'WAHR' || v === 'FALSCH' ? v === 'WAHR' : v);
      } }, ...options.map((o) => h('option', { value: o, selected: o === current }, o)));
      break;
    }
    case 'percent': {
      const n = numberOf(value) ?? 0;
      editor = h('div', { class: 'number-field' },
        numberInput(Math.round(n * 100 * 1000) / 1000, 3, (x) => store.setValue(item, x / 100)), h('span', { class: 'unit' }, '%'),
        stepper(() => store.setValue(item, Math.round(((numberOf(store.valueOf(item)) ?? 0) - 0.0025) * 1e6) / 1e6),
          () => store.setValue(item, Math.round(((numberOf(store.valueOf(item)) ?? 0) + 0.0025) * 1e6) / 1e6)));
      break;
    }
    case 'year': {
      const n = Math.trunc(numberOf(value) ?? 0);
      const min = c.min ?? 1900, max = c.max ?? 2200;
      editor = h('div', { class: 'number-field' }, h('strong', { class: 'num' }, String(n)),
        stepper(() => store.setValue(item, Math.max(min, n - 1)), () => store.setValue(item, Math.min(max, n + 1))));
      break;
    }
    case 'date': {
      const n = numberOf(value) ?? 0;
      const d = dateComponents(n);
      const iso = `${String(d.year).padStart(4, '0')}-${String(d.month).padStart(2, '0')}-${String(d.day).padStart(2, '0')}`;
      editor = h('input', { type: 'date', class: 'date', value: iso, onchange: (e: Event) => {
        const v = (e.target as HTMLInputElement).value;
        const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(v);
        if (m) store.setValue(item, serialDate(+m[1], +m[2], +m[3]));
      } });
      break;
    }
    case 'amount': case 'number': {
      const n = numberOf(value) ?? 0;
      editor = h('div', { class: 'number-field' }, numberInput(n, 4, (x) => store.setValue(item, x)),
        c.unit && c.unit !== '-' ? h('span', { class: 'unit' }, c.unit) : null);
      break;
    }
    case 'text':
      editor = h('input', { type: 'text', class: 'text', value: concatText(value), onchange: (e: Event) => store.setValue(item, (e.target as HTMLInputElement).value) });
      break;
    case 'fixed':
      return h('div', { class: 'input-row muted' }, h('div', { class: 'row' }, h('span', { class: 'grow' }, item.label),
        h('span', { class: 'num' }, inputText(item.original, item)), icon('lock', 'icon tiny')));
    case 'computed':
    default:
      editor = h('div', { class: 'caption' }, `wird berechnet: ${store.current?.inputValues[item.id] ?? concatText(item.original)}`);
  }
  const info = hintToggle(item, wrap);
  label.append(...[info, reset].filter(Boolean) as Node[]);
  wrap.prepend(label, editor);
  return wrap;
}

function numberInput(value: number, maxDigits: number, commit: (v: number) => void): HTMLInputElement {
  const input = h('input', { type: 'text', inputmode: 'decimal', class: 'number', value: Fmt.numberFlexible(value, maxDigits),
    onchange: (e: Event) => {
      const n = parseGerman((e.target as HTMLInputElement).value);
      if (n !== null) commit(n); else (e.target as HTMLInputElement).value = Fmt.numberFlexible(value, maxDigits);
    },
    onkeydown: (e: KeyboardEvent) => { if (e.key === 'Enter') (e.target as HTMLInputElement).blur(); },
  }) as HTMLInputElement;
  return input;
}

function stepper(minus: () => void, plus: () => void): HTMLElement {
  return h('div', { class: 'stepper' }, h('button', { 'aria-label': 'weniger', onclick: minus }, '−'), h('button', { 'aria-label': 'mehr', onclick: plus }, '+'));
}

/** Zentrale Stellgröße mit Schieberegler bzw. Stepper. */
function centralRow(item: InputItem): HTMLElement {
  const c = item.control;
  const current = numberOf(store.valueOf(item)) ?? 0;
  const original = numberOf(item.original) ?? 0;
  const changed = store.isChanged(item);
  const wrap = h('div', { class: `input-row central ${changed ? 'changed' : ''}` });
  const reset = changed ? h('button', { class: 'icon-button small', 'aria-label': 'Zurücksetzen', onclick: () => store.reset(item) }, icon('undo')) : null;
  const header = (valueText: string) => h('div', { class: 'input-label' }, h('span', { class: 'grow' }, item.label),
    h('strong', { class: `num ${changed ? 'orange' : ''}` }, valueText), reset);
  if (c.type === 'choice') return inputRow(item);
  if (c.type === 'year' || (c.type === 'number' && original === Math.round(original) && Math.abs(original) < 1000)) {
    const min = c.type === 'year' ? c.min ?? original - 15 : original - 30;
    const max = c.type === 'year' ? c.max ?? original + 15 : original + 30;
    const unit = c.type === 'number' && c.unit && c.unit !== '-' ? ` ${c.unit}` : '';
    wrap.append(h('div', { class: 'input-label' }, h('span', { class: 'grow' }, item.label),
      h('strong', { class: `num ${changed ? 'orange' : ''}` }, `${Math.trunc(current)}${unit}`),
      stepper(() => store.setValue(item, Math.max(min, Math.trunc(current) - 1)), () => store.setValue(item, Math.min(max, Math.trunc(current) + 1))), reset));
  } else if (c.type === 'percent' || c.type === 'amount' || c.type === 'number') {
    let lo: number, hi: number;
    if (c.type === 'percent') { lo = c.min ?? Math.min(0, original * 2); hi = c.max ?? Math.max(0.12, original * 2); }
    else { lo = c.min ?? 0; hi = c.max ?? Math.max(original * 2, 1); }
    let step: number;
    if (c.type === 'percent') step = 0.0025;
    else {
      const span = hi - lo;
      if (span <= 50) step = 1;
      else { const raw = span / 100; const p = Math.pow(10, Math.floor(Math.log10(raw))); step = [1, 2, 5, 10].map((x) => x * p).find((x) => x >= raw) ?? raw; }
    }
    const head = header(inputText(current, item));
    const valueLabel = head.querySelector('strong')!;
    const slider = h('input', { type: 'range', class: 'slider', 'aria-label': item.label, min: lo, max: hi, step, value: Math.min(Math.max(current, lo), hi),
      oninput: (e: Event) => {
        const v = Math.round(Number((e.target as HTMLInputElement).value) / step) * step;
        valueLabel.textContent = inputText(v, item);
        valueLabel.classList.add('orange');
      },
      onchange: (e: Event) => store.setValue(item, Math.round(Number((e.target as HTMLInputElement).value) / step) * step),
    });
    wrap.append(head, slider);
  } else {
    return inputRow(item);
  }
  if (item.hint) {
    const hint = h('div', { class: 'caption hint', hidden: true }, item.hint);
    wrap.append(h('button', { class: 'link-button small', onclick: () => { hint.hidden = !hint.hidden; } }, icon('info', 'icon tiny'), ' Hinweis'), hint);
  }
  return wrap;
}

/** Knopf, der eine vorbereitete Excel-Datei teilt (Safari öffnet das Teilen-Menü nur direkt im Tipp). */
function exportButton(kind: ExportKind, label: string): HTMLElement[] {
  store.prepareExport(kind);
  const { file, error } = store.exportFile(kind);
  const share = async () => {
    if (!file) return;
    if (navigator.canShare?.({ files: [file] })) {
      try { await navigator.share({ files: [file], title: file.name }); }
      catch (e) { if (!(e instanceof DOMException && e.name === 'AbortError')) alert('Teilen nicht möglich.'); return; }
    } else {
      const url = URL.createObjectURL(file);
      const a = h('a', { href: url, download: file.name }) as HTMLAnchorElement;
      document.body.append(a); a.click(); a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 10_000);
    }
    if (kind === 'backup') void store.markBackedUp();
  };
  return [
    h('button', { class: 'row link', disabled: !file, onclick: () => { void share(); } }, icon('upload', 'icon accent'),
      file ? ` ${label}` : error ? ' Excel-Datei nicht möglich' : ' Excel-Datei wird vorbereitet …'),
    error ? h('div', { class: 'row red small' }, error) : null,
  ].filter((x): x is HTMLElement => !!x);
}

/** Szenario als Excel-Datei: die importierte Datei mit den geänderten Eingaben, Excel/Google rechnen beim Öffnen neu. */
function scenarioExportSection(): HTMLElement {
  return section('Als Excel-Datei',
    ...exportButton('scenario', 'Szenario als Excel-Datei sichern'),
    h('div', { class: 'row caption' }, 'Deine importierte Datei mit diesen geänderten Eingaben. Formeln, Formate und alle Blätter bleiben erhalten; Excel und Google Tabellen rechnen beim Öffnen neu. Soll das Szenario deine neue Grundlage werden, ersetze damit die Datei in Google Drive.'));
}

// ---------- Sicherung ----------

const BACKUP_INTERVALS: [number, string][] = [[14, '2 Wochen'], [30, '4 Wochen'], [60, '2 Monaten'], [90, '3 Monaten'], [0, 'nie']];

function backupSection(): HTMLElement {
  return section('Sicherung',
    ...exportButton('backup', 'Als Excel-Datei sichern (mit Szenarien)'),
    h('label', { class: 'row' }, h('span', { class: 'row-label' }, 'Erinnern nach'),
      h('select', { class: 'row-select', onchange: (e: Event) => { void store.setBackupDays(Number((e.target as HTMLSelectElement).value)); } },
        ...BACKUP_INTERVALS.map(([days, label]) => h('option', { value: String(days), selected: days === store.backup.days }, label)))),
    h('div', { class: 'row caption' }, `${store.backupAt ? `Zuletzt gesichert am ${Fmt.date(store.backupAt)}. ` : 'Noch nicht gesichert. '}Deine Datei mit den Werten aus Excel plus Blatt „App-Szenarien“ mit ${store.savedScenarios.length === 1 ? 'dem gespeicherten Szenario' : `den ${store.savedScenarios.length} gespeicherten Szenarien`}${store.hasChanges ? ' und deinen ungespeicherten Änderungen' : ''}${store.actuals.length ? ', dazu Blatt „App-Ist-Werte“ mit den Ist-Werten' : ''}. In Google Drive die alte Datei damit ersetzen; beim nächsten Import (auch auf dem anderen iPhone) kommen die Szenarien zurück.`),
    store.importedScenarios ? h('div', { class: 'row caption green' }, `${store.importedScenarios === 1 ? '1 Szenario' : `${store.importedScenarios} Szenarien`} aus der Datei übernommen.`) : null,
    store.importedActuals ? h('div', { class: 'row caption green' }, `${store.importedActuals === 1 ? '1 Ist-Wert' : `${store.importedActuals} Ist-Werte`} aus der Datei übernommen.`) : null);
}

const backupPage = (): Page => ({
  id: 'backup', title: 'Sicherung',
  render: () => h('div', { class: 'page stack' }, backupSection()),
});

/** Erinnerung auf der Übersicht: Szenarien und Ist-Werte wären ohne Sicherung mit dem iPhone oder der App verloren. */
function backupBanner(): HTMLElement | null {
  if (!store.backupDue()) return null;
  const days = daysSinceBackup(store.backup);
  return h('button', { class: 'banner warn backup-banner', onclick: () => navigate(backupPage()) }, icon('warn', 'icon big'),
    h('div', { class: 'grow' }, h('div', { class: 'headline small' }, days === null ? 'Noch keine Sicherung' : `Letzte Sicherung vor ${days} Tagen`),
      h('div', { class: 'sub' }, 'Deine Szenarien, Ist-Werte und Änderungen stehen nur in dieser App. Jetzt als Excel-Datei sichern.')),
    icon('back', 'icon chevron'));
}

function saveScenarioDialog() {
  const input = h('input', { type: 'text', class: 'text', placeholder: 'Name' }) as HTMLInputElement;
  const close = () => overlay.remove();
  const overlay = h('div', { class: 'modal-backdrop' },
    h('div', { class: 'modal' },
      h('div', { class: 'card-title' }, 'Szenario speichern'),
      h('p', { class: 'caption' }, 'Gespeicherte Stände findet ihr unter „Analysen“ und könnt sie dort wieder laden.'),
      input,
      h('div', { class: 'modal-buttons' },
        h('button', { class: 'text-button', onclick: close }, 'Abbrechen'),
        h('button', { class: 'text-button strong', onclick: () => { void store.saveScenario(input.value); close(); } }, 'Speichern'))));
  document.body.append(overlay);
  input.focus();
}

// ---------- Analysen ----------

export const analysisPage = (): Page => ({
  id: 'analysis', title: 'Analysen', large: true,
  render() {
    const missing = store.info?.missingNames ?? [];
    const link = (title: string, subtitle: string, iconName: string, page: () => Page) =>
      h('button', { class: 'nav-row', onclick: () => navigate(page()) }, icon(iconName, 'icon accent big'),
        h('div', { class: 'grow' }, h('div', { class: 'headline small' }, title), h('div', { class: 'caption' }, subtitle)), icon('back', 'icon chevron'));
    return h('div', { class: 'page stack' },
      missing.length ? card(h('div', { class: 'row' }, icon('warn', 'icon orange'),
        h('span', { class: 'small' }, `In der Datei fehlen benannte Bereiche, die die Analysen brauchen: ${missing.join(', ')}. Wurden sie im Sheet umbenannt? Bis dahin können Ergebnisse fehlen.`))) : null,
      section(null,
        store.info?.hasMonteCarlo ? link('Monte Carlo', 'Wie sicher reicht das Depot bei schwankenden Renditen?', 'dice', monteCarloPage) : null,
        link('Frühestes Arbeitsende', 'Welches Jahr ist machbar?', 'calendar', workStopPage),
        link('Rente mit 63 oder 67?', 'Alle Kombinationen im Vergleich', 'people', pensionPage),
        link('Stresstest Börsencrash', 'Was passiert bei einem Crash?', 'down', stressPage),
        link('Historische Verläufe', 'Was, wenn es läuft wie ab 1929, 1966 oder 2000?', 'clock', historyPage),
        link('Was wirkt am stärksten?', 'Jede Eingabe einzeln etwas verändert', 'effects', effectsPage),
        link('Zielwertsuche', 'Wie viel ist höchstens drin, wie viel mindestens nötig?', 'scope', goalPage),
        link('Soll-Ist-Vergleich', store.actuals.length ? `${store.actuals.length} Ist-${store.actuals.length === 1 ? 'Wert' : 'Werte'} erfasst – liegt das Depot im Plan?` : 'Tatsächlichen Depotstand mit dem Plan vergleichen', 'target', actualsPage)),
      h('p', { class: 'caption pad' }, store.hasChanges ? 'Alle Analysen rechnen mit deinen geänderten Eingaben.' : 'Alle Analysen rechnen mit den Werten aus deiner Datei.'),
      section('Gespeicherte Szenarien',
        canCompare() ? link('Szenarien vergleichen', 'Bis zu drei Stände nebeneinander', 'compare', comparePage) : null,
        ...(store.savedScenarios.length ? store.savedScenarios.map((s) => h('div', { class: 'row scenario' },
          h('button', { class: 'grow plain', onclick: () => store.loadScenario(s) },
            h('div', { class: 'headline small' }, s.name),
            h('div', { class: 'caption clamp' }, s.changes.map((c) => `${c.label}: ${concatText(storedText(c.value))}`).join(' · ')),
            h('div', { class: 'caption accent' }, 'Tippen zum Laden – Übersicht und Analysen rechnen dann damit')),
          h('button', { class: 'icon-button', 'aria-label': 'Löschen', onclick: () => { if (confirm(`„${s.name}“ löschen?`)) void store.deleteScenario(s.id); } }, icon('trash'))))
          : [h('div', { class: 'row caption' }, 'Noch keine – im Reiter „Eingaben“ oben rechts speichern.')])));
  },
});

// ---------- Ausdruck ----------

const printPage = (): Page => ({
  id: 'print', title: 'Übersicht drucken',
  render() {
    if (!store.current || !store.base) return h('div');
    return h('div', { class: 'page stack' },
      card(h('div', { class: 'card-title' }, 'Der Plan auf zwei Seiten'),
        h('p', { class: 'small' }, 'Kennzahlen, Depotverlauf, Zeitstrahl, wichtigste Annahmen, Soll-Ist-Vergleich und die Jahre im Überblick – für Bank- oder Beratungsgespräche und den jährlichen Rückblick.'),
        h('p', { class: 'caption' }, `${store.hasChanges ? 'Mit deinen geänderten Eingaben. ' : ''}Als PDF: im Druckmenü auf „Teilen“ tippen → „In Dateien sichern“. Ein PDF ist nicht verschlüsselt – nicht per E-Mail versenden oder offen in der Cloud ablegen.`)),
      h('button', { class: 'primary', onclick: () => printSheet(planSheet(), { onOpen: () => { store.externalSince = Date.now(); }, onClose: () => { store.externalSince = 0; } }) },
        icon('doc'), ' Drucken oder als PDF sichern'),
      h('p', { class: 'caption pad' }, 'Vorschau (verkleinert):'),
      preview(planSheet()));
  },
});

// ---------- Soll-Ist-Vergleich ----------

const signed = (v: number, f: (n: number) => string) => (v > 0 ? '+' : v < 0 ? '−' : '±') + f(Math.abs(v));

const actualsPage = (): Page => ({
  id: 'actuals', title: 'Soll-Ist-Vergleich',
  render() {
    const table = store.base?.years ?? null;
    if (!table) return h('div', { class: 'page stack' }, card(h('div', { class: 'row' }, 'In der Datei wurde keine Jahrestabelle (Blatt „Simulation“) gefunden – ohne sie gibt es keinen Plan zum Vergleichen.')));
    const cols = planColumns(table);
    const col = cols.find((c) => c.header === store.actualColumn) ?? defaultColumn(cols);
    if (!col) return h('div', { class: 'page stack' }, card(h('div', { class: 'row' }, 'In der Jahrestabelle gibt es keine Spalte mit „Depot“ oder „Vermögen“.')));
    const rows = compare(table, col.index, store.actuals);
    const latest = rows[rows.length - 1];
    const now = new Date();
    const suggestedYear = now.getMonth() >= 10 ? now.getFullYear() : now.getFullYear() - 1;
    const form = { year: suggestedYear, value: null as number | null, note: '' };
    const valueInput = h('input', { type: 'text', inputmode: 'decimal', class: 'number', placeholder: 'z. B. 265.000', 'aria-label': 'Depotstand in Euro',
      onchange: (e: Event) => { form.value = parseGerman((e.target as HTMLInputElement).value); } }) as HTMLInputElement;
    const save = async () => {
      form.value = parseGerman(valueInput.value);
      if (form.value === null || !Number.isInteger(form.year) || form.year < 1990 || form.year > 2200) { alert('Bitte Jahr und Depotstand angeben.'); return; }
      const replaces = store.actuals.some((a) => a.year === form.year);
      if (replaces && !confirm(`Für ${form.year} gibt es schon einen Ist-Wert. Ersetzen?`)) return;
      await store.setActual({ year: form.year, value: form.value, ...(form.note.trim() ? { note: form.note.trim() } : {}) });
    };
    const input = depotInput(store.inputs);
    // Ohne Eingabe „Depot heute“: der Ist-Wert wird als neuer Depotstand im Updates-Log eingetragen (31.12. des Jahres)
    const logSlot = !input ? store.depotSlot : null;
    const istDate = latest ? serialDate(latest.year, 12, 31) : null;
    const canRecalc = !!latest && latest.year >= now.getFullYear() - 1
      && (!!input || (!!logSlot && istDate !== null && (!logSlot.current || istDate > logSlot.current.date)));
    const recalc = () => {
      if (!latest) return;
      if (input) {
        store.setValue(input, latest.actual);
        alert(`„${input.label}“ ist jetzt ${Fmt.euro(latest.actual)} (Ist-Wert ${latest.year}). Übersicht und Analysen rechnen damit; im Reiter „Eingaben“ lässt sich das zurücksetzen oder als Szenario speichern.`);
      } else if (istDate !== null) {
        void store.setDepot({ value: latest.actual, date: istDate });
        alert(`Depotstand ${Fmt.euro(latest.actual)} zum 31.12.${latest.year} eingetragen. Übersicht und Analysen rechnen damit; im Reiter „Eingaben“ unter „Aktueller Depotstand“ lässt sich das zurücksetzen.`);
      }
    };
    const path = store.actuals.length ? planPath(table, col.index, store.actuals) : [];
    const chart: ChartModel = {
      id: 'soll-ist', title: 'Depot: Plan und Ist', xAxisTitle: '', yAxisTitle: '', secondaryAxisTitle: '', stackedBars: false,
      categories: path.map((p) => String(p.year)),
      series: [
        { id: 'plan', name: `Plan (${col.header})`, kind: 'line', colorHex: '0062CC', lineWidth: 2, dash: 'solid', secondaryAxis: false, values: path.map((p) => p.plan) },
        { id: 'ist', name: 'Ist', kind: 'bar', colorHex: '2E9E5B', lineWidth: 0, dash: 'solid', secondaryAxis: false, values: path.map((p) => p.actual) },
      ],
    };
    const tone = (v: number | null) => (v === null ? '' : v >= 0 ? 'green' : 'red');
    return h('div', { class: 'page stack' },
      latest ? card(
        h('div', { class: 'caption' }, `Depot Ende ${latest.year}`),
        h('div', { class: 'big-number' }, Fmt.euro(latest.actual)),
        latest.diff === null
          ? h('div', { class: 'small orange' }, `Für ${latest.year} hat der Plan keinen Wert.`)
          : h('div', { class: `small strong ${tone(latest.diff)}` }, `${signed(latest.diff, Fmt.euro)} (${signed(latest.pct ?? 0, (n) => Fmt.percent(n))}) gegenüber dem Plan (${Fmt.euro(latest.plan!)})`),
        latest.diff !== null ? h('div', { class: 'caption' }, latest.diff >= 0 ? 'Ihr liegt im Plan oder darüber.' : 'Ihr liegt unter dem Plan. Mit dem Ist-Stand neu rechnen zeigt, ob das Ziel trotzdem erreicht wird.') : null,
        canRecalc ? h('button', { class: 'row link', onclick: recalc }, icon('sliders', 'icon accent'),
          input ? ` Plan mit Ist-Stand neu rechnen („${input.label}“ = ${Fmt.euro(latest.actual)})` : ` Plan mit Ist-Stand neu rechnen (Depotstand ${Fmt.euro(latest.actual)} zum 31.12.${latest.year})`) : null)
        : card(h('div', { class: 'row caption' }, 'Noch keine Ist-Werte. Tragt unten einmal im Jahr den Depotstand zum Jahresende ein, z. B. aus dem Depotauszug.')),
      path.length > 1 ? chartCard(chart, 'Linie = Plan laut Datei, Säulen = tatsächlicher Depotstand') : null,
      rows.length ? section('Ist-Werte', ...[...rows].reverse().map((r) => h('div', { class: 'row column' },
        h('div', { class: 'kv-line' }, h('span', { class: 'strong' }, `Ende ${r.year}`), h('strong', null, Fmt.euro(r.actual)),
          h('button', { class: 'icon-button small', 'aria-label': `Ist-Wert ${r.year} löschen`, onclick: () => { if (confirm(`Ist-Wert ${r.year} löschen?`)) void store.deleteActual(r.year); } }, icon('trash'))),
        h('div', { class: 'kv-line caption' }, h('span', null, r.plan === null ? 'Plan: kein Wert' : `Plan: ${Fmt.euro(r.plan)}`),
          r.diff === null ? null : h('span', { class: tone(r.diff) }, `${signed(r.diff, Fmt.euro)} (${signed(r.pct ?? 0, (n) => Fmt.percent(n))})`)),
        r.note ? h('div', { class: 'caption' }, r.note) : null))) : null,
      section('Ist-Wert erfassen',
        h('div', { class: 'input-row' }, h('div', { class: 'input-label' }, h('span', null, 'Jahr (Stand zum 31.12.)')),
          h('div', { class: 'number-field' }, h('input', { type: 'text', inputmode: 'numeric', class: 'number', value: String(form.year), 'aria-label': 'Jahr',
            onchange: (e: Event) => { form.year = parseInt((e.target as HTMLInputElement).value.replace(/\D/g, ''), 10); } }))),
        h('div', { class: 'input-row' }, h('div', { class: 'input-label' }, h('span', null, 'Depotstand')),
          h('div', { class: 'number-field' }, valueInput, h('span', { class: 'unit' }, '€'))),
        h('div', { class: 'input-row' }, h('div', { class: 'input-label' }, h('span', null, 'Notiz (optional)')),
          h('input', { type: 'text', class: 'search', placeholder: 'z. B. inkl. Tagesgeld', 'aria-label': 'Notiz', onchange: (e: Event) => { form.note = (e.target as HTMLInputElement).value; } })),
        h('button', { class: 'row link', onclick: () => { void save(); } }, icon('plus', 'icon accent'), ' Ist-Wert speichern')),
      section('Verglichen wird mit',
        cols.length > 1 ? h('div', { class: 'input-row' }, h('select', { class: 'select', 'aria-label': 'Spalte der Jahrestabelle',
          onchange: (e: Event) => { void store.setActualColumn((e.target as HTMLSelectElement).value); } },
          ...cols.map((c) => h('option', { value: c.header, selected: c.header === col.header }, c.header)))) : h('div', { class: 'row' }, col.header),
        h('div', { class: 'row caption' }, col.real
          ? 'Diese Spalte ist in heutigen € (inflationsbereinigt). Ein Depotauszug zeigt nominale €, der Ist-Wert wirkt dadurch höher. Besser eine Spalte ohne „heutige €“ wählen, falls vorhanden.'
          : 'Soll ist der Plan laut eurer Excel-Datei (ohne geänderte Eingaben). Die Ist-Werte bleiben verschlüsselt auf dem iPhone und kommen bei „Excel-Datei sichern“ als Blatt „App-Ist-Werte“ mit in die Datei.')));
  },
});

function storedText(v: unknown): Value {
  if (v === null || typeof v === 'number' || typeof v === 'string') return v;
  if (typeof v === 'object' && v && 'b' in v) return (v as { b: boolean }).b;
  if (typeof v === 'object' && v && 'e' in v) return (v as { e: string }).e;
  return null;
}

const monteCarloPage = (): Page => ({
  id: 'montecarlo', title: 'Monte Carlo',
  render() {
    const current = store.current;
    if (!current) return h('div');
    return h('div', { class: 'page stack' },
      store.isCalculating ? spinner('Rechnet …') : null,
      store.hasChanges ? h('div', { class: 'caption orange' }, 'Mit deinen geänderten Eingaben') : null,
      reportView(current.monteCarlo, new Map(), store.hasChanges ? 'mit deinen Änderungen' : 'berechnet aus deiner Datei', true));
  },
});

// Frühestes Arbeitsende
const workStopState = { useMonteCarlo: false, threshold: 0.8, key: '', candidates: [] as WorkStopCandidate[], total: 0, finished: false, run: 0 };

const workStopPage = (): Page => ({
  id: 'workstop', title: 'Frühestes Arbeitsende',
  render() {
    const s = workStopState;
    const key = `${store.revision}-${s.useMonteCarlo}`;
    if (s.key !== key) { s.key = key; void runWorkStop(); }
    const passes = (c: WorkStopCandidate) => (s.useMonteCarlo ? (c.probability ?? 0) >= s.threshold : reachesTarget(c.metrics));
    const earliest = s.candidates.find(passes);
    const segmented = <T>(options: [T, string][], value: T, set: (v: T) => void) =>
      h('div', { class: 'segmented' }, ...options.map(([v, label]) => h('button', { class: v === value ? 'active' : '', onclick: () => { set(v); rerender(); } }, label)));
    return h('div', { class: 'page stack' },
      section(null,
        segmented([[false, 'Feste Rendite'], [true, 'Monte Carlo']], s.useMonteCarlo, (v) => { s.useMonteCarlo = v; }),
        s.useMonteCarlo ? segmented([[0.5, '50 %'], [0.7, '70 %'], [0.8, '80 %'], [0.9, '90 %']], s.threshold, (v) => { s.threshold = v; }) : null),
      h('p', { class: 'caption pad' }, s.useMonteCarlo
        ? `„Machbar“ heißt: In mindestens ${Fmt.percent(s.threshold, 0)} der 1.000 Renditepfade reicht das Depot bis zum Zieljahr. Je Jahr wird die ganze Monte-Carlo-Rechnung durchlaufen – das dauert etwas.`
        : '„Machbar“ heißt: Das Depot wird bis zum Zieljahr nie leer (feste Rendite).'),
      s.candidates.length ? card(
        h('div', { class: 'caption' }, 'Frühestes machbares Arbeitsende'),
        h('div', { class: 'huge' }, earliest ? String(earliest.year) : s.finished ? 'keines im Suchbereich' : '…'),
        s.useMonteCarlo
          ? simpleBarChart(s.candidates.map((c) => String(c.year)), s.candidates.map((c) => (c.probability ?? 0) * 100),
            s.candidates.map((c) => (passes(c) ? '#34C759' : 'rgba(255,149,0,0.7)')), (v) => `${Math.round(v)} %`, 220, s.threshold * 100)
          : simpleBarChart(s.candidates.map((c) => String(c.year)), s.candidates.map((c) => Math.max(0, c.metrics.depotAtTarget ?? 0)),
            s.candidates.map((c) => (passes(c) ? '#34C759' : 'rgba(255,59,48,0.6)')), (v) => Fmt.compact(v))) : null,
      section(s.useMonteCarlo ? 'Je Arbeitsende-Jahr' : 'Je Arbeitsende-Jahr (heutige €)',
        !s.finished ? spinner(s.total ? `Rechnet ${s.candidates.length} von ${s.total} …` : 'Rechnet …') : null,
        ...s.candidates.map((c) => h('div', { class: 'row' },
          h('strong', { class: 'num' }, String(c.year)), icon(passes(c) ? 'check' : 'close', `icon ${passes(c) ? 'green' : 'red'}`),
          h('div', { class: 'grow right' },
            c.probability !== null ? h('div', null, `Monte Carlo: ${Fmt.percent(c.probability, 0)}`) : null,
            h('div', { class: s.useMonteCarlo ? 'caption' : '' }, `Depot Zieljahr: ${Fmt.compact(c.metrics.depotAtTarget ?? 0)}`),
            c.metrics.depletionYear !== null && !reachesTarget(c.metrics) ? h('div', { class: 'caption red' }, `feste Rendite: leer ab ${c.metrics.depletionYear}`) : null)))));
  },
});

async function runWorkStop() {
  const s = workStopState;
  const run = ++s.run;
  s.candidates = []; s.finished = false; s.total = 0;
  try {
    const cell = s.useMonteCarlo && store.current ? successProbabilityCellOf(store.current.dashboard) : null;
    const plan = await store.workStopYears();
    if (run !== s.run) return;
    if (!plan) { s.finished = true; rerender(); return; }
    s.total = plan.years.length;
    rerender();
    for (const year of plan.years) {
      const c = await store.workStopCandidate(plan.input, year, cell);
      if (run !== s.run) return;
      s.candidates = [...s.candidates, c];
      rerender();
    }
  } catch { /* abgebrochen */ }
  if (run === s.run) { s.finished = true; rerender(); }
}

export function successProbabilityCellOf(blocks: ReportBlock[]): string | null {
  for (const b of blocks) {
    if (b.type !== 'tiles') continue;
    const t = b.tiles.find((x) => x.label.toLowerCase().includes('erfolgswahrscheinlichkeit'));
    if (t) return t.value.key;
  }
  return null;
}

// Rente mit 63 oder 67
const pensionState = { key: -1, outcomes: null as ChoiceOutcome[] | null };

const pensionPage = (): Page => ({
  id: 'pension', title: '63 oder 67?',
  render() {
    const s = pensionState;
    if (s.key !== store.revision) {
      s.key = store.revision; s.outcomes = null;
      const rev = store.revision;
      store.pensionCombinations().then((o) => { if (rev === s.key) { s.outcomes = o; rerender(); } }).catch(() => {});
    }
    if (!s.outcomes) return h('div', { class: 'page' }, spinner('Rechnet …'));
    if (!s.outcomes.length) return h('div', { class: 'page' }, h('p', { class: 'note' }, 'In der Datei wurde keine Auswahl zum Rentenbeginn gefunden.'));
    const best = s.outcomes.reduce((a, b) => ((b.metrics.depotAtTarget ?? 0) > (a.metrics.depotAtTarget ?? 0) ? b : a));
    const short = (o: ChoiceOutcome) => o.choices.map(([label, option]) => `${store.persons.find((p) => label.includes(p)) ?? label} ${option.slice(0, 2)}`).join(' · ');
    return h('div', { class: 'page stack' },
      card(simpleBarChart(s.outcomes.map(short), s.outcomes.map((o) => o.metrics.depotAtTarget ?? 0),
        s.outcomes.map((o) => (o.id === best.id ? '#34C759' : '#007AFF')), (v) => Fmt.compact(v), 240, undefined, false),
      h('p', { class: 'caption' }, 'Depot im Zieljahr in heutigen €, feste Rendite. Gerechnet mit denselben Formeln wie in deiner Datei.')),
      ...s.outcomes.map((o) => section(short(o),
        ...o.choices.map(([l, v]) => row(l, v, 'small')),
        row('Depot im Zieljahr', Fmt.compact(o.metrics.depotAtTarget ?? 0)),
        row('Niedrigster Stand ab Arbeitsende', Fmt.compact(o.metrics.minimumAfterWorkStop ?? 0)),
        row('Reicht bis zum Zieljahr', reachesTarget(o.metrics) ? 'Ja' : 'Nein'))));
  },
});

// Stresstest
const stressState = { startYear: null as number | null, duration: 3, crashReturn: -0.15, key: '', result: null as { base: PlanMetrics; stressed: PlanMetrics } | null, timer: 0 };

const stressPage = (): Page => ({
  id: 'stress', title: 'Stresstest',
  render() {
    const s = stressState;
    const workStop = store.current?.metrics.workStopYear ?? new Date().getFullYear();
    const year = s.startYear ?? workStop;
    const rows = store.base?.years?.rows ?? [];
    const firstYear = rows[0]?.year ?? workStop - 10, lastYear = rows[rows.length - 1]?.year ?? workStop + 40;
    const key = `${store.revision}-${year}-${s.duration}-${s.crashReturn}`;
    if (s.key !== key) {
      s.key = key; s.result = null;
      clearTimeout(s.timer);
      s.timer = window.setTimeout(() => {
        store.stressTest(year, s.duration, s.crashReturn).then((r) => { if (s.key === key) { s.result = r; rerender(); } }).catch(() => {});
      }, 250);
    }
    const set = (fn: () => void) => () => { fn(); rerender(); };
    const result = s.result;
    let chart: HTMLElement | null = null;
    if (result) {
      const years = result.base.depotByYear.map((d) => d[0]);
      const stressed = new Map(result.stressed.depotByYear), base = new Map(result.base.depotByYear);
      chart = chartCard({ id: 'stress', title: 'Depot mit und ohne Crash (heutige €)', xAxisTitle: '', yAxisTitle: '', secondaryAxisTitle: '', stackedBars: false,
        categories: years.map(String), series: [
          { id: 'crash', name: 'Mit Crash', kind: 'line', colorHex: 'C00000', lineWidth: 2.5, dash: 'solid', secondaryAxis: false, values: years.map((y) => stressed.get(y) ?? null) },
          { id: 'base', name: 'Ohne Crash', kind: 'line', colorHex: '2E75B6', lineWidth: 2, dash: 'dashed', secondaryAxis: false, values: years.map((y) => base.get(y) ?? null) },
        ] }, `feste Rendite, in den Crash-Jahren ${Fmt.percent(s.crashReturn, 0)} real`);
    }
    const slider = h('input', { type: 'range', class: 'slider', 'aria-label': 'Rendite in den Crash-Jahren', min: -0.5, max: 0, step: 0.01, value: s.crashReturn,
      oninput: (e: Event) => { valueLabel.textContent = Fmt.percent(Number((e.target as HTMLInputElement).value), 1); },
      onchange: (e: Event) => { s.crashReturn = Number((e.target as HTMLInputElement).value); rerender(); } });
    const valueLabel = h('strong', { class: 'num' }, Fmt.percent(s.crashReturn, 1));
    return h('div', { class: 'page stack' },
      result ? chart : spinner(),
      result ? section(null,
        row('Depot im Zieljahr mit Crash', Fmt.compact(result.stressed.depotAtTarget ?? 0)),
        row('Depot im Zieljahr ohne Crash', Fmt.compact(result.base.depotAtTarget ?? 0)),
        row('Ergebnis', reachesTarget(result.stressed) ? 'Plan trägt weiterhin' : `Depot leer ab ${result.stressed.depletionYear ?? '–'}`)) : null,
      section('Crash einstellen',
        h('div', { class: 'row' }, h('span', { class: 'grow' }, 'Crash-Beginn'), h('strong', { class: 'num' }, String(year)),
          stepper(set(() => { s.startYear = Math.max(firstYear, year - 1); }), set(() => { s.startYear = Math.min(lastYear, year + 1); }))),
        h('div', { class: 'row' }, h('span', { class: 'grow' }, 'Dauer'), h('strong', { class: 'num' }, `${s.duration} Jahre`),
          stepper(set(() => { s.duration = Math.max(1, s.duration - 1); }), set(() => { s.duration = Math.min(10, s.duration + 1); }))),
        h('div', { class: 'input-row' }, h('div', { class: 'input-label' }, h('span', { class: 'grow' }, 'Reale Rendite je Crash-Jahr'), valueLabel), slider)),
      section('Schnellauswahl',
        h('button', { class: 'row link', onclick: set(() => { s.startYear = workStop; }) }, 'Crash direkt bei Arbeitsende'),
        h('button', { class: 'row link', onclick: set(() => { s.startYear = workStop - 5; }) }, 'Crash 5 Jahre vor Arbeitsende'),
        h('button', { class: 'row link', onclick: set(() => { s.startYear = workStop + 10; }) }, 'Crash 10 Jahre nach Arbeitsende')));
  },
});

/** Beim Sperren: Ergebnisse der Analysen aus dem Speicher entfernen. */
export function resetAnalysisState() {
  Object.assign(workStopState, { key: '', run: workStopState.run + 1, candidates: [], total: 0, finished: false });
  Object.assign(pensionState, { key: -1, outcomes: null });
  clearTimeout(stressState.timer);
  Object.assign(stressState, { key: '', result: null });
  resetAnalyses();
}

// ---------- Jahre ----------

let yearsUseScenario = true;

export const yearsPage = (): Page => ({
  id: 'years', title: 'Jahr für Jahr', large: true,
  render() {
    const snap = yearsUseScenario && store.hasChanges ? store.current : store.base;
    const table = snap?.years;
    const workStop = snap?.metrics.workStopYear ?? null;
    return h('div', { class: 'page stack' },
      store.hasChanges ? h('div', { class: 'segmented' },
        h('button', { class: yearsUseScenario ? 'active' : '', onclick: () => { yearsUseScenario = true; rerender(); } }, 'Mit Änderungen'),
        h('button', { class: !yearsUseScenario ? 'active' : '', onclick: () => { yearsUseScenario = false; rerender(); } }, 'Laut Datei')) : null,
      table ? section(null, ...table.rows.map((r) => yearRow(table, r, workStop)))
        : h('p', { class: 'note' }, 'Das Blatt „Simulation“ wurde nicht gefunden.'));
  },
});

function yearRow(table: YearTable, r: YearRow, workStop: number | null): HTMLElement {
  const lower = table.headers.map((x) => x.toLowerCase());
  const col = (...kw: string[]) => { const i = lower.findIndex((x) => kw.every((k) => x.includes(k))); return i < 0 ? null : i; };
  const ages = table.headers.flatMap((hd, i) => (hd.toLowerCase().startsWith('alter ') && r.cells[i]?.number != null ? [String(Math.trunc(r.cells[i].number!))] : []));
  const depotCol = col('depot', 'jahresende', 'heutige') ?? col('depot', 'jahresende', 'real') ?? col('depot', 'jahresende');
  const wCol = col('entnahme', 'netto') ?? col('entnahme');
  const cCol = col('einzahlung');
  const depot = depotCol !== null ? r.cells[depotCol].number : null;
  const w = wCol !== null ? r.cells[wCol].number ?? 0 : 0;
  const c = cCol !== null ? r.cells[cCol].number ?? 0 : 0;
  return h('button', { class: 'nav-row', onclick: () => navigate(yearDetailPage(table, r, store.hasChanges && !yearsUseScenario)) },
    h('div', { class: 'grow' }, h('div', { class: 'headline small num' }, String(r.year)),
      h('div', { class: 'caption' }, (ages.length ? 'Alter ' + ages.join(' / ') : '') + (r.year === workStop ? ' · Arbeitsende' : ''))),
    h('div', { class: 'right' },
      h('div', { class: `num strong ${(depot ?? 0) <= 0 ? 'red' : ''}` }, Fmt.compact(depot ?? 0)),
      w > 0 ? h('div', { class: 'caption orange' }, `Entnahme ${Fmt.compact(w)}`) : c > 0 ? h('div', { class: 'caption green' }, `Sparen ${Fmt.compact(c)}`) : null),
    icon('back', 'icon chevron'));
}

const yearDetailPage = (table: YearTable, r: YearRow, fromFile: boolean): Page => ({
  id: 'year-' + r.year, title: String(r.year),
  render() {
    const list = h('div', { class: 'group-body' });
    const fill = (q: string) => list.replaceChildren(...table.headers.flatMap((hd, i) =>
      i < r.cells.length && hd && hd.toLowerCase() !== 'jahr' && (!q || hd.toLowerCase().includes(q.toLowerCase()))
        ? [traceRow(hd, r.year, r.cells[i].text || '–', r.cells[i].key, fromFile)] : []));
    fill('');
    return h('div', { class: 'page stack' },
      h('input', { type: 'search', class: 'search', placeholder: 'Spalte suchen', oninput: (e: Event) => fill((e.target as HTMLInputElement).value) }),
      h('section', { class: 'group' }, list),
      h('p', { class: 'caption pad' }, `Alle Spalten des Blatts „${table.sheetName}“ für dieses Jahr. Beträge wie in der Datei (in der Regel heutige €). Antippen zeigt, wie ein Wert entsteht.`));
  },
});

// ---------- Daten ----------

export const dataPage = (onImport: () => void, onDelete: () => void, securityInfo: () => HTMLElement): Page => ({
  id: 'data', title: 'Daten', large: true,
  render() {
    const info = store.info;
    const cons = store.consistency;
    return h('div', { class: 'page stack' },
      info ? section('Datei',
        row('Importiert am', store.importedAt ? Fmt.date(store.importedAt) : '–'),
        row('Tabellenblätter', String(info.sheetCount)),
        row('Eingaben', String(info.editableInputs)),
        cons ? h('button', { class: 'nav-row', onclick: () => navigate(consistencyPage()) },
          icon(cons.mismatchCount ? 'warn' : 'check', `icon ${cons.mismatchCount ? 'orange' : 'green'}`),
          h('div', { class: 'grow' }, h('div', { class: 'headline small' }, cons.mismatchCount ? 'Abweichungen zur Datei' : 'App rechnet genau wie die Datei'),
            h('div', { class: 'caption' }, cons.mismatchCount ? `${cons.mismatchCount} von ${Fmt.int(cons.checkedCells)} Formeln weichen ab.`
              : `Alle ${Fmt.int(cons.checkedCells)} Formeln nachgerechnet – identisch.`)), icon('back', 'icon chevron'))
          : spinner('Abgleich mit der Datei läuft …'),
        h('button', { class: 'row link', onclick: onImport }, icon('upload', 'icon accent'), ' Neue Version importieren'),
        store.isLoading ? spinner(store.progress || 'Datei wird gelesen …') : null,
        store.errorMessage ? h('div', { class: 'row red small' }, store.errorMessage) : null) : null,
      info ? backupSection() : null,
      info ? section(null,
        h('button', { class: 'nav-row', onclick: () => navigate(logPage()) }, h('span', { class: 'grow' }, `Updates-Log (${store.logEntries.length} Einträge)`), icon('back', 'icon chevron')),
        store.guide.length ? h('button', { class: 'nav-row', onclick: () => navigate(textPage('Anleitung', store.guide)) }, h('span', { class: 'grow' }, 'Anleitung'), icon('back', 'icon chevron')) : null,
        store.changeLog.length ? h('button', { class: 'nav-row', onclick: () => navigate(textPage('Change-Log', store.changeLog)) }, h('span', { class: 'grow' }, 'Change-Log'), icon('back', 'icon chevron')) : null) : null,
      info ? h('p', { class: 'caption pad' }, 'Die App rechnet mit den Formeln deiner Datei. Dauerhafte Änderungen bitte in Google Sheets bzw. Excel vornehmen und die Datei neu importieren – geänderte Eingaben in der App bleiben dabei erhalten.') : null,
      securityInfo(),
      section(null, h('button', { class: 'row link red', onclick: onDelete }, icon('trash', 'icon red'), ` Alle Daten von ${device.diesem} löschen`)));
  },
});

const consistencyPage = (): Page => ({
  id: 'consistency', title: 'Abgleich',
  render() {
    const c = store.consistency;
    if (!c) return h('div', { class: 'page' }, spinner());
    return h('div', { class: 'page stack' },
      section(null, h('div', { class: 'row' }, c.summary),
        h('div', { class: 'row caption' }, 'Die App liest alle Formeln aus der Datei und rechnet sie selbst nach. Hier wird jedes Ergebnis mit dem Wert verglichen, den Google Sheets bzw. Excel in der Datei gespeichert hat.')),
      c.mismatches.length ? section('Abweichungen', ...c.mismatches.map((m) => h('div', { class: 'row column' },
        h('strong', null, `${m.sheetName}!${m.address}`), h('div', { class: 'small' }, `App: ${m.appText} · Datei: ${m.fileText}`),
        h('code', { class: 'caption clamp' }, m.formula)))) : null,
      c.mismatches.length ? h('p', { class: 'caption pad' }, 'Meist hilft es, die Datei in Google Sheets bzw. Excel einmal neu berechnen zu lassen und erneut zu exportieren. Bleiben Abweichungen, nutzt die Datei vermutlich eine Funktion, die die App noch nicht kennt.') : null);
  },
});

let logOnlyActive = true;
const logPage = (): Page => ({
  id: 'log', title: 'Updates-Log',
  render() {
    return h('div', { class: 'page stack' },
      section(null, h('label', { class: 'row' }, h('span', { class: 'grow' }, 'Nur aktuell gültige Einträge'),
        h('input', { type: 'checkbox', class: 'toggle', checked: logOnlyActive, onchange: (e: Event) => { logOnlyActive = (e.target as HTMLInputElement).checked; rerender(); } })),
        ...store.logEntries.filter((e) => !logOnlyActive || e.isActive).map((e) => h('div', { class: 'row column' },
          h('div', { class: 'kv-line' }, h('strong', null, e.parameter), h('span', { class: 'num' }, e.value)),
          h('div', { class: `caption ${e.isActive ? 'green' : ''}` }, `${e.date}${e.isActive ? ' · aktiv' : ''}`),
          e.source ? h('div', { class: 'caption' }, e.source) : null,
          e.note ? h('div', { class: 'caption small' }, e.note) : null))));
  },
});

const textPage = (title: string, paras: { heading: string | null; body: string; isTitle: boolean }[]): Page => ({
  id: 'text-' + title, title,
  render() {
    return h('div', { class: 'page stack prose' }, ...paras.map((p) => p.isTitle ? h('h2', null, p.body)
      : p.heading ? h('div', null, h('h4', null, p.heading), h('p', null, p.body)) : h('p', null, p.body)));
  },
});

export type { Control };
