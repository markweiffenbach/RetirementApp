// Excel-Zahlenformate in deutscher Schreibweise und Excel-Datumswerte.
import { FErr, Matrix, Value, formatE, generalText } from './values';

export function builtInFormat(id: number): string {
  switch (id) {
    case 1: return '0';
    case 2: return '0.00';
    case 3: return '#,##0';
    case 4: return '#,##0.00';
    case 9: return '0%';
    case 10: return '0.00%';
    case 11: return '0.00E+00';
    case 14: return 'dd.mm.yyyy';
    case 15: return 'd-mmm-yy';
    case 16: return 'd-mmm';
    case 17: return 'mmm-yy';
    case 18: return 'h:mm AM/PM';
    case 20: return 'h:mm';
    case 22: return 'dd.mm.yyyy hh:mm';
    case 37: return '#,##0 ;(#,##0)';
    case 38: return '#,##0 ;[Red](#,##0)';
    case 39: return '#,##0.00;(#,##0.00)';
    case 40: return '#,##0.00;[Red](#,##0.00)';
    case 49: return '@';
  }
  return 'General';
}

export function displayValue(v: Value, code: string): string {
  if (typeof v === 'number') return formatNumber(v, code);
  if (typeof v === 'string') return v;
  if (typeof v === 'boolean') return v ? 'WAHR' : 'FALSCH';
  if (v === null) return '';
  if (v instanceof FErr) return v.code;
  return displayValue((v as Matrix).items[0] ?? null, code);
}

const cache = new Map<string, (v: number) => string>();

export function formatNumber(value: number, rawCode: string): string {
  const code = rawCode.trim();
  if (!code || code.toLowerCase() === 'general' || code === '@') return generalText(value);
  const sections = splitSections(code);
  let section = sections[0];
  let number = value;
  if (value < 0 && sections.length > 1) { section = sections[1]; number = -value; }
  else if (value === 0 && sections.length > 2) section = sections[2];
  let fn = cache.get(section);
  if (!fn) { fn = compileSection(section); cache.set(section, fn); }
  return fn(number);
}

function splitSections(code: string): string[] {
  const out: string[] = [];
  let cur = '', q = false, esc = false;
  for (const ch of code) {
    if (esc) { cur += ch; esc = false; continue; }
    if (ch === '\\') { esc = true; cur += ch; continue; }
    if (ch === '"') q = !q;
    if (ch === ';' && !q) { out.push(cur); cur = ''; } else cur += ch;
  }
  out.push(cur);
  return out;
}

function stripLiterals(section: string): string {
  let out = '', q = false, esc = false, br = false;
  for (const ch of section) {
    if (esc) { esc = false; continue; }
    if (ch === '\\') { esc = true; continue; }
    if (ch === '"') { q = !q; continue; }
    if (q) continue;
    if (ch === '[') { br = true; continue; }
    if (ch === ']') { br = false; continue; }
    if (br) continue;
    out += ch;
  }
  return out;
}

function isDateCode(section: string): boolean {
  const s = stripLiterals(section).toLowerCase();
  return s.includes('yy') || s.includes('dd') || s.includes('mmm')
    || (s.includes('d') && s.includes('m') && !s.includes('0') && !s.includes('#')) || s.includes('hh');
}

function compileSection(section: string): (v: number) => string {
  if (isDateCode(section)) return (v) => renderDate(v, section);
  let prefix = '', suffix = '', numberPart = '';
  let q = false, esc = false, br = false, seen = false, finished = false, scientific = false, percent = 0;
  for (const ch of section) {
    if (esc) { if (seen) suffix += ch; else prefix += ch; esc = false; continue; }
    if (ch === '\\') { esc = true; continue; }
    if (ch === '"') { q = !q; continue; }
    if (q) { if (seen) suffix += ch; else prefix += ch; continue; }
    if (ch === '[') { br = true; continue; }
    if (ch === ']') { br = false; continue; }
    if (br) continue;
    if (ch === '_' || ch === '*') { esc = true; continue; }
    if ('0#?.,'.includes(ch) && !finished) { numberPart += ch; seen = true; continue; }
    if ((ch === 'E' || ch === 'e') && seen) { scientific = true; numberPart += 'E'; continue; }
    if (scientific && '+-0123456789'.includes(ch)) { numberPart += ch; continue; }
    if (ch === '%') percent++;
    if (seen) { finished = true; suffix += ch; } else prefix += ch;
  }
  // Swift: „_“ und „*“ überspringen das nächste Zeichen – oben über esc, aber dort wird es angehängt.
  // Nachbilden: bei „_x“ wurde x angehängt (wie im Original, das escape=true setzt und dann anhängt).

  if (scientific) {
    const mant = numberPart.split('E')[0];
    const dot = mant.indexOf('.');
    const decimals = dot < 0 ? 0 : [...mant.slice(dot + 1)].filter((c) => c === '0' || c === '#').length;
    return (value) => {
      let n = value;
      for (let i = 0; i < percent; i++) n *= 100;
      return prefix + formatE(n, decimals).replace('.', ',') + suffix;
    };
  }

  let integerSpec = numberPart, decimalSpec = '';
  const dot = numberPart.indexOf('.');
  if (dot >= 0) { integerSpec = numberPart.slice(0, dot); decimalSpec = numberPart.slice(dot + 1); }
  let scaleDiv = 0;
  while (integerSpec.endsWith(',') && !decimalSpec) { integerSpec = integerSpec.slice(0, -1); scaleDiv++; }
  while (decimalSpec.endsWith(',')) { decimalSpec = decimalSpec.slice(0, -1); scaleDiv++; }
  const grouping = integerSpec.includes(',');
  const minInt = [...integerSpec].filter((c) => c === '0').length;
  const fixed = [...decimalSpec].filter((c) => c === '0').length;
  const optional = [...decimalSpec].filter((c) => c === '#' || c === '?').length;
  const decimals = fixed + optional;

  return (value) => {
    let number = value;
    for (let i = 0; i < percent; i++) number *= 100;
    for (let i = 0; i < scaleDiv; i++) number /= 1000;
    const negative = number < 0;
    const rounded = roundHalfAway(Math.abs(number), decimals);
    let text = toFixedC(rounded, decimals);
    let intText = text, frac = '';
    const p = text.indexOf('.');
    if (p >= 0) { intText = text.slice(0, p); frac = text.slice(p + 1); }
    while (frac.length > fixed && frac.endsWith('0')) frac = frac.slice(0, -1);
    if (intText === '0' && minInt === 0) intText = '';
    while (intText.length < minInt) intText = '0' + intText;
    if (grouping) intText = group(intText);
    text = intText;
    if (frac || (decimals > 0 && fixed > 0)) text += ',' + frac;
    if (!text) text = '0';
    const isZero = rounded === 0;
    return (negative && !isZero ? '-' : '') + prefix + text + suffix;
  };
}

function toFixedC(v: number, digits: number): string {
  if (v >= 1e21) return BigInt(Math.round(v)).toString() + (digits ? '.' + '0'.repeat(digits) : '');
  return v.toFixed(digits);
}

export function roundHalfAway(value: number, digits: number): number {
  const factor = Math.pow(10, digits);
  const scaled = Math.round(value * factor * 1e9) / 1e9;
  return (Math.sign(scaled) * Math.round(Math.abs(scaled))) / factor;
}

function group(digits: string): string {
  if (digits.length <= 3) return digits;
  let out = '';
  const rev = [...digits].reverse();
  rev.forEach((c, i) => { if (i > 0 && i % 3 === 0) out += '.'; out += c; });
  return [...out].reverse().join('');
}

const monthNames = ['Januar', 'Februar', 'März', 'April', 'Mai', 'Juni', 'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember'];
const pad2 = (n: number) => String(n).padStart(2, '0');

function renderDate(serial: number, section: string): string {
  const d = dateComponents(serial);
  let out = '';
  const chars = [...section];
  let i = 0, q = false;
  while (i < chars.length) {
    const ch = chars[i];
    if (ch === '"') { q = !q; i++; continue; }
    if (q) { out += ch; i++; continue; }
    if (ch === '\\') { if (i + 1 < chars.length) out += chars[i + 1]; i += 2; continue; }
    if (ch === '[') { while (i < chars.length && chars[i] !== ']') i++; i++; continue; }
    const lower = ch.toLowerCase();
    if ('ydmhs'.includes(lower)) {
      let count = 0;
      while (i < chars.length && chars[i].toLowerCase() === lower) { count++; i++; }
      switch (lower) {
        case 'y': out += count <= 2 ? pad2(((d.year % 100) + 100) % 100) : String(d.year); break;
        case 'd': out += count === 1 ? String(d.day) : pad2(d.day); break;
        case 'm':
          if (count >= 4) out += monthNames[d.month - 1];
          else if (count === 3) out += monthNames[d.month - 1].slice(0, 3);
          else if (count === 2) out += pad2(d.month);
          else out += String(d.month);
          break;
        case 'h': out += count === 1 ? String(d.hour) : pad2(d.hour); break;
        case 's': out += pad2(d.second); break;
      }
      continue;
    }
    out += ch;
    i++;
  }
  return out;
}

// ---------- Excel-Datum (1900-System) ----------

function daysFromCivil(year: number, month: number, day: number): number {
  const y = month <= 2 ? year - 1 : year;
  const era = Math.trunc((y >= 0 ? y : y - 399) / 400);
  const yoe = y - era * 400;
  const mp = (month + 9) % 12;
  const doy = Math.trunc((153 * mp + 2) / 5) + day - 1;
  const doe = yoe * 365 + Math.trunc(yoe / 4) - Math.trunc(yoe / 100) + doy;
  return era * 146097 + doe - 719468;
}

function civilFromDays(days: number): [number, number, number] {
  const z = days + 719468;
  const era = Math.trunc((z >= 0 ? z : z - 146096) / 146097);
  const doe = z - era * 146097;
  const yoe = Math.trunc((doe - Math.trunc(doe / 1460) + Math.trunc(doe / 36524) - Math.trunc(doe / 146096)) / 365);
  const y = yoe + era * 400;
  const doy = doe - (365 * yoe + Math.trunc(yoe / 4) - Math.trunc(yoe / 100));
  const mp = Math.trunc((5 * doy + 2) / 153);
  const d = doy - Math.trunc((153 * mp + 2) / 5) + 1;
  const m = mp < 10 ? mp + 3 : mp - 9;
  return [m <= 2 ? y + 1 : y, m, d];
}

const BASE = daysFromCivil(1899, 12, 30);

export function serialDate(year: number, month: number, day: number): number {
  let y = year, m = month;
  y += Math.floor((m - 1) / 12);
  m = (((m - 1) % 12) + 12) % 12 + 1;
  return daysFromCivil(y, m, 1) + (day - 1) - BASE;
}

export function dateComponents(serial: number) {
  const whole = Math.floor(serial);
  const [year, month, day] = civilFromDays(whole + BASE);
  const seconds = Math.round((serial - whole) * 86400);
  return { year, month, day, hour: Math.trunc(seconds / 3600), second: seconds % 60 };
}
