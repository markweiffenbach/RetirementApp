// Erinnerung an die Sicherung: Szenarien, Ist-Werte und geänderte Eingaben gibt es nur in der App, nicht in der importierten Datei.

export const DEFAULT_BACKUP_DAYS = 30;

export interface BackupState {
  /** Letzte Sicherung als Excel-Datei (null = noch nie). */
  at: number | null;
  /** Letzte Änderung an Daten, die nur in der App stehen (null = unbekannt, z. B. aus älteren App-Versionen). */
  changedAt: number | null;
  /** Erinnern nach so vielen Tagen (0 = nie). */
  days: number;
}

export const emptyBackup = (): BackupState => ({ at: null, changedAt: null, days: DEFAULT_BACKUP_DAYS });

/** Gespeicherten Stand lesen; ältere App-Versionen haben nur { at } gespeichert. */
export function normalizeBackup(raw: Partial<BackupState> | null | undefined): BackupState {
  const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : null);
  return { at: num(raw?.at), changedAt: num(raw?.changedAt), days: num(raw?.days) ?? DEFAULT_BACKUP_DAYS };
}

/** Tage seit der letzten Sicherung (null = noch nie). */
export function daysSinceBackup(b: BackupState, now = Date.now()): number | null {
  return b.at === null ? null : Math.max(0, Math.floor((now - b.at) / 86_400_000));
}

/** Sicherung fällig? Nur wenn es eigene Daten gibt und sie sich seit der letzten Sicherung geändert haben (können). */
export function backupDue(b: BackupState, hasOwnData: boolean, now = Date.now()): boolean {
  if (!b.days || !hasOwnData) return false;
  const since = daysSinceBackup(b, now);
  if (since === null) return true;
  return since >= b.days && (b.changedAt === null || b.changedAt > b.at!);
}
