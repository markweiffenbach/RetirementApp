// Übersetzte Arbeitsmappe.
import type { Compiled } from './formula';
import type { Value } from './values';

export const enum CK { Const = 0, Formula = 1, ArrayFormula = 2, Spill = 3 }

export interface Cell {
  row: number;
  column: number;
  kind: CK;
  /** Formel-Index (Formula/ArrayFormula), sonst -1. */
  f: number;
  /** Bei Spill: Zelle der Matrixformel. */
  mr: number;
  mc: number;
  /** Bei Const: der Wert. */
  value: Value;
  style: number;
  /** Zuletzt in der Datei gespeicherter Wert. */
  cached: Value;
}

export interface CellStyle { numberFormat: string; bold: boolean; fontSize: number; italic: boolean }
export const STANDARD_STYLE: CellStyle = { numberFormat: 'General', bold: false, fontSize: 10, italic: false };

export interface Area { sheet: number; top: number; left: number; bottom: number; right: number }

export function makeArea(sheet: number, top: number, left: number, bottom: number, right: number): Area {
  return { sheet, top: Math.min(top, bottom), left: Math.min(left, right), bottom: Math.max(top, bottom), right: Math.max(left, right) };
}
export const areaRows = (a: Area) => a.bottom - a.top + 1;
export const areaColumns = (a: Area) => a.right - a.left + 1;

export interface Validation {
  kind: 'list' | 'decimal' | 'whole' | 'date' | 'other';
  options: string[];
  minimum: number | null;
  maximum: number | null;
  prompt: string;
  areas: Area[];
}

export class Sheet {
  readonly rowCount: number;
  readonly columnCount: number;
  private slots: Int32Array;

  constructor(readonly name: string, readonly cells: Cell[], readonly validations: Validation[]) {
    let r = 0, c = 0;
    for (const cell of cells) { if (cell.row > r) r = cell.row; if (cell.column > c) c = cell.column; }
    this.rowCount = r;
    this.columnCount = c;
    this.slots = new Int32Array(r * c).fill(-1);
    cells.forEach((cell, i) => { this.slots[(cell.row - 1) * c + (cell.column - 1)] = i; });
  }

  slot(row: number, column: number): number {
    if (row < 1 || column < 1 || row > this.rowCount || column > this.columnCount) return -1;
    return (row - 1) * this.columnCount + (column - 1);
  }

  cellAtSlot(slot: number): Cell | undefined {
    const i = this.slots[slot];
    return i >= 0 ? this.cells[i] : undefined;
  }

  cell(row: number, column: number): Cell | undefined {
    const s = this.slot(row, column);
    return s < 0 ? undefined : this.cellAtSlot(s);
  }

  validation(row: number, column: number): Validation | undefined {
    for (let i = this.validations.length - 1; i >= 0; i--) {
      const v = this.validations[i];
      if (v.areas.some((a) => row >= a.top && row <= a.bottom && column >= a.left && column <= a.right)) return v;
    }
    return undefined;
  }
}

export interface DefinedName { name: string; area: Area | null; constant: Value | null }

export type SeriesKind = 'line' | 'bar' | 'area';
export type Dash = 'solid' | 'dashed' | 'dotted' | 'dashDot';

export interface ChartSpecSeries {
  index: number;
  literalName: string | null;
  nameCell: Area | null;
  values: Area;
  categories: Area | null;
  kind: SeriesKind;
  colorHex: string;
  lineWidth: number;
  dash: Dash;
  secondaryAxis: boolean;
}

export interface ChartSpec {
  id: string;
  sheet: string;
  anchorRow: number;
  anchorColumn: number;
  title: string;
  xAxisTitle: string;
  yAxisTitle: string;
  secondaryAxisTitle: string;
  stackedBars: boolean;
  series: ChartSpecSeries[];
}

export class Workbook {
  private nameIndex = new Map<string, DefinedName>();
  private sheetByName = new Map<string, number>();
  private sheetByLower = new Map<string, number>();

  constructor(
    readonly sheets: Sheet[],
    readonly formulas: Compiled[],
    readonly formulaTexts: string[],
    readonly names: DefinedName[],
    readonly styles: CellStyle[],
    readonly charts: ChartSpec[],
    readonly importedAt: number,
  ) {
    for (const n of names) if (!this.nameIndex.has(n.name.toLowerCase())) this.nameIndex.set(n.name.toLowerCase(), n);
    sheets.forEach((s, i) => {
      if (!this.sheetByName.has(s.name)) this.sheetByName.set(s.name, i);
      if (!this.sheetByLower.has(s.name.toLowerCase())) this.sheetByLower.set(s.name.toLowerCase(), i);
    });
  }

  sheetIndex(name: string): number | null {
    return this.sheetByName.get(name) ?? this.sheetByLower.get(name.toLowerCase()) ?? null;
  }
  sheet(name: string): Sheet | null { const i = this.sheetIndex(name); return i === null ? null : this.sheets[i]; }
  definedName(name: string): DefinedName | undefined { return this.nameIndex.get(name.toLowerCase()); }
  style(cell: Cell | undefined): CellStyle {
    if (!cell || cell.style < 0 || cell.style >= this.styles.length) return STANDARD_STYLE;
    return this.styles[cell.style];
  }
  get formulaCellCount(): number {
    return this.sheets.reduce((n, s) => n + s.cells.filter((c) => c.kind !== CK.Const).length, 0);
  }
}

export interface CellKey { sheet: number; row: number; column: number }
export const keyString = (k: CellKey) => `${k.sheet}:${k.row}:${k.column}`;
export function parseKey(s: string): CellKey {
  const [sheet, row, column] = s.split(':').map(Number);
  return { sheet, row, column };
}
