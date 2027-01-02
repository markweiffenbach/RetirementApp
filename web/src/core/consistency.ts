// Rechnet alle Formeln nach und vergleicht mit den in der Datei gespeicherten Ergebnissen.
import { Calculation } from './calc';
import { CK, Workbook } from './model';
import { a1 } from './xlsx';
import { FErr, Value, knownError } from './values';

export interface Mismatch { sheetName: string; address: string; formula: string; appText: string; fileText: string }
export interface ConsistencyReport { checkedCells: number; mismatches: Mismatch[]; bySheet: Record<string, number> }

export function numbersMatch(a: number, b: number): boolean {
  return Math.abs(a - b) <= Math.max(0.01, 1e-9 * Math.max(Math.abs(a), Math.abs(b)));
}

export function valuesMatch(c: Value, s: Value): boolean {
  if (typeof c === 'number' && typeof s === 'number') return numbersMatch(c, s);
  if (typeof c === 'string' && typeof s === 'string') return c === s;
  if (typeof c === 'boolean' && typeof s === 'boolean') return c === s;
  if (c instanceof FErr && s instanceof FErr) return c.code === s.code || (c.code !== '#N/A' && s.code !== '#N/A');
  if (c instanceof FErr && typeof s === 'string') return knownError(s) === c;
  if (typeof c === 'string' && s instanceof FErr) return knownError(c) === s;
  if (c === null && s === null) return true;
  if (c === null && typeof s === 'string' || typeof c === 'string' && s === null) return (c ?? s) === '';
  if (c === null && typeof s === 'number') return s === 0;
  if (typeof c === 'number' && s === null) return c === 0;
  if (typeof c === 'boolean' && typeof s === 'number') return (c ? 1 : 0) === s;
  if (typeof c === 'number' && typeof s === 'boolean') return (s ? 1 : 0) === c;
  return false;
}

export function describe(v: Value): string {
  if (typeof v === 'number') return String(v);
  if (typeof v === 'string') return `„${v}“`;
  if (typeof v === 'boolean') return v ? 'WAHR' : 'FALSCH';
  if (v === null) return '(leer)';
  if (v instanceof FErr) return v.code;
  return '(Feld)';
}

export function runConsistency(workbook: Workbook, calc = new Calculation(workbook)): ConsistencyReport {
  let checked = 0;
  const mismatches: Mismatch[] = [];
  const bySheet: Record<string, number> = {};
  workbook.sheets.forEach((sheet, si) => {
    for (const cell of sheet.cells) {
      if (cell.kind === CK.Const) continue;
      checked++;
      const computed = calc.value(si, cell.row, cell.column);
      if (valuesMatch(computed, cell.cached)) continue;
      bySheet[sheet.name] = (bySheet[sheet.name] ?? 0) + 1;
      let formula = '';
      if (cell.kind === CK.Spill) formula = `(Teil der Matrixformel in ${a1(cell.mr, cell.mc)})`;
      else formula = workbook.formulaTexts[cell.f] ?? '';
      mismatches.push({ sheetName: sheet.name, address: a1(cell.row, cell.column), formula, appText: describe(computed), fileText: describe(cell.cached) });
    }
  });
  return { checkedCells: checked, mismatches, bySheet };
}

export function consistencySummary(r: ConsistencyReport): string {
  if (!r.mismatches.length) return `Alle ${r.checkedCells.toLocaleString('de-DE')} Formelzellen stimmen mit der Datei überein.`;
  const sheets = Object.entries(r.bySheet).sort((a, b) => b[1] - a[1]).map(([k, v]) => `${k}: ${v}`).join(', ');
  return `${r.mismatches.length} von ${r.checkedCells.toLocaleString('de-DE')} Formelzellen weichen ab (${sheets}).`;
}
