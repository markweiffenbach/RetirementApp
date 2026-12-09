// Zellwerte: Zahl, Text, Wahrheitswert, leer (null), Fehler, Feld.

export class FErr {
  constructor(readonly code: string) {}
  toString() { return this.code; }
}

export const ERR = {
  na: new FErr('#N/A'),
  value: new FErr('#VALUE!'),
  ref: new FErr('#REF!'),
  div0: new FErr('#DIV/0!'),
  num: new FErr('#NUM!'),
  name: new FErr('#NAME?'),
  null: new FErr('#NULL!'),
  circular: new FErr('#CIRCULAR!'),
};

const byCode = new Map<string, FErr>(Object.values(ERR).map((e) => [e.code, e]));

export function errFromCode(code: string): FErr {
  return byCode.get(code.toUpperCase()) ?? ERR.value;
}

/** Nur bekannte Fehlercodes (für Vergleiche Text ↔ Fehler). */
export function knownError(code: string): FErr | undefined { return byCode.get(code); }

export class Matrix {
  constructor(readonly rows: number, readonly columns: number, public items: Value[]) {}
  get(r: number, c: number): Value { return this.items[r * this.columns + c]; }
  broadcast(r: number, c: number): Value {
    const rr = this.rows === 1 ? 0 : r;
    const cc = this.columns === 1 ? 0 : c;
    if (rr >= this.rows || cc >= this.columns) return ERR.na;
    return this.items[rr * this.columns + cc];
  }
}

export type Value = number | string | boolean | null | FErr | Matrix;

export const isErr = (v: Value): v is FErr => v instanceof FErr;
export const isArr = (v: Value): v is Matrix => v instanceof Matrix;

/** Zahl, falls der Wert eine ist (Wahrheitswerte als 0/1, keine Umwandlung von Text). */
export function numberOf(v: Value): number | null {
  if (typeof v === 'number') return v;
  if (typeof v === 'boolean') return v ? 1 : 0;
  if (v instanceof Matrix) return v.items.length ? numberOf(v.items[0]) : null;
  return null;
}

export function scalar(v: Value): Value {
  if (v instanceof Matrix) return v.items.length ? v.items[0] : null;
  return v;
}

/** Zahl für Rechenoperationen; Fehler als FErr. */
export function toNumber(v: Value): number | FErr {
  if (typeof v === 'number') return v;
  if (v === null) return 0;
  if (typeof v === 'boolean') return v ? 1 : 0;
  if (typeof v === 'string') {
    const n = parseNumber(v);
    return n === null ? ERR.value : n;
  }
  if (v instanceof FErr) return v;
  return toNumber(v.items.length ? v.items[0] : null);
}

export function toBool(v: Value): boolean | FErr {
  if (typeof v === 'boolean') return v;
  if (typeof v === 'number') return v !== 0;
  if (v === null) return false;
  if (typeof v === 'string') {
    const u = v.toUpperCase();
    if (u === 'TRUE' || u === 'WAHR') return true;
    if (u === 'FALSE' || u === 'FALSCH') return false;
    return ERR.value;
  }
  if (v instanceof FErr) return v;
  return toBool(v.items.length ? v.items[0] : null);
}

const numberPattern = /^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/;

function swiftDouble(text: string): number | null {
  if (!numberPattern.test(text)) {
    const l = text.toLowerCase();
    if (l === 'inf' || l === 'infinity' || l === '+inf' || l === '+infinity') return Infinity;
    if (l === '-inf' || l === '-infinity') return -Infinity;
    if (l === 'nan') return NaN;
    return null;
  }
  return Number(text);
}

/** Liest Zahlen aus Text in deutscher („1.234,5“) wie englischer („1234.5“) Schreibweise, auch mit „%“. */
export function parseNumber(raw: string): number | null {
  let text = raw.replace(/^[ ]+|[ ]+$/g, '');
  if (!text) return null;
  let factor = 1;
  if (text.endsWith('%')) {
    factor = 0.01;
    text = text.slice(0, -1).replace(/^[ ]+|[ ]+$/g, '');
  }
  const direct = swiftDouble(text);
  if (direct !== null) return direct * factor;
  const hasComma = text.includes(','), hasDot = text.includes('.');
  if (hasComma && hasDot) {
    if (text.lastIndexOf(',') > text.lastIndexOf('.')) text = text.replaceAll('.', '').replaceAll(',', '.');
    else text = text.replaceAll(',', '');
  } else if (hasComma) {
    text = text.replaceAll(',', '.');
  }
  const v = swiftDouble(text);
  return v === null ? null : v * factor;
}

/** Wie printf("%.<p>g"). */
export function formatG(value: number, precision: number): string {
  if (value === 0) return Object.is(value, -0) ? '-0' : '0';
  const exp = Math.floor(Math.log10(Math.abs(value)));
  let text = value.toPrecision(precision);
  // toPrecision wählt die Exponentialform anders als %g – nachrechnen
  let e = exp;
  const m = /e([+-]\d+)$/.exec(text);
  if (m) e = parseInt(m[1], 10);
  else {
    // Stellen vor dem Komma bestimmen (Rundung kann eine Stelle hinzufügen)
    const digits = text.replace('-', '').split('.')[0];
    e = digits === '0' ? exp : digits.length - 1;
  }
  if (e < -4 || e >= precision) {
    let mant = value.toExponential(precision - 1);
    let [mm, ee] = mant.split('e');
    if (mm.includes('.')) mm = mm.replace(/0+$/, '').replace(/\.$/, '');
    const en = parseInt(ee, 10);
    return mm + 'e' + (en < 0 ? '-' : '+') + String(Math.abs(en)).padStart(2, '0');
  }
  if (text.includes('e')) text = value.toFixed(Math.max(0, precision - 1 - e));
  if (text.includes('.')) text = text.replace(/0+$/, '').replace(/\.$/, '');
  return text;
}

/** printf("%.<d>E") */
export function formatE(value: number, digits: number): string {
  const t = value.toExponential(digits);
  const [m, e] = t.split('e');
  const en = parseInt(e, 10);
  return m + 'E' + (en < 0 ? '-' : '+') + String(Math.abs(en)).padStart(2, '0');
}

/** Zahl im Format „Standard“ (deutsch). */
export function generalText(value: number): string {
  if (!isFinite(value)) return '#NUM!';
  if (value === Math.round(value) && Math.abs(value) < 1e15) return String(value === 0 ? 0 : value);
  let text = formatG(value, 15);
  if (text.includes('e')) text = formatE(value, 10);
  if (text.includes('.') && !text.includes('E')) text = text.replace(/0+$/, '').replace(/\.$/, '');
  return text.replaceAll('.', ',');
}

/** Text, wie Excel ihn beim Verketten erzeugt. */
export function concatText(v: Value): string {
  if (typeof v === 'number') return generalText(v);
  if (typeof v === 'string') return v;
  if (typeof v === 'boolean') return v ? 'WAHR' : 'FALSCH';
  if (v === null) return '';
  if (v instanceof FErr) return v.code;
  return v.items.length ? concatText(v.items[0]) : '';
}

export function valuesEqual(a: Value, b: Value): boolean {
  if (a instanceof Matrix || b instanceof Matrix) {
    if (!(a instanceof Matrix && b instanceof Matrix)) return false;
    return a.rows === b.rows && a.columns === b.columns && a.items.every((x, i) => valuesEqual(x, b.items[i]));
  }
  if (a instanceof FErr && b instanceof FErr) return a.code === b.code;
  return a === b;
}

// ---------- Speichern als JSON ----------

export type StoredValue = number | string | null | { b: boolean } | { e: string };

export function storeValue(v: Value): StoredValue {
  if (typeof v === 'number') return isFinite(v) ? v : { e: '#NUM!' };
  if (typeof v === 'string' || v === null) return v;
  if (typeof v === 'boolean') return { b: v };
  if (v instanceof FErr) return { e: v.code };
  return storeValue(scalar(v));
}

export function loadValue(s: StoredValue): Value {
  if (s === null || typeof s === 'number' || typeof s === 'string') return s;
  if ('b' in s) return s.b;
  return errFromCode(s.e);
}
