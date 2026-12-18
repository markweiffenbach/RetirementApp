// Rentenplanung: Eingaben, Berichtsblätter, Jahrestabelle, Kennzahlen, Analysen, Zeitstrahl, Grafikdaten.
import { Calculation, ContextualOverride, numKey } from './calc';
import { Expr, K } from './formula';
import { Area, CK, CellKey, CellStyle, ChartSpec, Dash, SeriesKind, Workbook, keyString } from './model';
import { displayValue, formatNumber } from './numfmt';
import { FErr, Value, concatText, generalText, numberOf, parseNumber } from './values';
import { a1 } from './xlsx';

// ---------- Diagramme ----------

export interface ChartSeries {
  id: string; name: string; kind: SeriesKind; colorHex: string; lineWidth: number; dash: Dash; secondaryAxis: boolean;
  values: (number | null)[];
}
export interface ChartModel {
  id: string; title: string; xAxisTitle: string; yAxisTitle: string; secondaryAxisTitle: string; stackedBars: boolean;
  categories: string[]; series: ChartSeries[]; sheet?: string;
}

export const chartHasBars = (c: ChartModel) => c.series.some((s) => s.kind === 'bar');

function areaValues(a: Area, calc: Calculation): Value[] {
  const out: Value[] = [];
  for (let r = a.top; r <= a.bottom; r++) for (let c = a.left; c <= a.right; c++) out.push(calc.value(a.sheet, r, c));
  return out;
}

function chartNumeric(v: Value): number | null {
  if (typeof v === 'number') return v;
  if (typeof v === 'boolean') return v ? 1 : 0;
  if (typeof v === 'string') return parseNumber(v);
  return null;
}

function chartLabel(v: Value): string {
  if (typeof v === 'number') return Math.round(v) === v && Math.abs(v) < 1e9 ? String(Math.trunc(v)) : generalText(v);
  if (typeof v === 'string') return v;
  if (typeof v === 'boolean') return v ? 'Ja' : 'Nein';
  if (v === null) return '';
  if (v instanceof FErr) return v.code;
  return chartLabel(v.items[0] ?? null);
}

export function buildChart(spec: ChartSpec, calc: Calculation): ChartModel {
  let categories: string[] = [];
  const series: ChartSeries[] = [];
  for (const item of spec.series) {
    const values = areaValues(item.values, calc).map(chartNumeric);
    if (item.categories) {
      const labels = areaValues(item.categories, calc).map(chartLabel);
      if (labels.length > categories.length) categories = labels;
    }
    let name = item.literalName ?? `Reihe ${item.index + 1}`;
    if (item.nameCell) {
      const t = concatText(calc.value(item.nameCell.sheet, item.nameCell.top, item.nameCell.left));
      if (t) name = t;
    }
    series.push({ id: `${item.index}|${item.values.sheet}:${item.values.top}:${item.values.left}`, name, kind: item.kind,
      colorHex: item.colorHex, lineWidth: item.lineWidth, dash: item.dash, secondaryAxis: item.secondaryAxis, values });
  }
  if (!categories.length) {
    const n = Math.max(1, ...series.map((s) => s.values.length));
    categories = Array.from({ length: n }, (_, i) => String(i + 1));
  }
  // Leere Kategorien am Ende entfernen
  const count = Math.max(categories.length, ...series.map((s) => s.values.length));
  let last = -1;
  for (let i = 0; i < count; i++) {
    const hasLabel = i < categories.length && categories[i] !== '';
    if (series.some((s) => s.values[i] != null) && (hasLabel || !categories.length)) last = i;
  }
  const keep = last + 1;
  categories = categories.slice(0, keep);
  while (categories.length < keep) categories.push(String(categories.length + 1));
  for (const s of series) {
    s.values = s.values.slice(0, keep);
    while (s.values.length < keep) s.values.push(null);
  }
  // Gleiche Namen unterscheidbar machen
  const counts = new Map<string, number>();
  for (const s of series) counts.set(s.name, (counts.get(s.name) ?? 0) + 1);
  const seen = new Map<string, number>();
  for (const s of series) {
    if ((counts.get(s.name) ?? 0) < 2) continue;
    const n = (seen.get(s.name) ?? 0) + 1;
    seen.set(s.name, n);
    if (n > 1) s.name = `${s.name} (${n})`;
  }
  return { id: spec.id, title: spec.title, xAxisTitle: spec.xAxisTitle, yAxisTitle: spec.yAxisTitle,
    secondaryAxisTitle: spec.secondaryAxisTitle, stackedBars: spec.stackedBars, categories, series, sheet: spec.sheet };
}

// ---------- Eingaben ----------

export type Control =
  | { type: 'choice'; options: string[] }
  | { type: 'percent'; min: number | null; max: number | null }
  | { type: 'year'; min: number | null; max: number | null }
  | { type: 'date' }
  | { type: 'amount'; unit: string; min: number | null; max: number | null }
  | { type: 'number'; unit: string; min: number | null; max: number | null }
  | { type: 'text' }
  | { type: 'computed' }
  | { type: 'fixed' };

export interface InputItem {
  key: CellKey; id: string; section: string; label: string; unit: string; hint: string; control: Control; original: Value;
}
export const isEditable = (i: InputItem) => i.control.type !== 'computed' && i.control.type !== 'fixed';

export const INPUT_SHEET = 'Eingaben';

export function inputItems(wb: Workbook): InputItem[] {
  const si = wb.sheetIndex(INPUT_SHEET);
  if (si === null) return [];
  const sheet = wb.sheets[si];
  const compared = comparisonLiterals(wb);
  let headerRow = 0;
  for (let r = 1; r <= Math.min(10, Math.max(1, sheet.rowCount)); r++) {
    const v = sheet.cell(r, 3)?.cached;
    if (typeof v === 'string' && v.toLowerCase() === 'wert') { headerRow = r; break; }
  }
  const items: InputItem[] = [];
  let section = '';
  for (let row = headerRow + 1; row <= Math.max(headerRow + 1, sheet.rowCount); row++) {
    const st = sheet.cell(row, 1)?.cached;
    if (typeof st === 'string' && st) section = st;
    const labelCell = sheet.cell(row, 2);
    const label = labelCell?.cached;
    const valueCell = sheet.cell(row, 3);
    if (typeof label !== 'string' || !label || !valueCell) continue;
    const key = { sheet: si, row, column: 3 };
    const unit = concatText(sheet.cell(row, 4)?.cached ?? null).trim();
    const hint = concatText(sheet.cell(row, 5)?.cached ?? null);
    let control = makeControl(valueCell.kind === CK.Const, valueCell.value, unit, sheet.validation(row, 3),
      compared.get(keyString(key)) ?? new Set(), wb.style(valueCell));
    // Jahreszahl ohne Einheit „Jahr“, deren Beschriftung nach einem Jahr klingt („Arbeitsende (Jahr)“, „Zieljahr“,
    // „Geld soll reichen bis“): als Jahr zeigen (2032 statt 2.032). Beträge („… pro Jahr“) bleiben Zahlen.
    if (control.type === 'number' && !unit && looksLikeYearLabel(label) && Number.isInteger(valueCell.value) && (valueCell.value as number) >= 1900 && (valueCell.value as number) <= 2200) {
      control = { type: 'year', min: control.min, max: control.max };
    }
    if (control.type !== 'computed' && isFixedFact(label)) control = { type: 'fixed' };
    const original = valueCell.kind === CK.Const ? valueCell.value : valueCell.cached;
    items.push({ key, id: keyString(key), section, label, unit, hint, control, original });
  }
  return items;
}

/** Beschriftung einer Jahreszahl – aber keine Beträge oder Raten „pro Jahr“. */
export function looksLikeYearLabel(label: string): boolean {
  const l = label.toLowerCase();
  if (/(€|euro|betrag|rate\b|sparrate|pro jahr|je jahr|im jahr|jährlich|monat|ausgaben|einnahm|gehalt|summe|zuschuss|kosten|beitrag|rente pro|rendite|anzahl|dauer|dividende|jahre\b)/.test(l)) return false;
  return /jahr/.test(l) || /(beginn|start)/.test(l) || /ende\b/.test(l) || /\b(bis|ab|ziel)\b/.test(l);
}

function isFixedFact(label: string): boolean {
  const l = label.toLowerCase();
  if (l.includes('geburtsjahr')) return true;
  return l.includes('rentenbeginn mit 63 (jahr') || l.includes('rentenbeginn mit 67 (jahr');
}

function makeControl(isConst: boolean, value: Value, unit: string, validation: { kind: string; options: string[]; minimum: number | null; maximum: number | null } | undefined,
  literals: Set<string>, style: CellStyle): Control {
  if (!isConst) return { type: 'computed' };
  if (validation && validation.kind === 'list' && validation.options.length) return { type: 'choice', options: validation.options };
  const lu = unit.toLowerCase();
  if (typeof value === 'string') {
    const options = new Set(literals);
    options.add(value);
    if (['ja', 'nein'].includes(value.toLowerCase())) { options.add('Ja'); options.add('Nein'); }
    if (options.size > 1) {
      const sorted = [...options].sort((a, b) => {
        if (a === 'Ja') return -1;
        if (b === 'Ja') return 1;
        return a.localeCompare(b, 'de', { numeric: true });
      });
      return { type: 'choice', options: sorted };
    }
    return { type: 'text' };
  }
  if (typeof value === 'number') {
    const min = validation?.minimum ?? null, max = validation?.maximum ?? null;
    if (lu.startsWith('%') || style.numberFormat.includes('%')) return { type: 'percent', min, max };
    if (lu === 'jahr') return { type: 'year', min, max };
    if (lu === 'datum' || style.numberFormat.toLowerCase().includes('yy')) return { type: 'date' };
    if (lu.includes('€') || style.numberFormat.includes('€')) return { type: 'amount', unit, min, max };
    return { type: 'number', unit, min, max };
  }
  if (typeof value === 'boolean') return { type: 'choice', options: ['WAHR', 'FALSCH'] };
  return { type: 'text' };
}

/** Texte, mit denen Formeln eine Eingabezelle vergleichen – ergibt Auswahlmöglichkeiten. */
function comparisonLiterals(wb: Workbook): Map<string, Set<string>> {
  const alias = new Map<string, string>();
  wb.sheets.forEach((sheet, si) => {
    for (const cell of sheet.cells) {
      if (cell.kind !== CK.Formula) continue;
      const e = wb.formulas[cell.f]?.expr;
      if (!e || e.k !== K.Cell) continue;
      const t = e.t;
      const target = { sheet: t.sheet < 0 ? si : t.sheet, row: t.ra ? t.row : cell.row + t.row, column: t.ca ? t.column : cell.column + t.column };
      alias.set(keyString({ sheet: si, row: cell.row, column: cell.column }), keyString(target));
    }
  });
  const root = (k: string) => {
    let cur = k;
    for (let i = 0; i < 20; i++) { const n = alias.get(cur); if (!n) break; cur = n; }
    return cur;
  };
  const result = new Map<string, Set<string>>();
  const visit = (e: Expr): void => {
    switch (e.k) {
      case K.Binary:
        if (e.op === '=' || e.op === '<>') {
          for (const [ref, lit] of [[e.l, e.r], [e.r, e.l]] as [Expr, Expr][]) {
            if (lit.k !== K.Str || !lit.v || ref.k !== K.Cell) continue;
            const t = ref.t;
            if (t.sheet < 0 || !t.ra || !t.ca) continue;
            const key = root(keyString({ sheet: t.sheet, row: t.row, column: t.column }));
            if (!result.has(key)) result.set(key, new Set());
            result.get(key)!.add(lit.v);
          }
        }
        visit(e.l); visit(e.r);
        break;
      case K.Unary: visit(e.x); break;
      case K.Call: case K.UnknownFunc: e.args.forEach(visit); break;
      case K.Let: e.values.forEach(visit); visit(e.body); break;
    }
  };
  wb.formulas.forEach((f) => visit(f.expr));
  return result;
}

/** Eingabezelle hinter einem benannten Bereich (folgt reinen Verweisen). */
export function inputCellForName(name: string, wb: Workbook): CellKey | null {
  const area = wb.definedName(name)?.area;
  if (!area) return null;
  let key: CellKey = { sheet: area.sheet, row: area.top, column: area.left };
  for (let i = 0; i < 20; i++) {
    const cell = wb.sheets[key.sheet]?.cell(key.row, key.column);
    if (!cell) return null;
    if (cell.kind === CK.Const) return key;
    if (cell.kind !== CK.Formula) return null;
    const e = wb.formulas[cell.f].expr;
    if (e.k !== K.Cell) return null;
    const t = e.t;
    key = { sheet: t.sheet < 0 ? key.sheet : t.sheet, row: t.ra ? t.row : key.row + t.row, column: t.ca ? t.column : key.column + t.column };
  }
  return null;
}

// ---------- Berichtsblätter ----------

export interface DisplayValue { text: string; number: number | null; key: string | null }
export interface ReportTile { id: string; label: string; value: DisplayValue; detail: string }
export type ReportBlock =
  | { type: 'title'; text: string }
  | { type: 'section'; text: string }
  | { type: 'tiles'; tiles: ReportTile[] }
  | { type: 'bullet'; text: string }
  | { type: 'text'; text: string }
  | { type: 'table'; header: string[]; rows: DisplayValue[][] }
  | { type: 'chart'; chart: ChartModel };

export function reportBlocks(sheetName: string, calc: Calculation): ReportBlock[] {
  const wb = calc.workbook;
  const si = wb.sheetIndex(sheetName);
  if (si === null) return [];
  const sheet = wb.sheets[si];
  const rows = new Map<number, { column: number; value: DisplayValue; style: CellStyle }[]>();
  for (const cell of sheet.cells) {
    const v = calc.value(si, cell.row, cell.column);
    const style = wb.style(cell);
    const text = displayValue(v, style.numberFormat).trim();
    if (!text) continue;
    if (v instanceof FErr && v.code === '#N/A') continue;
    const dv: DisplayValue = { text, number: numberOf(v), key: keyString({ sheet: si, row: cell.row, column: cell.column }) };
    if (!rows.has(cell.row)) rows.set(cell.row, []);
    rows.get(cell.row)!.push({ column: cell.column, value: dv, style });
  }
  for (const list of rows.values()) list.sort((a, b) => a.column - b.column);
  const rowNumbers = [...rows.keys()].sort((a, b) => a - b);
  const placed: { row: number; order: number; block: ReportBlock }[] = [];
  let index = 0, sawTitle = false;
  const subset = (cols: number[], set: Set<number>) => cols.every((c) => set.has(c));
  while (index < rowNumbers.length) {
    const row = rowNumbers[index];
    const cells = rows.get(row)!;
    if (cells.length === 1) {
      const text = cells[0].value.text;
      if (!sawTitle) { placed.push({ row, order: 0, block: { type: 'title', text } }); sawTitle = true; }
      else if (isSectionHeader(text, cells[0].style)) placed.push({ row, order: 0, block: { type: 'section', text } });
      else if (text.startsWith('▸') || text.startsWith('•') || text.startsWith('-')) {
        placed.push({ row, order: 0, block: { type: 'bullet', text: text.replace(/^[▸•\- ]+|[▸•\- ]+$/g, '') } });
      } else placed.push({ row, order: 0, block: { type: 'text', text } });
      index++;
      continue;
    }
    const columns = cells.map((c) => c.column);
    const contiguous = columns[columns.length - 1] - columns[0] + 1 === columns.length;
    if (!contiguous) {
      const labelColumns = new Set(columns);
      let consumed = 1;
      const values = new Map<number, DisplayValue>();
      const details = new Map<number, string>();
      const next = rows.get(row + 1);
      if (index + 1 < rowNumbers.length && rowNumbers[index + 1] === row + 1 && next && subset(next.map((c) => c.column), labelColumns)) {
        for (const c of next) values.set(c.column, c.value);
        consumed = 2;
        const third = rows.get(row + 2);
        const fourth = rows.get(row + 3);
        if (index + 2 < rowNumbers.length && rowNumbers[index + 2] === row + 2 && third && subset(third.map((c) => c.column), labelColumns)
          && !(index + 3 < rowNumbers.length && rowNumbers[index + 3] === row + 3 && subset((fourth ?? []).map((c) => c.column), labelColumns)
            && (fourth?.length ?? 0) > 1)) {
          for (const c of third) details.set(c.column, c.value.text);
          consumed = 3;
        }
      }
      if (consumed === 1) placed.push({ row, order: 0, block: { type: 'text', text: cells.map((c) => c.value.text).join(' · ') } });
      else {
        const tiles = cells.map((c) => ({
          id: values.get(c.column)?.key ?? c.value.text,
          label: c.value.text,
          value: values.get(c.column) ?? { text: '–', number: null, key: null },
          detail: details.get(c.column) ?? '',
        }));
        placed.push({ row, order: 0, block: { type: 'tiles', tiles } });
      }
      index += consumed;
      continue;
    }
    const first = columns[0], last = columns[columns.length - 1];
    const header: string[] = [];
    for (let c = first; c <= last; c++) header.push(cells.find((x) => x.column === c)?.value.text ?? '');
    const tableRows: DisplayValue[][] = [];
    let cursor = index + 1;
    while (cursor < rowNumbers.length && rowNumbers[cursor] === rowNumbers[cursor - 1] + 1) {
      const inRow = rows.get(rowNumbers[cursor])!;
      if (!(inRow.length > 1 || header.length === 1)) break;
      if (!inRow.every((c) => c.column >= first && c.column <= last)) break;
      const r: DisplayValue[] = [];
      for (let c = first; c <= last; c++) r.push(inRow.find((x) => x.column === c)?.value ?? { text: '', number: null, key: null });
      tableRows.push(r);
      cursor++;
    }
    if (!tableRows.length) {
      placed.push({ row, order: 0, block: { type: 'text', text: cells.map((c) => c.value.text).join(' · ') } });
      index++;
    } else {
      placed.push({ row, order: 0, block: { type: 'table', header, rows: tableRows } });
      index = cursor;
    }
  }
  wb.charts.forEach((spec, order) => {
    if (spec.sheet !== sheet.name) return;
    placed.push({ row: spec.anchorRow === Infinity ? Number.MAX_SAFE_INTEGER - 1 : spec.anchorRow, order: order + 1, block: { type: 'chart', chart: buildChart(spec, calc) } });
  });
  return placed.sort((a, b) => a.row - b.row || a.order - b.order).map((p) => p.block);
}

function isSectionHeader(text: string, style: CellStyle): boolean {
  const chars = [...text];
  if (chars.length > 120) return false;
  const letters = chars.filter((c) => /\p{L}/u.test(c));
  if (!letters.length) return false;
  const upper = letters.filter((c) => c !== c.toLowerCase() && c === c.toUpperCase()).length;
  if (upper / letters.length > 0.7) return true;
  if (/^\p{N}/u.test(text) && text.includes('·')) return true;
  return style.bold && chars.length < 60 && !text.endsWith('.');
}

export function tileValues(blocks: ReportBlock[]): Map<string, DisplayValue> {
  const out = new Map<string, DisplayValue>();
  for (const b of blocks) if (b.type === 'tiles') for (const t of b.tiles) if (t.value.key) out.set(t.value.key, t.value);
  return out;
}
export const chartsOf = (blocks: ReportBlock[]) => blocks.flatMap((b) => (b.type === 'chart' ? [b.chart] : []));

// ---------- Jahrestabelle ----------

export interface YearRow { year: number; sheetRow: number; cells: DisplayValue[] }
export interface YearTable { sheetName: string; headers: string[]; rows: YearRow[] }

export function tableColumn(t: YearTable, ...keywords: string[]): number | null {
  const i = t.headers.findIndex((h) => { const l = h.toLowerCase(); return keywords.every((k) => l.includes(k.toLowerCase())); });
  return i < 0 ? null : i;
}
export const realDepotColumn = (t: YearTable) =>
  tableColumn(t, 'depot', 'jahresende', 'heutige') ?? tableColumn(t, 'depot', 'jahresende', 'real') ?? tableColumn(t, 'depot', 'jahresende');
export const withdrawalColumn = (t: YearTable) => tableColumn(t, 'entnahme', 'netto') ?? tableColumn(t, 'entnahme');
export const contributionColumn = (t: YearTable) => tableColumn(t, 'einzahlung');
export function persons(t: YearTable): string[] {
  return t.headers.flatMap((h) => { const p = h.split(' ').filter(Boolean); return p.length === 2 && p[0].toLowerCase() === 'alter' ? [p[1]] : []; });
}

function findHeader(calc: Calculation, si: number): { headerRow: number; yearColumn: number } | null {
  const sheet = calc.workbook.sheets[si];
  for (let r = 1; r <= Math.min(10, sheet.rowCount); r++) {
    for (let c = 1; c <= sheet.columnCount; c++) {
      const v = sheet.cell(r, c)?.cached;
      if (typeof v === 'string' && v.trim().toLowerCase() === 'jahr') return { headerRow: r, yearColumn: c };
    }
  }
  return null;
}

export function buildYearTable(calc: Calculation, name = 'Simulation'): YearTable | null {
  const wb = calc.workbook;
  const si = wb.sheetIndex(name);
  if (si === null) return null;
  const sheet = wb.sheets[si];
  if (!sheet.rowCount || !sheet.columnCount) return null;
  const h = findHeader(calc, si);
  if (!h) return null;
  let lastColumn = sheet.columnCount;
  for (let c = sheet.columnCount; c >= 1; c--) if (sheet.cell(h.headerRow, c)) { lastColumn = c; break; }
  const headers: string[] = [];
  for (let c = 1; c <= lastColumn; c++) headers.push(concatText(calc.value(si, h.headerRow, c)));
  const rows: YearRow[] = [];
  for (let r = h.headerRow + 1; r <= sheet.rowCount; r++) {
    const y = calc.value(si, r, h.yearColumn);
    if (typeof y !== 'number') continue;
    const cells: DisplayValue[] = [];
    for (let c = 1; c <= lastColumn; c++) {
      const v = calc.value(si, r, c);
      cells.push({ text: displayValue(v, wb.style(sheet.cell(r, c)).numberFormat), number: numberOf(v), key: keyString({ sheet: si, row: r, column: c }) });
    }
    rows.push({ year: Math.trunc(y), sheetRow: r, cells });
  }
  return { sheetName: sheet.name, headers, rows };
}

/** Nur Jahr → Depot (heutige €), schneller für Analysen. */
export function depotSeries(calc: Calculation, name = 'Simulation'): Map<number, number> {
  const wb = calc.workbook;
  const si = wb.sheetIndex(name);
  const out = new Map<number, number>();
  if (si === null) return out;
  const sheet = wb.sheets[si];
  if (!sheet.rowCount || !sheet.columnCount) return out;
  const h = findHeader(calc, si);
  if (!h) return out;
  const headers = new Map<number, string>();
  for (let c = 1; c <= sheet.columnCount; c++) {
    const v = sheet.cell(h.headerRow, c)?.cached;
    if (typeof v === 'string') headers.set(c, v.toLowerCase());
  }
  const find = (kw: string[]) => [...headers.keys()].sort((a, b) => a - b).find((c) => kw.every((k) => headers.get(c)!.includes(k)));
  const depot = find(['depot', 'jahresende', 'heutige']) ?? find(['depot', 'jahresende', 'real']) ?? find(['depot', 'jahresende']);
  if (depot === undefined || h.headerRow >= sheet.rowCount) return out;
  for (let r = h.headerRow + 1; r <= sheet.rowCount; r++) {
    const y = calc.value(si, r, h.yearColumn);
    if (typeof y !== 'number') continue;
    const v = numberOf(calc.value(si, r, depot));
    if (v !== null) out.set(Math.trunc(y), v);
  }
  return out;
}

// ---------- Updates-Log und Textblätter ----------

export interface LogEntry { row: number; date: string; parameter: string; value: string; source: string; note: string; isActive: boolean }
export interface TextParagraph { row: number; heading: string | null; body: string; isTitle: boolean }

export function updatesLog(calc: Calculation, name = 'Updates-Log'): LogEntry[] {
  const wb = calc.workbook;
  const si = wb.sheetIndex(name);
  if (si === null) return [];
  const sheet = wb.sheets[si];
  if (!sheet.rowCount) return [];
  let headerRow = 4;
  for (let r = 1; r <= Math.min(10, sheet.rowCount); r++) {
    const v = sheet.cell(r, 2)?.cached;
    if (typeof v === 'string' && v.toLowerCase().includes('parameter')) { headerRow = r; break; }
  }
  const text = (r: number, c: number) => displayValue(calc.value(si, r, c), wb.style(sheet.cell(r, c)).numberFormat);
  const entries: { serial: number; e: LogEntry }[] = [];
  for (let r = headerRow + 1; r <= sheet.rowCount; r++) {
    const parameter = text(r, 2).trim();
    const serial = calc.value(si, r, 1);
    if (!parameter || typeof serial !== 'number') continue;
    const active = text(r, 6).toLowerCase();
    entries.push({ serial, e: { row: r, date: formatNumber(serial, 'dd.mm.yyyy'), parameter, value: text(r, 3), source: text(r, 4), note: text(r, 5),
      isActive: active.startsWith('ja') || active.includes('✓') || active === 'wahr' } });
  }
  return entries.sort((a, b) => b.serial - a.serial || b.e.row - a.e.row).map((x) => x.e);
}

export function paragraphs(calc: Calculation, name: string): TextParagraph[] {
  const wb = calc.workbook;
  const si = wb.sheetIndex(name);
  if (si === null) return [];
  const sheet = wb.sheets[si];
  const rows = new Map<number, [number, string][]>();
  for (const cell of sheet.cells) {
    const t = displayValue(calc.value(si, cell.row, cell.column), wb.style(cell).numberFormat).trim();
    if (!t) continue;
    if (!rows.has(cell.row)) rows.set(cell.row, []);
    rows.get(cell.row)!.push([cell.column, t]);
  }
  const out: TextParagraph[] = [];
  for (const row of [...rows.keys()].sort((a, b) => a - b)) {
    const cells = rows.get(row)!.sort((a, b) => a[0] - b[0]).map((x) => x[1]);
    if (cells.length === 1) out.push({ row, heading: null, body: cells[0], isTitle: out.length === 0 });
    else out.push({ row, heading: cells[0], body: cells.slice(1).join('\n'), isTitle: false });
  }
  return out;
}

// ---------- Kennzahlen ----------

export interface PlanMetrics {
  workStopYear: number | null; targetYear: number | null; endYear: number | null;
  depotAtTarget: number | null; depotAtEnd: number | null; minimumAfterWorkStop: number | null; depletionYear: number | null;
  depotByYear: [number, number][];
}
export const reachesTarget = (m: PlanMetrics) => (m.minimumAfterWorkStop ?? 0) > 0;

export function computeMetrics(calc: Calculation, table?: YearTable | null): PlanMetrics {
  const year = (n: string) => { const v = calc.named(n); const x = v === undefined ? null : numberOf(v); return x === null ? null : Math.trunc(x); };
  let depot = new Map<number, number>();
  if (table) {
    const col = realDepotColumn(table);
    if (col !== null) for (const r of table.rows) { const v = r.cells[col]?.number; if (v != null) depot.set(r.year, v); }
  } else depot = depotSeries(calc);
  const years = [...depot.keys()];
  const workStop = year('WorkStopYear');
  const end = year('EndYear') ?? (years.length ? Math.max(...years) : null);
  const target = year('ZielJahr') ?? end;
  const from = workStop ?? (years.length ? Math.min(...years) : 0);
  const to = target ?? (years.length ? Math.max(...years) : 0);
  const window = [...depot].filter(([y]) => y >= from && y <= to).map(([, v]) => v);
  const depleted = [...depot].filter(([y, v]) => y >= from && v <= 0).map(([y]) => y);
  return {
    workStopYear: workStop, targetYear: target, endYear: end,
    depotAtTarget: target !== null ? depot.get(target) ?? null : null,
    depotAtEnd: end !== null ? depot.get(end) ?? null : null,
    minimumAfterWorkStop: window.length ? Math.min(...window) : null,
    depletionYear: depleted.length ? Math.min(...depleted) : null,
    depotByYear: [...depot].sort((a, b) => a[0] - b[0]),
  };
}

// ---------- Zeitstrahl ----------

export type EventKind = 'workStop' | 'pension' | 'workAccount' | 'capital' | 'inheritance' | 'property' | 'target' | 'depleted';
export interface TimelineEvent { year: number; kind: EventKind; title: string }

const deFmt = (v: number, code: string) => formatNumber(v, code);
export function compactEuro(v: number): string {
  if (Math.abs(v) >= 1e6) return deFmt(v / 1e6, '0.00') + ' Mio. €';
  if (Math.abs(v) >= 1e4) return deFmt(v / 1e3, '#,##0') + ' Tsd. €';
  return deFmt(v, '#,##0') + ' €';
}

export function timelineEvents(table: YearTable, m: PlanMetrics, calc: Calculation): TimelineEvent[] {
  const events: TimelineEvent[] = [];
  const headers = table.headers.map((h) => h.toLowerCase());
  const first = table.rows[0]?.year ?? 0;
  const clean = (h: string) => { let n = h.trim(); for (const s of [' brutto', ' netto']) if (n.toLowerCase().endsWith(s)) n = n.slice(0, -s.length); return n; };
  const euro = (v: number) => formatNumber(Math.round(v / 10) * 10, '#,##0') + ' €';
  if (m.workStopYear !== null) events.push({ year: m.workStopYear, kind: 'workStop', title: 'Arbeitsende' });
  const salary = headers.findIndex((h) => h.includes('gehalt'));
  const lumpStart = salary >= 0 ? headers.findIndex((h, i) => i > salary && h.startsWith('kapital')) : -1;
  if (salary >= 0 && lumpStart >= 0) {
    let lumpEnd = headers.findIndex((h, i) => i > lumpStart && h.includes('brutto'));
    if (lumpEnd < 0) lumpEnd = headers.length;
    for (let c = salary + 1; c < lumpStart; c++) {
      const name = clean(table.headers[c]);
      const paid = table.rows.filter((r) => (r.cells[c].number ?? 0) > 0.5);
      const start = paid[0];
      if (!start || !(start.year > first || paid.length < table.rows.length)) continue;
      const workAccount = headers[c].includes('zeitwertkonto');
      if (paid.length === 1) {
        events.push({ year: start.year, kind: workAccount ? 'workAccount' : 'capital', title: `${name}: Auszahlung auf einmal (${compactEuro(start.cells[c].number ?? 0)} vor Steuern)` });
        continue;
      }
      const full = paid.length > 1 ? paid[1] : start;
      const monthly = (full.cells[c].number ?? 0) / 12;
      events.push({ year: start.year, kind: workAccount ? 'workAccount' : 'pension',
        title: workAccount ? `${name}: Freistellung ${paid.length} Jahre (rund ${euro(monthly)} im Monat brutto)` : `${name} beginnt (rund ${euro(monthly)} im Monat brutto)` });
    }
    for (let c = lumpStart; c < lumpEnd; c++) {
      const name = clean(table.headers[c]);
      const l = headers[c];
      const kind: EventKind = l.includes('erbe') ? 'inheritance' : l.includes('immobilie') ? 'property' : 'capital';
      for (const r of table.rows) {
        const v = r.cells[c].number ?? 0;
        if (v > 0.5) events.push({ year: r.year, kind, title: `${name}: ${compactEuro(v)}${kind === 'capital' ? ' vor Steuern' : ''}` });
      }
    }
  }
  if (m.targetYear !== null) {
    const ageV = calc.named('ZielAlter');
    const age = ageV !== undefined && numberOf(ageV) !== null ? ` (Alter ${Math.trunc(numberOf(ageV)!)})` : '';
    events.push({ year: m.targetYear, kind: 'target', title: `Ziel: Bis hier soll das Geld reichen${age}` });
  }
  if (m.depletionYear !== null && m.depletionYear <= (m.targetYear ?? m.depletionYear)) events.push({ year: m.depletionYear, kind: 'depleted', title: 'Depot leer' });
  const order: EventKind[] = ['workAccount', 'workStop', 'pension', 'capital', 'inheritance', 'property', 'depleted', 'target'];
  return events.sort((a, b) => a.year - b.year || order.indexOf(a.kind) - order.indexOf(b.kind));
}

// ---------- Grafikdaten der Übersicht ----------

export interface FanPoint { year: number; p10: number; p25: number; median: number; p75: number; p90: number; fixed: number | null }
export interface IncomePoint { year: number; need: number; incomes: number[]; fromLumpSums: number; fromDepot: number; uncovered: number }
export interface RatePoint { year: number; rate: number }
export interface PlanChartData {
  fan: FanPoint[]; incomeSources: string[]; income: IncomePoint[]; withdrawalRate: RatePoint[]; persons: string[];
  ages: Record<number, number[]>; workStopYear: number | null; pensionStartYear: number | null; targetYear: number | null;
  depotByYear: [number, number][];
}

function fanPoints(blocks: ReportBlock[]): FanPoint[] {
  for (const b of blocks) {
    if (b.type !== 'table') continue;
    const lower = b.header.map((h) => h.toLowerCase());
    const median = lower.findIndex((h) => h.includes('median'));
    const year = lower.findIndex((h) => h === 'jahr');
    if (median < 0 || year < 0) continue;
    const p10 = lower.findIndex((h) => h.includes('schlecht') || h.includes('10 %') || h.includes('10%'));
    const p25 = lower.findIndex((h) => h.startsWith('25'));
    const p75 = lower.findIndex((h) => h.startsWith('75'));
    const p90 = lower.findIndex((h) => h.includes('beste') || h.includes('90'));
    if (p10 < 0 || p25 < 0 || p75 < 0 || p90 < 0) continue;
    const fixed = lower.findIndex((h) => h.includes('feste'));
    return b.rows.flatMap((r) => {
      const y = r[year].number, m = r[median].number, a = r[p10].number, bb = r[p25].number, c = r[p75].number, d = r[p90].number;
      if (y === null || m === null || a === null || bb === null || c === null || d === null) return [];
      return [{ year: Math.trunc(y), p10: a, p25: bb, median: m, p75: c, p90: d, fixed: fixed >= 0 ? r[fixed].number : null }];
    });
  }
  return [];
}

export function buildChartData(table: YearTable | null, monteCarlo: ReportBlock[], m: PlanMetrics, timeline: TimelineEvent[]): PlanChartData {
  const fan = fanPoints(monteCarlo);
  if (!table) return { fan, incomeSources: [], income: [], withdrawalRate: [], persons: [], ages: {}, workStopYear: m.workStopYear,
    pensionStartYear: null, targetYear: m.targetYear, depotByYear: m.depotByYear };
  const headers = table.headers.map((h) => h.toLowerCase());
  const column = (...kw: string[]) => { const i = headers.findIndex((h) => kw.every((k) => h.includes(k))); return i < 0 ? null : i; };
  const exact = (n: string) => { const i = headers.findIndex((h) => h.trim() === n); return i < 0 ? null : i; };
  const num = (r: YearRow, i: number | null) => (i === null || i >= r.cells.length ? 0 : r.cells[i].number ?? 0);
  const ps = persons(table);
  const ages: Record<number, number[]> = {};
  const ageCols = ps.map((p) => headers.indexOf(`alter ${p.toLowerCase()}`)).filter((i) => i >= 0);
  for (const r of table.rows) ages[r.year] = ageCols.map((i) => Math.trunc(num(r, i)));
  const sources: [string, number][] = [];
  const g = column('gehalt', 'netto'); if (g !== null) sources.push(['Gehalt', g]);
  const z = column('zeitwertkonto', 'netto'); if (z !== null) sources.push(['Zeitwertkonto', z]);
  for (const p of ps) { const i = column('renten', p.toLowerCase(), 'netto'); if (i !== null) sources.push([`Renten ${p}`, i]); }
  const needCol = exact('ausgaben') ?? column('ausgaben');
  const lumpCol = column('einmalzahlungen', 'netto');
  const wCol = column('entnahme', 'netto');
  const gwCol = column('entnahme', 'brutto');
  const dsCol = column('depot', 'jahresanfang');
  const shareCol = column('anteil des jahres');
  const target = m.targetYear ?? table.rows[table.rows.length - 1]?.year ?? 0;
  const income: IncomePoint[] = [];
  const rates: RatePoint[] = [];
  for (const r of table.rows) {
    if (r.year > target) continue;
    if (shareCol !== null && num(r, shareCol) < 0.999 && num(r, shareCol) > 0) continue;
    if (needCol !== null) {
      const need = num(r, needCol) / 12;
      const values = sources.map(([, i]) => Math.max(0, num(r, i)) / 12);
      let gap = Math.max(0, need - values.reduce((a, b) => a + b, 0));
      const lump = Math.min(gap, Math.max(0, num(r, lumpCol)) / 12); gap -= lump;
      const depot = Math.min(gap, Math.max(0, num(r, wCol)) / 12); gap -= depot;
      income.push({ year: r.year, need, incomes: values, fromLumpSums: lump, fromDepot: depot, uncovered: gap < 1 ? 0 : gap });
    }
    if (m.workStopYear !== null && r.year >= m.workStopYear) {
      const start = num(r, dsCol);
      const w = num(r, gwCol ?? wCol);
      if (start > 1 && w > 0) rates.push({ year: r.year, rate: w / start });
    }
  }
  const pensions = timeline.filter((e) => e.kind === 'pension');
  const statutory = pensions.filter((e) => e.title.toLowerCase().includes('gesetzlich')).map((e) => e.year);
  const pensionStart = statutory.length ? Math.min(...statutory) : pensions.length ? Math.min(...pensions.map((e) => e.year)) : null;
  return { fan, incomeSources: sources.map((s) => s[0]), income, withdrawalRate: rates, persons: ps, ages,
    workStopYear: m.workStopYear, pensionStartYear: pensionStart, targetYear: m.targetYear, depotByYear: m.depotByYear };
}

// ---------- Dokument ----------

export const DASHBOARD_SHEET = 'Dashboard';
export const MONTE_CARLO_SHEET = 'Monte Carlo';
export const GUIDE_SHEET = 'Anleitung';
export const CHANGELOG_SHEET = 'Change-Log';

export interface PlanSnapshot {
  dashboard: ReportBlock[];
  monteCarlo: ReportBlock[];
  years: YearTable | null;
  metrics: PlanMetrics;
  timeline: TimelineEvent[];
  charts: PlanChartData;
  /** Aktuelle Werte aller Eingabezellen (Anzeige). */
  inputValues: Record<string, string>;
  duration: number;
}

/** Gespeicherte Änderung: über Blattname und Adresse, damit sie auch zu einer neuen Dateiversion passt. */
export interface ScenarioChange { sheet: string; address: string; label: string; value: import('./values').StoredValue }

export function overridesFor(wb: Workbook, changes: { sheet: string; address: string; value: Value }[]): Map<number, Value> {
  const out = new Map<number, Value>();
  for (const c of changes) {
    const si = wb.sheetIndex(c.sheet);
    const m = /^([A-Z]+)(\d+)$/i.exec(c.address);
    if (si === null || !m) continue;
    let col = 0;
    for (const ch of m[1].toUpperCase()) col = col * 26 + ch.charCodeAt(0) - 64;
    out.set(numKey(si, parseInt(m[2], 10), col), c.value);
  }
  return out;
}

export function snapshot(wb: Workbook, inputs: InputItem[], overrides: Map<number, Value>, includeMonteCarlo = true): PlanSnapshot {
  const t0 = Date.now();
  const calc = new Calculation(wb, overrides);
  const years = buildYearTable(calc);
  const metrics = computeMetrics(calc, years);
  const dashboard = reportBlocks(DASHBOARD_SHEET, calc);
  const monteCarlo = includeMonteCarlo ? reportBlocks(MONTE_CARLO_SHEET, calc) : [];
  const inputValues: Record<string, string> = {};
  for (const item of inputs) inputValues[item.id] = concatText(calc.valueAt(item.key));
  const timeline = years ? timelineEvents(years, metrics, calc) : [];
  const charts = buildChartData(years, monteCarlo, metrics, timeline);
  return { dashboard, monteCarlo, years, metrics, timeline, charts, inputValues, duration: (Date.now() - t0) / 1000 };
}

// ---------- Analysen ----------

export const REQUIRED_NAMES = ['StartYear', 'WorkStopYear', 'ZielJahr', 'EndYear', 'RealReturn'];

export function missingNames(wb: Workbook): string[] {
  const missing = REQUIRED_NAMES.filter((n) => !wb.definedName(n));
  if (wb.definedName('WorkStopYear') && !inputCellForName('WorkStopYear', wb)) missing.push('WorkStopYear (führt zu keiner Eingabezelle)');
  return missing;
}

export function workStopYears(wb: Workbook, overrides: Map<number, Value>): { input: CellKey; years: number[] } | null {
  const input = inputCellForName('WorkStopYear', wb);
  if (!input) return null;
  const base = new Calculation(wb, overrides);
  const sv = base.named('StartYear');
  const start = sv !== undefined && numberOf(sv) !== null ? Math.trunc(numberOf(sv)!) : new Date().getFullYear();
  const tv = base.named('ZielJahr');
  const target = tv !== undefined && numberOf(tv) !== null ? Math.trunc(numberOf(tv)!) : start + 30;
  if (target <= start) return null;
  const years: number[] = [];
  for (let y = start + 1; y <= Math.min(start + 25, target); y++) years.push(y);
  return { input, years };
}

export function probabilityValue(v: Value): number | null {
  if (typeof v === 'number') return v > 1 ? v / 100 : v;
  if (typeof v === 'string') return parseNumber(v.replaceAll(' ', ''));
  return null;
}

export function successProbabilityCell(blocks: ReportBlock[]): string | null {
  for (const b of blocks) {
    if (b.type !== 'tiles') continue;
    const t = b.tiles.find((x) => x.label.toLowerCase().includes('erfolgswahrscheinlichkeit'));
    if (t) return t.value.key;
  }
  return null;
}

export interface WorkStopCandidate { year: number; metrics: PlanMetrics; probability: number | null }

export function workStopCandidate(wb: Workbook, overrides: Map<number, Value>, input: CellKey, year: number, probabilityCell: string | null): WorkStopCandidate {
  const changed = new Map(overrides);
  changed.set(numKey(input.sheet, input.row, input.column), year);
  const calc = new Calculation(wb, changed);
  const metrics = computeMetrics(calc);
  let probability: number | null = null;
  if (probabilityCell) {
    const [s, r, c] = probabilityCell.split(':').map(Number);
    probability = probabilityValue(calc.value(s, r, c));
  }
  return { year, metrics, probability };
}

export function pensionStartInputs(items: InputItem[]): InputItem[] {
  return items.filter((i) => {
    if (i.control.type !== 'choice' || i.control.options.length !== 2) return false;
    const l = i.label.toLowerCase();
    return l.includes('rente') && (l.includes('beginn') || l.includes('start')) && i.control.options.every((o) => o.includes('6'));
  }).slice(0, 3);
}

export interface ChoiceOutcome { id: string; choices: [string, string][]; metrics: PlanMetrics }

export function pensionCombinations(wb: Workbook, items: InputItem[], overrides: Map<number, Value>): ChoiceOutcome[] {
  const inputs = pensionStartInputs(items);
  if (!inputs.length) return [];
  let combos: [InputItem, string][][] = [[]];
  for (const input of inputs) {
    if (input.control.type !== 'choice') continue;
    const options = input.control.options;
    combos = combos.flatMap((partial) => options.map((o) => [...partial, [input, o] as [InputItem, string]]));
  }
  return combos.map((combo) => {
    const changed = new Map(overrides);
    for (const [input, option] of combo) changed.set(numKey(input.key.sheet, input.key.row, input.key.column), option);
    const calc = new Calculation(wb, changed);
    return { id: combo.map((c) => c[1]).join('|'), choices: combo.map(([i, o]) => [i.label, o] as [string, string]), metrics: computeMetrics(calc) };
  });
}

export function stressTest(wb: Workbook, overrides: Map<number, Value>, startYear: number, years: number, crashReturn: number): { base: PlanMetrics; stressed: PlanMetrics } | null {
  const rr = wb.definedName('RealReturn')?.area;
  const sim = wb.sheetIndex('Simulation');
  if (!rr || sim === null) return null;
  const base = new Calculation(wb, overrides);
  const table = buildYearTable(base);
  if (!table) return null;
  const rows = new Set(table.rows.filter((r) => r.year >= startYear && r.year < startYear + years).map((r) => r.sheetRow));
  const rule: ContextualOverride = { target: { sheet: rr.sheet, row: rr.top, column: rr.left }, contextSheet: sim, contextRows: rows, value: crashReturn };
  const stressed = new Calculation(wb, overrides, [rule]);
  return { base: computeMetrics(base, table), stressed: computeMetrics(stressed) };
}

export { a1 };
