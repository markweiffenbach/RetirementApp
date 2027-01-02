// Tests des Rechenkerns mit einer erfundenen Arbeitsmappe (tests/fixtures/beispiel.xlsx, erzeugt mit beispiel.py).
// Die Ergebnisse hat LibreOffice berechnet und in der Datei gespeichert – die App muss genau dasselbe rechnen.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { Calculation, numKey } from '../src/core/calc';
import { runConsistency } from '../src/core/consistency';
import { loadWorkbook } from '../src/core/loader';
import { CK, Workbook } from '../src/core/model';
import { buildYearTable, inputItems, looksLikeYearLabel } from '../src/core/plan';
import { ACTUALS_SHEET, actualRows, compare, defaultColumn, depotInput, mergeActuals, planColumns, planPath, putActual, readActuals } from '../src/core/actuals';
import { backupDue, daysSinceBackup, normalizeBackup } from '../src/core/backup';
import { SCENARIO_SHEET, mergeScenarios, readScenarios, scenarioRows } from '../src/core/scenariosheet';
import { StoredValue, Value, loadValue, storeValue } from '../src/core/values';
import { a1, parseAddress } from '../src/core/xlsx';
import { forceRecalc, patchWorkbook, setCell } from '../src/core/xlsxpatch';
import { DEPOT_PARAMETER, depotOverrides, depotSlot, entryIsNewer } from '../src/core/depot';
import { buildXlsx } from '../src/shared/xlsxwrite';
import { serialDate } from '../src/core/numfmt';
import { deviceKind, deviceText, setupProblem, unlockProblem } from '../src/shared/device';
import { VaultError } from '../src/shared/vault';

const tests: [string, () => void | Promise<void>][] = [];
const test = (name: string, fn: () => void | Promise<void>) => tests.push([name, fn]);

const FIXTURE = new Uint8Array(readFileSync('tests/fixtures/beispiel.xlsx'));
let wb: Workbook;

function valueAt(w: Workbook, calc: Calculation, ref: string): Value {
  const [sheet, cell] = ref.split('!');
  const pos = parseAddress(cell)!;
  return calc.value(w.sheetIndex(sheet)!, pos.row, pos.column);
}
function override(w: Workbook, ref: string, v: Value): Map<number, Value> {
  const [sheet, cell] = ref.split('!');
  const pos = parseAddress(cell)!;
  return new Map([[numKey(w.sheetIndex(sheet)!, pos.row, pos.column), v]]);
}
function results(w: Workbook, calc: Calculation) {
  const out: { sheet: string; address: string; value: StoredValue }[] = [];
  w.sheets.forEach((sh, si) => { for (const c of sh.cells) if (c.kind !== CK.Const) out.push({ sheet: sh.name, address: a1(c.row, c.column), value: storeValue(calc.value(si, c.row, c.column)) }); });
  return out;
}

test('Arbeitsmappe laden', async () => {
  wb = await loadWorkbook(FIXTURE.slice());
  assert.deepEqual(wb.sheets.map((s) => s.name), ['Eingaben', 'Rechnung', 'Simulation']);
  assert.ok(wb.formulas.length >= 20);
});

test('App rechnet jede Formel wie die Datei', () => {
  const report = runConsistency(wb);
  assert.ok(report.checkedCells >= 60, `nur ${report.checkedCells} Formelzellen`);
  assert.deepEqual(report.mismatches.map((m) => `${m.sheetName}!${m.address}: App ${m.appText} · Datei ${m.fileText}`), []);
});

test('Eingaben erkennen', () => {
  const items = inputItems(wb);
  const by = (label: string) => items.find((i) => i.label === label)!;
  assert.equal(items.length, 8);
  assert.equal(by('Rente ab').control.type, 'choice');
  assert.deepEqual((by('Rente ab').control as { options: string[] }).options, ['mit 63', 'mit 67']);
  assert.equal(by('Rendite Depot').control.type, 'percent');
  assert.equal(by('Geburtsjahr').control.type, 'fixed');
  assert.equal(by('Depot heute').original, 250000);
  assert.equal(by('Arbeitsende (Jahr)').section, 'Zentrale Annahmen');
});

test('Jahreszahlen in Eingaben erkennen, Beträge nicht', () => {
  for (const l of ['Arbeitsende (Jahr)', 'Zieljahr', 'Geld soll reichen bis', 'Rentenbeginn', 'Jahr des Hausverkaufs', 'Erbe ab'])
    assert.ok(looksLikeYearLabel(l), l);
  for (const l of ['Ausgaben pro Jahr', 'Zuschuss je Jahr', 'Sparrate', 'Rente pro Jahr (netto)', 'Rendite Depot', 'Anzahl Jahre', 'Depot heute', 'Kosten bis zum Einzug', 'Dividende'])
    assert.ok(!looksLikeYearLabel(l), l);
});

test('Geänderte Eingaben rechnen alles Abhängige neu', () => {
  const base = new Calculation(wb);
  assert.equal(valueAt(wb, base, 'Rechnung!B4'), 335023.91);
  const more = new Calculation(wb, override(wb, 'Eingaben!C5', 300000));
  assert.equal(valueAt(wb, more, 'Rechnung!B4'), Math.round(300000 * 1.05 ** 6 * 100) / 100);
  const early = new Calculation(wb, override(wb, 'Eingaben!C7', 'mit 63'));
  assert.equal(valueAt(wb, early, 'Rechnung!B1'), 2033);
  assert.equal(valueAt(wb, early, 'Rechnung!B6'), '36000 € bei mit 63');
  const stop = new Calculation(wb, override(wb, 'Eingaben!C2', 2030));
  assert.equal(valueAt(wb, stop, 'Rechnung!B3'), 4);
  assert.equal(valueAt(wb, stop, 'Rechnung!B8'), 6);
});

test('Zellen in der Datei setzen', () => {
  assert.equal(setCell('<sheetData><row r="1"><c r="A1"/><c r="C1" s="2"><v>1</v></c></row></sheetData>', 'B1', 5),
    '<sheetData><row r="1"><c r="A1"/><c r="B1"><v>5</v></c><c r="C1" s="2"><v>1</v></c></row></sheetData>');
  assert.equal(setCell('<sheetData><row r="1"><c r="C1" s="2" t="s"><v>1</v></c></row></sheetData>', 'C1', 'x&y'),
    '<sheetData><row r="1"><c r="C1" s="2" t="inlineStr"><is><t xml:space="preserve">x&amp;y</t></is></c></row></sheetData>');
  assert.equal(setCell('<sheetData><row r="1"/><row r="5"/></sheetData>', 'A3', { b: true }), '<sheetData><row r="1"/><row r="3"><c r="A3" t="b"><v>1</v></c></row><row r="5"/></sheetData>');
  assert.equal(setCell('<sheetData/>', 'B2', 1), '<sheetData><row r="2"><c r="B2"><v>1</v></c></row></sheetData>');
  assert.equal(setCell('<row r="1"><c r="B10"><v>1</v></c><c r="B1"><v>2</v></c></row>', 'B1', 3), '<row r="1"><c r="B10"><v>1</v></c><c r="B1"><v>3</v></c></row>');
  assert.match(forceRecalc('<workbook><sheets/><definedNames><definedName/></definedNames></workbook>'), /<\/definedNames><calcPr fullCalcOnLoad="1"\/>/);
  assert.match(forceRecalc('<workbook><sheets/><calcPr calcId="1" fullCalcOnLoad="0"/></workbook>'), /<calcPr calcId="1" fullCalcOnLoad="1"\/>/);
});

test('Szenario als Excel-Datei: Werte, Ergebnisse und Szenarien-Blatt', async () => {
  const changes = [{ sheet: 'Eingaben', address: 'C5', value: 300000 as StoredValue }, { sheet: 'Eingaben', address: 'C7', value: 'mit 63' as StoredValue }];
  const ov = new Map<number, Value>();
  for (const c of changes) { const p = parseAddress(c.address)!; ov.set(numKey(0, p.row, p.column), loadValue(c.value)); }
  const scenarios = [
    { name: 'Früher aufhören', createdAt: Date.UTC(2026, 11, 1, 9, 30), changes: [{ sheet: 'Eingaben', address: 'C2', label: 'Arbeitsende (Jahr)', value: 2030 as StoredValue }] },
    { name: 'Mit 63', createdAt: Date.UTC(2026, 11, 2, 10, 0), changes: [{ sheet: 'Eingaben', address: 'C7', label: 'Rente ab', value: 'mit 63' as StoredValue }, { sheet: 'Eingaben', address: 'C3', label: 'Rendite Depot', value: 0.04 as StoredValue }] },
  ];
  const bytes = await patchWorkbook(FIXTURE.slice(), changes, results(wb, new Calculation(wb, ov)), [{ name: SCENARIO_SHEET, rows: scenarioRows(scenarios) }]);
  const out = await loadWorkbook(bytes.slice());
  assert.deepEqual(out.sheets.map((s) => s.name), ['Eingaben', 'Rechnung', 'Simulation', SCENARIO_SHEET]);
  // Neue Eingaben in der Datei, gespeicherte Ergebnisse passen dazu
  const calc = new Calculation(out);
  assert.equal(valueAt(out, calc, 'Eingaben!C5'), 300000);
  assert.equal(valueAt(out, calc, 'Rechnung!B1'), 2033);
  assert.deepEqual(runConsistency(out, calc).mismatches, []);
  assert.equal(out.sheet('Rechnung')!.cell(4, 2)!.cached, Math.round(300000 * 1.05 ** 6 * 100) / 100);
  // Szenarien kommen zurück, gleiche werden nicht doppelt aufgenommen
  const back = readScenarios(out);
  assert.equal(back.length, 2);
  assert.equal(back[1].name, 'Mit 63');
  assert.deepEqual(back[1].changes.map((c) => [c.address, c.value]), [['C7', 'mit 63'], ['C3', 0.04]]);
  const merged = mergeScenarios([{ ...scenarios[0], id: 'a' }], back, (s) => ({ ...s, id: 'neu' }));
  assert.equal(merged.added, 1);
  assert.equal(merged.list.length, 2);
  // Erneut exportieren ersetzt das Blatt statt ein zweites anzulegen
  const again = await patchWorkbook(bytes.slice(), [], [], [{ name: SCENARIO_SHEET, rows: scenarioRows(scenarios.slice(0, 1)) }]);
  const out2 = await loadWorkbook(again.slice());
  assert.equal(out2.sheets.length, 4);
  assert.equal(readScenarios(out2).length, 1);
});

test('Soll-Ist-Vergleich: Plan-Spalte, Abweichung, Excel-Blatt', async () => {
  const table = buildYearTable(new Calculation(wb))!;
  const cols = planColumns(table);
  assert.deepEqual(cols.map((c) => c.header), ['Depot Ende']);
  const col = defaultColumn(cols)!;
  // Vorschlag: nominal vor „heutige €“, Depot vor Vermögen
  const pick = defaultColumn([{ index: 1, header: 'Vermögen gesamt', real: false }, { index: 2, header: 'Depot Jahresende (heutige €)', real: true }, { index: 3, header: 'Depot Jahresende', real: false }]);
  assert.equal(pick!.header, 'Depot Jahresende');
  let ist = putActual([], { year: 2028, value: 270000 });
  ist = putActual(ist, { year: 2027, value: 280000, note: 'mit Tagesgeld' });
  ist = putActual(ist, { year: 2028, value: 260000 });
  assert.deepEqual(ist.map((a) => a.year), [2027, 2028]);
  const rows = compare(table, col.index, [...ist, { year: 1999, value: 1 }]);
  assert.equal(rows[0].plan, null, 'kein Planjahr → keine Abweichung');
  assert.equal(rows[1].plan, 262500);
  assert.equal(rows[1].diff, 17500);
  assert.ok(Math.abs(rows[1].pct! - 17500 / 262500) < 1e-12);
  assert.equal(rows[2].diff, 260000 - 275625);
  const path = planPath(table, col.index, ist);
  assert.deepEqual([path[0].year, path[path.length - 1].year], [2027, 2033]);
  assert.equal(path[1].actual, 260000);
  assert.equal(depotInput(inputItems(wb))!.label, 'Depot heute');
  // In die Excel-Sicherung und zurück
  const bytes = await patchWorkbook(FIXTURE.slice(), [], [], [{ name: ACTUALS_SHEET, rows: actualRows(ist) }]);
  const back = readActuals(await loadWorkbook(bytes.slice()));
  assert.deepEqual(back, ist);
  const merged = mergeActuals([{ year: 2028, value: 1 }], back);
  assert.equal(merged.added, 1, 'in der App erfasste Jahre bleiben');
  assert.deepEqual(merged.list, [{ year: 2027, value: 280000, note: 'mit Tagesgeld' }, { year: 2028, value: 1 }]);
});

test('Sicherung: fällig nur mit eigenen Daten, nach Ablauf und nach Änderungen', () => {
  const day = 86_400_000, now = 1000 * day;
  const b = (p: object) => normalizeBackup({ days: 30, ...p });
  assert.equal(backupDue(b({}), false, now), false, 'nur die importierte Datei → nichts zu sichern');
  assert.equal(backupDue(b({}), true, now), true, 'noch nie gesichert');
  assert.equal(backupDue(b({ days: 0 }), true, now), false, 'Erinnerung aus');
  assert.equal(backupDue(b({ at: now - 29 * day, changedAt: now }), true, now), false);
  assert.equal(backupDue(b({ at: now - 30 * day, changedAt: now - day }), true, now), true);
  assert.equal(backupDue(b({ at: now - 90 * day, changedAt: now - 91 * day }), true, now), false, 'seitdem nichts geändert');
  // Stand älterer App-Versionen: nur { at }
  assert.deepEqual(normalizeBackup({ at: 5 }), { at: 5, changedAt: null, days: 30 });
  assert.equal(backupDue(normalizeBackup({ at: now - 40 * day }), true, now), true);
  assert.equal(daysSinceBackup(b({ at: now - 2.5 * day }), now), 2);
});


test('Aktueller Depotstand: wirkt wie ein neuer Eintrag im Updates-Log', async () => {
  // Erfundene Mini-Datei: Updates-Log und eine Formel, die – wie im echten Modell – den jüngsten Depotstand liest
  const latest = "SUMPRODUCT(('Updates-Log'!$B$3:$B$50=\"InitialCapital\")*('Updates-Log'!$A$3:$A$50=MAX(('Updates-Log'!$B$3:$B$50=\"InitialCapital\")*'Updates-Log'!$A$3:$A$50))*'Updates-Log'!$C$3:$C$50)";
  const bytes = buildXlsx([
    { name: 'Updates-Log', rows: [['Hier jeden neuen Depotstand eintragen (Datum, Parameter, Wert) – nichts überschreiben.'], ['Datum (Stand)', 'Parameter', 'Neuer Wert'],
      [{ date: '2025-01-01' }, 'InitialCapital', 150000], [{ date: '2026-09-28' }, 'InitialCapital', 200000], [{ date: '2026-10-01' }, 'PKVMonthly', 500]] },
    { name: 'Berechnung', rows: [['Name', 'Wert'], ['Depot heute', { formula: latest, money: 200000 }],
      ['Stand', { formula: "MAX(('Updates-Log'!$B$3:$B$50=\"InitialCapital\")*'Updates-Log'!$A$3:$A$50)", money: serialDate(2026, 9, 28) }]] },
  ]);
  const w = await loadWorkbook(bytes);
  const slot = depotSlot(w, new Calculation(w));
  assert.ok(slot, 'Updates-Log erkannt');
  assert.equal(slot!.row, 6, 'erste freie Zeile unter dem letzten Eintrag (Hinweistext darüber zählt nicht als Kopfzeile)');
  assert.deepEqual([slot!.dateColumn, slot!.parameterColumn, slot!.valueColumn], [1, 2, 3]);
  assert.equal(slot!.parameter, DEPOT_PARAMETER);
  assert.equal(slot!.current!.value, 200000);
  assert.equal(slot!.current!.date, serialDate(2026, 9, 28));

  const entry = { value: 215000, date: serialDate(2026, 12, 30) };
  assert.equal(entryIsNewer(slot!, entry), true);
  assert.equal(entryIsNewer(slot!, { value: 1, date: serialDate(2026, 9, 1) }), false);
  const overrides = new Map<number, Value>(depotOverrides(slot!, entry).map(([k, v]) => {
    const [sh, r, c] = k.split(':').map(Number);
    return [numKey(sh, r, c), v];
  }));
  const calc = new Calculation(w, overrides);
  assert.equal(valueAt(w, calc, 'Berechnung!B2'), 215000, 'Formel nimmt den neuen Stand');
  assert.equal(valueAt(w, calc, 'Berechnung!B3'), serialDate(2026, 12, 30), 'und das neue Datum');
  // Ohne Eintrag unverändert
  assert.equal(valueAt(w, new Calculation(w), 'Berechnung!B2'), 200000);
});

test('Excel-Datei: neue Zelle übernimmt das Format der Zelle darüber', () => {
  const xml = '<worksheet><sheetData><row r="1"><c r="A1" s="7"><v>46000</v></c></row></sheetData></worksheet>';
  const out = setCell(xml, 'A2', 46100);
  assert.match(out, /<c r="A2" s="7"><v>46100<\/v><\/c>/);
  assert.match(setCell(xml, 'B2', 1), /<c r="B2"><v>1<\/v><\/c>/, 'ohne Zelle darüber kein Format');
});

test('Gerät und Entsperrung: Bezeichnungen und Hilfe bei Fehlern', () => {
  const mac = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15';
  const iphone = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Mobile/15E148 Safari/604.1';
  assert.equal(deviceKind(iphone, 5), 'iphone');
  assert.equal(deviceKind(mac, 0), 'mac');
  assert.equal(deviceKind(mac, 5), 'ipad', 'iPads melden sich als Mac');
  assert.equal(deviceKind('Mozilla/5.0 (Windows NT 10.0; Win64; x64)', 0), 'other');
  const m = deviceText('mac'), i = deviceText('iphone');
  assert.deepEqual([m.bio, m.diesem, i.bio, i.diesem], ['Touch ID', 'diesem Mac', 'Face ID', 'diesem iPhone']);
  assert.match(setupProblem(new VaultError('cancelled'), false, m)!, /zugeklappt.*Schlüsselbund.*Passwort festlegen/);
  assert.match(setupProblem(new VaultError('cancelled'), false, i)!, /^Face ID wurde abgebrochen.*Passwort festlegen/);
  assert.match(setupProblem(new VaultError('confirm'), false, m)!, /„Mit Touch ID schützen“/);
  assert.match(setupProblem(new VaultError('confirm'), true, m)!, /„Touch ID einrichten“ tippen\.$/);
  assert.match(setupProblem(new VaultError('prf-unsupported'), false, i)!, /ab iOS 18/);
  assert.equal(setupProblem(new DOMException('voll', 'QuotaExceededError'), false, m), null, 'Speicherfehler ist kein Touch-ID-Problem');
  assert.equal(setupProblem(new Error('x'), false, m), null);
  assert.equal(unlockProblem(new VaultError('wrong-password'), true, m), 'Falsches Passwort.');
  assert.match(unlockProblem(new VaultError('cancelled'), true, m), /^Touch ID wurde abgebrochen.*Passwort eingeben/);
  assert.doesNotMatch(unlockProblem(new VaultError('cancelled'), false, i), /Passwort/);
});

let failed = 0;
for (const [name, fn] of tests) {
  try { await fn(); console.log('✓', name); } catch (e) { failed++; console.error('✗', name, '\n ', e instanceof Error ? e.message : e); }
}
if (failed) { console.error(`${failed} Test(s) fehlgeschlagen`); process.exit(1); }
console.log(`Alle ${tests.length} Tests bestanden.`);
