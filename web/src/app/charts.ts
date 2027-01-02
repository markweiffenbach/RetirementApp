// Diagramme (Chart.js, lokal eingebunden – keine externen Dateien).
import {
  BarController, BarElement, CategoryScale, Chart, ChartConfiguration, Filler, LineController, LineElement, LinearScale, Plugin,
  PointElement, Tooltip,
} from 'chart.js';
import type { ChartModel, ChartSeries, PlanChartData } from '../core/plan';
import type { HistoryBand } from '../core/analyses';
import { Fmt, h, icon, svg } from './dom';

Chart.register(BarController, BarElement, CategoryScale, LineController, LineElement, LinearScale, PointElement, Tooltip, Filler);

const dark = () => window.matchMedia('(prefers-color-scheme: dark)').matches;
const pick = (light: string, darkColor: string) => (dark() ? darkColor : light);

export const Viz = {
  series: () => [pick('#257DE0', '#338CED'), pick('#F47230', '#E76624'), pick('#00B894', '#00A888'), pick('#F2A600', '#D28E05'),
    pick('#EE7FAC', '#E24D8B'), pick('#008A17', '#0AAC23'), pick('#6A4CE2', '#9887EF')],
  bandOuter: () => pick('#CCE3FD', '#0E3D7E'),
  bandInner: () => pick('#9DC8F7', '#1757AC'),
  median: () => pick('#1757AC', '#9DC8F7'),
  critical: () => '#DC3C3D',
  warning: () => '#FBB315',
  positive: () => pick('#257DE0', '#338CED'),
  negative: () => pick('#EC4647', '#EB6263'),
  text: () => pick('#1c1c1e', '#f2f2f7'),
  secondaryText: () => pick('#6e6e73', '#a1a1a6'),
  grid: () => pick('rgba(60,60,67,0.12)', 'rgba(235,235,245,0.12)'),
  phase: () => pick('rgba(60,60,67,0.07)', 'rgba(235,235,245,0.08)'),
};

const charts = new Set<Chart>();
/** Alle Diagramme freigeben (vor dem Neuzeichnen einer Seite). */
export function destroyCharts(root?: Element) {
  for (const c of [...charts]) {
    if (!root || root.contains(c.canvas)) { c.destroy(); charts.delete(c); }
  }
}

function makeChart(canvas: HTMLCanvasElement, config: ChartConfiguration): Chart {
  Chart.defaults.font.family = '-apple-system, system-ui, sans-serif';
  Chart.defaults.font.size = 10;
  Chart.defaults.color = Viz.secondaryText();
  const chart = new Chart(canvas, config);
  charts.add(chart);
  return chart;
}

function dashPattern(dash: ChartSeries['dash'], w: number): number[] {
  switch (dash) {
    case 'dashed': return [4 * w + 2, 2 * w + 1];
    case 'dotted': return [w, 1.5 * w + 1];
    case 'dashDot': return [4 * w, 1.5 * w, w, 1.5 * w];
  }
  return [];
}

const tooltipBase = () => ({
  mode: 'index' as const,
  intersect: false,
  backgroundColor: pick('rgba(255,255,255,0.96)', 'rgba(44,44,46,0.96)'),
  titleColor: Viz.text(),
  bodyColor: Viz.text(),
  borderColor: Viz.grid(),
  borderWidth: 1,
  padding: 8,
  boxWidth: 8,
  boxHeight: 8,
  usePointStyle: true,
});

function yearAgeTicks(labels: string[], ages: Record<number, number[]>) {
  return function (this: any, value: number | string) {
    const label = labels[Number(value)] ?? String(value);
    const a = ages[Number(label)];
    return a && a.length ? [label, a.join('/')] : label;
  };
}

/** Senkrechte Markierungen (Arbeitsende, Rente, Ziel) und die grau hinterlegte „Brücke“. */
function milestonesPlugin(labels: string[], opts: { workStop?: number | null; pension?: number | null; target?: number | null; bridge?: boolean }): Plugin {
  return {
    id: 'milestones',
    beforeDatasetsDraw(chart) {
      const { ctx, chartArea, scales } = chart;
      const x = scales.x;
      const pos = (year: number | null | undefined) => {
        if (year == null) return null;
        const i = labels.indexOf(String(year));
        return i < 0 ? null : x.getPixelForValue(i);
      };
      ctx.save();
      const a = pos(opts.workStop), b = pos(opts.pension);
      if (opts.bridge && a !== null && b !== null && b > a) {
        ctx.fillStyle = Viz.phase();
        ctx.fillRect(a, chartArea.top, b - a, chartArea.bottom - chartArea.top);
        ctx.fillStyle = Viz.secondaryText();
        ctx.font = '8px -apple-system, system-ui';
        ctx.textAlign = 'center';
        ctx.fillText('Brücke', (a + b) / 2, chartArea.top + 9);
      }
      ctx.strokeStyle = Viz.secondaryText();
      ctx.setLineDash([2, 3]);
      ctx.lineWidth = 1;
      ctx.font = '600 9px -apple-system, system-ui';
      ctx.fillStyle = Viz.secondaryText();
      const placedLabels: number[] = [];
      for (const [year, text, align] of [[opts.workStop, 'Arbeitsende', 'left'], [opts.pension, 'Rente', 'left'], [opts.target, 'Ziel', 'right']] as const) {
        const p = pos(year as number | null | undefined);
        if (p === null) continue;
        const lift = placedLabels.some((q) => Math.abs(q - p) < 70) ? 11 : 0;
        placedLabels.push(p);
        ctx.beginPath();
        ctx.moveTo(p, chartArea.top);
        ctx.lineTo(p, chartArea.bottom);
        ctx.stroke();
        ctx.textAlign = align;
        ctx.fillText(text, align === 'left' ? p + 3 : p - 3, chartArea.top - 3 - lift);
      }
      ctx.restore();
    },
  };
}

function horizontalLine(value: number, color: string, label: string): Plugin {
  return {
    id: 'hline',
    afterDatasetsDraw(chart) {
      const { ctx, chartArea, scales } = chart;
      const y = scales.y.getPixelForValue(value);
      ctx.save();
      ctx.strokeStyle = color;
      ctx.setLineDash([5, 3]);
      ctx.lineWidth = 1.5;
      ctx.beginPath();
      ctx.moveTo(chartArea.left, y);
      ctx.lineTo(chartArea.right, y);
      ctx.stroke();
      if (label) {
        ctx.fillStyle = Viz.secondaryText();
        ctx.font = '600 9px -apple-system, system-ui';
        ctx.textAlign = 'right';
        ctx.fillText(label, chartArea.right - 2, y - 4);
      }
      ctx.restore();
    },
  };
}

function panel(title: string, subtitle: string | null, body: Node[], extra?: Node): HTMLElement {
  return h('div', { class: 'card chart-card' },
    h('div', { class: 'card-head' },
      h('div', null, h('div', { class: 'card-title' }, title), subtitle ? h('div', { class: 'caption' }, subtitle) : null),
      extra ?? null),
    ...body);
}

function canvasBox(height: number): [HTMLElement, HTMLCanvasElement] {
  const canvas = h('canvas') as HTMLCanvasElement;
  return [h('div', { class: 'chart-box', style: `height:${height}px` }, canvas), canvas];
}

type LegendItem = [string, string, 'fill' | 'line' | 'dashed'];
function legend(items: LegendItem[]): HTMLElement {
  return h('div', { class: 'legend' }, ...items.map(([label, color, kind]) =>
    h('span', { class: 'legend-item' },
      h('span', { class: `swatch ${kind}`, style: kind === 'fill' ? `background:${color}` : `border-color:${color}` }),
      label)));
}

/** Nach dem Einfügen ins DOM zeichnen (Chart.js braucht die Größe). */
function later(fn: () => void) { requestAnimationFrame(() => requestAnimationFrame(fn)); }

// ---------- Diagramm aus der Datei ----------

function seriesLegend(series: ChartSeries[]): HTMLElement {
  return legend(series.map((s) => [s.secondaryAxis ? `${s.name} (rechte Achse)` : s.name, '#' + s.colorHex,
    s.kind === 'bar' ? 'fill' : s.dash === 'solid' ? 'line' : 'dashed'] as LegendItem));
}

function excelChartConfig(model: ChartModel, expanded: boolean): ChartConfiguration {
  const hasSecondary = model.series.some((s) => s.secondaryAxis);
  const datasets = model.series.map((s) => {
    const color = '#' + s.colorHex;
    if (s.kind === 'bar') {
      return { type: 'bar' as const, label: s.name, data: s.values, backgroundColor: color, borderWidth: 0,
        stack: model.stackedBars ? 'stack' : s.id, yAxisID: s.secondaryAxis ? 'y2' : 'y', order: 2 };
    }
    return { type: 'line' as const, label: s.name, data: s.values, borderColor: color, backgroundColor: s.kind === 'area' ? color + '40' : color,
      borderWidth: s.lineWidth, borderDash: dashPattern(s.dash, s.lineWidth), pointRadius: 0, pointHitRadius: 8, fill: s.kind === 'area',
      spanGaps: false, yAxisID: s.secondaryAxis ? 'y2' : 'y', order: 1, tension: 0 };
  });
  return {
    type: 'bar',
    data: { labels: model.categories, datasets: datasets as any },
    options: {
      responsive: true, maintainAspectRatio: false, animation: false,
      interaction: { mode: 'index', intersect: false },
      plugins: {
        legend: { display: false },
        tooltip: { ...tooltipBase(), filter: (item: any) => item.raw !== null && !(item.dataset.type === 'bar' && item.raw === 0),
          callbacks: { label: (item: any) => ` ${item.dataset.label}: ${Fmt.euro(item.raw)}` } },
      },
      scales: {
        x: { stacked: model.stackedBars, grid: { display: false }, ticks: { maxRotation: 0, autoSkip: true, maxTicksLimit: expanded ? 12 : 6 },
          title: { display: !!model.xAxisTitle, text: model.xAxisTitle } },
        y: { stacked: model.stackedBars, grid: { color: Viz.grid() }, ticks: { callback: (v: any) => Fmt.axis(Number(v)) },
          title: { display: !!model.yAxisTitle, text: model.yAxisTitle } },
        ...(hasSecondary ? { y2: { position: 'right' as const, grid: { display: false }, ticks: { color: '#7C44AA', callback: (v: any) => Fmt.axis(Number(v)) },
          title: { display: !!model.secondaryAxisTitle, text: model.secondaryAxisTitle } } } : {}),
      },
    },
  };
}

export function chartCard(model: ChartModel, subtitle: string | null, height = 260): HTMLElement {
  const [box, canvas] = canvasBox(height);
  const expand = h('button', { class: 'icon-button', 'aria-label': 'Vollbild', onclick: () => openFullScreen(model, subtitle) }, icon('expand'));
  later(() => { if (canvas.isConnected) makeChart(canvas, excelChartConfig(model, false)); });
  return panel(model.title, subtitle, [box, seriesLegend(model.series)], expand);
}

function openFullScreen(model: ChartModel, subtitle: string | null) {
  const [box, canvas] = canvasBox(0);
  box.classList.add('fill');
  const overlay = h('div', { class: 'fullscreen' },
    h('div', { class: 'fullscreen-head' },
      h('div', { class: 'card-title' }, model.title),
      h('button', { class: 'text-button', onclick: () => { destroyCharts(overlay); overlay.remove(); } }, 'Fertig')),
    subtitle ? h('div', { class: 'caption' }, subtitle) : null,
    box, seriesLegend(model.series),
    h('div', { class: 'caption' }, 'Tipp: iPhone quer halten für mehr Platz. Antippen und ziehen zeigt die Werte.'));
  document.body.appendChild(overlay);
  later(() => makeChart(canvas, excelChartConfig(model, true)));
}

// ---------- Übersichts-Grafiken ----------

export function fanChartCard(data: PlanChartData): HTMLElement {
  const labels = data.fan.map((p) => String(p.year));
  const peak = Math.max(1, ...data.fan.map((p) => Math.max(p.p75, p.median, p.fixed ?? 0)));
  const top = Math.max(1, peak * 1.25);
  const clipped = Math.max(0, ...data.fan.map((p) => p.p90)) > top;
  const [box, canvas] = canvasBox(280);
  later(() => {
    if (!canvas.isConnected) return;
    makeChart(canvas, {
      type: 'line',
      data: {
        labels,
        datasets: [
          { label: 'Beste 10 %', data: data.fan.map((p) => p.p90), borderWidth: 0, pointRadius: 0, backgroundColor: Viz.bandOuter(), fill: '+1', tension: 0.3, order: 5 },
          { label: 'Schlechteste 10 %', data: data.fan.map((p) => Math.max(0, p.p10)), borderWidth: 0, pointRadius: 0, fill: false, tension: 0.3, order: 5 },
          { label: '75 %', data: data.fan.map((p) => p.p75), borderWidth: 0, pointRadius: 0, backgroundColor: Viz.bandInner(), fill: '+1', tension: 0.3, order: 4 },
          { label: '25 %', data: data.fan.map((p) => Math.max(0, p.p25)), borderWidth: 0, pointRadius: 0, fill: false, tension: 0.3, order: 4 },
          { label: 'Median', data: data.fan.map((p) => p.median), borderColor: Viz.median(), borderWidth: 2.5, pointRadius: 0, tension: 0.3, order: 1 },
          { label: 'Feste Rendite', data: data.fan.map((p) => p.fixed), borderColor: Viz.series()[1], borderWidth: 2, borderDash: [5, 3], pointRadius: 0, order: 0 },
        ],
      },
      options: {
        responsive: true, maintainAspectRatio: false, animation: false, layout: { padding: { top: 24 } },
        interaction: { mode: 'index', intersect: false },
        plugins: {
          legend: { display: false },
          tooltip: { ...tooltipBase(), filter: (i: any) => i.dataset.label !== '75 %' && i.dataset.label !== '25 %',
            callbacks: { title: (items: any[]) => ageTitle(items[0]?.label, data.ages), label: (i: any) => ` ${i.dataset.label}: ${i.raw == null ? '–' : Fmt.compact(i.raw)}` } },
        },
        scales: {
          x: { grid: { color: Viz.grid() }, ticks: { maxRotation: 0, autoSkip: true, maxTicksLimit: 6, callback: yearAgeTicks(labels, data.ages) } },
          y: { min: 0, max: top, grid: { color: Viz.grid() }, ticks: { callback: (v: any) => Fmt.axis(Number(v)) } },
        },
      },
      plugins: [milestonesPlugin(labels, { workStop: data.workStopYear, pension: data.pensionStartYear, target: data.targetYear, bridge: true })],
    });
  });
  return panel('Wie sicher reicht das Depot?',
    '1.000 Renditepfade, heutige €. Dunkles Band: mittlere 50 %, helles Band: 80 % der Pfade. Grau hinterlegt: Brücke zwischen Arbeitsende und Rente.',
    [box,
      clipped ? h('div', { class: 'caption' }, 'Das helle Band ist oben abgeschnitten: In den besten Pfaden wächst das Depot weit darüber hinaus. Antippen zeigt die Werte.') : null,
      legend([['80 % der Pfade', Viz.bandOuter(), 'fill'], ['50 % der Pfade', Viz.bandInner(), 'fill'], ['Median', Viz.median(), 'line'], ['Feste Rendite', Viz.series()[1], 'dashed']]),
    ].filter(Boolean) as Node[]);
}

function ageTitle(label: string | undefined, ages: Record<number, number[]>): string {
  if (!label) return '';
  const a = ages[Number(label)];
  return a && a.length ? `${label} · Alter ${a.join(' / ')}` : label;
}

export function incomeGapChartCard(data: PlanChartData): HTMLElement {
  const labels = data.income.map((p) => String(p.year));
  const names = [...data.incomeSources, 'Einmalzahlungen', 'aus dem Depot', 'nicht gedeckt'];
  const s = Viz.series();
  const colors: Record<string, string> = {};
  data.incomeSources.forEach((n, i) => { colors[n] = s[i % 5]; });
  colors['Einmalzahlungen'] = s[4];
  colors['aus dem Depot'] = s[6];
  colors['nicht gedeckt'] = Viz.critical();
  const values = (p: (typeof data.income)[number]) => [...p.incomes, p.fromLumpSums, p.fromDepot, p.uncovered];
  const used = names.filter((_, i) => data.income.some((p) => values(p)[i] > 0.5));
  const top = Math.max(1, Math.max(1, ...data.income.map((p) => p.need)) * 1.6);
  const clipped = data.income.some((p) => values(p).reduce((a, b) => a + b, 0) > top);
  const [box, canvas] = canvasBox(280);
  later(() => {
    if (!canvas.isConnected) return;
    makeChart(canvas, {
      type: 'bar',
      data: {
        labels,
        datasets: [
          { type: 'line', label: 'Bedarf', data: data.income.map((p) => p.need), borderColor: Viz.text(), borderWidth: 2, pointRadius: 0, stepped: 'middle', order: 0 } as any,
          ...names.map((name, i) => ({ type: 'bar' as const, label: name, data: data.income.map((p) => { const v = values(p)[i]; return v > 0.5 ? v : null; }),
            backgroundColor: colors[name], stack: 's', order: 1, barPercentage: 0.8, categoryPercentage: 0.9 }))
            .filter((d) => used.includes(d.label)),
        ],
      },
      options: {
        responsive: true, maintainAspectRatio: false, animation: false, layout: { padding: { top: 24 } },
        interaction: { mode: 'index', intersect: false },
        plugins: {
          legend: { display: false },
          tooltip: { ...tooltipBase(), filter: (i: any) => i.raw != null,
            callbacks: { title: (items: any[]) => ageTitle(items[0]?.label, data.ages), label: (i: any) => ` ${i.dataset.label}: ${Fmt.euro(i.raw)}` } },
        },
        scales: {
          x: { stacked: true, grid: { display: false }, ticks: { maxRotation: 0, autoSkip: true, maxTicksLimit: 6, callback: yearAgeTicks(labels, data.ages) } },
          y: { stacked: true, min: 0, max: top, grid: { color: Viz.grid() }, ticks: { callback: (v: any) => Fmt.axis(Number(v)) } },
        },
      },
      plugins: [milestonesPlugin(labels, { workStop: data.workStopYear, pension: data.pensionStartYear, bridge: true })],
    });
  });
  return panel('Woher kommt das Geld im Monat?',
    'Bedarf inkl. Krankenversicherung je Monat (Linie) und womit er bezahlt wird, heutige €. Einnahmen über dem Bedarf fließen ins Depot.',
    [box,
      clipped ? h('div', { class: 'caption' }, 'Einzelne Jahre mit hohen Auszahlungen sind oben abgeschnitten. Antippen zeigt die Werte.') : null,
      legend([['Bedarf', Viz.text(), 'line'], ...used.map((n) => [n, colors[n], 'fill'] as LegendItem)]),
    ].filter(Boolean) as Node[]);
}

export function withdrawalRateChartCard(data: PlanChartData): HTMLElement {
  const labels = data.withdrawalRate.map((p) => String(p.year));
  const maximum = Math.max(0, ...data.withdrawalRate.map((p) => p.rate));
  const depot = new Map(data.depotByYear);
  const [box, canvas] = canvasBox(200);
  later(() => {
    if (!canvas.isConnected) return;
    makeChart(canvas, {
      type: 'line',
      data: {
        labels,
        datasets: [{ label: 'Entnahmequote', data: data.withdrawalRate.map((p) => Math.min(p.rate, 0.5) * 100), borderColor: Viz.series()[0], borderWidth: 2,
          pointRadius: data.withdrawalRate.map((p) => (p.rate > 0.04 ? 3.5 : 2)),
          pointBackgroundColor: data.withdrawalRate.map((p) => (p.rate > 0.04 ? Viz.negative() : Viz.series()[0])),
          pointBorderWidth: 0 }],
      },
      options: {
        responsive: true, maintainAspectRatio: false, animation: false,
        interaction: { mode: 'index', intersect: false },
        plugins: {
          legend: { display: false },
          tooltip: { ...tooltipBase(), callbacks: {
            title: (items: any[]) => ageTitle(items[0]?.label, data.ages),
            label: (i: any) => {
              const p = data.withdrawalRate[i.dataIndex];
              return [` Entnahmequote: ${Fmt.percent(p.rate, 1)}`, ` Depot Jahresende: ${Fmt.compact(depot.get(p.year) ?? 0)}`];
            } } },
        },
        scales: {
          x: { grid: { color: Viz.grid() }, ticks: { maxRotation: 0, autoSkip: true, maxTicksLimit: 6, callback: yearAgeTicks(labels, data.ages) } },
          y: { min: 0, max: Math.max(6, Math.min(50, maximum * 110)), grid: { color: Viz.grid() }, ticks: { callback: (v: any) => `${Math.round(Number(v))} %` } },
        },
      },
      plugins: [horizontalLine(4, Viz.warning(), '⚠ 4 %')],
    });
  });
  return panel('Entnahmequote: Wie stark wird das Depot beansprucht?',
    'Entnahme eines Jahres in Prozent des Depots zu Jahresbeginn. Dauerhaft über etwa 4 % wird es eng.',
    [box, maximum > 0.5 ? h('div', { class: 'caption' }, 'Werte über 50 % (kurz bevor das Depot leer ist) sind bei 50 % abgeschnitten.') : null].filter(Boolean) as Node[]);
}

export function depotDeltaChartCard(current: [number, number][], file: [number, number][], ages: Record<number, number[]>): HTMLElement {
  const before = new Map(file);
  const deltas = current.filter(([y]) => before.has(y)).map(([y, v]) => ({ year: y, value: v - before.get(y)!, now: v, before: before.get(y)! }));
  const labels = deltas.map((d) => String(d.year));
  const [box, canvas] = canvasBox(180);
  later(() => {
    if (!canvas.isConnected) return;
    makeChart(canvas, {
      type: 'bar',
      data: { labels, datasets: [{ label: 'Unterschied', data: deltas.map((d) => d.value),
        backgroundColor: deltas.map((d) => (d.value >= 0 ? Viz.positive() : Viz.negative())), barPercentage: 0.8, categoryPercentage: 0.9 }] },
      options: {
        responsive: true, maintainAspectRatio: false, animation: false,
        interaction: { mode: 'index', intersect: false },
        plugins: {
          legend: { display: false },
          tooltip: { ...tooltipBase(), callbacks: {
            title: (items: any[]) => ageTitle(items[0]?.label, ages),
            label: (i: any) => { const d = deltas[i.dataIndex]; return [` Unterschied: ${d.value >= 0 ? '+' : ''}${Fmt.compact(d.value)}`, ` Mit Eingaben: ${Fmt.compact(d.now)}`, ` Laut Datei: ${Fmt.compact(d.before)}`]; },
          } },
        },
        scales: {
          x: { grid: { display: false }, ticks: { maxRotation: 0, autoSkip: true, maxTicksLimit: 6, callback: yearAgeTicks(labels, ages) } },
          y: { grid: { color: Viz.grid() }, ticks: { callback: (v: any) => Fmt.axis(Number(v)) } },
        },
      },
    });
  });
  return panel('Depot: mit deinen Eingaben gegenüber der Datei', 'Unterschied je Jahr in heutigen €. Blau = mehr, rot = weniger als laut Datei.', [box]);
}

/** Historische Verläufe: Band der mittleren 80 %, Median, feste Rendite und ein hervorgehobener Verlauf. */
export function historyChartCard(bands: HistoryBand[], fixed: [number, number][], run: [number, number][], runName: string, marks: { workStop: number | null; target: number | null }): HTMLElement {
  const labels = bands.map((b) => String(b.year));
  const series = (list: [number, number][]) => { const m = new Map(list); return bands.map((b) => m.get(b.year) ?? null); };
  const base = series(fixed), chosen = series(run);
  // Die besten Verläufe würden alles andere klein drücken
  const peak = Math.max(1, ...bands.map((b) => b.median), ...base.map((v) => v ?? 0), ...chosen.map((v) => v ?? 0)) * 1.2;
  const grid = 10 ** Math.floor(Math.log10(peak)) / 2;
  const top = Math.ceil(peak / grid) * grid;
  const clipped = bands.some((b) => b.high > top);
  const [box, canvas] = canvasBox(280);
  later(() => {
    if (!canvas.isConnected) return;
    makeChart(canvas, {
      type: 'line',
      data: { labels, datasets: [
        { label: 'Beste 10 %', data: bands.map((b) => b.high), borderWidth: 0, pointRadius: 0, backgroundColor: Viz.bandOuter(), fill: '+1', order: 5 },
        { label: 'Schlechteste 10 %', data: bands.map((b) => b.low), borderWidth: 0, pointRadius: 0, fill: false, order: 5 },
        { label: 'Median', data: bands.map((b) => b.median), borderColor: Viz.median(), borderWidth: 2, pointRadius: 0, order: 2 },
        { label: 'Feste Rendite', data: base, borderColor: Viz.series()[1], borderWidth: 2, borderDash: [5, 3], pointRadius: 0, order: 1 },
        { label: `Verlauf ${runName}`, data: chosen, borderColor: Viz.critical(), borderWidth: 2.5, pointRadius: 0, order: 0 },
      ] },
      options: {
        responsive: true, maintainAspectRatio: false, animation: false, layout: { padding: { top: 24 } },
        interaction: { mode: 'index', intersect: false },
        plugins: { legend: { display: false }, tooltip: { ...tooltipBase(), callbacks: { label: (i: any) => ` ${i.dataset.label}: ${i.raw == null ? '–' : Fmt.compact(i.raw)}` } } },
        scales: {
          x: { grid: { color: Viz.grid() }, ticks: { maxRotation: 0, autoSkip: true, maxTicksLimit: 6 } },
          y: { min: 0, max: top, grid: { color: Viz.grid() }, ticks: { callback: (v: any) => Fmt.axis(Number(v)) } },
        },
      },
      plugins: [milestonesPlugin(labels, marks)],
    });
  });
  return panel('Depot im Verlauf (heutige €)', 'Blaues Band: mittlere 80 % der historischen Verläufe. Eine Zeile unten antippen, um ihren Verlauf rot zu zeigen.', [box,
    ...(clipped ? [h('div', { class: 'caption' }, 'Das Band ist oben abgeschnitten: Die besten Verläufe wachsen weit darüber hinaus.')] : []),
    legend([['80 % der Verläufe', Viz.bandOuter(), 'fill'], ['Median', Viz.median(), 'line'], ['Feste Rendite', Viz.series()[1], 'dashed'], [`Verlauf ${runName}`, Viz.critical(), 'line']])]);
}

/** Einfaches Säulen-/Liniendiagramm für Analysen. */
export function simpleBarChart(labels: string[], values: number[], colors: string[], format: (v: number) => string, height = 220, threshold?: number, autoSkip = true): HTMLElement {
  const [box, canvas] = canvasBox(height);
  later(() => {
    if (!canvas.isConnected) return;
    makeChart(canvas, {
      type: 'bar',
      data: { labels, datasets: [{ data: values, backgroundColor: colors, barPercentage: 0.8 }] },
      options: {
        responsive: true, maintainAspectRatio: false, animation: false,
        plugins: { legend: { display: false }, tooltip: { ...tooltipBase(), callbacks: { label: (i: any) => ` ${format(i.raw)}` } } },
        scales: {
          x: { grid: { display: false }, ticks: autoSkip ? { maxRotation: 0, autoSkip: true } : { autoSkip: false, maxRotation: 60, minRotation: 0, font: { size: 9 } } },
          y: { beginAtZero: true, grid: { color: Viz.grid() }, ticks: { callback: (v: any) => format(Number(v)) } },
        },
      },
      plugins: threshold !== undefined ? [horizontalLine(threshold, Viz.secondaryText(), '')] : [],
    });
  });
  return box;
}

/** Kleiner Depotverlauf ohne Achsen (für die Ampel). */
export function sparkline(depot: [number, number][], targetYear: number | null): SVGElement {
  const w = 90, hgt = 44;
  const years = depot.map((d) => d[0]);
  const vals = depot.map((d) => Math.max(0, d[1]));
  const minY = Math.min(...years), maxY = Math.max(...years);
  const maxV = Math.max(1, ...vals);
  const x = (y: number) => ((y - minY) / Math.max(1, maxY - minY)) * w;
  const y = (v: number) => hgt - 2 - (v / maxV) * (hgt - 4);
  const pts = depot.map(([yr], i) => `${x(yr).toFixed(1)},${y(vals[i]).toFixed(1)}`);
  const color = Viz.series()[0];
  const el = svg('svg', { viewBox: `0 0 ${w} ${hgt}`, width: w, height: hgt, class: 'sparkline', 'aria-label': 'Depotverlauf' },
    svg('polygon', { points: `0,${hgt} ${pts.join(' ')} ${w},${hgt}`, fill: color, 'fill-opacity': 0.15 }),
    svg('polyline', { points: pts.join(' '), fill: 'none', stroke: color, 'stroke-width': 1.5 }));
  if (targetYear !== null && targetYear >= minY && targetYear <= maxY) {
    el.appendChild(svg('line', { x1: x(targetYear), x2: x(targetYear), y1: 0, y2: hgt, stroke: Viz.secondaryText(), 'stroke-dasharray': '2 2', 'stroke-width': 1 }));
  }
  return el;
}
