// Rechnet die Formeln einer Arbeitsmappe aus – bei Bedarf mit geänderten Eingaben.
import { Expr, K, Target } from './formula';
import { Area, CK, Cell, CellKey, Workbook, areaColumns, areaRows, makeArea } from './model';
import { dateComponents, displayValue, formatNumber, serialDate } from './numfmt';
import {
  ERR, FErr, Matrix, Value, concatText, errFromCode, formatG, isArr, isErr, numberOf, parseNumber, scalar, toBool, toNumber,
} from './values';

export const numKey = (sheet: number, row: number, column: number) => (sheet * 1048577 + row) * 16385 + column;

export interface ContextualOverride { target: CellKey; contextSheet: number; contextRows: Set<number>; value: Value }

interface Ctx { sheet: number; row: number; column: number }

/** Wird geworfen, wenn die Rechenkette zu tief wird; die Zelle wird dann zuerst separat berechnet. */
class Defer { constructor(readonly sheet: number, readonly row: number, readonly column: number) {} }



type Operand = { ref: Area } | { value: Value };

export class Calculation {
  readonly overrides: Map<number, Value>;
  private contextual: Map<number, ContextualOverride[]>;
  private memo: (Value | undefined)[][];
  private busy: Uint8Array[];
  private arrayResults = new Map<number, Matrix>();
  private rangeCache = new Map<string, Matrix>();
  private depth = 0;
  /** Höchste Verschachtelung von Zellberechnungen; sinkt automatisch, wenn der Stack knapp wird. */
  static maxDepth = 120;
  evaluatedCells = 0;

  constructor(readonly workbook: Workbook, overrides?: Map<number, Value>, contextual: ContextualOverride[] = []) {
    this.overrides = overrides ?? new Map();
    this.contextual = new Map();
    for (const rule of contextual) {
      const k = numKey(rule.target.sheet, rule.target.row, rule.target.column);
      const list = this.contextual.get(k) ?? [];
      list.push(rule);
      this.contextual.set(k, list);
    }
    this.memo = workbook.sheets.map((s) => new Array(s.rowCount * s.columnCount));
    this.busy = workbook.sheets.map((s) => new Uint8Array(s.rowCount * s.columnCount));
  }

  // ---------- Öffentliche Abfragen ----------

  /** Wert einer Zelle (berechnet, falls es eine Formel ist). */
  value(sheet: number, row: number, column: number): Value {
    if (this.depth > 0) return this.cellValue(sheet, row, column);
    // Oberste Ebene: zu tiefe Ketten werden schrittweise von unten aufgelöst
    const pending: Defer[] = [];
    for (;;) {
      try {
        if (pending.length) {
          const d = pending[pending.length - 1];
          this.cellValue(d.sheet, d.row, d.column);
          pending.pop();
          continue;
        }
        return this.cellValue(sheet, row, column);
      } catch (e) {
        if (e instanceof Defer) { this.depth = 0; pending.push(e); continue; }
        if (e instanceof RangeError && Calculation.maxDepth > 4) {
          // Stack zu klein (z. B. in einem Web Worker): flachere Ketten und neu versuchen
          this.depth = 0;
          Calculation.maxDepth = Math.max(4, Math.floor(Calculation.maxDepth / 2));
          continue;
        }
        this.depth = 0;
        throw e;
      }
    }
  }

  valueAt(key: CellKey): Value { return this.value(key.sheet, key.row, key.column); }

  valueIn(sheetName: string, address: string): Value {
    const s = this.workbook.sheetIndex(sheetName);
    const m = /^([A-Z]+)(\d+)$/i.exec(address);
    if (s === null || !m) return ERR.ref;
    let col = 0;
    for (const ch of m[1].toUpperCase()) col = col * 26 + ch.charCodeAt(0) - 64;
    return this.value(s, parseInt(m[2], 10), col);
  }

  /** Wert eines benannten Bereichs (bei Bereichen die obere linke Zelle). */
  named(name: string): Value | undefined {
    const d = this.workbook.definedName(name);
    if (!d) return undefined;
    if (d.area) return this.value(d.area.sheet, d.area.top, d.area.left);
    return d.constant ?? undefined;
  }

  displayText(sheet: number, row: number, column: number): string {
    const cell = this.workbook.sheets[sheet].cell(row, column);
    return displayValue(this.value(sheet, row, column), this.workbook.style(cell).numberFormat);
  }

  // ---------- Zellen ----------

  private cellValue(sheet: number, row: number, column: number): Value {
    if (this.overrides.size) {
      const o = this.overrides.get(numKey(sheet, row, column));
      if (o !== undefined) return o;
    }
    const model = this.workbook.sheets[sheet];
    if (!model) return ERR.ref;
    const slot = model.slot(row, column);
    if (slot < 0) return null;
    const cell = model.cellAtSlot(slot);
    if (!cell) return null;
    if (cell.kind === CK.Const) return cell.value;
    const memo = this.memo[sheet];
    const cached = memo[slot];
    if (cached !== undefined) return cached;
    const busy = this.busy[sheet];
    if (busy[slot]) return ERR.circular;
    if (this.depth >= Calculation.maxDepth) throw new Defer(sheet, row, column);
    busy[slot] = 1;
    this.depth++;
    let result: Value;
    try {
      result = this.compute(cell, sheet);
    } finally {
      this.depth--;
      busy[slot] = 0;
    }
    memo[slot] = result;
    this.evaluatedCells++;
    return result;
  }

  private compute(cell: Cell, sheet: number): Value {
    const ctx: Ctx = { sheet, row: cell.row, column: cell.column };
    switch (cell.kind) {
      case CK.Formula: return finalize(this.run(cell.f, ctx));
      case CK.ArrayFormula: {
        const result = this.run(cell.f, ctx);
        if (result instanceof Matrix) {
          this.arrayResults.set(numKey(sheet, cell.row, cell.column), result);
          return finalize(result.items[0] ?? null);
        }
        return finalize(result);
      }
      case CK.Spill: {
        const master = this.cellValue(sheet, cell.mr, cell.mc);
        const matrix = this.arrayResults.get(numKey(sheet, cell.mr, cell.mc));
        if (!matrix) return isErr(master) ? master : ERR.na;
        return finalize(matrix.broadcast(cell.row - cell.mr, cell.column - cell.mc));
      }
    }
    return cell.value;
  }

  private run(index: number, ctx: Ctx): Value {
    const f = this.workbook.formulas[index];
    if (!f) return ERR.ref;
    const locals: Value[] = new Array(f.localCount).fill(null);
    return this.evaluate(f.expr, ctx, locals);
  }

  // ---------- Ausdrücke ----------

  resolve(t: Target, ctx: Ctx): [number, number, number] {
    return [t.sheet < 0 ? ctx.sheet : t.sheet, t.ra ? t.row : ctx.row + t.row, t.ca ? t.column : ctx.column + t.column];
  }

  area(a: Target, b: Target, ctx: Ctx): Area {
    const x = this.resolve(a, ctx), y = this.resolve(b, ctx);
    return makeArea(x[0], x[1], x[2], y[1], y[2]);
  }

  evaluate(e: Expr, ctx: Ctx, locals: Value[]): Value {
    switch (e.k) {
      case K.Num: case K.Str: case K.Bool: case K.Err: return e.v;
      case K.Missing: return null;
      case K.Cell: {
        const [s, r, c] = this.resolve(e.t, ctx);
        return this.deref(s, r, c, ctx);
      }
      case K.Area: return this.materialize(this.area(e.a, e.b, ctx));
      case K.Local: return e.slot < locals.length ? locals[e.slot] : ERR.name;
      case K.UnknownName: return ERR.name;
      case K.Unary: {
        const v = this.evaluate(e.x, ctx, locals);
        const op = e.op;
        return mapValue(v, (item) => {
          const n = toNumber(item);
          if (n instanceof FErr) return n;
          if (op === '-') return -n;
          if (op === '%') return n / 100;
          return item === null ? 0 : (numberOf(item) !== null ? n : item);
        });
      }
      case K.Binary: {
        const l = this.evaluate(e.l, ctx, locals);
        const r = this.evaluate(e.r, ctx, locals);
        const op = e.op;
        return zipValues(l, r, (a, b) => binary(op, a, b));
      }
      case K.Call: return this.call(e.f, e.args, ctx, locals);
      case K.UnknownFunc: return ERR.name;
      case K.Let:
        for (let i = 0; i < e.slots.length; i++) {
          const v = this.evaluate(e.values[i], ctx, locals);
          if (e.slots[i] < locals.length) locals[e.slots[i]] = v;
        }
        return this.evaluate(e.body, ctx, locals);
      case K.ArrayLit:
        return new Matrix(e.rows, e.columns, e.items.map((x) => this.evaluate(x, ctx, locals)));
    }
  }

  operand(e: Expr, ctx: Ctx, locals: Value[]): Operand {
    if (e.k === K.Cell) {
      const [s, r, c] = this.resolve(e.t, ctx);
      return { ref: { sheet: s, top: r, left: c, bottom: r, right: c } };
    }
    if (e.k === K.Area) return { ref: this.area(e.a, e.b, ctx) };
    if (e.k === K.Call && e.f === 'INDEX') {
      const ref = this.indexReference(e.args, ctx, locals);
      if (ref) return { ref };
    }
    return { value: this.evaluate(e, ctx, locals) };
  }

  deref(sheet: number, row: number, column: number, ctx: Ctx): Value {
    if (this.contextual.size) {
      const rules = this.contextual.get(numKey(sheet, row, column));
      if (rules) for (const rule of rules) if (rule.contextSheet === ctx.sheet && rule.contextRows.has(ctx.row)) return rule.value;
    }
    return this.cellValue(sheet, row, column);
  }

  materialize(a: Area): Matrix {
    const rows = areaRows(a), cols = areaColumns(a), size = rows * cols;
    const key = size > 8 ? `${a.sheet}:${a.top}:${a.left}:${a.bottom}:${a.right}` : '';
    if (key) { const c = this.rangeCache.get(key); if (c) return c; }
    const items: Value[] = new Array(size);
    let i = 0;
    for (let r = a.top; r <= a.bottom; r++) for (let c = a.left; c <= a.right; c++) items[i++] = this.cellValue(a.sheet, r, c);
    const m = new Matrix(rows, cols, items);
    if (key) this.rangeCache.set(key, m);
    return m;
  }

  // ---------- Funktionen ----------

  call(f: string, args: Expr[], ctx: Ctx, locals: Value[]): Value {
    const arg = (i: number): Value => (i < args.length ? this.evaluate(args[i], ctx, locals) : null);
    const all = (): Value[] => args.map((a) => this.evaluate(a, ctx, locals));

    switch (f) {
      case 'IF': {
        if (!args.length) return ERR.value;
        const cond = arg(0);
        if (cond instanceof Matrix) {
          const t = args.length > 1 ? arg(1) : true;
          const fl = args.length > 2 ? arg(2) : false;
          const items: Value[] = [];
          for (let r = 0; r < cond.rows; r++) for (let c = 0; c < cond.columns; c++) {
            const b = toBool(cond.get(r, c));
            if (b instanceof FErr) { items.push(b); continue; }
            const chosen = b ? t : fl;
            items.push(chosen instanceof Matrix ? chosen.broadcast(r, c) : chosen);
          }
          return new Matrix(cond.rows, cond.columns, items);
        }
        const b = toBool(cond);
        if (b instanceof FErr) return b;
        if (b) return args.length > 1 ? missingAsZero(arg(1), args[1]) : true;
        return args.length > 2 ? missingAsZero(arg(2), args[2]) : false;
      }
      case 'IFS': {
        for (let i = 0; i + 1 < args.length; i += 2) {
          const b = toBool(arg(i));
          if (b instanceof FErr) return b;
          if (b) return arg(i + 1);
        }
        return ERR.na;
      }
      case 'IFERROR': case 'IFNA': {
        const v = arg(0);
        const onlyNA = f === 'IFNA';
        const caught = (x: Value) => x instanceof FErr && (!onlyNA || x === ERR.na);
        if (v instanceof Matrix) {
          if (!v.items.some(caught)) return v;
          const fb = arg(1);
          const items = v.items.map((x, i) => (caught(x) ? (fb instanceof Matrix ? fb.broadcast(Math.floor(i / v.columns), i % v.columns) : fb) : x));
          return new Matrix(v.rows, v.columns, items);
        }
        return caught(v) ? arg(1) : v;
      }
      case 'AND': case 'OR': case 'XOR': {
        let trues = 0, total = 0;
        for (const v of all()) {
          for (const item of flatten(v)) {
            if (item instanceof FErr) return item;
            if (typeof item === 'string' && !(v instanceof Matrix)) return ERR.value;
            const l = logical(item);
            if (l === null) continue;
            total++;
            if (l) trues++;
          }
        }
        if (!total) return ERR.value;
        if (f === 'AND') return trues === total;
        if (f === 'OR') return trues > 0;
        return trues % 2 === 1;
      }
      case 'NOT': return mapValue(arg(0), (x) => { const b = toBool(x); return b instanceof FErr ? b : !b; });
      case 'CHOOSE': {
        const n = toNumber(arg(0));
        if (n instanceof FErr) return ERR.value;
        const i = Math.trunc(n);
        if (i < 1 || i >= args.length) return ERR.value;
        return arg(i);
      }
      case 'SWITCH': {
        if (args.length < 3) return ERR.na;
        const subject = arg(0);
        let i = 1;
        for (; i + 1 < args.length; i += 2) if (compare(subject, arg(i)) === 0) return arg(i + 1);
        return i < args.length ? arg(i) : ERR.na;
      }
      case 'TRUE': return true;
      case 'FALSE': return false;
      case 'LET': return ERR.value;

      case 'SUM': case 'MAX': case 'MIN': case 'AVERAGE': case 'COUNT': case 'MEDIAN':
      case 'STDEV': case 'STDEV.S': case 'STDEVP': case 'STDEV.P': {
        const numbers: number[] = [];
        const values = all();
        for (let ai = 0; ai < args.length; ai++) {
          const value = values[ai];
          const fromRange = isRange(args[ai]) || value instanceof Matrix;
          for (const item of flatten(value)) {
            if (typeof item === 'number') numbers.push(item);
            else if (item instanceof FErr) { if (f === 'COUNT') continue; return item; }
            else if (typeof item === 'boolean') { if (!fromRange && f !== 'COUNT') numbers.push(item ? 1 : 0); }
            else if (typeof item === 'string') {
              if (!fromRange) {
                const n = parseNumber(item);
                if (n !== null) numbers.push(n);
                else if (f !== 'COUNT') return ERR.value;
              }
            }
          }
        }
        switch (f) {
          case 'SUM': { let s = 0; for (const n of numbers) s += n; return s; }
          case 'MAX': return numbers.length ? numbers.reduce((a, b) => (b > a ? b : a)) : 0;
          case 'MIN': return numbers.length ? numbers.reduce((a, b) => (b < a ? b : a)) : 0;
          case 'COUNT': return numbers.length;
          case 'AVERAGE': { if (!numbers.length) return ERR.div0; let s = 0; for (const n of numbers) s += n; return s / numbers.length; }
          case 'MEDIAN': { const p = percentile(numbers, 0.5); return p === null ? ERR.num : p; }
        }
        const population = f === 'STDEVP' || f === 'STDEV.P';
        if (numbers.length <= (population ? 0 : 1)) return ERR.div0;
        let sum = 0; for (const n of numbers) sum += n;
        const mean = sum / numbers.length;
        let sq = 0; for (const n of numbers) sq += (n - mean) * (n - mean);
        return Math.sqrt(sq / (numbers.length - (population ? 0 : 1)));
      }
      case 'COUNTA': return all().flatMap(flatten).filter((x) => x !== null).length;
      case 'COUNTBLANK': return flatten(arg(0)).filter((x) => x === null || x === '').length;
      case 'PERCENTILE': case 'PERCENTILE.INC': case 'QUARTILE': case 'LARGE': case 'SMALL': {
        const numbers = flatten(arg(0)).filter((x): x is number => typeof x === 'number');
        const k = toNumber(arg(1));
        if (k instanceof FErr) return ERR.value;
        if (f === 'QUARTILE') {
          if (k < 0 || k > 4) return ERR.num;
          const p = percentile(numbers, Math.floor(k) / 4);
          return p === null ? ERR.num : p;
        }
        if (f === 'LARGE' || f === 'SMALL') {
          const pos = Math.trunc(k);
          if (pos < 1 || pos > numbers.length) return ERR.num;
          const sorted = [...numbers].sort((a, b) => (f === 'LARGE' ? b - a : a - b));
          return sorted[pos - 1];
        }
        if (k < 0 || k > 1) return ERR.num;
        const p = percentile(numbers, k);
        return p === null ? ERR.num : p;
      }
      case 'SUMPRODUCT': {
        const arrays = all();
        if (!arrays.length) return ERR.value;
        const err = arrays.find((v) => v instanceof FErr);
        if (err) return err;
        const shapes = arrays.map(shape);
        if (!shapes.every((s) => s[0] === shapes[0][0] && s[1] === shapes[0][1])) return ERR.value;
        const flat = arrays.map(flatten);
        const count = flat[0].length;
        let total = 0;
        for (let i = 0; i < count; i++) {
          let product = 1;
          for (const a of flat) {
            const v = a[i];
            if (typeof v === 'number') product *= v;
            else if (v instanceof FErr) return v;
            else product = 0;
          }
          total += product;
        }
        return total;
      }
      case 'SUMIF': case 'COUNTIF': case 'AVERAGEIF': {
        const range = flatten(arg(0));
        const crit = new Criterion(arg(1));
        const sumRange = f === 'COUNTIF' ? range : (args.length > 2 ? flatten(arg(2)) : range);
        let total = 0, count = 0;
        range.forEach((item, i) => {
          if (!crit.matches(item)) return;
          count++;
          if (f !== 'COUNTIF' && i < sumRange.length && typeof sumRange[i] === 'number') total += sumRange[i] as number;
        });
        if (f === 'COUNTIF') return count;
        if (f === 'SUMIF') return total;
        return count === 0 ? ERR.div0 : total / count;
      }
      case 'SUMIFS': case 'COUNTIFS': case 'MINIFS': case 'MAXIFS': {
        const hasTarget = f !== 'COUNTIFS';
        const target = hasTarget ? flatten(arg(0)) : [];
        const pairs: [Value[], Criterion][] = [];
        for (let i = hasTarget ? 1 : 0; i + 1 < args.length; i += 2) pairs.push([flatten(arg(i)), new Criterion(arg(i + 1))]);
        const length = pairs.length ? pairs[0][0].length : (hasTarget ? target.length : null);
        if (length === null) return ERR.value;
        if (!pairs.every((p) => p[0].length === length) || (hasTarget && target.length !== length)) return ERR.value;
        let total = 0, count = 0;
        let best: number | null = null;
        for (let p = 0; p < length; p++) {
          if (!pairs.every(([vals, c]) => c.matches(vals[p]))) continue;
          count++;
          const t = target[p];
          if (!hasTarget || typeof t !== 'number') continue;
          total += t;
          if (f === 'MINIFS') best = best === null ? t : Math.min(best, t);
          if (f === 'MAXIFS') best = best === null ? t : Math.max(best, t);
        }
        if (f === 'COUNTIFS') return count;
        if (f === 'SUMIFS') return total;
        return best ?? 0;
      }

      case 'EXP': return numeric(arg(0), (x) => Math.exp(x));
      case 'LN': return numeric(arg(0), (x) => (x > 0 ? Math.log(x) : ERR.num));
      case 'LOG10': return numeric(arg(0), (x) => (x > 0 ? Math.log10(x) : ERR.num));
      case 'LOG': {
        const base = args.length > 1 ? arg(1) : 10;
        return zipValues(arg(0), base, (v, b) => {
          const x = toNumber(v), y = toNumber(b);
          if (x instanceof FErr || y instanceof FErr || x <= 0 || y <= 0 || y === 1) return ERR.num;
          return Math.log(x) / Math.log(y);
        });
      }
      case 'SQRT': return numeric(arg(0), (x) => (x >= 0 ? Math.sqrt(x) : ERR.num));
      case 'ABS': return numeric(arg(0), Math.abs);
      case 'SIGN': return numeric(arg(0), (x) => (x > 0 ? 1 : x < 0 ? -1 : 0));
      case 'INT': return numeric(arg(0), Math.floor);
      case 'PI': return Math.PI;
      case 'TRUNC': case 'ROUND': case 'ROUNDUP': case 'ROUNDDOWN': {
        const digits = args.length > 1 ? arg(1) : 0;
        return zipValues(arg(0), digits, (v, d) => {
          const x = toNumber(v);
          if (x instanceof FErr) return ERR.value;
          const n = toNumber(d);
          if (n instanceof FErr) return ERR.value;
          return roundTo(x, Math.trunc(n), f);
        });
      }
      case 'MOD':
        return zipValues(arg(0), arg(1), (a, b) => {
          const x = toNumber(a), y = toNumber(b);
          if (x instanceof FErr || y instanceof FErr) return ERR.value;
          if (y === 0) return ERR.div0;
          return x - y * Math.floor(x / y);
        });
      case 'POWER': return zipValues(arg(0), arg(1), (a, b) => binary('^', a, b));
      case 'CEILING': case 'FLOOR': {
        const sig = args.length > 1 ? arg(1) : 1;
        return zipValues(arg(0), sig, (v, st) => {
          const x = toNumber(v), s = toNumber(st);
          if (x instanceof FErr || s instanceof FErr) return ERR.value;
          if (s === 0) return 0;
          const ratio = x / s;
          return (f === 'CEILING' ? Math.ceil(ratio) : Math.floor(ratio)) * s;
        });
      }
      case 'NORMSINV': case 'NORM.S.INV':
        return numeric(arg(0), (p) => (p > 0 && p < 1 ? inverseNormal(p) : ERR.num));
      case 'NORMINV': case 'NORM.INV': {
        const p = toNumber(arg(0)), mean = toNumber(arg(1)), sd = toNumber(arg(2));
        if (p instanceof FErr || mean instanceof FErr || sd instanceof FErr || !(p > 0 && p < 1 && sd > 0)) return ERR.num;
        return mean + sd * inverseNormal(p);
      }

      case 'INDEX': {
        const ref = this.indexReference(args, ctx, locals);
        if (ref) {
          if (areaRows(ref) === 1 && areaColumns(ref) === 1) return this.deref(ref.sheet, ref.top, ref.left, ctx);
          return this.materialize(ref);
        }
        return indexValue(arg(0), args.length > 1 ? arg(1) : null, args.length > 2 ? arg(2) : undefined);
      }
      case 'MATCH': {
        const lookup = arg(0);
        const list = flatten(arg(1));
        let type = 1;
        if (args.length > 2) { const n = toNumber(arg(2)); if (!(n instanceof FErr)) type = n; }
        if (lookup instanceof FErr) return lookup;
        return match(lookup, list, type);
      }
      case 'VLOOKUP': case 'HLOOKUP': {
        const lookup = arg(0);
        const table = arg(1);
        if (!(table instanceof Matrix)) return ERR.na;
        const idx = toNumber(arg(2));
        if (idx instanceof FErr) return ERR.value;
        let approximate = true;
        if (args.length > 3) { const b = toBool(arg(3)); if (!(b instanceof FErr)) approximate = b; }
        const vertical = f === 'VLOOKUP';
        const keys: Value[] = [];
        if (vertical) for (let r = 0; r < table.rows; r++) keys.push(table.get(r, 0));
        else for (let c = 0; c < table.columns; c++) keys.push(table.get(0, c));
        const found = match(lookup, keys, approximate ? 1 : 0);
        if (typeof found !== 'number') return ERR.na;
        const pos = found - 1, off = Math.trunc(idx) - 1;
        if (vertical) { if (off < 0 || off >= table.columns) return ERR.ref; return table.get(pos, off); }
        if (off < 0 || off >= table.rows) return ERR.ref;
        return table.get(off, pos);
      }
      case 'ROW': case 'COLUMN': {
        if (!args.length) return f === 'ROW' ? ctx.row : ctx.column;
        const o = this.operand(args[0], ctx, locals);
        if (!('ref' in o)) return ERR.value;
        const a = o.ref;
        const base = f === 'ROW' ? a.top : a.left;
        const count = f === 'ROW' ? areaRows(a) : areaColumns(a);
        if (count === 1) return base;
        const items = Array.from({ length: count }, (_, i) => base + i);
        return f === 'ROW' ? new Matrix(count, 1, items) : new Matrix(1, count, items);
      }
      case 'ROWS': case 'COLUMNS': {
        const o = this.operand(args[0] ?? { k: K.Missing }, ctx, locals);
        if ('ref' in o) return f === 'ROWS' ? areaRows(o.ref) : areaColumns(o.ref);
        const s = shape(o.value);
        return f === 'ROWS' ? s[0] : s[1];
      }
      case 'TRANSPOSE': {
        const v = arg(0);
        if (!(v instanceof Matrix)) return v;
        const items: Value[] = [];
        for (let c = 0; c < v.columns; c++) for (let r = 0; r < v.rows; r++) items.push(v.get(r, c));
        return new Matrix(v.columns, v.rows, items);
      }

      case 'N': return mapValue(arg(0), (x) => (typeof x === 'number' ? x : typeof x === 'boolean' ? (x ? 1 : 0) : x instanceof FErr ? x : 0));
      case 'ISNUMBER': return mapValue(arg(0), (x) => typeof x === 'number');
      case 'ISTEXT': return mapValue(arg(0), (x) => typeof x === 'string');
      case 'ISLOGICAL': return mapValue(arg(0), (x) => typeof x === 'boolean');
      case 'ISBLANK': return mapValue(arg(0), (x) => x === null);
      case 'ISERROR': case 'ISERR': case 'ISNA':
        return mapValue(arg(0), (x) => {
          if (!(x instanceof FErr)) return false;
          if (f === 'ISNA') return x === ERR.na;
          if (f === 'ISERR') return x !== ERR.na;
          return true;
        });
      case 'NA': return ERR.na;

      case 'DATE': {
        const y = toNumber(arg(0)), m = toNumber(arg(1)), d = toNumber(arg(2));
        if (y instanceof FErr || m instanceof FErr || d instanceof FErr) return ERR.value;
        let year = Math.trunc(y);
        if (year < 1900) year += 1900;
        return serialDate(year, Math.trunc(m), Math.trunc(d));
      }
      case 'YEAR': case 'MONTH': case 'DAY':
        return numeric(arg(0), (s) => { const p = dateComponents(s); return f === 'YEAR' ? p.year : f === 'MONTH' ? p.month : p.day; });
      case 'EDATE': case 'EOMONTH': {
        const s = toNumber(arg(0)), m = toNumber(arg(1));
        if (s instanceof FErr || m instanceof FErr) return ERR.value;
        const p = dateComponents(s);
        if (f === 'EOMONTH') return serialDate(p.year, p.month + Math.trunc(m) + 1, 1) - 1;
        return serialDate(p.year, p.month + Math.trunc(m), p.day);
      }

      case 'TEXT':
        return zipValues(arg(0), arg(1), (v, fmt) => {
          if (v instanceof FErr) return v;
          const code = concatText(fmt);
          if (typeof v === 'number') return formatNumber(v, code);
          if (typeof v === 'boolean' || v === null) { const n = toNumber(v); return n instanceof FErr ? '' : formatNumber(n, code); }
          if (typeof v === 'string') { const n = parseNumber(v); return n !== null ? formatNumber(n, code) : v; }
          return v;
        });
      case 'FIXED': {
        const decimals = args.length > 1 ? arg(1) : 2;
        const noGroupingArg = args.length > 2 ? arg(2) : false;
        return zipValues(arg(0), decimals, (v, dg) => {
          const n = toNumber(v);
          if (n instanceof FErr) return ERR.value;
          const d = toNumber(dg);
          if (d instanceof FErr) return ERR.value;
          const places = Math.max(0, Math.trunc(d));
          const ng = toBool(noGroupingArg);
          const grouping = ng !== true;
          const code = (grouping ? '#,##0' : '0') + (places > 0 ? '.' + '0'.repeat(places) : '');
          if (d < 0) return formatNumber(roundTo(n, Math.trunc(d), 'ROUND'), grouping ? '#,##0' : '0');
          return formatNumber(n, code);
        });
      }
      case 'VALUE':
        return mapValue(arg(0), (x) => {
          if (typeof x === 'number') return x;
          if (typeof x === 'string') { const n = parseNumber(x); return n === null ? ERR.value : n; }
          if (x === null) return 0;
          return ERR.value;
        });
      case 'LEFT': case 'RIGHT': {
        const count = args.length > 1 ? arg(1) : 1;
        return zipValues(arg(0), count, (t, c) => {
          if (t instanceof FErr) return t;
          const n = toNumber(c);
          if (n instanceof FErr || n < 0) return ERR.value;
          const chars = [...concatText(t)];
          const k = Math.trunc(n);
          return f === 'LEFT' ? chars.slice(0, k).join('') : chars.slice(Math.max(0, chars.length - k)).join('');
        });
      }
      case 'MID': {
        const start = toNumber(arg(1)), length = toNumber(arg(2));
        if (start instanceof FErr || length instanceof FErr || start < 1 || length < 0) return ERR.value;
        const chars = [...concatText(arg(0))];
        const from = Math.min(chars.length, Math.trunc(start) - 1);
        const to = Math.min(chars.length, from + Math.trunc(length));
        return chars.slice(from, to).join('');
      }
      case 'LEN': return mapValue(arg(0), (x) => (x instanceof FErr ? x : [...concatText(x)].length));
      case 'UPPER': return mapValue(arg(0), (x) => concatText(x).toUpperCase());
      case 'LOWER': return mapValue(arg(0), (x) => concatText(x).toLowerCase());
      case 'TRIM': return mapValue(arg(0), (x) => concatText(x).split(' ').filter(Boolean).join(' '));
      case 'REPT': {
        const t = toNumber(arg(1));
        if (t instanceof FErr || t < 0) return ERR.value;
        return concatText(arg(0)).repeat(Math.trunc(t));
      }
      case 'CONCATENATE': case 'CONCAT': {
        let text = '';
        for (const v of all()) for (const item of flatten(v)) { if (item instanceof FErr) return item; text += concatText(item); }
        return text;
      }
      case 'TEXTJOIN': {
        if (args.length < 3) return ERR.value;
        const sep = concatText(arg(0));
        const ib = toBool(arg(1));
        const ignoreEmpty = ib instanceof FErr ? true : ib;
        const parts: string[] = [];
        for (let i = 2; i < args.length; i++) {
          for (const item of flatten(arg(i))) {
            if (item instanceof FErr) return item;
            const t = concatText(item);
            if (ignoreEmpty && !t) continue;
            parts.push(t);
          }
        }
        return parts.join(sep);
      }
    }
    return ERR.name;
  }

  /** INDEX auf einem Bezug liefert wieder einen Bezug. */
  indexReference(args: Expr[], ctx: Ctx, locals: Value[]): Area | null {
    if (!args.length) return null;
    const o = this.operand(args[0], ctx, locals);
    if (!('ref' in o)) return null;
    const a = o.ref;
    let rowIndex = 0, columnIndex = 0;
    if (args.length > 1) { const n = toNumber(this.evaluate(args[1], ctx, locals)); if (n instanceof FErr) return null; rowIndex = Math.trunc(n); }
    if (args.length > 2) { const n = toNumber(this.evaluate(args[2], ctx, locals)); if (n instanceof FErr) return null; columnIndex = Math.trunc(n); }
    const rows = areaRows(a), cols = areaColumns(a);
    if (args.length === 2 && rows === 1 && cols > 1) { columnIndex = rowIndex; rowIndex = 1; }
    if (rowIndex < 0 || columnIndex < 0 || rowIndex > rows || columnIndex > cols) return null;
    const top = rowIndex === 0 ? a.top : a.top + rowIndex - 1;
    const bottom = rowIndex === 0 ? a.bottom : top;
    const left = columnIndex === 0 ? a.left : a.left + columnIndex - 1;
    const right = columnIndex === 0 ? a.right : left;
    return makeArea(a.sheet, top, left, bottom, right);
  }
}

// ---------- Hilfen ----------

function finalize(v: Value): Value {
  if (v instanceof Matrix) return finalize(v.items[0] ?? null);
  if (typeof v === 'number' && !isFinite(v)) return ERR.num;
  return v;
}

function missingAsZero(v: Value, e: Expr): Value { return e.k === K.Missing ? 0 : v; }
function isRange(e: Expr): boolean { return e.k === K.Area || e.k === K.Cell; }
export function flatten(v: Value): Value[] { return v instanceof Matrix ? v.items : [v]; }
function shape(v: Value): [number, number] { return v instanceof Matrix ? [v.rows, v.columns] : [1, 1]; }
function logical(v: Value): boolean | null { return typeof v === 'boolean' ? v : typeof v === 'number' ? v !== 0 : null; }

function numeric(v: Value, fn: (x: number) => Value): Value {
  return mapValue(v, (item) => { const n = toNumber(item); return n instanceof FErr ? n : fn(n); });
}

export function mapValue(v: Value, fn: (x: Value) => Value): Value {
  if (v instanceof Matrix) return new Matrix(v.rows, v.columns, v.items.map(fn));
  return fn(v);
}

export function zipValues(l: Value, r: Value, fn: (a: Value, b: Value) => Value): Value {
  if (l instanceof Matrix && r instanceof Matrix) {
    if (l.rows === 1 && l.columns === 1) return zipValues(l.items[0], r, fn);
    if (r.rows === 1 && r.columns === 1) return zipValues(l, r.items[0], fn);
    const rows = Math.max(l.rows, r.rows), cols = Math.max(l.columns, r.columns);
    const items: Value[] = [];
    for (let i = 0; i < rows; i++) for (let j = 0; j < cols; j++) items.push(fn(l.broadcast(i, j), r.broadcast(i, j)));
    return new Matrix(rows, cols, items);
  }
  if (l instanceof Matrix) {
    if (l.rows === 1 && l.columns === 1) return fn(l.items[0], r);
    return new Matrix(l.rows, l.columns, l.items.map((x) => fn(x, r)));
  }
  if (r instanceof Matrix) {
    if (r.rows === 1 && r.columns === 1) return fn(l, r.items[0]);
    return new Matrix(r.rows, r.columns, r.items.map((x) => fn(l, x)));
  }
  return fn(l, r);
}

export function binary(op: string, a: Value, b: Value): Value {
  if (a instanceof FErr) return a;
  if (b instanceof FErr) return b;
  switch (op) {
    case '&': return concatText(a) + concatText(b);
    case '=': case '<>': {
      const same = typeof a === 'string' && typeof b === 'string' ? equalIgnoringCase(a, b) : compare(a, b) === 0;
      return op === '=' ? same : !same;
    }
    case '<': return compare(a, b) < 0;
    case '>': return compare(a, b) > 0;
    case '<=': return compare(a, b) <= 0;
    case '>=': return compare(a, b) >= 0;
  }
  const x = toNumber(a);
  if (x instanceof FErr) return x;
  const y = toNumber(b);
  if (y instanceof FErr) return y;
  switch (op) {
    case '+': return x + y;
    case '-': return x - y;
    case '*': return x * y;
    case '/': return y === 0 ? ERR.div0 : x / y;
    case '^': {
      if (x === 0 && y < 0) return ERR.div0;
      const r = Math.pow(x, y);
      return isFinite(r) ? r : ERR.num;
    }
  }
  return ERR.value;
}

export function equalIgnoringCase(a: string, b: string): boolean {
  return a === b || a.toLowerCase() === b.toLowerCase();
}

export function compareText(a: string, b: string): number {
  if (a === b) return 0;
  const x = a.toLowerCase(), y = b.toLowerCase();
  return x < y ? -1 : x > y ? 1 : 0;
}

function rank(v: Value): number {
  if (typeof v === 'number') return 0;
  if (typeof v === 'string') return 1;
  if (typeof v === 'boolean') return 2;
  return 3;
}

/** Vergleich wie in Excel: Zahlen < Text < Wahrheitswerte. Leer passt sich der Gegenseite an. */
export function compare(a: Value, b: Value): number {
  if (typeof a === 'number' && typeof b === 'number') return a < b ? -1 : a > b ? 1 : 0;
  if (typeof a === 'string' && typeof b === 'string') return compareText(a, b);
  if (a === null && b === null) return 0;
  if (a === null && typeof b === 'number') return 0 < b ? -1 : 0 > b ? 1 : 0;
  if (typeof a === 'number' && b === null) return a < 0 ? -1 : a > 0 ? 1 : 0;
  if (a === null && typeof b === 'string') return b === '' ? 0 : -1;
  if (typeof a === 'string' && b === null) return a === '' ? 0 : 1;
  if (a === null && typeof b === 'boolean') return b ? -1 : 0;
  if (typeof a === 'boolean' && b === null) return a ? 1 : 0;
  if (typeof a === 'boolean' && typeof b === 'boolean') return a === b ? 0 : !a ? -1 : 1;
  if (a instanceof Matrix) return compare(a.items[0] ?? null, b);
  if (b instanceof Matrix) return compare(a, b.items[0] ?? null);
  const ra = rank(a), rb = rank(b);
  return ra < rb ? -1 : ra > rb ? 1 : 0;
}

export function percentile(numbers: number[], k: number): number | null {
  if (!numbers.length) return null;
  const sorted = [...numbers].sort((a, b) => a - b);
  const pos = k * (sorted.length - 1);
  const lower = Math.floor(pos);
  const upper = Math.min(lower + 1, sorted.length - 1);
  return sorted[lower] + (sorted[upper] - sorted[lower]) * (pos - lower);
}

export function roundTo(value: number, digits: number, mode: string): number {
  const factor = Math.pow(10, digits);
  const scaled = Number(formatG(value * factor, 15)) || value * factor;
  let r: number;
  if (mode === 'ROUNDUP') r = scaled < 0 ? Math.floor(scaled) : Math.ceil(scaled);
  else if (mode === 'ROUNDDOWN' || mode === 'TRUNC') r = Math.trunc(scaled);
  else r = Math.sign(scaled) * Math.round(Math.abs(scaled));
  return r / factor;
}

function indexValue(source: Value, rowArg: Value, colArg: Value | undefined): Value {
  if (!(source instanceof Matrix)) return source;
  const rn = toNumber(rowArg);
  if (rn instanceof FErr) return ERR.value;
  let row = Math.trunc(rn), col = 0;
  if (colArg !== undefined) {
    const cn = toNumber(colArg);
    if (cn instanceof FErr) return ERR.value;
    col = Math.trunc(cn);
  } else if (source.rows === 1) { col = row; row = 1; }
  else if (source.columns === 1) col = 1;
  if (row < 0 || col < 0 || row > source.rows || col > source.columns) return ERR.ref;
  if (row === 0 && col === 0) return source;
  if (row === 0) return new Matrix(source.rows, 1, Array.from({ length: source.rows }, (_, r) => source.get(r, col - 1)));
  if (col === 0) return new Matrix(1, source.columns, Array.from({ length: source.columns }, (_, c) => source.get(row - 1, c)));
  return source.get(row - 1, col - 1);
}

function sameKind(a: Value, b: Value): boolean {
  return typeof a === typeof b && (typeof a === 'number' || typeof a === 'string' || typeof a === 'boolean');
}

export function match(lookup: Value, list: Value[], type: number): Value {
  const target = scalar(lookup);
  if (type === 0) {
    for (let i = 0; i < list.length; i++) {
      const item = list[i];
      if (typeof target === 'string' && typeof item === 'string' && (target.includes('*') || target.includes('?'))) {
        if (wildcardMatch(item, target)) return i + 1;
        continue;
      }
      if (sameKind(target, item) && compare(target, item) === 0) return i + 1;
    }
    return ERR.na;
  }
  let result = -1;
  for (let i = 0; i < list.length; i++) {
    const item = list[i];
    if (!sameKind(target, item)) continue;
    const order = compare(item, target);
    if (type > 0) { if (order <= 0) result = i; else break; } else { if (order >= 0) result = i; else break; }
  }
  return result >= 0 ? result + 1 : ERR.na;
}

export function wildcardMatch(text: string, pattern: string): boolean {
  const t = [...text.toLowerCase()], p = [...pattern.toLowerCase()];
  let ti = 0, pi = 0, star = -1, mark = 0;
  while (ti < t.length) {
    if (pi < p.length && (p[pi] === '?' || p[pi] === t[ti])) { ti++; pi++; }
    else if (pi < p.length && p[pi] === '*') { star = pi; mark = ti; pi++; }
    else if (star >= 0) { pi = star + 1; mark++; ti = mark; }
    else return false;
  }
  while (pi < p.length && p[pi] === '*') pi++;
  return pi === p.length;
}

/** Inverse der Standardnormalverteilung (Acklam). */
export function inverseNormal(p: number): number {
  const a = [-3.969683028665376e+01, 2.209460984245205e+02, -2.759285104469687e+02, 1.383577518672690e+02, -3.066479806614716e+01, 2.506628277459239e+00];
  const b = [-5.447609879822406e+01, 1.615858368580409e+02, -1.556989798598866e+02, 6.680131188771972e+01, -1.328068155288572e+01];
  const c = [-7.784894002430293e-03, -3.223964580411365e-01, -2.400758277161838e+00, -2.549732539343734e+00, 4.374664141464968e+00, 2.938163982698783e+00];
  const d = [7.784695709041462e-03, 3.224671290700398e-01, 2.445134137142996e+00, 3.754408661907416e+00];
  const low = 0.02425, high = 1 - low;
  if (p < low) {
    const q = Math.sqrt(-2 * Math.log(p));
    return (((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1);
  }
  if (p > high) {
    const q = Math.sqrt(-2 * Math.log(1 - p));
    return -(((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1);
  }
  const q = p - 0.5, r = q * q;
  return (((((a[0] * r + a[1]) * r + a[2]) * r + a[3]) * r + a[4]) * r + a[5]) * q / (((((b[0] * r + b[1]) * r + b[2]) * r + b[3]) * r + b[4]) * r + 1);
}

/** Suchkriterium für ZÄHLENWENN, SUMMEWENN, MINWENNS … */
export class Criterion {
  op: string = '=';
  number: number | null = null;
  text: string | null = null;
  bool: boolean | null = null;
  matchesEmpty = false;

  constructor(raw: Value) {
    const v = scalar(raw);
    if (typeof v === 'number') { this.number = v; return; }
    if (typeof v === 'boolean') { this.bool = v; return; }
    if (v === null) { this.text = ''; this.matchesEmpty = true; return; }
    if (typeof v !== 'string') return;
    let rest = v;
    for (const p of ['<=', '>=', '<>', '<', '>', '=']) if (rest.startsWith(p)) { this.op = p; rest = rest.slice(p.length); break; }
    const n = parseNumber(rest);
    const u = rest.toUpperCase();
    if (n !== null) this.number = n;
    else if (u === 'TRUE' || u === 'WAHR') this.bool = true;
    else if (u === 'FALSE' || u === 'FALSCH') this.bool = false;
    else this.text = rest;
    this.matchesEmpty = rest === '';
  }

  private ev(order: number): boolean {
    switch (this.op) {
      case '=': return order === 0;
      case '<>': return order !== 0;
      case '<': return order < 0;
      case '<=': return order <= 0;
      case '>': return order > 0;
      default: return order >= 0;
    }
  }

  matches(v: Value): boolean {
    if (this.number !== null) {
      if (typeof v !== 'number') return this.op === '<>';
      return this.ev(v < this.number ? -1 : v > this.number ? 1 : 0);
    }
    if (this.bool !== null) {
      if (typeof v !== 'boolean') return this.op === '<>';
      return this.ev(v === this.bool ? 0 : v ? 1 : -1);
    }
    if (this.text === null) return false;
    if (this.matchesEmpty) {
      const blank = v === null || v === '';
      return this.op === '<>' ? !blank : blank;
    }
    if (typeof v !== 'string') return this.op === '<>';
    if (this.op === '=' || this.op === '<>') {
      const equal = this.text.includes('*') || this.text.includes('?') ? wildcardMatch(v, this.text) : v.toLowerCase() === this.text.toLowerCase();
      return this.op === '=' ? equal : !equal;
    }
    return this.ev(compareText(v, this.text));
  }
}

export { isArr, errFromCode };
