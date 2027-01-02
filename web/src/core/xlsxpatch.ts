// Szenario als Excel-Datei: Die gespeicherte Original-Datei bekommt die in der App geänderten Eingaben als neue
// Zellwerte. Alles andere (Formeln, Formate, Diagramme, weitere Blätter) bleibt unverändert. Excel, Numbers und
// Google Tabellen rechnen beim Öffnen neu („fullCalcOnLoad“). Läuft vollständig auf dem Gerät.
import type { StoredValue } from './values';
import { XLSXError, XLSXPackage, parseAddress } from './xlsx';

export interface CellChange { sheet: string; address: string; value: StoredValue }

const esc = (s: string) => s
  // eslint-disable-next-line no-control-regex
  .replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g, '')
  .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

/** Neue Zelle mit dem bisherigen Format (Attribut s), damit Datum, Prozent und Währung erhalten bleiben. */
function cellXml(ref: string, style: string, v: StoredValue): string {
  const s = style ? ` s="${style}"` : '';
  if (v === null || v === '') return `<c r="${ref}"${s}/>`;
  if (typeof v === 'number') return `<c r="${ref}"${s}><v>${v}</v></c>`;
  if (typeof v === 'string') return `<c r="${ref}"${s} t="inlineStr"><is><t xml:space="preserve">${esc(v)}</t></is></c>`;
  if ('b' in v) return `<c r="${ref}"${s} t="b"><v>${v.b ? 1 : 0}</v></c>`;
  return `<c r="${ref}"${s} t="e"><v>${esc(v.e)}</v></c>`;
}

const reEsc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const colOf = (ref: string) => parseAddress(ref)?.column ?? 0;

/** Setzt eine Zelle im XML eines Tabellenblatts (ersetzt sie oder fügt sie in Zeile und Spalte richtig ein). */
export function setCell(xml: string, address: string, v: StoredValue): string {
  const ref = address.toUpperCase().replace(/\$/g, '');
  const pos = parseAddress(ref);
  if (!pos) throw new XLSXError(`Ungültige Zelle ${address}`);
  const p = '(?:\\w+:)?';
  const existing = new RegExp(`<${p}c\\b(?=[^>]*\\br="${reEsc(ref)}")[^>]*?(?:/>|>[\\s\\S]*?</${p}c>)`).exec(xml);
  if (existing) {
    const style = /\bs="(\d+)"/.exec(existing[0].slice(0, existing[0].indexOf('>') + 1))?.[1] ?? '';
    return xml.slice(0, existing.index) + cellXml(ref, style, v) + xml.slice(existing.index + existing[0].length);
  }
  // Neue Zelle: Format der Zelle direkt darüber übernehmen (z. B. Datum in einer neuen Zeile des Updates-Logs)
  const above = pos.row > 1 ? new RegExp(`<${p}c\\b(?=[^>]*\\br="${reEsc(ref.replace(/\d+$/, String(pos.row - 1)))}")[^>]*>`).exec(xml) : null;
  const cell = cellXml(ref, above ? /\bs="(\d+)"/.exec(above[0])?.[1] ?? '' : '', v);
  const row = new RegExp(`<${p}row\\b(?=[^>]*\\br="${pos.row}")[^>]*?(?:/>|>([\\s\\S]*?)</${p}row>)`).exec(xml);
  if (row) {
    const open = row[0].slice(0, row[0].indexOf('>') + 1);
    if (open.endsWith('/>')) return xml.slice(0, row.index) + open.slice(0, -2) + '>' + cell + '</row>' + xml.slice(row.index + row[0].length);
    const body = row[1] ?? '';
    let at = body.length;
    for (const m of body.matchAll(new RegExp(`<${p}c\\b[^>]*\\br="([A-Z]+)\\d+"`, 'g'))) if (colOf(m[1] + '1') > pos.column) { at = m.index!; break; }
    const start = row.index + open.length;
    return xml.slice(0, start + at) + cell + xml.slice(start + at);
  }
  // Zeile fehlt: vor der ersten Zeile mit höherer Nummer einfügen
  const newRow = `<row r="${pos.row}">${cell}</row>`;
  for (const m of xml.matchAll(new RegExp(`<${p}row\\b[^>]*\\br="(\\d+)"`, 'g'))) if (Number(m[1]) > pos.row) return xml.slice(0, m.index) + newRow + xml.slice(m.index);
  if (/<(\w+:)?sheetData\s*\/>/.test(xml)) return xml.replace(/<((?:\w+:)?)sheetData\s*\/>/, `<$1sheetData>${newRow}</$1sheetData>`);
  const end = new RegExp(`</${p}sheetData>`).exec(xml);
  if (!end) throw new XLSXError('Tabellenblatt ohne Zellbereich.');
  return xml.slice(0, end.index) + newRow + xml.slice(end.index);
}

/** Excel soll beim Öffnen alles neu berechnen (die gespeicherten Ergebnisse passen nicht mehr zu den Eingaben). */
export function forceRecalc(workbookXml: string): string {
  const calc = /<((?:\w+:)?)calcPr\b([^>]*?)(\/?)>/.exec(workbookXml);
  if (calc) {
    const attrs = calc[2].replace(/\s+fullCalcOnLoad="[^"]*"/, '');
    return workbookXml.slice(0, calc.index) + `<${calc[1]}calcPr${attrs} fullCalcOnLoad="1"${calc[3]}>` + workbookXml.slice(calc.index + calc[0].length);
  }
  // calcPr steht nach sheets, functionGroups, externalReferences und definedNames
  let at = -1, prefix = '';
  for (const tag of ['sheets', 'functionGroups', 'externalReferences', 'definedNames']) {
    const m = new RegExp(`</((?:\\w+:)?)${tag}>|<((?:\\w+:)?)${tag}\\s*/>`).exec(workbookXml);
    if (m) { at = m.index + m[0].length; prefix = m[1] ?? m[2] ?? ''; }
  }
  if (at < 0) throw new XLSXError('Arbeitsmappe ohne Tabellenblätter.');
  return workbookXml.slice(0, at) + `<${prefix}calcPr fullCalcOnLoad="1"/>` + workbookXml.slice(at);
}

/** Ergebnis einer Formelzelle als <v> mit passendem Typ (die Formel selbst bleibt). */
function cachedCell(attrs: string, body: string, prefix: string, v: StoredValue): string {
  const f = new RegExp(`<${prefix}f\\b[^>]*?(?:/>|>[\\s\\S]*?</${prefix}f>)`).exec(body)?.[0];
  if (!f) return '';
  const a = attrs.replace(/\s+t="[^"]*"/, '');
  let t = '', val = '';
  if (v === null) { t = 'str'; val = ''; }
  else if (typeof v === 'number') val = String(v);
  else if (typeof v === 'string') { t = 'str'; val = esc(v); }
  else if ('b' in v) { t = 'b'; val = v.b ? '1' : '0'; }
  else { t = 'e'; val = esc(v.e); }
  return `<${prefix}c${a}${t ? ` t="${t}"` : ''}>${f}<${prefix}v>${val}</${prefix}v></${prefix}c>`;
}

/** Ein Durchlauf über das Blatt: Eingaben ersetzen, Formel-Ergebnisse auffrischen; fehlende Eingabezellen danach einfügen. */
export function patchSheet(xml: string, inputs: Map<string, StoredValue>, cached: Map<string, StoredValue>): string {
  const done = new Set<string>();
  const out = xml.replace(/<((?:\w+:)?)c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/\1c>)/g, (whole, prefix: string, attrs: string, body: string | undefined) => {
    const ref = /\br="([A-Z]+\d+)"/.exec(attrs)?.[1];
    if (!ref) return whole;
    if (inputs.has(ref)) {
      done.add(ref);
      const style = /\bs="(\d+)"/.exec(attrs)?.[1] ?? '';
      const cell = cellXml(ref, style, inputs.get(ref)!);
      return prefix ? cell.replace(/<(\/?)c\b/g, `<$1${prefix}c`).replace(/<(\/?)(v|is|t)\b/g, `<$1${prefix}$2`) : cell;
    }
    if (body && cached.has(ref)) return cachedCell(attrs, body, prefix, cached.get(ref)!) || whole;
    return whole;
  });
  let result = out;
  for (const [ref, v] of inputs) if (!done.has(ref)) result = setCell(result, ref, v);
  return result;
}

/**
 * Original-Datei + Änderungen → neue .xlsx (als Bytes). `results` sind die Ergebnisse der Formelzellen, wie die App sie
 * mit den Änderungen berechnet hat – so zeigen auch Vorschauen ohne eigene Neuberechnung (z. B. auf dem iPhone) die neuen Zahlen.
 */
/** Zusätzliches Blatt (z. B. „App-Szenarien“): Zeilen mit Werten; ein vorhandenes Blatt gleichen Namens wird ersetzt. */
export interface ExtraSheet { name: string; rows: StoredValue[][] }

function columnName(i: number): string {
  let s = '';
  for (let n = i + 1; n > 0; n = Math.floor((n - 1) / 26)) s = String.fromCharCode(65 + ((n - 1) % 26)) + s;
  return s;
}

export function sheetXml(rows: StoredValue[][]): string {
  const body = rows.map((row, r) => `<row r="${r + 1}">${row.map((v, c) => (v === null || v === '' ? '' : cellXml(columnName(c) + (r + 1), '', v))).join('')}</row>`).join('');
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    + `<sheetData>${body}</sheetData></worksheet>`;
}

/** Neues Blatt in workbook.xml, den Beziehungen und den Inhaltstypen eintragen. */
function addSheet(files: Map<string, Uint8Array>, name: string, xml: string) {
  const dec = new TextDecoder('utf-8'), enc = new TextEncoder();
  let n = 1;
  while (files.has(`xl/worksheets/sheet${n}.xml`)) n++;
  const path = `xl/worksheets/sheet${n}.xml`;
  files.set(path, enc.encode(xml));
  let rels = dec.decode(files.get('xl/_rels/workbook.xml.rels')!);
  let rid = 1;
  while (new RegExp(`Id="rId${rid}"`).test(rels)) rid++;
  rels = rels.replace(/<\/Relationships>\s*$/, `<Relationship Id="rId${rid}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${n}.xml"/></Relationships>`);
  files.set('xl/_rels/workbook.xml.rels', enc.encode(rels));
  let wb = dec.decode(files.get('xl/workbook.xml')!);
  const ids = [...wb.matchAll(/<(?:\w+:)?sheet\b[^>]*\bsheetId="(\d+)"/g)].map((m) => Number(m[1]));
  const relPrefix = /xmlns:(\w+)="http:\/\/schemas\.openxmlformats\.org\/officeDocument\/2006\/relationships"/.exec(wb)?.[1] ?? 'r';
  const closing = /<\/((?:\w+:)?)sheets>/.exec(wb);
  if (!closing) throw new XLSXError('Arbeitsmappe ohne Tabellenblätter.');
  wb = wb.slice(0, closing.index) + `<${closing[1]}sheet name="${esc(name)}" sheetId="${Math.max(0, ...ids) + 1}" ${relPrefix}:id="rId${rid}"/>` + wb.slice(closing.index);
  files.set('xl/workbook.xml', enc.encode(wb));
  const ctName = [...files.keys()].find((k) => k.toLowerCase() === '[content_types].xml');
  if (ctName) {
    let ct = dec.decode(files.get(ctName)!);
    ct = ct.replace(/<\/Types>\s*$/, `<Override PartName="/${path}" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>`);
    files.set(ctName, enc.encode(ct));
  }
}

export async function patchWorkbook(bytes: Uint8Array, changes: CellChange[], results: CellChange[] = [], extra: ExtraSheet[] = []): Promise<Uint8Array> {
  const pkg = await XLSXPackage.open(bytes);
  const dec = new TextDecoder('utf-8'), enc = new TextEncoder();
  const bySheet = new Map<string, { inputs: Map<string, StoredValue>; cached: Map<string, StoredValue> }>();
  const slot = (sheet: string) => {
    const path = pkg.sheetPath(sheet);
    if (!path) throw new XLSXError(`Tabellenblatt „${sheet}“ fehlt in der Datei.`);
    if (!bySheet.has(path)) bySheet.set(path, { inputs: new Map(), cached: new Map() });
    return bySheet.get(path)!;
  };
  for (const c of changes) slot(c.sheet).inputs.set(c.address.toUpperCase().replace(/\$/g, ''), c.value);
  for (const c of results) if (pkg.sheetPath(c.sheet)) slot(c.sheet).cached.set(c.address.toUpperCase().replace(/\$/g, ''), c.value);
  const files = new Map<string, Uint8Array>();
  for (const name of pkg.archive.names()) {
    if (name.endsWith('/')) continue;
    let data = await pkg.archive.read(name);
    if (!data) continue;
    const edits = bySheet.get(name);
    if (edits) data = enc.encode(patchSheet(dec.decode(data), edits.inputs, edits.cached));
    else if (name === 'xl/workbook.xml') data = enc.encode(forceRecalc(dec.decode(data)));
    files.set(name, data);
  }
  for (const sheet of extra) {
    const existing = pkg.sheetPath(sheet.name);
    if (existing && files.has(existing)) files.set(existing, enc.encode(sheetXml(sheet.rows)));
    else addSheet(files, sheet.name, sheetXml(sheet.rows));
  }
  return zip([...files].map(([name, data]) => ({ name, data })));
}

// ---------- ZIP schreiben (komprimiert, wenn der Browser es kann) ----------

const CRC_TABLE = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; t[n] = c >>> 0; }
  return t;
})();

export function crc32(data: Uint8Array): number {
  let c = 0xffffffff;
  for (let i = 0; i < data.length; i++) c = CRC_TABLE[(c ^ data[i]) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

async function deflate(data: Uint8Array): Promise<Uint8Array | null> {
  if (typeof CompressionStream === 'undefined') return null;
  try {
    const stream = new Blob([data as BlobPart]).stream().pipeThrough(new CompressionStream('deflate-raw'));
    return new Uint8Array(await new Response(stream).arrayBuffer());
  } catch { return null; }
}

export async function zip(entries: { name: string; data: Uint8Array }[]): Promise<Uint8Array> {
  const enc = new TextEncoder();
  const parts: Uint8Array[] = [];
  const central: Uint8Array[] = [];
  let offset = 0;
  for (const e of entries) {
    const name = enc.encode(e.name);
    const crc = crc32(e.data);
    const packed = e.data.length > 512 ? await deflate(e.data) : null;
    const useDeflate = packed !== null && packed.length < e.data.length;
    const body = useDeflate ? packed! : e.data;
    const method = useDeflate ? 8 : 0;
    const local = new Uint8Array(30 + name.length);
    const lv = new DataView(local.buffer);
    lv.setUint32(0, 0x04034b50, true); lv.setUint16(4, 20, true); lv.setUint16(6, 0x0800, true); lv.setUint16(8, method, true);
    lv.setUint16(10, 0, true); lv.setUint16(12, 0x21, true); lv.setUint32(14, crc, true);
    lv.setUint32(18, body.length, true); lv.setUint32(22, e.data.length, true); lv.setUint16(26, name.length, true);
    local.set(name, 30);
    const cen = new Uint8Array(46 + name.length);
    const cv = new DataView(cen.buffer);
    cv.setUint32(0, 0x02014b50, true); cv.setUint16(4, 20, true); cv.setUint16(6, 20, true); cv.setUint16(8, 0x0800, true);
    cv.setUint16(10, method, true); cv.setUint16(12, 0, true); cv.setUint16(14, 0x21, true); cv.setUint32(16, crc, true);
    cv.setUint32(20, body.length, true); cv.setUint32(24, e.data.length, true); cv.setUint16(28, name.length, true);
    cv.setUint32(42, offset, true);
    cen.set(name, 46);
    parts.push(local, body);
    central.push(cen);
    offset += local.length + body.length;
  }
  const cdSize = central.reduce((n, c) => n + c.length, 0);
  const end = new Uint8Array(22);
  const ev = new DataView(end.buffer);
  ev.setUint32(0, 0x06054b50, true); ev.setUint16(8, entries.length, true); ev.setUint16(10, entries.length, true);
  ev.setUint32(12, cdSize, true); ev.setUint32(16, offset, true);
  const all = [...parts, ...central, end];
  const out = new Uint8Array(all.reduce((n, p) => n + p.length, 0));
  let o = 0;
  for (const p of all) { out.set(p, o); o += p.length; }
  return out;
}
