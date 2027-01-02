// Liest eine .xlsx-Datei vollständig ein und übersetzt alle Formeln.
import { Compiled, Expr, FormulaParser, K, relativeKey } from './formula';
import {
  Area, CK, Cell, CellStyle, ChartSpec, ChartSpecSeries, Dash, DefinedName, STANDARD_STYLE, SeriesKind, Sheet, Validation,
  Workbook, areaColumns, areaRows, makeArea,
} from './model';
import { builtInFormat } from './numfmt';
import { ERR, Value, errFromCode, parseNumber } from './values';
import { RawCell, RawValidation, XLSXPackage, XNode, parseAddress, parseSheet, parseXML } from './xlsx';

export type Progress = (message: string) => void;

export async function loadWorkbook(bytes: Uint8Array, progress: Progress = () => {}): Promise<Workbook> {
  const pkg = await XLSXPackage.open(bytes);
  if (!pkg.sheetNames.length) throw new Error('Die Excel-Datei enthält keine Tabellenblätter.');
  let styles: CellStyle[] = [STANDARD_STYLE];
  try { styles = await readStyles(pkg); } catch { /* Standard */ }

  const sheetNames = pkg.sheetNames;
  const sheetIndex = (name: string): number | null => {
    let i = sheetNames.indexOf(name);
    if (i < 0) i = sheetNames.findIndex((s) => s.toLowerCase() === name.toLowerCase());
    return i < 0 ? null : i;
  };

  const raw: { cells: RawCell[]; validations: RawValidation[] }[] = [];
  for (const name of sheetNames) {
    progress(`Lese Blatt „${name}“ …`);
    raw.push(parseSheet(await pkg.sheetData(name)));
  }

  // Benannte Bereiche
  const nameParser = new FormulaParser(sheetIndex, () => null);
  const names: DefinedName[] = [];
  const nameExprs = new Map<string, Expr>();
  for (const { name, text } of pkg.definedNameTexts) {
    let compiled: Compiled;
    try { compiled = nameParser.parse(text, 1, 1); } catch { continue; }
    const e = compiled.expr;
    if (e.k === K.Cell && e.t.sheet >= 0) {
      nameExprs.set(name.toUpperCase(), { k: K.Cell, t: { sheet: e.t.sheet, row: e.t.row, column: e.t.column, ra: true, ca: true } });
      names.push({ name, area: makeArea(e.t.sheet, e.t.row, e.t.column, e.t.row, e.t.column), constant: null });
    } else if (e.k === K.Area && e.a.sheet >= 0) {
      const endSheet = e.b.sheet < 0 ? e.a.sheet : e.b.sheet;
      nameExprs.set(name.toUpperCase(), {
        k: K.Area,
        a: { sheet: e.a.sheet, row: e.a.row, column: e.a.column, ra: true, ca: true },
        b: { sheet: endSheet, row: e.b.row, column: e.b.column, ra: true, ca: true },
      });
      names.push({ name, area: makeArea(e.a.sheet, e.a.row, e.a.column, e.b.row, e.b.column), constant: null });
    } else if (e.k === K.Num || e.k === K.Str) {
      nameExprs.set(name.toUpperCase(), e);
      names.push({ name, area: null, constant: e.v });
    }
  }

  progress('Übersetze Formeln …');
  const parser = new FormulaParser(sheetIndex, (n) => nameExprs.get(n.toUpperCase()) ?? null);
  const formulas: Compiled[] = [];
  const formulaTexts: string[] = [];
  const index = new Map<string, number>();
  const compile = (text: string, row: number, column: number): number => {
    const key = relativeKey(text, row, column);
    const existing = index.get(key);
    if (existing !== undefined) return existing;
    let compiled: Compiled;
    try { compiled = parser.parse(text, row, column); } catch { compiled = { expr: { k: K.Err, v: ERR.name }, localCount: 0 }; }
    formulas.push(compiled);
    formulaTexts.push(text);
    index.set(key, formulas.length - 1);
    return formulas.length - 1;
  };

  const sheets: Sheet[] = [];
  raw.forEach((sheetRaw, sheetNumber) => {
    const masters = new Map<string, number>();
    const cells: Cell[] = [];
    const spills: { area: Area; row: number; column: number }[] = [];
    for (const d of sheetRaw.cells) {
      const cached = cachedValue(d, pkg.sharedStrings);
      const cell: Cell = { row: d.row, column: d.column, kind: CK.Const, f: -1, mr: 0, mc: 0, value: cached,
        style: d.style >= 0 && d.style < styles.length ? d.style : 0, cached };
      if (d.kind === 'normal') {
        if (d.formula) { cell.kind = CK.Formula; cell.f = compile(d.formula, d.row, d.column); }
      } else if (d.kind === 'shared') {
        if (d.formula) {
          const id = compile(d.formula, d.row, d.column);
          masters.set(d.si, id);
          cell.kind = CK.Formula; cell.f = id;
        } else if (masters.has(d.si)) {
          cell.kind = CK.Formula; cell.f = masters.get(d.si)!;
        }
      } else if (d.kind === 'array') {
        if (d.formula) {
          const id = compile(d.formula, d.row, d.column);
          const area = parseArea(d.ref, sheetNumber) ?? makeArea(sheetNumber, d.row, d.column, d.row, d.column);
          cell.kind = CK.ArrayFormula; cell.f = id;
          if (areaRows(area) > 1 || areaColumns(area) > 1) spills.push({ area, row: d.row, column: d.column });
        }
      }
      if (cell.kind !== CK.Const) cell.value = null;
      cells.push(cell);
    }
    if (spills.length) {
      const lookup = new Map<number, number>();
      cells.forEach((c, i) => lookup.set(c.row * 65536 + c.column, i));
      for (const s of spills) {
        for (let r = s.area.top; r <= s.area.bottom; r++) for (let c = s.area.left; c <= s.area.right; c++) {
          if (r === s.row && c === s.column) continue;
          const i = lookup.get(r * 65536 + c);
          if (i !== undefined) {
            if (cells[i].kind === CK.Const) { cells[i].kind = CK.Spill; cells[i].mr = s.row; cells[i].mc = s.column; cells[i].value = null; }
          } else {
            cells.push({ row: r, column: c, kind: CK.Spill, f: -1, mr: s.row, mc: s.column, value: null, style: 0, cached: null });
          }
        }
      }
    }
    const validations = sheetRaw.validations.map((v) => makeValidation(v, sheetNumber)).filter((v): v is Validation => !!v);
    sheets.push(new Sheet(sheetNames[sheetNumber], cells, validations));
  });

  progress('Lese Diagramme …');
  const charts = await readCharts(pkg, sheetIndex);
  return new Workbook(sheets, formulas, formulaTexts, names, styles, charts, Date.now());
}

function cachedValue(d: RawCell, shared: string[]): Value {
  switch (d.type) {
    case 's': {
      const i = parseInt((d.value ?? '').trim(), 10);
      return i >= 0 && i < shared.length ? shared[i] : null;
    }
    case 'str': return d.value ?? '';
    case 'inlineStr': return d.inlineText ?? d.value ?? '';
    case 'b': return (d.value ?? '').trim() === '1';
    case 'e': return errFromCode(d.value ?? '#VALUE!');
  }
  const t = (d.value ?? '').trim();
  if (!t) return null;
  const n = Number(t);
  return isNaN(n) && t.toLowerCase() !== 'nan' ? null : n;
}

export function parseArea(text: string, sheet: number): Area | null {
  const parts = text.replaceAll('$', '').split(':');
  const start = parts[0] ? parseAddress(parts[0]) : null;
  if (!start) return null;
  const end = parts.length > 1 ? parseAddress(parts[1]) ?? start : start;
  return makeArea(sheet, start.row, start.column, end.row, end.column);
}

function makeValidation(r: RawValidation, sheet: number): Validation | null {
  const areas = r.sqref.split(' ').filter(Boolean).map((s) => parseArea(s, sheet)).filter((a): a is Area => !!a);
  if (!areas.length) return null;
  if (r.type === 'list') {
    let options: string[] = [];
    const f = r.formula1?.trim();
    if (f && f.startsWith('"')) options = splitListOptions(f.slice(1, f.endsWith('"') ? -1 : undefined));
    return { kind: 'list', options, minimum: null, maximum: null, prompt: r.prompt, areas };
  }
  if (r.type === 'decimal' || r.type === 'whole' || r.type === 'date') {
    return { kind: r.type, options: [], minimum: r.formula1 ? parseNumber(r.formula1) : null,
      maximum: r.formula2 ? parseNumber(r.formula2) : null, prompt: r.prompt, areas };
  }
  return { kind: 'other', options: [], minimum: null, maximum: null, prompt: r.prompt, areas };
}

export function splitListOptions(text: string): string[] {
  const out: string[] = [];
  let cur = '', depth = 0;
  for (const ch of text) {
    if (ch === '(' || ch === '[') { depth++; cur += ch; }
    else if (ch === ')' || ch === ']') { depth = Math.max(0, depth - 1); cur += ch; }
    else if (ch === ',' && depth === 0) { out.push(cur.trim()); cur = ''; }
    else cur += ch;
  }
  out.push(cur.trim());
  return out.filter(Boolean);
}

async function readStyles(pkg: XLSXPackage): Promise<CellStyle[]> {
  const data = await pkg.part('xl/styles.xml');
  if (!data) return [STANDARD_STYLE];
  const root = parseXML(data);
  const custom = new Map<number, string>();
  for (const f of root.child('numFmts')?.all('numFmt') ?? []) {
    const id = parseInt(f.attr('numFmtId') ?? '', 10), code = f.attr('formatCode');
    if (!isNaN(id) && code !== undefined) custom.set(id, code);
  }
  const flag = (n: XNode | undefined) => (n ? n.attr('val') !== '0' && n.attr('val') !== 'false' : false);
  const fonts = (root.child('fonts')?.all('font') ?? []).map((font) => ({
    bold: flag(font.child('b')), italic: flag(font.child('i')),
    size: parseFloat(font.child('sz')?.attr('val') ?? '') || 10,
  }));
  const xfs = root.child('cellXfs')?.all('xf') ?? [];
  if (!xfs.length) return [STANDARD_STYLE];
  return xfs.map((xf) => {
    const id = parseInt(xf.attr('numFmtId') ?? '0', 10) || 0;
    const fontId = parseInt(xf.attr('fontId') ?? '', 10);
    const font = fontId >= 0 && fontId < fonts.length ? fonts[fontId] : undefined;
    return { numberFormat: custom.get(id) ?? builtInFormat(id), bold: font?.bold ?? false, fontSize: font?.size ?? 10, italic: font?.italic ?? false };
  });
}

// ---------- Diagramme ----------

const PALETTE = ['1F77B4', 'D62728', '2CA02C', 'FF7F0E', '9467BD', '8C564B', 'E377C2', '7F7F7F'];

async function readCharts(pkg: XLSXPackage, sheetIndex: (n: string) => number | null): Promise<ChartSpec[]> {
  const result: ChartSpec[] = [];
  for (const sheetName of pkg.sheetNames) {
    for (const placed of await pkg.charts(sheetName)) {
      try {
        const data = await pkg.part(placed.path);
        if (!data) continue;
        const spec = parseChart(parseXML(data), placed.path, sheetName,
          placed.row === Infinity ? Infinity : placed.row + 1, placed.column === Infinity ? Infinity : placed.column + 1, sheetIndex);
        if (spec) result.push(spec);
      } catch { /* Diagramm überspringen */ }
    }
  }
  return result;
}

function parseChart(root: XNode, id: string, sheet: string, anchorRow: number, anchorColumn: number,
  sheetIndex: (n: string) => number | null): ChartSpec | null {
  const chart = root.child('chart') ?? root.descendants('chart')[0];
  const plot = chart?.child('plotArea');
  if (!chart || !plot) return null;
  const secondaryIds = new Set<string>();
  let primaryAxis: XNode | undefined, secondaryAxis: XNode | undefined;
  for (const axis of plot.all('valAx')) {
    const pos = axis.child('axPos')?.attr('val');
    if (pos === 'b' || pos === 't') continue;
    if (pos === 'r') {
      const aid = axis.child('axId')?.attr('val');
      if (aid) secondaryIds.add(aid);
      secondaryAxis = secondaryAxis ?? axis;
    } else primaryAxis = primaryAxis ?? axis;
  }
  const isCat = (n: XNode) => n.name === 'catAx' || n.name === 'dateAx';
  const categoryAxis = plot.children.find((n) => isCat(n) && n.child('title')) ?? plot.children.find(isCat);

  const series: ChartSpecSeries[] = [];
  let stacked = false;
  for (const group of plot.children) {
    let kind: SeriesKind;
    if (['lineChart', 'line3DChart', 'scatterChart', 'stockChart', 'radarChart'].includes(group.name)) kind = 'line';
    else if (['barChart', 'bar3DChart'].includes(group.name)) kind = 'bar';
    else if (['areaChart', 'area3DChart'].includes(group.name)) kind = 'area';
    else continue;
    const grouping = group.child('grouping')?.attr('val');
    if (kind === 'bar' && grouping) stacked = stacked || grouping.toLowerCase().includes('stacked');
    const axes = group.all('axId').map((a) => a.attr('val')).filter(Boolean) as string[];
    const onSecondary = axes.some((a) => secondaryIds.has(a));
    for (const node of group.all('ser')) {
      const s = parseSeries(node, series.length, kind, onSecondary, sheetIndex);
      if (s) series.push(s);
    }
  }
  if (!series.length) return null;
  return {
    id, sheet, anchorRow, anchorColumn,
    title: titleText(chart.child('title')),
    xAxisTitle: titleText(categoryAxis?.child('title')),
    yAxisTitle: titleText(primaryAxis?.child('title')),
    secondaryAxisTitle: titleText(secondaryAxis?.child('title')),
    stackedBars: stacked, series,
  };
}

function refArea(formula: string | undefined, sheetIndex: (n: string) => number | null): Area | null {
  if (!formula) return null;
  try {
    const e = new FormulaParser(sheetIndex, () => null).parse(formula, 1, 1).expr;
    if (e.k === K.Cell && e.t.sheet >= 0) return makeArea(e.t.sheet, e.t.row, e.t.column, e.t.row, e.t.column);
    if (e.k === K.Area && e.a.sheet >= 0) return makeArea(e.a.sheet, e.a.row, e.a.column, e.b.row, e.b.column);
  } catch { /* kein Bezug */ }
  return null;
}

function parseSeries(node: XNode, index: number, kind: SeriesKind, secondary: boolean, sheetIndex: (n: string) => number | null): ChartSpecSeries | null {
  const valueNode = node.child('val') ?? node.child('yVal');
  const categoryNode = node.child('cat') ?? node.child('xVal');
  const values = refArea(valueNode?.descendants('f')[0]?.text, sheetIndex);
  if (!values) return null;
  const categories = refArea(categoryNode?.descendants('f')[0]?.text, sheetIndex);
  let literal: string | null = null, nameCell: Area | null = null;
  const tx = node.child('tx');
  if (tx) {
    nameCell = refArea(tx.descendants('f')[0]?.text, sheetIndex);
    const v = tx.descendants('v')[0]?.text;
    if (v) literal = v;
  }
  const shape = node.child('spPr');
  const line = shape?.child('ln');
  const lineColor = line?.child('solidFill')?.descendants('srgbClr')[0]?.attr('val');
  const fillColor = shape?.child('solidFill')?.descendants('srgbClr')[0]?.attr('val');
  const color = (kind === 'line' ? lineColor ?? fillColor : fillColor ?? lineColor) ?? PALETTE[index % PALETTE.length];
  const widthEMU = parseFloat(line?.attr('w') ?? '') || 19050;
  let dash: Dash = 'solid';
  const pd = line?.descendants('prstDash')[0]?.attr('val') ?? 'solid';
  if (['dash', 'sysDash', 'lgDash'].includes(pd)) dash = 'dashed';
  else if (['dot', 'sysDot'].includes(pd)) dash = 'dotted';
  else if (['dashDot', 'lgDashDot', 'lgDashDotDot', 'sysDashDot', 'sysDashDotDot'].includes(pd)) dash = 'dashDot';
  return { index, literalName: literal, nameCell, values, categories, kind, colorHex: color.toUpperCase(),
    lineWidth: Math.max(1, widthEMU / 12700), dash, secondaryAxis: secondary };
}

function titleText(title: XNode | undefined): string {
  if (!title) return '';
  return title.descendants('t').map((t) => t.text).join('').trim();
}
