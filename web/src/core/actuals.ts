// Soll-Ist-Vergleich: tatsächliche Depotstände zum Jahresende gegen den Plan aus der Datei.
// Die Ist-Werte liegen verschlüsselt in der App und werden in der Excel-Sicherung als Blatt „App-Ist-Werte“
// mitgeschrieben; beim Import (auch auf dem anderen iPhone) kommen sie wieder in die App.
import type { InputItem, YearTable } from './plan';
import type { Workbook } from './model';
import type { StoredValue } from './values';

export const ACTUALS_SHEET = 'App-Ist-Werte';
const HEADER = ['Jahr', 'Depot Ist (€)', 'Notiz'];
const NOTE = 'Von der Renten-App geschrieben: tatsächlicher Depotstand zum Jahresende. Beim Import kommen die Werte zurück in die App. Bitte nicht umbenennen.';

export interface Actual { year: number; value: number; note?: string }

export const sortActuals = (list: Actual[]) => [...list].sort((a, b) => a.year - b.year);

/** Ein Wert je Jahr; ein neuer Wert für ein vorhandenes Jahr ersetzt den alten. */
export function putActual(list: Actual[], a: Actual): Actual[] {
  return sortActuals([...list.filter((x) => x.year !== a.year), a]);
}

export function actualRows(list: Actual[]): StoredValue[][] {
  return [[...HEADER, null, NOTE], ...sortActuals(list).map((a) => [a.year, a.value, a.note ?? null] as StoredValue[])];
}

export function readActuals(wb: Workbook): Actual[] {
  const sheet = wb.sheet(ACTUALS_SHEET);
  if (!sheet) return [];
  const raw = (r: number, c: number) => sheet.cell(r, c)?.value;
  if (String(raw(1, 1) ?? '').trim() !== HEADER[0]) return [];
  const out: Actual[] = [];
  for (let r = 2; r <= sheet.rowCount; r++) {
    const y = Number(raw(r, 1)), v = typeof raw(r, 2) === 'number' ? (raw(r, 2) as number) : Number(String(raw(r, 2) ?? '').replace(/\./g, '').replace(',', '.'));
    if (!Number.isInteger(y) || y < 1900 || y > 2200 || !Number.isFinite(v)) continue;
    const note = String(raw(r, 3) ?? '').trim();
    out.push({ year: y, value: v, ...(note ? { note } : {}) });
  }
  return out.reduce<Actual[]>((l, a) => putActual(l, a), []);
}

/** Werte aus der Datei ergänzen Jahre, die in der App fehlen; in der App erfasste Werte bleiben. */
export function mergeActuals(current: Actual[], incoming: Actual[]): { list: Actual[]; added: number } {
  const known = new Set(current.map((a) => a.year));
  const fresh = incoming.filter((a) => !known.has(a.year));
  return { list: sortActuals([...current, ...fresh]), added: fresh.length };
}

// ---------- Vergleich ----------

export interface PlanColumn { index: number; header: string; real: boolean }

const isReal = (h: string) => /heutige|real|inflationsbereinigt|kaufkraft/i.test(h);

/** Spalten der Jahrestabelle, die als Soll in Frage kommen (Depot / Vermögen). */
export function planColumns(t: YearTable): PlanColumn[] {
  return t.headers.flatMap((header, index) =>
    /depot|vermögen|vermoegen/i.test(header) && t.rows.some((r) => r.cells[index]?.number !== null && r.cells[index]?.number !== undefined)
      ? [{ index, header, real: isReal(header) }] : []);
}

/** Vorschlag: Depot zum Jahresende in nominalen € (wie im Depotauszug), sonst die erste passende Spalte. */
export function defaultColumn(cols: PlanColumn[]): PlanColumn | null {
  const score = (c: PlanColumn) => (/depot/i.test(c.header) ? 4 : 0) + (/ende|jahresende/i.test(c.header) ? 2 : 0) + (c.real ? 0 : 1);
  return [...cols].sort((a, b) => score(b) - score(a) || a.index - b.index)[0] ?? null;
}

export interface Comparison { year: number; plan: number | null; actual: number; diff: number | null; pct: number | null; note?: string }

export function compare(t: YearTable, column: number, actuals: Actual[]): Comparison[] {
  const plan = new Map(t.rows.map((r) => [r.year, r.cells[column]?.number ?? null]));
  return sortActuals(actuals).map((a) => {
    const p = plan.get(a.year) ?? null;
    const diff = p === null ? null : a.value - p;
    return { year: a.year, plan: p, actual: a.value, diff, pct: p ? diff! / p : null, ...(a.note ? { note: a.note } : {}) };
  });
}

/** Planverlauf für die Grafik: vom ersten Planjahr bis einige Jahre nach dem letzten Ist-Wert. */
export function planPath(t: YearTable, column: number, actuals: Actual[], ahead = 5): { year: number; plan: number | null; actual: number | null }[] {
  const ist = new Map(actuals.map((a) => [a.year, a.value]));
  const last = Math.max(...actuals.map((a) => a.year), t.rows[0]?.year ?? 0);
  const first = Math.min(...actuals.map((a) => a.year), t.rows[0]?.year ?? Infinity);
  const years = new Set<number>([...t.rows.map((r) => r.year), ...ist.keys()]);
  const plan = new Map(t.rows.map((r) => [r.year, r.cells[column]?.number ?? null]));
  return [...years].filter((y) => y >= first && y <= last + ahead).sort((a, b) => a - b)
    .map((year) => ({ year, plan: plan.get(year) ?? null, actual: ist.get(year) ?? null }));
}

/** Eingabe für den heutigen Depotstand („Depot heute“, „Depot aktuell“, „Startkapital“ …). */
export function depotInput(items: InputItem[]): InputItem | null {
  return items.find((i) => i.control.type === 'amount' && /depot|vermögen|kapital/i.test(i.label) && /heute|aktuell|start|stand|jetzt/i.test(i.label)) ?? null;
}
