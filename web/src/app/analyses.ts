// Seiten der Analysen: Szenarien vergleichen, Was wirkt am stärksten?, Zielwertsuche, Historische Verläufe, Wie entsteht der Wert?
import { Goal, GoalOutcome, GoalRange, HISTORY_YEARS, HistoryRun, HistorySetup, VariationResult, VariationSet, historyBands, solveGoal } from '../core/analyses';
import { HISTORY_SOURCE } from '../core/history';
import type { ChartModel, InputItem, PlanMetrics, PlanSnapshot } from '../core/plan';
import type { Trace, TraceReference } from '../core/trace';
import { loadValue, numberOf } from '../core/values';
import { chartCard, historyChartCard } from './charts';
import { Fmt, h, icon, parseGerman } from './dom';
import { ScenarioChange, message, store } from './store';
import { Page, card, inputText, isEditable, navigate, reachesTarget, rerender, row, section, spinner, successProbabilityCellOf } from './views';

const signedEuro = (v: number) => (Math.abs(v) < 0.5 ? '±0 €' : `${v > 0 ? '+' : '−'}${Fmt.compact(Math.abs(v))}`);
const changedNote = () => (store.hasChanges ? h('div', { class: 'caption orange pad' }, 'Mit deinen geänderten Eingaben') : null);

function segmented<T>(options: [T, string][], value: T, set: (v: T) => void): HTMLElement {
  return h('div', { class: 'segmented' }, ...options.map(([v, label]) =>
    h('button', { class: v === value ? 'active' : '', 'aria-pressed': String(v === value), onclick: () => { set(v); rerender(); } }, label)));
}

// ---------- Szenarien vergleichen ----------

interface Stand { id: string; name: string; changes: ScenarioChange[] }
interface Column { name: string; changes: ScenarioChange[]; snapshot: PlanSnapshot }

const COLORS = ['0062CC', 'E8590C', '0C9F7A'];
const compareState = { selection: null as string[] | null, key: '', columns: null as Column[] | null, error: null as string | null };

const signature = (changes: ScenarioChange[]) => JSON.stringify(changes.map((c) => [c.sheet, c.address, c.value]).sort());

function stands(): Stand[] {
  // Sind die aktuellen Eingaben schon als Szenario gespeichert, reicht das Szenario
  const now = store.hasChanges ? signature(store.changes()) : null;
  const unsaved = now !== null && !store.savedScenarios.some((s) => signature(s.changes) === now);
  return [
    { id: 'datei', name: 'Datei', changes: [] },
    ...(unsaved ? [{ id: 'aktuell', name: 'Aktuelle Eingaben', changes: store.changes() }] : []),
    ...store.savedScenarios.map((s) => ({ id: s.id, name: s.name, changes: s.changes })),
  ];
}
/** Lohnt sich der Vergleich? (mindestens ein Stand neben der Datei) */
export const canCompare = () => stands().length > 1;

export const comparePage = (): Page => ({
  id: 'compare', title: 'Szenarien vergleichen',
  render() {
    const s = compareState, all = stands();
    const chosen = (s.selection ?? all.slice(0, 3).map((x) => x.id)).filter((id) => all.some((x) => x.id === id));
    const list = chosen.map((id) => all.find((x) => x.id === id)!);
    const key = JSON.stringify([store.importedAt, list.map((x) => [x.id, x.name, x.changes])]);
    if (s.key !== key) {
      s.key = key; s.columns = null; s.error = null;
      if (list.length > 1) {
        Promise.all(list.map((x) => store.snapshotFor(x.changes))).then((snaps) => {
          if (s.key !== key) return;
          s.columns = snaps.map((snapshot, i) => ({ name: list[i].name, changes: list[i].changes, snapshot }));
          rerender();
        }).catch((e) => { if (s.key === key) { s.error = message(e); rerender(); } });
      }
    }
    const toggle = (id: string) => {
      s.selection = chosen.includes(id) ? chosen.filter((x) => x !== id) : [...chosen, id];
      rerender();
    };
    const missing = list.flatMap((x) => x.changes.filter((c) => !store.itemFor(c)).map((c) => c.label));
    return h('div', { class: 'page stack' },
      section('Bis zu drei Stände', ...all.map((x) => {
        const i = chosen.indexOf(x.id);
        return h('button', { class: 'nav-row', 'aria-pressed': String(i >= 0), disabled: i < 0 && chosen.length >= 3, onclick: () => toggle(x.id) },
          h('span', { class: `pick ${i >= 0 ? 'on' : ''}`, style: i >= 0 ? `background:#${COLORS[i]}` : '' }, i >= 0 ? icon('check', 'icon tiny') : null),
          h('div', { class: 'grow' }, h('div', { class: 'headline small' }, x.name),
            h('div', { class: 'caption' }, !x.changes.length ? 'Werte aus der Datei' : x.changes.length === 1 ? '1 Eingabe geändert' : `${x.changes.length} Eingaben geändert`)));
      })),
      all.length < 2 ? h('p', { class: 'caption pad' }, 'Zum Vergleichen im Reiter „Eingaben“ etwas ändern und oben rechts speichern.')
        : list.length < 2 ? h('p', { class: 'caption pad' }, 'Bitte mindestens zwei Stände auswählen.') : null,
      missing.length ? h('p', { class: 'caption pad orange' }, `In dieser Datei nicht gefunden und daher nicht berücksichtigt: ${[...new Set(missing)].join(', ')}.`) : null,
      s.error ? h('p', { class: 'error pad' }, s.error) : null,
      list.length > 1 && !s.columns && !s.error ? spinner('Rechnet …') : null,
      ...(s.columns ? compareResult(s.columns) : []));
  },
});

function compareResult(columns: Column[]): (HTMLElement | null)[] {
  const line = (label: string, texts: string[], best = -1) => h('div', { class: 'row column' },
    h('div', { class: 'caption' }, label),
    h('div', { class: 'cmp', style: `grid-template-columns:repeat(${columns.length}, minmax(0, 1fr))` }, ...texts.map((t, i) =>
      h('div', { class: `cmp-cell ${i === best ? 'strong' : ''}` }, h('span', { class: 'dot', style: `background:#${COLORS[i]}`, title: columns[i].name }), h('span', { class: 'num' }, t)))));
  const metric = (label: string, get: (m: PlanMetrics) => number | null) => {
    const values = columns.map((c) => get(c.snapshot.metrics));
    const known = values.filter((v): v is number => v !== null);
    const max = Math.max(...known);
    const differs = known.some((v) => Math.abs(v - max) > 0.5);
    return line(label, values.map((v) => (v === null ? '–' : Fmt.compact(v))), differs ? values.indexOf(max) : -1);
  };
  const plain = (label: string, get: (m: PlanMetrics) => string) => line(label, columns.map((c) => get(c.snapshot.metrics)));

  // Kacheln und Eingaben nur zeigen, wo sich die Stände unterscheiden
  const tiles = new Map<string, { label: string; texts: string[] }>();
  columns.forEach((c, i) => c.snapshot.dashboard.forEach((b) => b.type === 'tiles' && b.tiles.forEach((t) => {
    if (!tiles.has(t.id)) tiles.set(t.id, { label: t.label, texts: columns.map(() => '–') });
    tiles.get(t.id)!.texts[i] = t.value.text;
  })));
  const differing = [...tiles.values()].filter((t) => new Set(t.texts).size > 1);
  const inputs = store.inputs.flatMap((item) => {
    const texts = columns.map((c) => {
      const change = c.changes.find((x) => store.itemFor(x) === item);
      return inputText(change ? loadValue(change.value) : item.original, item);
    });
    return new Set(texts).size > 1 ? [line(item.label, texts)] : [];
  });
  const years = [...new Set(columns.flatMap((c) => c.snapshot.metrics.depotByYear.map((d) => d[0])))].sort((a, b) => a - b);
  const chart: ChartModel = {
    id: 'compare', title: 'Depot am Jahresende (heutige €)', xAxisTitle: '', yAxisTitle: '', secondaryAxisTitle: '', stackedBars: false, categories: years.map(String),
    series: columns.map((c, i) => {
      const depot = new Map(c.snapshot.metrics.depotByYear);
      return { id: String(i), name: c.name, kind: 'line' as const, colorHex: COLORS[i], lineWidth: 2.5, dash: i === 0 ? 'solid' as const : i === 1 ? 'dashed' as const : 'dotted' as const,
        secondaryAxis: false, values: years.map((y) => depot.get(y) ?? null) };
    }),
  };
  return [
    years.length ? chartCard(chart, 'feste Rendite') : null,
    section('Kennzahlen',
      line('Stand', columns.map((c) => c.name)),
      plain('Reicht bis zum Zieljahr', (m) => `${reachesTarget(m) ? 'Ja' : 'Nein'}${m.targetYear !== null ? ` (${m.targetYear})` : ''}`),
      metric('Depot im Zieljahr', (m) => m.depotAtTarget),
      metric('Niedrigster Stand ab Arbeitsende', (m) => m.minimumAfterWorkStop),
      plain('Depot leer ab', (m) => (m.depletionYear !== null ? String(m.depletionYear) : 'nie')),
      plain('Arbeitsende', (m) => (m.workStopYear !== null ? String(m.workStopYear) : '–'))),
    differing.length ? section('Kacheln der Übersicht', ...differing.map((t) => line(t.label, t.texts))) : null,
    inputs.length ? section('Unterschiedliche Eingaben', ...inputs) : h('p', { class: 'caption pad' }, 'Die gewählten Stände haben dieselben Eingaben.'),
  ];
}

// ---------- Was wirkt am stärksten? ----------

interface Effect { set: VariationSet; results: VariationResult[] }
const effectState = { key: -1, run: 0, total: 0, effects: [] as Effect[], finished: false, showAll: false, error: null as string | null };

async function runEffects() {
  const s = effectState, run = ++s.run;
  Object.assign(s, { total: 0, effects: [], finished: false, error: null });
  try {
    const sets = await store.variationSets();
    if (run !== s.run) return;
    s.total = sets.length;
    for (const set of sets) {
      const results = await store.runVariations(set);
      if (run !== s.run) return;
      s.effects.push({ set, results });
      if (s.effects.length % 10 === 0) rerender();
    }
  } catch (e) { if (run === s.run) s.error = message(e); }
  if (run === s.run) { s.finished = true; rerender(); }
}

export const effectsPage = (): Page => ({
  id: 'effects', title: 'Was wirkt am stärksten?',
  render() {
    const s = effectState, m = store.current?.metrics;
    if (!m || m.depotAtTarget === null) return h('div', { class: 'page' }, h('p', { class: 'note' }, 'In der Datei wurde kein Depot im Zieljahr gefunden.'));
    // Erst rechnen, wenn die Übersicht zu den geänderten Eingaben fertig ist – beide Zahlen müssen zusammenpassen
    if (store.isCalculating) return h('div', { class: 'page' }, spinner('Rechnet …'));
    if (s.key !== store.revision) { s.key = store.revision; void runEffects(); }
    if (!s.finished) return h('div', { class: 'page' }, spinner(s.total ? `Rechnet ${s.effects.length} von ${s.total} Eingaben …` : 'Rechnet …'));
    const base = m.depotAtTarget, ok = reachesTarget(m);
    const delta = (r: VariationResult) => (r.depotAtTarget ?? 0) - base;
    const swing = (e: Effect) => Math.max(...e.results.map((r) => Math.abs(delta(r))));
    const sorted = [...s.effects].sort((a, b) => swing(b) - swing(a));
    const strong = sorted.filter((e) => swing(e) >= 1), idle = sorted.filter((e) => swing(e) < 1);
    const shown = s.showAll ? strong : strong.slice(0, 10);
    const top = Math.max(1, ...strong.map(swing));
    return h('div', { class: 'page stack' },
      changedNote(),
      card(h('div', { class: 'caption' }, `Depot im Zieljahr ${m.targetYear ?? ''} (heutige €)`), h('div', { class: 'big-number' }, Fmt.compact(base)),
        h('p', { class: 'caption' }, 'Jede Eingabe wird einzeln verändert, alle anderen bleiben gleich: Prozentwerte um 1 Prozentpunkt, Jahre um 1 Jahr, Beträge um 10 %, Auswahlfelder auf die anderen Möglichkeiten. Gerechnet mit fester Rendite.'),
        ok ? null : h('p', { class: 'caption orange' }, 'Das Depot ist vor dem Zieljahr leer. Verschlechterungen sind deshalb hier nicht zu sehen – weniger als 0 € geht nicht.')),
      s.error ? h('p', { class: 'error pad' }, s.error) : null,
      strong.length ? section('Veränderung des Depots im Zieljahr', ...shown.map((e) => h('div', { class: 'row column' },
        h('div', { class: 'headline small' }, e.set.label),
        ...e.results.map((r) => {
          const d = delta(r), share = Math.abs(d) / top * 50;
          return h('div', { class: 'effect' },
            h('span', { class: 'effect-text' }, r.text),
            h('span', { class: 'effect-track', 'aria-hidden': 'true' }, h('span', { class: `effect-bar ${d >= 0 ? 'up' : 'down'}`, style: `width:${share.toFixed(1)}%;${d >= 0 ? 'left:50%' : 'right:50%'}` })),
            h('span', { class: 'effect-value num' }, signedEuro(d)),
            r.reaches !== ok ? h('span', { class: `effect-note ${r.reaches ? 'green' : 'red'}` }, r.reaches ? 'Damit reicht das Depot bis zum Zieljahr' : `Damit ist das Depot ab ${r.depletionYear ?? '?'} leer`) : null);
        }))),
        strong.length > 10 ? h('button', { class: 'row link', onclick: () => { s.showAll = !s.showAll; rerender(); } }, s.showAll ? 'Nur die zehn stärksten zeigen' : `Alle ${strong.length} Eingaben zeigen`) : null) : null,
      idle.length ? h('p', { class: 'caption pad' }, `Ohne Wirkung auf das Depot im Zieljahr: ${idle.map((e) => e.set.label).join(', ')}.`) : null);
  },
});

// ---------- Zielwertsuche ----------

const goalState = {
  id: null as string | null, type: 'reaches' as Goal['type'], depot: 100_000, probability: 0.8,
  key: '', run: 0, searching: false, evaluations: 0, range: null as GoalRange | null, outcome: null as GoalOutcome | null, error: null as string | null, applied: null as string | null,
};
const isNumeric = (i: InputItem) => isEditable(i) && ['percent', 'year', 'amount', 'number'].includes(i.control.type);

/** Gehört das Ergebnis noch zu den Einstellungen? */
const goalKey = (item: InputItem, type: Goal['type']) => JSON.stringify([store.revision, item.id, type, goalState.depot, goalState.probability]);

async function runGoal(item: InputItem, type: Goal['type'], cell: string | null) {
  const s = goalState, run = ++s.run;
  const goal: Goal = type === 'depot' ? { type, minimum: s.depot } : type === 'probability' ? { type, minimum: s.probability, cell: cell! } : { type };
  s.key = goalKey(item, type);
  Object.assign(s, { searching: true, evaluations: 0, outcome: null, error: null, applied: null });
  rerender();
  try {
    const current = numberOf(store.valueOf(item)), range = await store.goalRange(item);
    if (run !== s.run) return;
    if (current === null || !range) throw new Error('Für diese Eingabe ist keine Suche möglich.');
    s.range = range;
    const outcome = await solveGoal(current, range, async (v) => {
      const met = await store.meetsGoal(item, v, goal);
      if (run !== s.run) throw new Error('abgebrochen');
      s.evaluations++;
      if (goal.type === 'probability') rerender();
      return met;
    });
    s.outcome = outcome;
  } catch (e) { if (run === s.run) s.error = message(e); }
  if (run === s.run) { s.searching = false; rerender(); }
}

export const goalPage = (): Page => ({
  id: 'goal', title: 'Zielwertsuche',
  render() {
    const s = goalState, items = store.inputs.filter(isNumeric);
    if (!items.length) return h('div', { class: 'page' }, h('p', { class: 'note' }, 'In der Datei gibt es keine Zahlen zum Verändern.'));
    if (!store.current?.metrics.depotByYear.length) return h('div', { class: 'page' }, h('p', { class: 'note' }, 'Im Blatt „Simulation“ wurde kein Depot am Jahresende gefunden.'));
    const item = items.find((i) => i.id === s.id) ?? items.find((i) => /ausgaben|bedarf/i.test(i.label)) ?? items[0];
    const cell = store.current ? successProbabilityCellOf(store.current.dashboard) : null;
    const type = s.type === 'probability' && !cell ? 'reaches' : s.type;
    // Ergebnis verwerfen, sobald es nicht mehr zu den Einstellungen passt
    const key = goalKey(item, type);
    if (s.key !== key) { s.key = key; s.run++; Object.assign(s, { searching: false, outcome: null, error: null }); }
    const sections = [...new Set(items.map((i) => i.section))];
    return h('div', { class: 'page stack' },
      changedNote(),
      section('Welche Eingabe wird gesucht?', h('div', { class: 'input-row' },
        h('select', { class: 'select', 'aria-label': 'Eingabe', onchange: (e: Event) => { s.id = (e.target as HTMLSelectElement).value; s.applied = null; rerender(); } },
          ...sections.map((name) => h('optgroup', { label: name || 'Eingaben' }, ...items.filter((i) => i.section === name).map((i) => h('option', { value: i.id, selected: i === item }, i.label))))),
        h('div', { class: 'caption' }, `Jetzt: ${inputText(store.valueOf(item), item)}. Alle anderen Eingaben bleiben, wie sie sind.`))),
      section('Welches Ziel soll erreicht werden?',
        segmented<Goal['type']>([['reaches', 'Depot reicht'], ['depot', 'Mindestdepot'], ...(cell ? [['probability', 'Monte Carlo'] as [Goal['type'], string]] : [])], type, (v) => { s.type = v; s.applied = null; }),
        type === 'depot' ? h('div', { class: 'input-row' }, h('div', { class: 'input-label' }, h('span', null, 'Depot im Zieljahr mindestens')),
          h('div', { class: 'number-field' }, h('input', { type: 'text', inputmode: 'decimal', class: 'number', value: Fmt.int(s.depot), 'aria-label': 'Mindestdepot im Zieljahr in heutigen Euro',
            onchange: (e: Event) => { const v = parseGerman((e.target as HTMLInputElement).value); if (v === null) return;
              s.depot = v; s.applied = null;
              // Erst nach einem gleichzeitigen Tipp auf „Grenze suchen“ neu zeichnen, sonst geht der Tipp verloren
              if (s.outcome) setTimeout(rerender, 400); } }), h('span', { class: 'unit' }, '€'))) : null,
        type === 'probability' ? segmented([[0.5, '50 %'], [0.7, '70 %'], [0.8, '80 %'], [0.9, '90 %']], s.probability, (v) => { s.probability = v; s.applied = null; }) : null,
        h('div', { class: 'row caption' }, type === 'reaches' ? 'Das Depot wird bis zum Zieljahr nie leer (feste Rendite).'
          : type === 'depot' ? 'In heutigen €, gerechnet mit fester Rendite.' : `In mindestens ${Fmt.percent(s.probability, 0)} der Renditepfade reicht das Depot. Jeder Schritt rechnet die ganze Simulation, das dauert etwas.`)),
      h('button', { class: 'primary', disabled: s.searching || store.isCalculating, onclick: () => { void runGoal(item, type, cell); } }, icon('target'), ' Grenze suchen'),
      s.searching ? spinner(s.evaluations ? `Sucht … ${s.evaluations} Werte gerechnet` : 'Sucht …') : null,
      s.error ? h('p', { class: 'error pad' }, s.error) : null,
      s.applied ? h('p', { class: 'caption pad green' }, s.applied) : null,
      s.outcome && s.range ? goalResult(s.outcome, s.range, item) : null);
  },
});

function goalResult(o: GoalOutcome, range: GoalRange, item: InputItem): HTMLElement {
  const text = (v: number) => inputText(v, item);
  const area = `zwischen ${text(range.min)} und ${text(range.max)}`;
  if (!o.limits.length) {
    return card(h('div', { class: 'headline small' }, o.currentMet ? 'Das Ziel wird immer erreicht' : 'So ist das Ziel nicht zu erreichen'),
      h('p', { class: 'caption' }, o.currentMet ? `Geprüft wurde „${item.label}“ ${area}. In diesem Bereich hängt das Ziel nicht davon ab.`
        : `Weder der jetzige Wert noch die Enden des Suchbereichs (${text(range.min)} und ${text(range.max)}) erfüllen das Ziel. Dafür müsste sich noch etwas anderes ändern.`));
  }
  return card(
    h('div', { class: `small strong ${o.currentMet ? 'green' : 'orange'}` }, o.currentMet ? 'Das Ziel ist mit dem jetzigen Wert erfüllt' : 'Das Ziel ist mit dem jetzigen Wert nicht erfüllt'),
    ...o.limits.map((l) => h('div', { class: 'goal-limit' },
      h('div', { class: 'caption' }, `„${item.label}“ ${l.side === 'min' ? 'mindestens' : 'höchstens'}`),
      h('div', { class: 'huge' }, text(l.value)),
      l.value === numberOf(store.valueOf(item)) ? null : h('button', { class: 'pill', onclick: () => {
        store.setValue(item, l.value);
        goalState.applied = `„${item.label}“ steht jetzt auf ${text(l.value)}. Im Reiter „Eingaben“ lässt sich das zurücksetzen oder als Szenario speichern.`;
        rerender();
      } }, 'Wert übernehmen'))),
    h('p', { class: 'caption' }, `Gesucht ${area}, Genauigkeit ${text(range.step)}. ${o.evaluations} Rechnungen mit den Formeln deiner Datei.`));
}

// ---------- Historische Verläufe ----------

const historyState = {
  stockShare: 0.7, fromStart: false, key: '', run: 0, timer: 0, setup: undefined as HistorySetup | null | undefined,
  runs: [] as HistoryRun[], finished: false, selected: null as number | null, error: null as string | null,
};

async function runHistory() {
  const s = historyState, run = ++s.run;
  try {
    const setup = await store.historySetup(s.fromStart);
    if (run !== s.run) return;
    s.setup = setup;
    // In kleinen Paketen, damit der Fortschritt sichtbar ist und ein neuer Lauf den alten ablösen kann
    for (let i = 0; setup && i < HISTORY_YEARS.length; i += 14) {
      const part = await store.historyRuns(setup, s.stockShare, HISTORY_YEARS.slice(i, i + 14));
      if (run !== s.run) return;
      s.runs = [...s.runs, ...part];
      rerender();
    }
  } catch (e) { if (run === s.run) s.error = message(e); }
  if (run === s.run) { s.finished = true; rerender(); }
}

/** Schlechtester Verlauf zuerst: früh leer, sonst wenig Depot im Zieljahr. */
const worseFirst = (a: HistoryRun, b: HistoryRun) =>
  (reachesTarget(a.metrics) ? Infinity : a.metrics.depletionYear ?? 0) - (reachesTarget(b.metrics) ? Infinity : b.metrics.depletionYear ?? 0)
  || (a.metrics.depotAtTarget ?? 0) - (b.metrics.depotAtTarget ?? 0);

export const historyPage = (): Page => ({
  id: 'history', title: 'Historische Verläufe',
  render() {
    const s = historyState;
    const key = `${store.revision}-${s.stockShare}-${s.fromStart}`;
    if (s.key !== key) {
      s.key = key; s.run++;
      Object.assign(s, { setup: undefined, runs: [], finished: false, error: null });
      clearTimeout(s.timer);
      s.timer = window.setTimeout(() => { if (s.key === key) void runHistory(); }, 250);
    }
    const label = h('strong', { class: 'num' }, Fmt.percent(s.stockShare, 0));
    const controls = section(null,
      segmented([[false, 'Ab Arbeitsende'], [true, 'Ab erstem Planjahr']], s.fromStart, (v) => { s.fromStart = v; }),
      h('div', { class: 'input-row' }, h('div', { class: 'input-label' }, h('span', { class: 'grow' }, 'Aktienanteil (Rest Anleihen)'), label),
        h('input', { type: 'range', class: 'slider', 'aria-label': 'Aktienanteil', min: 0, max: 1, step: 0.1, value: s.stockShare,
          oninput: (e: Event) => { label.textContent = Fmt.percent(Number((e.target as HTMLInputElement).value), 0); },
          onchange: (e: Event) => { s.stockShare = Number((e.target as HTMLInputElement).value); rerender(); } })));
    const intro = h('p', { class: 'caption pad' }, `Was wäre, wenn die Börse ${s.fromStart ? 'ab dem ersten Planjahr' : 'ab eurem Arbeitsende'} so verliefe wie ab 1929, 1966 oder 2000? Gute und schlechte Jahre kommen in der echten Reihenfolge, je Startjahr ein Verlauf.`);
    const about = card(h('div', { class: 'card-title' }, 'Was die Rechnung zeigt und was nicht'),
      h('p', { class: 'caption' }, `Die historischen Renditen sind so verschoben, dass sie über alle Jahre im Mittel genau eure reale Rendite${s.setup ? ` (${Fmt.percent(s.setup.realReturn, 2)})` : ''} aus der Datei ergeben. Geprüft wird also nur, was die Reihenfolge ausmacht. Die Inflation von damals ist nicht enthalten: Die 1970er Jahre waren in Wirklichkeit schlechter, als sie hier aussehen.`),
      h('p', { class: 'caption' }, `Daten: ${HISTORY_SOURCE}. Fest eingebaut, die App lädt nichts nach.`));
    const page = (...rest: (HTMLElement | null)[]) => h('div', { class: 'page stack' }, changedNote(), intro, controls, ...rest, about);
    if (s.error) return page(h('p', { class: 'error pad' }, s.error));
    if (s.setup === null) return page(h('p', { class: 'note pad' }, 'Dafür braucht die App das Blatt „Simulation“ und den benannten Bereich „RealReturn“.'));
    if (!s.finished || !s.setup) return page(spinner(s.runs.length ? `Rechnet ${s.runs.length} von ${HISTORY_YEARS.length} Verläufen …` : 'Rechnet …'));
    const complete = s.runs.filter((r) => r.complete), base = s.setup.base;
    if (new Set(s.runs.map((r) => Math.round(r.metrics.depotAtTarget ?? 0))).size < 2) {
      return page(h('p', { class: 'note pad' }, 'Alle Verläufe ergeben dasselbe. Entweder ist das Depot in jedem Fall leer, oder das Blatt „Simulation“ rechnet nicht je Jahr mit „RealReturn“.'));
    }
    const good = complete.filter((r) => reachesTarget(r.metrics)).length, share = good / complete.length;
    const ranked = [...complete].sort(worseFirst);
    const selected = s.runs.find((r) => r.start === s.selected) ?? ranked[0];
    const item = (r: HistoryRun) => h('button', { class: `nav-row ${r === selected ? 'selected' : ''}`, 'aria-pressed': String(r === selected), onclick: () => { s.selected = r.start; rerender(); } },
      h('strong', { class: 'num' }, `ab ${r.start}`), icon(reachesTarget(r.metrics) ? 'check' : 'close', `icon ${reachesTarget(r.metrics) ? 'green' : 'red'}`),
      h('div', { class: 'grow right' },
        h('div', null, reachesTarget(r.metrics) ? `${Fmt.compact(r.metrics.depotAtTarget ?? 0)} im Zieljahr` : `leer ab ${r.metrics.depletionYear ?? '?'}`),
        r.complete ? null : h('div', { class: 'caption' }, 'ab 2026 mit den Jahren ab 1928 fortgesetzt')));
    return page(
      card(h('div', { class: 'caption' }, `Depot reicht bis ${base.targetYear ?? 'zum Zieljahr'}`),
        h('div', { class: `huge ${share >= 0.9 ? 'green' : share >= 0.7 ? 'orange' : 'red'}` }, `${good} von ${complete.length}`),
        h('p', { class: 'caption' }, `Verläufen mit Startjahr ${complete[0].start} bis ${complete[complete.length - 1].start}, das sind ${Fmt.percent(share, 0)}. Spätere Startjahre zählen nicht mit, weil ihre Geschichte noch nicht bis zum Zieljahr reicht.`)),
      historyChartCard(historyBands(complete, base.targetYear), base.depotByYear, selected.metrics.depotByYear, `ab ${selected.start}`, { workStop: base.workStopYear, target: base.targetYear }),
      section('Schwierigste Startjahre', ...ranked.slice(0, 5).map(item)),
      section('Bekannte Krisen', ...[1929, 1937, 1966, 1973, 2000, 2008].flatMap((y) => { const r = s.runs.find((x) => x.start === y); return r ? [item(r)] : []; })));
  },
});

// ---------- Wie entsteht der Wert? ----------

const KIND_ICON: Record<TraceReference['kind'], string> = { input: 'sliders', formula: 'fx', constant: 'doc', area: 'list' };

/** Herkunft einer Zelle; `fromFile` = Werte laut Datei, ohne die geänderten Eingaben. */
export function tracePage(key: string, title: string, fromFile = false): Page {
  const s = { revision: -1, trace: null as Trace | null, error: null as string | null };
  return {
    id: `trace-${key}`, title: 'Wie entsteht der Wert?',
    render() {
      if (s.revision !== store.revision) {
        const revision = s.revision = store.revision;
        s.trace = null; s.error = null;
        store.trace(key, fromFile).then((t) => { if (s.revision === revision) { s.trace = t; rerender(); } })
          .catch((e) => { if (s.revision === revision) { s.error = message(e); rerender(); } });
      }
      const t = s.trace;
      if (s.error) return h('div', { class: 'page' }, h('p', { class: 'error' }, s.error));
      if (!t) return h('div', { class: 'page' }, spinner('Rechnet …'));
      const item = t.input ? store.inputs.find((i) => i.id === key) : undefined;
      const changed = item && !fromFile && store.isChanged(item);
      return h('div', { class: 'page stack' },
        card(h('div', { class: 'small strong' }, title || t.label || t.address), h('div', { class: 'huge num' }, t.text),
          h('div', { class: 'caption' }, `${t.address}${store.hasChanges ? (fromFile ? ' · laut Datei' : ' · mit deinen Änderungen') : ''}`),
          item ? h('p', { class: 'small' }, `Das ist eine Eingabe. Ändern könnt ihr sie im Reiter „Eingaben“${item.section ? ` unter „${item.section}“` : ''}.`) : null,
          changed ? h('p', { class: 'caption orange' }, `Von euch geändert, in der Datei steht ${inputText(item.original, item)}.`) : null,
          t.hint ? h('p', { class: 'caption' }, t.hint) : null,
          !item && !t.formula ? h('p', { class: 'small' }, 'Fester Wert aus der Datei, keine Formel.') : null),
        t.references.length ? section('Rechnet mit', ...t.references.map((r) => {
          const body = [icon(KIND_ICON[r.kind], `icon ${r.kind === 'input' ? 'orange' : 'accent'}`),
            h('div', { class: 'grow' }, h('div', { class: 'small strong' }, r.label || r.address), h('div', { class: 'caption' }, r.kind === 'input' ? `Eingabe · ${r.address}` : r.address)),
            h('div', { class: `right num small ${r.key ? 'strong' : 'caption'}` }, r.text)];
          return r.key ? h('button', { class: 'nav-row', onclick: () => navigate(tracePage(r.key!, r.label, fromFile)) }, ...body, icon('back', 'icon chevron')) : h('div', { class: 'nav-row' }, ...body);
        })) : null,
        t.formula ? section('Formel', h('div', { class: 'formula' }, t.formula)) : null,
        t.formula ? h('p', { class: 'caption pad' }, `Funktionen heißen wie in der deutschen Tabelle.${/\bLET\(/.test(t.formula) ? ' Die Zwischenwerte aus LET heißen hier x1, x2 usw.' : ''}`) : null);
    },
  };
}

/** Zeile mit Wert, die beim Antippen die Herkunft zeigt. */
export function traceRow(label: string, year: number, value: string, key: string | null, fromFile: boolean): HTMLElement {
  if (!key) return row(label, value);
  return h('button', { class: 'row', onclick: () => navigate(tracePage(key, `${label} · ${year}`, fromFile)) },
    h('span', { class: 'row-label' }, label), h('span', { class: 'row-value' }, value), icon('back', 'icon chevron'));
}

/** Beim Sperren: Ergebnisse aus dem Speicher entfernen und laufende Rechnungen beenden. */
export function resetAnalyses() {
  Object.assign(compareState, { selection: null, key: '', columns: null, error: null });
  Object.assign(effectState, { key: -1, run: effectState.run + 1, total: 0, effects: [], finished: false, showAll: false, error: null });
  Object.assign(goalState, { key: '', run: goalState.run + 1, searching: false, range: null, outcome: null, error: null, applied: null });
  clearTimeout(historyState.timer);
  Object.assign(historyState, { key: '', run: historyState.run + 1, setup: undefined, runs: [], finished: false, selected: null, error: null });
}
