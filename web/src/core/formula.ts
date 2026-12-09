// Formel-Zerleger und -Parser (Excel-Syntax wie in .xlsx-Dateien: englische Funktionsnamen, Komma als Trenner).
import { ERR, FErr, errFromCode } from './values';

/** Zellbezug; relative Zeilen/Spalten als Abstand zur Formelzelle. sheet -1 = Blatt der Formelzelle. */
export interface Target { sheet: number; row: number; column: number; ra: boolean; ca: boolean }

export const enum K {
  Num, Str, Bool, Err, Missing, Cell, Area, Local, UnknownName, Unary, Binary, Call, UnknownFunc, Let, ArrayLit,
}

export type Expr =
  | { k: K.Num; v: number }
  | { k: K.Str; v: string }
  | { k: K.Bool; v: boolean }
  | { k: K.Err; v: FErr }
  | { k: K.Missing }
  | { k: K.Cell; t: Target }
  | { k: K.Area; a: Target; b: Target }
  | { k: K.Local; slot: number }
  | { k: K.UnknownName; name: string }
  | { k: K.Unary; op: string; x: Expr }
  | { k: K.Binary; op: string; l: Expr; r: Expr }
  | { k: K.Call; f: string; args: Expr[] }
  | { k: K.UnknownFunc; f: string; args: Expr[] }
  | { k: K.Let; slots: number[]; values: Expr[]; body: Expr }
  | { k: K.ArrayLit; rows: number; columns: number; items: Expr[] };

export interface Compiled { expr: Expr; localCount: number }

export const FUNCTIONS = new Set([
  'IF', 'IFS', 'IFERROR', 'IFNA', 'AND', 'OR', 'NOT', 'XOR', 'CHOOSE', 'SWITCH',
  'MAX', 'MIN', 'SUM', 'SUMPRODUCT', 'SUMIF', 'SUMIFS', 'COUNT', 'COUNTA', 'COUNTBLANK', 'COUNTIF', 'COUNTIFS',
  'MINIFS', 'MAXIFS', 'AVERAGE', 'AVERAGEIF', 'MEDIAN', 'PERCENTILE', 'PERCENTILE.INC',
  'QUARTILE', 'STDEV', 'STDEV.S', 'STDEVP', 'STDEV.P', 'LARGE', 'SMALL',
  'EXP', 'LN', 'LOG', 'LOG10', 'SQRT', 'ABS', 'ROUND', 'ROUNDUP', 'ROUNDDOWN', 'INT', 'TRUNC', 'MOD', 'POWER', 'SIGN',
  'CEILING', 'FLOOR', 'PI', 'NORMSINV', 'NORM.S.INV', 'NORMINV', 'NORM.INV',
  'INDEX', 'MATCH', 'VLOOKUP', 'HLOOKUP', 'ROW', 'ROWS', 'COLUMN', 'COLUMNS', 'TRANSPOSE',
  'N', 'ISNUMBER', 'ISTEXT', 'ISBLANK', 'ISERROR', 'ISERR', 'ISNA', 'ISLOGICAL', 'NA',
  'DATE', 'YEAR', 'MONTH', 'DAY', 'EDATE', 'EOMONTH',
  'TEXT', 'VALUE', 'LEFT', 'RIGHT', 'MID', 'LEN', 'UPPER', 'LOWER', 'TRIM', 'FIXED', 'CONCATENATE', 'CONCAT', 'TEXTJOIN', 'REPT',
  'TRUE', 'FALSE', 'LET',
]);

export class FormulaSyntaxError extends Error {}

interface RawCellRef { row: number; column: number; ra: boolean; ca: boolean }

type Token =
  | { t: 'num'; v: number }
  | { t: 'str'; v: string }
  | { t: 'err'; v: FErr }
  | { t: 'id'; v: string }
  | { t: 'ref'; sheet: string | null; start: RawCellRef; end: RawCellRef | null }
  | { t: 'op'; v: string }
  | { t: '(' } | { t: ')' } | { t: ',' } | { t: ';' } | { t: '{' } | { t: '}' };

/** `$B$12`, `c7` → Zeile/Spalte (1-basiert). Höchstens drei Buchstaben. */
export function parseCellRef(word: string): RawCellRef | null {
  let column = 0, row = 0, letters = 0, digits = 0, ca = false, ra = false, phase = 0;
  for (let i = 0; i < word.length; i++) {
    const c = word.charCodeAt(i);
    if (c === 36) {
      if (phase === 0 && letters === 0) ca = true;
      else if (phase === 1 && digits === 0) { ra = true; phase = 2; } else return null;
    } else if (c >= 65 && c <= 90 || c >= 97 && c <= 122) {
      if (phase > 1 || digits) return null;
      phase = 1; letters++;
      if (letters > 3) return null;
      column = column * 26 + ((c & 0xdf) - 64);
    } else if (c >= 48 && c <= 57) {
      if (!letters) return null;
      phase = 2; digits++;
      if (digits > 7) return null;
      row = row * 10 + (c - 48);
    } else return null;
  }
  if (letters < 1 || letters > 3 || !digits || row <= 0 || row > 1048576 || column > 16384) return null;
  return { row, column, ra, ca };
}

const isIdStart = (c: number) => c >= 65 && c <= 90 || c >= 97 && c <= 122 || c === 95 || c === 36 || c === 92 || c >= 0x80;
const isIdPart = (c: number) => isIdStart(c) || c >= 48 && c <= 57 || c === 46;

export function tokenize(formula: string): Token[] {
  const s = formula;
  let i = 0;
  const tokens: Token[] = [];
  const peek = (o = 0) => (i + o < s.length ? s.charCodeAt(i + o) : -1);
  if (peek() === 61) i++;

  const readQuotedSheet = (): string => {
    i++;
    let out = '';
    for (;;) {
      if (i >= s.length) throw new FormulaSyntaxError('Blattname ohne Ende');
      const c = s[i++];
      if (c === "'") {
        if (s[i] === "'") { out += "'"; i++; } else break;
      } else out += c;
    }
    if (s[i] !== '!') throw new FormulaSyntaxError('„!“ nach Blattname fehlt');
    i++;
    return out;
  };
  const readWordRaw = (): string => {
    const start = i;
    while (i < s.length && isIdPart(s.charCodeAt(i))) i++;
    return s.slice(start, i);
  };
  const finishRef = (sheet: string | null, start: RawCellRef): Token => {
    if (s[i] !== ':') return { t: 'ref', sheet, start, end: null };
    i++;
    if (s[i] === "'") readQuotedSheet();
    let word = readWordRaw();
    if (s[i] === '!') { i++; word = readWordRaw(); }
    const end = parseCellRef(word);
    if (!end) throw new FormulaSyntaxError(`Bereichsende „${word}“`);
    return { t: 'ref', sheet, start, end };
  };
  const readRef = (sheet: string): Token => {
    const word = readWordRaw();
    const cell = parseCellRef(word);
    if (!cell) throw new FormulaSyntaxError(`Bezug „${sheet}!${word}“`);
    return finishRef(sheet, cell);
  };

  while (i < s.length) {
    const c = s.charCodeAt(i);
    const ch = s[i];
    if (ch === ' ' || ch === '\n' || ch === '\r' || ch === '\t') { i++; continue; }
    if (ch === '"') {
      i++;
      let out = '';
      for (;;) {
        if (i >= s.length) throw new FormulaSyntaxError('Text ohne Ende');
        const d = s[i++];
        if (d === '"') { if (s[i] === '"') { out += '"'; i++; } else break; } else out += d;
      }
      tokens.push({ t: 'str', v: out });
      continue;
    }
    if (ch === "'") { const sheet = readQuotedSheet(); tokens.push(readRef(sheet)); continue; }
    if (ch === '#') {
      const start = i;
      i++;
      while (i < s.length) {
        const d = s[i];
        if (d === ',' || d === ')' || d === ' ' || d === ';' || d === '}') break;
        i++;
        if (d === '!' || d === '?') break;
        if (s.slice(start, i) === '#N/A') break;
      }
      tokens.push({ t: 'err', v: errFromCode(s.slice(start, i)) });
      continue;
    }
    if ('(),;{}'.includes(ch)) { tokens.push({ t: ch } as Token); i++; continue; }
    if (ch === '<') {
      if (s[i + 1] === '=') { tokens.push({ t: 'op', v: '<=' }); i += 2; }
      else if (s[i + 1] === '>') { tokens.push({ t: 'op', v: '<>' }); i += 2; }
      else { tokens.push({ t: 'op', v: '<' }); i++; }
      continue;
    }
    if (ch === '>') {
      if (s[i + 1] === '=') { tokens.push({ t: 'op', v: '>=' }); i += 2; } else { tokens.push({ t: 'op', v: '>' }); i++; }
      continue;
    }
    if ('+-*/^&=%'.includes(ch)) { tokens.push({ t: 'op', v: ch }); i++; continue; }
    if (c >= 48 && c <= 57 || ch === '.') {
      const start = i;
      while (i < s.length && (s.charCodeAt(i) >= 48 && s.charCodeAt(i) <= 57 || s[i] === '.')) i++;
      if (s[i] === 'e' || s[i] === 'E') {
        const save = i;
        i++;
        if (s[i] === '+' || s[i] === '-') i++;
        if (i < s.length && s.charCodeAt(i) >= 48 && s.charCodeAt(i) <= 57) {
          while (i < s.length && s.charCodeAt(i) >= 48 && s.charCodeAt(i) <= 57) i++;
        } else i = save;
      }
      const text = s.slice(start, i);
      if (!/^(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/.test(text)) throw new FormulaSyntaxError(`Zahl „${text}“`);
      tokens.push({ t: 'num', v: Number(text) });
      continue;
    }
    if (isIdStart(c)) {
      const word = readWordRaw();
      if (s[i] === '!') { i++; tokens.push(readRef(word)); continue; }
      if (s[i] !== '(') {
        const cell = parseCellRef(word);
        if (cell) { tokens.push(finishRef(null, cell)); continue; }
      }
      tokens.push({ t: 'id', v: word });
      continue;
    }
    throw new FormulaSyntaxError(`unerwartetes Zeichen „${ch}“`);
  }
  return tokens;
}

/** Schlüssel, der für alle Zellen mit „gleicher“ Formel (R1C1-Form) identisch ist. */
export function relativeKey(formula: string, row: number, column: number): string {
  let out = '';
  const s = formula;
  let i = 0;
  const isWord = (c: number) => c >= 65 && c <= 90 || c >= 97 && c <= 122 || c >= 48 && c <= 57 || c === 95 || c === 36 || c === 46 || c === 92 || c >= 0x80;
  while (i < s.length) {
    const ch = s[i];
    if (ch === '"' || ch === "'") {
      const start = i;
      i++;
      while (i < s.length) {
        if (s[i] === ch) {
          if (s[i + 1] === ch) { i += 2; continue; }
          i++;
          break;
        }
        i++;
      }
      out += s.slice(start, i);
      continue;
    }
    const c = s.charCodeAt(i);
    const startsWord = c >= 65 && c <= 90 || c >= 97 && c <= 122 || c === 36 || c === 95 || c >= 0x80;
    if (!startsWord) { out += ch; i++; continue; }
    const start = i;
    while (i < s.length && isWord(s.charCodeAt(i))) i++;
    const word = s.slice(start, i);
    const next = s[i];
    const cell = next !== '(' && next !== '!' ? parseCellRef(word) : null;
    if (cell) {
      out += '\u0001' + (cell.ra ? 'R' + cell.row : 'r' + (cell.row - row)) + (cell.ca ? 'C' + cell.column : 'c' + (cell.column - column)) + '\u0002';
    } else out += word;
  }
  return out;
}

export function cleanName(name: string): string {
  for (const p of ['_xlfn.', '_xlws.', '_xlpm.', '_XLFN.', '_XLWS.', '_XLPM.']) if (name.startsWith(p)) return name.slice(p.length);
  return name;
}

export class FormulaParser {
  constructor(
    readonly sheetIndex: (name: string) => number | null,
    readonly definedName: (name: string) => Expr | null,
  ) {}

  parse(formula: string, row: number, column: number): Compiled {
    return this.parseTokens(tokenize(formula), row, column);
  }

  parseTokens(tokens: Token[], row: number, column: number): Compiled {
    const st = new ParserState(tokens, row, column, this);
    const expr = st.expression();
    if (st.pos !== tokens.length) throw new FormulaSyntaxError('überzählige Zeichen am Ende');
    return { expr, localCount: st.localCount };
  }
}

class ParserState {
  pos = 0;
  localCount = 0;
  scopes: Map<string, number>[] = [];
  constructor(readonly tokens: Token[], readonly row: number, readonly column: number, readonly parser: FormulaParser) {}

  get cur(): Token | undefined { return this.tokens[this.pos]; }
  isOp(v: string) { const c = this.cur; return !!c && c.t === 'op' && c.v === v; }
  is(t: string) { const c = this.cur; return !!c && c.t === t; }

  expression(): Expr { return this.comparison(); }

  comparison(): Expr {
    let left = this.concat();
    for (;;) {
      const c = this.cur;
      if (c && c.t === 'op' && ['=', '<>', '<', '>', '<=', '>='].includes(c.v)) {
        this.pos++;
        left = { k: K.Binary, op: c.v, l: left, r: this.concat() };
      } else return left;
    }
  }
  concat(): Expr {
    let left = this.additive();
    while (this.isOp('&')) { this.pos++; left = { k: K.Binary, op: '&', l: left, r: this.additive() }; }
    return left;
  }
  additive(): Expr {
    let left = this.multiplicative();
    for (;;) {
      const c = this.cur;
      if (c && c.t === 'op' && (c.v === '+' || c.v === '-')) { this.pos++; left = { k: K.Binary, op: c.v, l: left, r: this.multiplicative() }; } else return left;
    }
  }
  multiplicative(): Expr {
    let left = this.power();
    for (;;) {
      const c = this.cur;
      if (c && c.t === 'op' && (c.v === '*' || c.v === '/')) { this.pos++; left = { k: K.Binary, op: c.v, l: left, r: this.power() }; } else return left;
    }
  }
  power(): Expr {
    let left = this.unary();
    while (this.isOp('^')) { this.pos++; left = { k: K.Binary, op: '^', l: left, r: this.unary() }; }
    return left;
  }
  unary(): Expr {
    if (this.isOp('-')) { this.pos++; return { k: K.Unary, op: '-', x: this.unary() }; }
    if (this.isOp('+')) { this.pos++; return { k: K.Unary, op: '+', x: this.unary() }; }
    let operand = this.primary();
    while (this.isOp('%')) { this.pos++; operand = { k: K.Unary, op: '%', x: operand }; }
    return operand;
  }

  target(c: RawCellRef, sheet: number): Target {
    return { sheet, row: c.ra ? c.row : c.row - this.row, column: c.ca ? c.column : c.column - this.column, ra: c.ra, ca: c.ca };
  }

  primary(): Expr {
    const tok = this.cur;
    if (!tok) throw new FormulaSyntaxError('Ausdruck fehlt');
    switch (tok.t) {
      case 'num': this.pos++; return { k: K.Num, v: tok.v };
      case 'str': this.pos++; return { k: K.Str, v: tok.v };
      case 'err': this.pos++; return { k: K.Err, v: tok.v };
      case 'ref': {
        this.pos++;
        let sheet = -1;
        if (tok.sheet !== null) {
          const idx = this.parser.sheetIndex(tok.sheet);
          if (idx === null) return { k: K.Err, v: ERR.ref };
          sheet = idx;
        }
        if (tok.end) return { k: K.Area, a: this.target(tok.start, sheet), b: this.target(tok.end, sheet) };
        return { k: K.Cell, t: this.target(tok.start, sheet) };
      }
      case '(': {
        this.pos++;
        const inner = this.expression();
        if (!this.is(')')) throw new FormulaSyntaxError('„)“ fehlt');
        this.pos++;
        return inner;
      }
      case '{': this.pos++; return this.arrayLiteral();
      case 'id': {
        this.pos++;
        const name = cleanName(tok.v);
        if (this.is('(')) { this.pos++; return this.call(name); }
        return this.resolveName(name);
      }
    }
    throw new FormulaSyntaxError('unerwartetes Zeichen');
  }

  resolveName(name: string): Expr {
    const upper = name.toUpperCase();
    for (let i = this.scopes.length - 1; i >= 0; i--) {
      const slot = this.scopes[i].get(upper);
      if (slot !== undefined) return { k: K.Local, slot };
    }
    if (upper === 'TRUE') return { k: K.Bool, v: true };
    if (upper === 'FALSE') return { k: K.Bool, v: false };
    return this.parser.definedName(name) ?? { k: K.UnknownName, name };
  }

  args(): Expr[] {
    const out: Expr[] = [];
    if (this.is(')')) { this.pos++; return out; }
    for (;;) {
      if (this.is(',') || this.is(')')) out.push({ k: K.Missing });
      else out.push(this.expression());
      if (this.is(',')) { this.pos++; continue; }
      if (!this.is(')')) throw new FormulaSyntaxError('„)“ nach Argumenten fehlt');
      this.pos++;
      return out;
    }
  }

  call(name: string): Expr {
    const upper = name.toUpperCase();
    if (upper === 'LET') return this.let();
    const a = this.args();
    if (FUNCTIONS.has(upper)) {
      if (upper === 'TRUE') return { k: K.Bool, v: true };
      if (upper === 'FALSE') return { k: K.Bool, v: false };
      return { k: K.Call, f: upper, args: a };
    }
    return { k: K.UnknownFunc, f: upper, args: a };
  }

  let(): Expr {
    this.scopes.push(new Map());
    try {
      const slots: number[] = [], values: Expr[] = [];
      for (;;) {
        const c = this.cur;
        const next = this.tokens[this.pos + 1];
        if (c && c.t === 'id' && next && next.t === ',') {
          this.pos += 2;
          const value = this.expression();
          if (!this.is(',')) throw new FormulaSyntaxError('LET ohne Ergebnis');
          this.pos++;
          const slot = this.localCount++;
          this.scopes[this.scopes.length - 1].set(cleanName(c.v).toUpperCase(), slot);
          slots.push(slot);
          values.push(value);
        } else {
          const body = this.expression();
          if (!this.is(')')) throw new FormulaSyntaxError('„)“ nach LET fehlt');
          this.pos++;
          return { k: K.Let, slots, values, body };
        }
      }
    } finally {
      this.scopes.pop();
    }
  }

  arrayLiteral(): Expr {
    const rows: Expr[][] = [[]];
    for (;;) {
      let negative = false;
      if (this.isOp('-')) { negative = true; this.pos++; }
      const tok = this.cur;
      if (!tok) throw new FormulaSyntaxError('Feld ohne Ende');
      this.pos++;
      let item: Expr;
      if (tok.t === 'num') item = { k: K.Num, v: negative ? -tok.v : tok.v };
      else if (tok.t === 'str') item = { k: K.Str, v: tok.v };
      else if (tok.t === 'err') item = { k: K.Err, v: tok.v };
      else if (tok.t === 'id' && tok.v.toUpperCase() === 'TRUE') item = { k: K.Bool, v: true };
      else if (tok.t === 'id' && tok.v.toUpperCase() === 'FALSE') item = { k: K.Bool, v: false };
      else throw new FormulaSyntaxError('ungültiger Feldwert');
      rows[rows.length - 1].push(item);
      if (this.is(',')) this.pos++;
      else if (this.is(';')) { this.pos++; rows.push([]); }
      else if (this.is('}')) {
        this.pos++;
        const columns = Math.max(0, ...rows.map((r) => r.length));
        const items = rows.flatMap((r) => [...r, ...Array.from({ length: columns - r.length }, () => ({ k: K.Err, v: ERR.na }) as Expr)]);
        return { k: K.ArrayLit, rows: rows.length, columns, items };
      } else throw new FormulaSyntaxError('Feld ohne „}“');
    }
  }
}
