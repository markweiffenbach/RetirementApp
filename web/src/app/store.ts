// Zentrale App-Daten: Arbeitsmappe (im Worker), Ergebnisse mit Datei-Werten und mit geänderten Eingaben, Szenarien.
import type { InputItem, LogEntry, PlanSnapshot, TextParagraph, WorkStopCandidate, ChoiceOutcome, PlanMetrics } from '../core/plan';
import type { Goal, GoalRange, HistoryRun, HistorySetup, VariationResult, VariationSet } from '../core/analyses';
import type { Trace } from '../core/trace';
import type { Mismatch } from '../core/consistency';
import { DepotEntry, DepotSlot, depotOverrides, entryIsNewer } from '../core/depot';
import { StoredValue, Value, loadValue, storeValue, valuesEqual } from '../core/values';
import { a1 } from '../core/xlsx';
import { formatNumber } from '../core/numfmt';
import { patchWorkbook } from '../core/xlsxpatch';
import { SCENARIO_SHEET, ScenarioRecord, mergeScenarios, scenarioRows } from '../core/scenariosheet';
import { ACTUALS_SHEET, Actual, actualRows, mergeActuals, putActual } from '../core/actuals';
import { BackupState, backupDue, emptyBackup, normalizeBackup } from '../core/backup';
import { Vault } from '../shared/vault';

export interface WorkbookInfo {
  sheetCount: number; sheetNames: string[]; editableInputs: number; hasDashboard: boolean; hasMonteCarlo: boolean; missingNames: string[];
}
export interface ConsistencyInfo { checkedCells: number; mismatchCount: number; summary: string; mismatches: Mismatch[] }
export interface ScenarioChange { sheet: string; address: string; label: string; value: StoredValue }
export interface SavedScenario { id: string; name: string; changes: ScenarioChange[]; createdAt: number }

type Listener = () => void;
export type ExportKind = 'scenario' | 'backup';

class WorkerClient {
  private worker: Worker | null = null;
  private seq = 0;
  private pending = new Map<number, { resolve: (v: any) => void; reject: (e: Error) => void }>();
  onProgress: (message: string) => void = () => {};

  private ensure(): Worker {
    if (!this.worker) {
      this.worker = new Worker(new URL('./worker.js', document.baseURI));
      this.worker.onmessage = (e) => {
        const d = e.data;
        if (d.progress) { this.onProgress(d.progress); return; }
        const p = this.pending.get(d.id);
        if (!p) return;
        this.pending.delete(d.id);
        if (d.error) p.reject(new Error(d.error)); else p.resolve(d.result);
      };
      this.worker.onerror = (e) => {
        for (const p of this.pending.values()) p.reject(new Error(e.message || 'Rechenfehler'));
        this.pending.clear();
      };
    }
    return this.worker;
  }

  call<T>(type: string, payload: unknown = {}, transfer: Transferable[] = []): Promise<T> {
    const w = this.ensure();
    const id = ++this.seq;
    return new Promise<T>((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      w.postMessage({ id, type, payload }, transfer);
    });
  }

  terminate() {
    this.worker?.terminate();
    this.worker = null;
    for (const p of this.pending.values()) p.reject(new Error('abgebrochen'));
    this.pending.clear();
  }
}

export class PlanStore {
  readonly vault = new Vault();
  readonly worker = new WorkerClient();
  private listeners = new Set<Listener>();

  info: WorkbookInfo | null = null;
  inputs: InputItem[] = [];
  base: PlanSnapshot | null = null;
  scenario: PlanSnapshot | null = null;
  consistency: ConsistencyInfo | null = null;
  logEntries: LogEntry[] = [];
  guide: TextParagraph[] = [];
  changeLog: TextParagraph[] = [];
  importedAt: number | null = null;
  isLoading = false;
  isCalculating = false;
  progress = '';
  errorMessage: string | null = null;
  overrides = new Map<string, Value>();
  /** Freie Zeile im Updates-Log für einen neuen Depotstand (null: Datei hat kein passendes Updates-Log). */
  depotSlot: DepotSlot | null = null;
  /** In der App eingetragener aktueller Depotstand (wirkt wie ein neuer Eintrag im Updates-Log). */
  depotEntry: DepotEntry | null = null;
  /** Hinweis nach dem Import, z. B. wenn die Datei schon einen neueren Depotstand hat. */
  depotNotice: string | null = null;
  revision = 0;
  savedScenarios: SavedScenario[] = [];
  private recalcTimer: number | undefined;
  private recalcToken = 0;

  constructor() {
    this.worker.onProgress = (m) => { this.progress = m; this.emit(); };
  }

  subscribe(fn: Listener) { this.listeners.add(fn); return () => this.listeners.delete(fn); }
  emit() { for (const l of this.listeners) l(); }

  get hasPlan() { return this.base !== null; }
  get hasChanges() { return this.overrides.size > 0 || this.activeDepot !== null; }
  /** Eingetragener Depotstand, sofern er in dieser Datei wirken kann. */
  get activeDepot(): DepotEntry | null { return this.depotEntry && this.depotSlot ? this.depotEntry : null; }
  get current(): PlanSnapshot | null { return this.scenario ?? this.base; }
  get persons(): string[] {
    const t = this.base?.years;
    if (!t) return [];
    return t.headers.flatMap((h) => { const p = h.split(' ').filter(Boolean); return p.length === 2 && p[0].toLowerCase() === 'alter' ? [p[1]] : []; });
  }

  overrideList(): [string, StoredValue][] { return [...[...this.overrides].map(([k, v]): [string, StoredValue] => [k, storeValue(v)]), ...this.depotOverrideList()]; }
  /** Nur der eingetragene Depotstand als Überschreibungen. */
  depotOverrideList(): [string, StoredValue][] {
    const entry = this.activeDepot;
    return entry && this.depotSlot ? depotOverrides(this.depotSlot, entry).map(([k, v]): [string, StoredValue] => [k, storeValue(v)]) : [];
  }

  // ---------- Laden & Import ----------

  async loadStoredPlan() {
    if (this.base || this.isLoading) return;
    try {
      const data = await this.vault.get('workbook.xlsx');
      if (!data) return;
      this.importedAt = (await this.vault.getJSON<{ importedAt: number }>('meta'))?.importedAt ?? null;
      this.savedScenarios = (await this.vault.getJSON<SavedScenario[]>('scenarios')) ?? [];
      await this.loadActuals();
      this.backup = normalizeBackup(await this.vault.getJSON<Partial<BackupState>>('backup'));
      const changes = (await this.vault.getJSON<ScenarioChange[]>('changes')) ?? [];
      this.depotEntry = (await this.vault.getJSON<DepotEntry | null>('depot')) ?? null;
      await this.apply(data, changes);
    } catch (e) {
      this.errorMessage = message(e);
      this.emit();
    }
  }

  async importFile(file: File) {
    try {
      const data = new Uint8Array(await file.arrayBuffer());
      const previous = this.base ? this.changes() : (await this.vault.getJSON<ScenarioChange[]>('changes')) ?? [];
      await this.apply(data.slice(), previous);
      await this.vault.put('workbook.xlsx', data);
      // Szenarien aus dem Blatt „App-Szenarien“ übernehmen (nur beim Import, nicht bei jedem Start)
      const merged = mergeScenarios(this.savedScenarios, this.fileScenarios, (x) => ({ ...x, id: crypto.randomUUID() }));
      if (merged.added) { this.savedScenarios = merged.list; await this.vault.putJSON('scenarios', this.savedScenarios); }
      this.importedScenarios = merged.added;
      // Ist-Werte aus dem Blatt „App-Ist-Werte“: fehlende Jahre ergänzen
      await this.loadActuals();
      const ist = mergeActuals(this.actuals, this.fileActuals);
      if (ist.added) { this.actuals = ist.list; await this.vault.putJSON('actuals', { list: this.actuals, column: this.actualColumn }); }
      this.importedActuals = ist.added;
      this.importedAt = Date.now();
      await this.vault.putJSON('meta', { importedAt: this.importedAt, fileName: file.name });
      this.errorMessage = null;
    } catch (e) {
      this.errorMessage = message(e);
    }
    this.emit();
  }

  private async apply(data: Uint8Array, previousChanges: ScenarioChange[]) {
    this.isLoading = true;
    this.progress = 'Datei wird gelesen …';
    this.emit();
    try {
      const buffer = data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer;
      const loaded = await this.worker.call<{ info: WorkbookInfo; inputs: InputItem[]; scenarios: ScenarioRecord[]; actuals: Actual[]; depot: DepotSlot | null }>('load', { bytes: buffer }, [buffer]);
      this.fileScenarios = loaded.scenarios;
      this.depotSlot = loaded.depot;
      this.depotNotice = null;
      // Hat die (neu importierte) Datei schon einen neueren Depotstand, gilt der aus der Datei
      if (this.depotEntry && this.depotSlot && !entryIsNewer(this.depotSlot, this.depotEntry)) {
        this.depotNotice = `Die Datei enthält schon einen Depotstand vom ${formatNumber(this.depotSlot.current!.date, 'dd.mm.yyyy')} – der in der App eingetragene ältere Wert gilt nicht mehr.`;
        this.depotEntry = null;
        await this.vault.putJSON('depot', null);
      }
      this.fileActuals = loaded.actuals;
      this.info = loaded.info;
      this.inputs = loaded.inputs;
      this.progress = 'Rechne …';
      this.emit();
      this.base = await this.worker.call<PlanSnapshot>('snapshot', { overrides: [] });
      this.scenario = null;
      this.consistency = null;
      this.overrides = new Map();
      for (const c of previousChanges) {
        const item = this.inputs.find((i) => i.key.sheet === this.info!.sheetNames.indexOf(c.sheet) && a1(i.key.row, i.key.column) === c.address);
        if (!item) continue;
        const v = loadValue(c.value);
        if (!valuesEqual(v, item.original)) this.overrides.set(item.id, v);
      }
      this.revision++;
    } finally {
      this.isLoading = false;
      this.progress = '';
    }
    await this.persistChanges();
    if (this.hasChanges) this.scheduleRecalculation(true);
    this.emit();
    // Abgleich mit der Datei und Textblätter im Hintergrund
    try {
      const extras = await this.worker.call<{ consistency: ConsistencyInfo; log: LogEntry[]; guide: TextParagraph[]; changeLog: TextParagraph[] }>('extras');
      this.consistency = extras.consistency;
      this.logEntries = extras.log;
      this.guide = extras.guide;
      this.changeLog = extras.changeLog;
      this.emit();
    } catch { /* optional */ }
  }

  /** Beim Sperren: alles Entschlüsselte aus dem Speicher entfernen. */
  unload() {
    this.worker.terminate();
    this.info = null;
    this.inputs = [];
    this.base = null;
    this.scenario = null;
    this.consistency = null;
    this.logEntries = [];
    this.guide = [];
    this.changeLog = [];
    this.overrides = new Map();
    this.depotSlot = null;
    this.depotEntry = null;
    this.depotNotice = null;
    this.savedScenarios = [];
    this.actuals = [];
    this.actualColumn = null;
    this.fileActuals = [];
    this.isLoading = false;
    this.isCalculating = false;
    clearTimeout(this.recalcTimer);
  }

  async deleteAllData() {
    this.unload();
    this.importedAt = null;
    this.backup = emptyBackup();
    await this.vault.wipe();
    this.emit();
  }

  // ---------- Eingaben ----------

  valueOf(item: InputItem): Value { return this.overrides.get(item.id) ?? item.original; }
  isChanged(item: InputItem) { return this.overrides.has(item.id); }
  get changedItems() { return this.inputs.filter((i) => this.overrides.has(i.id)); }

  setValue(item: InputItem, value: Value) {
    if (valuesEqual(value, item.original)) {
      if (!this.overrides.has(item.id)) return;
      this.overrides.delete(item.id);
    } else {
      const old = this.overrides.get(item.id);
      if (old !== undefined && valuesEqual(old, value)) return;
      this.overrides.set(item.id, value);
    }
    this.revision++;
    this.scheduleRecalculation();
  }

  reset(item: InputItem) {
    if (!this.overrides.delete(item.id)) return;
    this.revision++;
    this.scheduleRecalculation(true);
  }

  resetAll() {
    if (!this.hasChanges) return;
    this.overrides = new Map();
    if (this.depotEntry) { this.depotEntry = null; void this.saveDepot(); }
    this.revision++;
    this.scheduleRecalculation(true);
  }

  // ---------- Aktueller Depotstand ----------

  /** Neuer Depotstand (Betrag in €, Datum als Excel-Seriennummer) – wie ein neuer Eintrag im Updates-Log. */
  async setDepot(entry: DepotEntry) {
    this.depotEntry = entry;
    this.depotNotice = null;
    await this.saveDepot();
    this.revision++;
    this.scheduleRecalculation(true);
  }

  async clearDepot() {
    if (!this.depotEntry) return;
    this.depotEntry = null;
    await this.saveDepot();
    this.revision++;
    this.scheduleRecalculation(true);
  }

  private async saveDepot() {
    try {
      await this.vault.putJSON('depot', this.depotEntry);
      await this.markChanged();
    } catch { /* gesperrt */ }
  }

  /** Der eingetragene Depotstand als Zelländerungen im Updates-Log (für die Excel-Dateien). */
  depotChanges(): ScenarioChange[] {
    const entry = this.activeDepot, slot = this.depotSlot;
    if (!entry || !slot || !this.info) return [];
    const sheet = this.info.sheetNames[slot.sheet];
    return [
      { sheet, address: a1(slot.row, slot.dateColumn), label: 'Depotstand: Datum', value: entry.date },
      { sheet, address: a1(slot.row, slot.parameterColumn), label: 'Depotstand: Parameter', value: slot.parameter },
      { sheet, address: a1(slot.row, slot.valueColumn), label: 'Depotstand', value: entry.value },
    ];
  }

  private scheduleRecalculation(immediately = false) {
    void this.persistChanges();
    clearTimeout(this.recalcTimer);
    const token = ++this.recalcToken;
    if (!this.hasChanges) {
      this.scenario = null;
      this.isCalculating = false;
      this.emit();
      return;
    }
    this.isCalculating = true;
    this.emit();
    const run = async () => {
      try {
        const snap = await this.worker.call<PlanSnapshot>('snapshot', { overrides: this.overrideList() });
        if (token !== this.recalcToken) return;
        this.scenario = snap;
      } catch (e) {
        if (token === this.recalcToken) this.errorMessage = message(e);
      }
      if (token === this.recalcToken) { this.isCalculating = false; this.emit(); }
    };
    if (immediately) void run(); else this.recalcTimer = window.setTimeout(run, 350);
  }

  // ---------- Excel-Dateien zum Sichern ----------

  /** Szenarien, die beim letzten Laden im Blatt „App-Szenarien“ standen, und wie viele davon neu waren. */
  private fileScenarios: ScenarioRecord[] = [];
  importedScenarios = 0;
  /** Druckdialog offen: dann nicht sperren, wenn die Seite kurz unsichtbar wird. */
  externalSince = 0;

  // ---------- Soll-Ist-Vergleich ----------

  /** Tatsächliche Depotstände zum Jahresende. */
  actuals: Actual[] = [];
  /** Gewählte Soll-Spalte der Jahrestabelle (Überschrift); null = Vorschlag der App. */
  actualColumn: string | null = null;
  private fileActuals: Actual[] = [];
  importedActuals = 0;

  private async loadActuals() {
    const saved = await this.vault.getJSON<{ list: Actual[]; column: string | null }>('actuals');
    this.actuals = saved?.list ?? [];
    this.actualColumn = saved?.column ?? null;
  }
  private async saveActuals() {
    await this.vault.putJSON('actuals', { list: this.actuals, column: this.actualColumn });
    await this.markChanged();
    this.emit();
  }
  async setActual(a: Actual) { this.actuals = putActual(this.actuals, a); await this.saveActuals(); }
  async deleteActual(year: number) { this.actuals = this.actuals.filter((a) => a.year !== year); await this.saveActuals(); }
  async setActualColumn(header: string | null) { this.actualColumn = header; await this.saveActuals(); }

  /**
   * Vorbereitete Dateien (Safari öffnet das Teilen-Menü nur direkt im Tipp, daher vorab im Hintergrund):
   * „scenario“ = Datei mit den geänderten Eingaben, „backup“ = unveränderte Datei; beide mit dem Blatt „App-Szenarien“.
   */
  private exports: Record<ExportKind, { key: string; file: File | null; error: string | null; timer: number }> = {
    scenario: { key: '', file: null, error: null, timer: 0 },
    backup: { key: '', file: null, error: null, timer: 0 },
  };

  exportFile(kind: ExportKind): { file: File | null; error: string | null } {
    const e = this.exports[kind];
    return { file: e.file, error: e.error };
  }

  /** Alles, was ins Blatt „App-Szenarien“ kommt: gespeicherte Szenarien und (bei der Sicherung) die ungespeicherten Änderungen. */
  private scenarioRecords(kind: ExportKind): ScenarioRecord[] {
    const list: ScenarioRecord[] = this.savedScenarios.map((s) => ({ name: s.name, createdAt: s.createdAt, changes: s.changes }));
    const current = this.changes();
    const sig = (c: ScenarioChange[]) => JSON.stringify(c.map((x) => [x.sheet, x.address, x.value]).sort());
    const known = new Set(list.map((r) => sig(r.changes)));
    if (kind === 'backup' && current.length && !known.has(sig(current))) list.push({ name: 'Ungespeicherte Änderungen', createdAt: Date.now(), changes: current });
    return list;
  }

  /** Erstellt die Datei im Hintergrund, sobald sich die Eingaben eine Weile nicht mehr ändern. */
  prepareExport(kind: ExportKind) {
    if (!this.info) return;
    // Ein in der App eingetragener Depotstand kommt in beide Dateien als neuer Eintrag im Updates-Log
    const changes = kind === 'scenario' ? [...this.changes(), ...this.depotChanges()] : this.depotChanges();
    if (kind === 'scenario' && !changes.length) return;
    const records = this.scenarioRecords(kind);
    const ist = kind === 'backup' && (this.actuals.length || this.fileActuals.length) ? this.actuals : null;
    const key = JSON.stringify([changes, records.map((r) => [r.name, r.changes]), ist]);
    const slot = this.exports[kind];
    if (key === slot.key) return;
    slot.key = key;
    slot.file = null;
    slot.error = null;
    window.clearTimeout(slot.timer);
    slot.timer = window.setTimeout(async () => {
      try {
        const data = await this.vault.get('workbook.xlsx');
        if (!data) throw new Error('Keine gespeicherte Datei – bitte die Excel-Datei neu importieren.');
        const results = changes.length
          ? await this.worker.call<{ sheet: string; address: string; value: StoredValue }[]>('formulaResults',
            { overrides: kind === 'scenario' ? this.overrideList() : this.depotOverrideList() })
          : [];
        if (key !== slot.key) return;
        const extra = [{ name: SCENARIO_SHEET, rows: scenarioRows(records) }];
        if (ist) extra.push({ name: ACTUALS_SHEET, rows: actualRows(ist) });
        const bytes = await patchWorkbook(data, changes, results, extra);
        if (key !== slot.key) return;
        const meta = await this.vault.getJSON<{ fileName?: string }>('meta');
        const base = (meta?.fileName ?? 'Rentenplanung.xlsx').replace(/\.xlsx$/i, '').replace(/ - Szenario$/, '');
        slot.file = new File([bytes as BlobPart], `${base}${kind === 'scenario' ? ' - Szenario' : ''}.xlsx`, { type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' });
      } catch (e) {
        if (key === slot.key) slot.error = message(e);
      }
      if (key === slot.key) this.emit();
    }, 600);
  }

  /** Zeitpunkt der letzten Sicherung als Excel-Datei. */
  get backupAt(): number | null { return this.backup.at; }
  backup: BackupState = emptyBackup();
  /** Daten, die nur in der App stehen und ohne Sicherung verloren wären. */
  get hasOwnData() { return this.savedScenarios.length > 0 || this.actuals.length > 0 || this.hasChanges || this.depotEntry !== null; }
  /** Sicherung fällig? (Regeln: core/backup.ts) */
  backupDue(now = Date.now()) { return this.hasPlan && backupDue(this.backup, this.hasOwnData, now); }

  private async saveBackup(patch: Partial<BackupState>) {
    this.backup = { ...this.backup, ...patch };
    try { await this.vault.putJSON('backup', this.backup); } catch { /* gesperrt */ }
  }
  async markBackedUp() { await this.saveBackup({ at: Date.now() }); this.emit(); }
  async setBackupDays(days: number) { await this.saveBackup({ days }); this.emit(); }
  private markChanged() { return this.saveBackup({ changedAt: Date.now() }); }

  changes(): ScenarioChange[] {
    if (!this.info) return [];
    return this.inputs.filter((i) => this.overrides.has(i.id)).map((i) => ({
      sheet: this.info!.sheetNames[i.key.sheet], address: a1(i.key.row, i.key.column), label: i.label, value: storeValue(this.overrides.get(i.id)!),
    }));
  }

  private async persistChanges() {
    if (!this.info || !this.vault.isUnlocked) return;
    try {
      // Läuft auch bei jedem Öffnen: nur echte Änderungen zählen für die Erinnerung an die Sicherung
      const changes = this.changes();
      const before = await this.vault.getJSON<ScenarioChange[]>('changes');
      if (JSON.stringify(before ?? []) === JSON.stringify(changes)) return;
      await this.vault.putJSON('changes', changes);
      await this.markChanged();
    } catch { /* gesperrt */ }
  }

  // ---------- Szenarien ----------

  async saveScenario(name: string) {
    if (!this.overrides.size) return;
    const trimmed = name.trim();
    this.savedScenarios = [...this.savedScenarios, { id: crypto.randomUUID(), name: trimmed || `Szenario ${this.savedScenarios.length + 1}`, changes: this.changes(), createdAt: Date.now() }];
    await this.vault.putJSON('scenarios', this.savedScenarios);
    await this.markChanged();
    this.emit();
  }

  async deleteScenario(id: string) {
    this.savedScenarios = this.savedScenarios.filter((s) => s.id !== id);
    await this.vault.putJSON('scenarios', this.savedScenarios);
    await this.markChanged();
    this.emit();
  }

  loadScenario(s: SavedScenario) {
    if (!this.info) return;
    this.overrides = new Map();
    for (const c of s.changes) {
      const item = this.inputs.find((i) => this.info!.sheetNames[i.key.sheet] === c.sheet && a1(i.key.row, i.key.column) === c.address);
      if (item) this.overrides.set(item.id, loadValue(c.value));
    }
    this.revision++;
    this.scheduleRecalculation(true);
  }

  // ---------- Analysen ----------

  workStopYears() { return this.worker.call<{ input: { sheet: number; row: number; column: number }; years: number[] } | null>('workStopYears', { overrides: this.overrideList() }); }
  workStopCandidate(input: { sheet: number; row: number; column: number }, year: number, probabilityCell: string | null) {
    return this.worker.call<WorkStopCandidate>('workStopCandidate', { overrides: this.overrideList(), input, year, probabilityCell });
  }
  pensionCombinations() { return this.worker.call<ChoiceOutcome[]>('pensionCombinations', { overrides: this.overrideList() }); }
  stressTest(startYear: number, years: number, crashReturn: number) {
    return this.worker.call<{ base: PlanMetrics; stressed: PlanMetrics } | null>('stressTest', { overrides: this.overrideList(), startYear, years, crashReturn });
  }

  /** Ergebnisse für einen beliebigen Stand (Szenarienvergleich), unabhängig von den gerade geänderten Eingaben. */
  snapshotFor(changes: ScenarioChange[]) {
    const overrides = changes.flatMap((c): [string, StoredValue][] => {
      const item = this.itemFor(c);
      return item ? [[item.id, c.value]] : [];
    });
    return this.worker.call<PlanSnapshot>('snapshot', { overrides, monteCarlo: false });
  }
  /** Eingabe zu einer gespeicherten Änderung; undefined, wenn es die Zelle in dieser Datei nicht (mehr) gibt. */
  itemFor(c: ScenarioChange): InputItem | undefined {
    return this.inputs.find((i) => this.info?.sheetNames[i.key.sheet] === c.sheet && a1(i.key.row, i.key.column) === c.address);
  }
  variationSets() { return this.worker.call<VariationSet[]>('variationSets', { overrides: this.overrideList() }); }
  runVariations(set: VariationSet) { return this.worker.call<VariationResult[]>('runVariations', { overrides: this.overrideList(), set }); }
  goalRange(item: InputItem) { return this.worker.call<GoalRange | null>('goalRange', { id: item.id, current: storeValue(this.valueOf(item)) }); }
  meetsGoal(item: InputItem, value: number, goal: Goal) { return this.worker.call<boolean>('meetsGoal', { overrides: this.overrideList(), id: item.id, value, goal }); }
  historySetup(fromStart: boolean) { return this.worker.call<HistorySetup | null>('historySetup', { overrides: this.overrideList(), fromStart }); }
  historyRuns(setup: HistorySetup, stockShare: number, starts: number[]) {
    return this.worker.call<HistoryRun[]>('historyRuns', { overrides: this.overrideList(), setup, stockShare, starts });
  }
  /** Herkunft eines Werts; `fromFile` = ohne die geänderten Eingaben. */
  trace(key: string, fromFile = false) { return this.worker.call<Trace>('trace', { overrides: fromFile ? [] : this.overrideList(), key }); }
}

export function message(e: unknown): string {
  return e instanceof Error ? e.message : String(e);
}

export const store = new PlanStore();
