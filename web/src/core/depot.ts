// Aktueller Depotstand direkt in der App: wirkt wie ein neuer Eintrag im Blatt „Updates-Log“
// (Datum, Parameter, Wert) – genau so, wie man ihn in der Tabelle selbst eintragen würde. Die Formeln der Datei
// nehmen dann den jüngsten Eintrag: Startkapital und Startdatum der Simulation folgen automatisch.
import type { Calculation } from './calc';
import { keyString } from './model';
import type { Workbook } from './model';
import type { Value } from './values';

export const LOG_SHEET = 'Updates-Log';
/** Parameter, unter dem das Updates-Log den Depotstand führt. */
export const DEPOT_PARAMETER = 'InitialCapital';

export interface DepotSlot {
  /** Freie Zeile direkt unter dem letzten Eintrag. */
  sheet: number; row: number;
  dateColumn: number; parameterColumn: number; valueColumn: number;
  parameter: string;
  /** Jüngster Depotstand laut Datei. */
  current: { value: number; date: number; row: number } | null;
}

export interface DepotEntry { value: number; /** Excel-Datum (Seriennummer) */ date: number }

const text = (v: Value | undefined) => (typeof v === 'string' ? v.trim() : '');

/**
 * Findet im Updates-Log die Spalten (Datum, Parameter, Wert), den jüngsten Depotstand und die erste freie Zeile.
 * null, wenn die Datei kein Updates-Log mit dem Parameter „InitialCapital“ hat.
 */
export function depotSlot(wb: Workbook, calc: Calculation): DepotSlot | null {
  const si = wb.sheetIndex(LOG_SHEET);
  if (si === null) return null;
  const sheet = wb.sheets[si];
  // Kopfzeile: Spalte mit „Parameter“; Datum links davon, Wert rechts davon (Aufbau des Updates-Logs)
  let headerRow = 0, parameterColumn = 0;
  for (let r = 1; r <= Math.min(10, sheet.rowCount) && !headerRow; r++) {
    for (let c = 1; c <= Math.min(10, sheet.columnCount); c++) {
      // Überschrift „Parameter“ (kurz) – nicht der Hinweistext darüber, der das Wort auch enthalten kann
      if (/^parameter\b/i.test(text(sheet.cell(r, c)?.cached)) && text(sheet.cell(r, c)?.cached).length <= 30) { headerRow = r; parameterColumn = c; break; }
    }
  }
  if (!headerRow || parameterColumn < 2) return null;
  const dateColumn = parameterColumn - 1, valueColumn = parameterColumn + 1;
  let lastRow = headerRow;
  let current: DepotSlot['current'] = null;
  for (let r = headerRow + 1; r <= sheet.rowCount; r++) {
    const parameter = text(calc.value(si, r, parameterColumn));
    if (!parameter) continue;
    lastRow = r;
    if (parameter.toLowerCase() !== DEPOT_PARAMETER.toLowerCase()) continue;
    const date = calc.value(si, r, dateColumn), value = calc.value(si, r, valueColumn);
    if (typeof date !== 'number' || typeof value !== 'number') continue;
    if (!current || date > current.date || (date === current.date && r > current.row)) current = { value, date, row: r };
  }
  if (!current) return null;
  return { sheet: si, row: lastRow + 1, dateColumn, parameterColumn, valueColumn, parameter: DEPOT_PARAMETER, current };
}

/** Die drei Zellen des neuen Eintrags als Überschreibungen (Schlüssel wie bei den Eingaben). */
export function depotOverrides(slot: DepotSlot, entry: DepotEntry): [string, Value][] {
  const key = (column: number): string => keyString({ sheet: slot.sheet, row: slot.row, column });
  return [[key(slot.dateColumn), entry.date], [key(slot.parameterColumn), slot.parameter], [key(slot.valueColumn), entry.value]];
}

/** Ist der Eintrag aus der App noch neuer als der jüngste Depotstand der (neu importierten) Datei? */
export const entryIsNewer = (slot: DepotSlot, entry: DepotEntry) => !slot.current || entry.date > slot.current.date;
