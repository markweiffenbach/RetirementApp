// „Wie entsteht der Wert?“ – zu einer Zelle die Formel und die Zellen, aus denen sie rechnet, mit aktuellen Werten.
import type { Calculation } from './calc';
import { Expr, K, Target } from './formula';
import { Area, CK, CellKey, Sheet, Workbook, areaColumns, areaRows, keyString } from './model';
import { formatNumber } from './numfmt';
import type { InputItem } from './plan';
import { isEditable } from './plan';
import { concatText, numberOf } from './values';
import { a1 } from './xlsx';

export interface TraceReference {
  /** Zelle, zu der man weitergehen kann; null bei Bereichen. */
  key: string | null;
  address: string; label: string; text: string;
  kind: 'input' | 'formula' | 'constant' | 'area';
}
export interface Trace {
  key: string; address: string; label: string; text: string;
  /** Lesbare Formel mit deutschen Funktionsnamen; null bei festen Werten. */
  formula: string | null;
  /** Eingabe, die sich in der App verstellen lässt. */
  input: boolean;
  hint: string;
  references: TraceReference[];
}

interface Ctx { sheet: number; row: number; column: number }
/** Bereiche bis zu dieser Größe werden als einzelne Zellen aufgeführt, größere zusammengefasst. */
const EXPAND_LIMIT = 12;

const single = (sheet: number, row: number, column: number): Area => ({ sheet, top: row, left: column, bottom: row, right: column });

export function traceCell(key: CellKey, calc: Calculation, inputs: InputItem[]): Trace {
  const wb = calc.workbook;
  const names = new Labels(calc, inputs);
  const cell = wb.sheets[key.sheet]?.cell(key.row, key.column);
  // Teil einer Matrixformel: die Formel steht in der ersten Zelle
  const at: Ctx = cell?.kind === CK.Spill ? { sheet: key.sheet, row: cell.mr, column: cell.mc } : key;
  const source = cell?.kind === CK.Spill ? wb.sheets[key.sheet].cell(cell.mr, cell.mc) : cell;
  // Geänderte Eingaben ersetzen die Zelle: dann zählt der neue Wert, nicht die Formel
  const compiled = source && source.kind !== CK.Const ? wb.formulas[source.f] : undefined;
  const references: TraceReference[] = [];
  if (compiled) {
    const seen = new Set<string>();
    const add = (area: Area) => {
      const id = `${area.sheet}:${area.top}:${area.left}:${area.bottom}:${area.right}`;
      if (!seen.has(id)) { seen.add(id); references.push(names.reference(area)); }
    };
    for (const area of areasIn(compiled.expr, at, calc)) {
      if (areaRows(area) * areaColumns(area) > EXPAND_LIMIT) { add(area); continue; }
      for (let r = area.top; r <= area.bottom; r++) for (let c = area.left; c <= area.right; c++) add(single(area.sheet, r, c));
    }
  }
  const input = inputs.find((i) => i.id === keyString(key));
  return {
    key: keyString(key), address: names.address(single(key.sheet, key.row, key.column)), label: names.label(key), text: names.text(key),
    formula: compiled ? '=' + printFormula(compiled.expr, at, calc) : null,
    input: !!input && isEditable(input), hint: input?.hint ?? '', references,
  };
}

/** Alle Bezüge eines Ausdrucks in der Reihenfolge, in der sie vorkommen. */
function areasIn(e: Expr, ctx: Ctx, calc: Calculation): Area[] {
  const out: Area[] = [];
  const visit = (x: Expr): void => {
    switch (x.k) {
      case K.Cell: { const [s, r, c] = calc.resolve(x.t, ctx); out.push(single(s, r, c)); break; }
      case K.Area: {
        // Ganze Spalten („A:A“) auf den belegten Teil des Blatts begrenzen
        const a = calc.area(x.a, x.b, ctx), sheet = calc.workbook.sheets[a.sheet];
        if (sheet) out.push({ ...a, bottom: Math.max(a.top, Math.min(a.bottom, sheet.rowCount)), right: Math.max(a.left, Math.min(a.right, sheet.columnCount)) });
        break;
      }
      case K.Unary: visit(x.x); break;
      case K.Binary: visit(x.l); visit(x.r); break;
      case K.Call: case K.UnknownFunc: x.args.forEach(visit); break;
      case K.Let: x.values.forEach(visit); visit(x.body); break;
      case K.ArrayLit: x.items.forEach(visit); break;
    }
  };
  visit(e);
  return out;
}

/** Beschriftungen: Eingabe, benannter Bereich, Spaltenkopf + Jahr oder der Text links daneben. */
class Labels {
  private wb: Workbook;
  constructor(private calc: Calculation, private inputs: InputItem[]) { this.wb = calc.workbook; }

  address(a: Area): string {
    const from = a1(a.top, a.left), to = a1(a.bottom, a.right);
    return `${this.wb.sheets[a.sheet]?.name ?? '?'}!${from === to ? from : `${from}:${to}`}`;
  }

  text(k: CellKey): string {
    if (!this.wb.sheets[k.sheet]) return '#BEZUG!';
    return this.calc.displayText(k.sheet, k.row, k.column) || '(leer)';
  }

  label(k: CellKey): string {
    const input = this.inputs.find((i) => i.id === keyString(k));
    if (input) return input.label;
    const sheet = this.wb.sheets[k.sheet];
    if (!sheet) return '';
    const head = yearHeader(sheet);
    if (head && k.row > head.row) {
      const title = concatText(sheet.cell(head.row, k.column)?.cached ?? null).trim();
      const year = numberOf(this.calc.value(k.sheet, k.row, head.column));
      if (title) return year === null || k.column === head.column ? title : `${title} · ${Math.trunc(year)}`;
    }
    for (let c = k.column - 1; c >= 1; c--) {
      const cell = sheet.cell(k.row, c);
      const t = cell && cell.kind === CK.Const && typeof cell.value === 'string' ? cell.value.trim() : '';
      if (t) return t;
    }
    return this.wb.names.find((n) => n.area && n.area.sheet === k.sheet && n.area.top === k.row && n.area.left === k.column
      && areaRows(n.area) * areaColumns(n.area) === 1)?.name ?? '';
  }

  reference(a: Area): TraceReference {
    const key = { sheet: a.sheet, row: a.top, column: a.left };
    if (areaRows(a) * areaColumns(a) === 1) {
      const cell = this.wb.sheets[a.sheet]?.cell(a.top, a.left);
      const input = this.inputs.find((i) => i.id === keyString(key));
      return { key: keyString(key), address: this.address(a), label: this.label(key), text: this.text(key),
        kind: input && isEditable(input) ? 'input' : cell && cell.kind !== CK.Const ? 'formula' : 'constant' };
    }
    let sum = 0, count = 0;
    for (let r = a.top; r <= a.bottom; r++) for (let c = a.left; c <= a.right; c++) {
      const v = this.calc.value(a.sheet, r, c);
      if (typeof v === 'number') { sum += v; count++; }
    }
    // Spaltenkopf der Jahrestabelle bzw. Beschriftung der ersten Zelle, ohne Jahr
    const label = this.label(key).replace(/ · \d{4}$/, '');
    return { key: null, address: this.address(a), label: label || 'Bereich', kind: 'area',
      text: count ? `${count} Zahlen, Summe ${formatNumber(sum, Math.abs(sum) < 100 ? '#,##0.00' : '#,##0')}` : 'keine Zahlen' };
  }
}

function yearHeader(sheet: Sheet): { row: number; column: number } | null {
  for (let r = 1; r <= Math.min(10, sheet.rowCount); r++) for (let c = 1; c <= Math.min(30, sheet.columnCount); c++) {
    const v = sheet.cell(r, c)?.cached;
    if (typeof v === 'string' && v.trim().toLowerCase() === 'jahr') return { row: r, column: c };
  }
  return null;
}

// ---------- Formel als Text ----------

const GERMAN: Record<string, string> = {
  IF: 'WENN', IFS: 'WENNS', IFERROR: 'WENNFEHLER', IFNA: 'WENNNV', AND: 'UND', OR: 'ODER', NOT: 'NICHT', XOR: 'XODER', CHOOSE: 'WAHL',
  SUM: 'SUMME', SUMPRODUCT: 'SUMMENPRODUKT', SUMIF: 'SUMMEWENN', SUMIFS: 'SUMMEWENNS', COUNT: 'ANZAHL', COUNTA: 'ANZAHL2',
  COUNTBLANK: 'ANZAHLLEEREZELLEN', COUNTIF: 'ZÄHLENWENN', COUNTIFS: 'ZÄHLENWENNS', MINIFS: 'MINWENNS', MAXIFS: 'MAXWENNS',
  AVERAGE: 'MITTELWERT', AVERAGEIF: 'MITTELWERTWENN', PERCENTILE: 'QUANTIL', 'PERCENTILE.INC': 'QUANTIL.INKL', STDEV: 'STABW',
  'STDEV.S': 'STABW.S', LARGE: 'KGRÖSSTE', SMALL: 'KKLEINSTE', SQRT: 'WURZEL', ROUND: 'RUNDEN', ROUNDUP: 'AUFRUNDEN',
  ROUNDDOWN: 'ABRUNDEN', INT: 'GANZZAHL', TRUNC: 'KÜRZEN', MOD: 'REST', POWER: 'POTENZ', SIGN: 'VORZEICHEN', CEILING: 'OBERGRENZE',
  FLOOR: 'UNTERGRENZE', MATCH: 'VERGLEICH', VLOOKUP: 'SVERWEIS', HLOOKUP: 'WVERWEIS', ROW: 'ZEILE', ROWS: 'ZEILEN', COLUMN: 'SPALTE',
  COLUMNS: 'SPALTEN', TRANSPOSE: 'MTRANS', ISNUMBER: 'ISTZAHL', ISTEXT: 'ISTTEXT', ISBLANK: 'ISTLEER', ISERROR: 'ISTFEHLER', ISNA: 'ISTNV',
  NA: 'NV', DATE: 'DATUM', YEAR: 'JAHR', MONTH: 'MONAT', DAY: 'TAG', EDATE: 'EDATUM', EOMONTH: 'MONATSENDE', VALUE: 'WERT', LEFT: 'LINKS',
  RIGHT: 'RECHTS', MID: 'TEIL', LEN: 'LÄNGE', UPPER: 'GROSS', LOWER: 'KLEIN', TRIM: 'GLÄTTEN', FIXED: 'FEST', CONCATENATE: 'VERKETTEN',
  CONCAT: 'TEXTKETTE', TEXTJOIN: 'TEXTVERKETTEN', REPT: 'WIEDERHOLEN', TRUE: 'WAHR', FALSE: 'FALSCH', NORMSINV: 'STANDNORMINV',
};
const RANK: Record<string, number> = { '=': 1, '<>': 1, '<': 1, '>': 1, '<=': 1, '>=': 1, '&': 2, '+': 3, '-': 3, '*': 4, '/': 4, '^': 5 };

export function printFormula(e: Expr, ctx: Ctx, calc: Calculation): string {
  const ref = (a: Target, b: Target) => {
    const x = calc.resolve(a, ctx), y = calc.resolve(b, ctx);
    const from = a1(x[1], x[2]), to = a1(y[1], y[2]);
    const text = from === to ? from : `${from}:${to}`;
    if (x[0] === ctx.sheet) return text;
    const name = calc.workbook.sheets[x[0]]?.name ?? '?';
    return `${/^[\p{L}\p{N}_]+$/u.test(name) ? name : `'${name}'`}!${text}`;
  };
  const p = (x: Expr): string => {
    switch (x.k) {
      case K.Num: case K.Bool: return concatText(x.v);
      case K.Str: return `"${x.v.replaceAll('"', '""')}"`;
      case K.Err: return x.v.code;
      case K.Missing: return '';
      case K.Cell: return ref(x.t, x.t);
      case K.Area: return ref(x.a, x.b);
      case K.Local: return `x${x.slot + 1}`;
      case K.UnknownName: return x.name;
      case K.Unary: { const inner = x.x.k === K.Binary ? `(${p(x.x)})` : p(x.x); return x.op === '%' ? `${inner}%` : x.op + inner; }
      case K.Binary: {
        // Klammern nur, wo sie nötig sind (gleicher Rang rechts: 5−(3−1))
        const rank = RANK[x.op] ?? 0;
        const wrap = (y: Expr, right: boolean) => (y.k === K.Binary && ((RANK[y.op] ?? 0) < rank || right && (RANK[y.op] ?? 0) === rank) ? `(${p(y)})` : p(y));
        return `${wrap(x.l, false)}${x.op}${wrap(x.r, true)}`;
      }
      case K.Call: case K.UnknownFunc: return `${GERMAN[x.f] ?? x.f}(${x.args.map(p).join('; ')})`;
      case K.Let: return `LET(${[...x.slots.flatMap((s, i) => [`x${s + 1}`, p(x.values[i])]), p(x.body)].join('; ')})`;
      case K.ArrayLit: return `{${Array.from({ length: x.rows }, (_, r) => x.items.slice(r * x.columns, (r + 1) * x.columns).map(p).join('\\')).join('; ')}}`;
    }
  };
  return p(e);
}
