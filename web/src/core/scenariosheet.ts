// Gespeicherte Szenarien als eigenes Blatt „App-Szenarien“ in der Excel-Datei: So sind sie mit der Datei in
// Google Drive gesichert und kommen beim nächsten Import (auch auf dem anderen iPhone) wieder in die App.
import type { Workbook } from './model';
import { StoredValue, storeValue } from './values';

export const SCENARIO_SHEET = 'App-Szenarien';
const HEADER = ['Szenario', 'Gespeichert am', 'Blatt', 'Zelle', 'Eingabe', 'Wert'];
const NOTE = 'Von der Renten-App geschrieben. Beim Import werden diese Szenarien in der App wiederhergestellt. Bitte nicht umbenennen.';

export interface ScenarioRecord {
  name: string;
  createdAt: number;
  changes: { sheet: string; address: string; label: string; value: StoredValue }[];
}

const stamp = (ms: number) => {
  const d = new Date(ms);
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}`;
};

/** Zeilen für das Blatt: eine Zeile je geänderter Eingabe. */
export function scenarioRows(list: ScenarioRecord[]): StoredValue[][] {
  const rows: StoredValue[][] = [[...HEADER, null, NOTE]];
  for (const s of list) for (const c of s.changes) rows.push([s.name, stamp(s.createdAt), c.sheet, c.address, c.label, c.value]);
  return rows;
}

/** Liest das Blatt wieder ein (Zeilen mit gleichem Namen und Zeitpunkt bilden ein Szenario). */
export function readScenarios(wb: Workbook): ScenarioRecord[] {
  const sheet = wb.sheet(SCENARIO_SHEET);
  if (!sheet) return [];
  const text = (r: number, c: number) => { const v = sheet.cell(r, c)?.value; return v === null || v === undefined ? '' : String(v).trim(); };
  if (text(1, 1) !== HEADER[0]) return [];
  const out = new Map<string, ScenarioRecord>();
  for (let r = 2; r <= sheet.rowCount; r++) {
    const name = text(r, 1), when = text(r, 2), address = text(r, 4).toUpperCase();
    if (!name || !/^[A-Z]+\d+$/.test(address)) continue;
    const parsed = Date.parse(when.replace(' ', 'T'));
    const key = `${name}\u0000${when}`;
    if (!out.has(key)) out.set(key, { name, createdAt: Number.isFinite(parsed) ? parsed : 0, changes: [] });
    const cell = sheet.cell(r, 6);
    out.get(key)!.changes.push({ sheet: text(r, 3), address, label: text(r, 5), value: cell ? storeValue(cell.value) : null });
  }
  return [...out.values()].filter((s) => s.changes.length);
}

/** Gleiche Szenarien (Name und Änderungen) nicht doppelt aufnehmen. */
export function mergeScenarios<T extends ScenarioRecord>(current: T[], incoming: ScenarioRecord[], make: (s: ScenarioRecord) => T): { list: T[]; added: number } {
  const sig = (s: ScenarioRecord) => JSON.stringify([s.name, s.changes.map((c) => [c.sheet, c.address, c.value])]);
  const known = new Set(current.map(sig));
  const list = [...current];
  let added = 0;
  for (const s of incoming) if (!known.has(sig(s))) { list.push(make(s)); known.add(sig(s)); added++; }
  return { list, added };
}
