// Einstieg: Sperre, Einrichtung, Import, Reiter-Navigation.
import { destroyCharts } from './charts';
import { h, icon } from './dom';
import { message, store } from './store';
import { VaultError, platformAuthenticatorAvailable } from '../shared/vault';
import { Page, analysisPage, dashboardPage, dataPage, inputsPage, setNavigator, yearsPage } from './views';
import { isPersisted, persistenceText } from '../shared/persist';
import { requestPersistence } from '../shared/persist';

type Tab = 'dashboard' | 'inputs' | 'analysis' | 'years' | 'data';
const TABS: { id: Tab; label: string; icon: string; page: () => Page }[] = [
  { id: 'dashboard', label: 'Übersicht', icon: 'chart', page: dashboardPage },
  { id: 'inputs', label: 'Eingaben', icon: 'sliders', page: inputsPage },
  { id: 'analysis', label: 'Analysen', icon: 'pulse', page: analysisPage },
  { id: 'years', label: 'Jahre', icon: 'list', page: yearsPage },
  { id: 'data', label: 'Daten', icon: 'doc', page: () => dataPage(pickFile, confirmDelete, securityInfo) },
];

const root = document.getElementById('app')!;
let screen: 'boot' | 'setup' | 'locked' | 'app' = 'boot';
let tab: Tab = 'dashboard';
const stacks: Record<Tab, Page[]> = { dashboard: [], inputs: [], analysis: [], years: [], data: [] };
let lockMessage: string | null = null;
let busy = false;
let dirty = false;
const scrollPositions = new Map<string, number>();

// ---------- Rendering ----------

function currentPage(): Page {
  const stack = stacks[tab];
  if (!stack.length) stack.push(TABS.find((t) => t.id === tab)!.page());
  return stack[stack.length - 1];
}

function render() {
  if (screen === 'app') {
    // Nicht neu zeichnen, während jemand tippt – sonst geht der Fokus verloren
    const active = document.activeElement;
    if (active && root.contains(active) && (active instanceof HTMLInputElement && active.type !== 'range' && active.type !== 'checkbox' || active instanceof HTMLTextAreaElement)) {
      dirty = true;
      return;
    }
  }
  dirty = false;
  const main = root.querySelector('main');
  const page = screen === 'app' && store.hasPlan ? currentPage() : null;
  if (main && page) scrollPositions.set(main.dataset.page ?? '', main.scrollTop);
  destroyCharts();
  if (screen === 'boot') root.replaceChildren(h('div', { class: 'center-screen', role: 'main' }, h('span', { class: 'spinner' })));
  else if (screen === 'setup') root.replaceChildren(setupScreen());
  else if (screen === 'locked') root.replaceChildren(lockScreen());
  else if (!store.hasPlan) root.replaceChildren(importScreen());
  else root.replaceChildren(appShell(page!));
  const newMain = root.querySelector('main');
  if (newMain && page) newMain.scrollTop = scrollPositions.get(page.id) ?? 0;
}

document.addEventListener('focusout', () => { setTimeout(() => { if (dirty) render(); }, 0); });

function appShell(page: Page): HTMLElement {
  const stack = stacks[tab];
  const canGoBack = stack.length > 1;
  const large = page.large && !canGoBack;
  const header = h('header', { class: `topbar ${large ? 'large' : ''}` },
    h('div', { class: 'topbar-row' },
      h('div', { class: 'tb-left' }, canGoBack ? h('button', { class: 'back-button', onclick: () => { stack.pop(); render(); } }, icon('back'), h('span', null, stack[stack.length - 2].title)) : null),
      h('div', { class: 'tb-title' }, large ? '' : page.title),
      h('div', { class: 'toolbar' }, ...(page.toolbar?.() ?? []))),
    large ? h('h1', { class: 'title-large' }, page.title) : null);
  const main = h('main', { 'data-page': page.id }, page.render());
  const nav = h('nav', { class: 'tabbar' }, ...TABS.map((t) => h('button', {
    class: t.id === tab ? 'active' : '',
    onclick: () => {
      if (t.id === tab) stacks[tab] = stacks[tab].slice(0, 1);
      tab = t.id;
      render();
    },
  }, icon(t.icon), h('span', null, t.label))));
  return h('div', { class: 'shell' }, header, main, nav);
}

setNavigator((page) => { stacks[tab].push(page); render(); }, () => render());
store.subscribe(() => { if (screen === 'app') render(); });

// ---------- Einrichtung & Sperre ----------

function setupScreen(): HTMLElement {
  const passwordBox = h('div', { class: 'stack', hidden: true });
  const pw1 = h('input', { type: 'password', class: 'text', placeholder: 'Passwort (mind. 8 Zeichen)', autocomplete: 'new-password' }) as HTMLInputElement;
  const pw2 = h('input', { type: 'password', class: 'text', placeholder: 'Passwort wiederholen', autocomplete: 'new-password' }) as HTMLInputElement;
  passwordBox.append(pw1, pw2, h('button', { class: 'primary', onclick: async () => {
    if (pw1.value.length < 8) { lockMessage = 'Das Passwort muss mindestens 8 Zeichen haben.'; render(); return; }
    if (pw1.value !== pw2.value) { lockMessage = 'Die Passwörter stimmen nicht überein.'; render(); return; }
    await withBusy(async () => { await store.vault.setUpWithPassword(pw1.value); await enterApp(); });
  } }, 'Mit Passwort schützen'));
  return h('div', { class: 'lock-screen', role: 'main' },
    h('div', { class: 'lock-hero' }, icon('shield', 'icon hero')),
    h('h1', null, 'Rentenplanung'),
    h('p', { class: 'sub center' }, 'Einmal einrichten: Eure Daten werden auf diesem iPhone verschlüsselt gespeichert und nur mit Face ID (oder einem Passwort) geöffnet.'),
    lockMessage ? h('p', { class: 'error center' }, lockMessage) : null,
    h('div', { class: 'grow' }),
    h('button', { class: 'primary', disabled: busy, onclick: () => withBusy(async () => {
      try {
        await store.vault.setUpWithPasskey();
        await enterApp();
      } catch (e) {
        if (e instanceof VaultError && e.reason === 'prf-unsupported') {
          lockMessage = 'Dieses Gerät kann Face ID nicht zum Verschlüsseln nutzen (ab iOS 18 möglich). Bitte stattdessen ein Passwort festlegen.';
          passwordBox.hidden = false;
          render();
        } else throw e;
      }
    }) }, icon('face'), ' Mit Face ID schützen'),
    h('button', { class: 'text-button', onclick: (e: Event) => { passwordBox.hidden = !passwordBox.hidden; (e.target as HTMLElement).remove(); } }, 'Stattdessen ein Passwort verwenden'),
    passwordBox);
}

function lockScreen(): HTMLElement {
  const pw = h('input', { type: 'password', class: 'text', placeholder: 'Passwort', autocomplete: 'current-password',
    onkeydown: (e: KeyboardEvent) => { if (e.key === 'Enter') unlockPassword(); } }) as HTMLInputElement;
  const unlockPassword = () => withBusy(async () => { await store.vault.unlockWithPassword(pw.value); await enterApp(); });
  const view = h('div', { class: 'lock-screen', role: 'main' },
    h('div', { class: 'lock-hero' }, icon('shield', 'icon hero')),
    h('h1', null, 'Rentenplanung'),
    h('p', { class: 'sub center' }, 'Eure Daten liegen verschlüsselt nur auf diesem iPhone.'),
    lockMessage ? h('p', { class: 'error center' }, lockMessage) : null,
    h('div', { class: 'grow' }));
  void store.vault.methods().then((m) => {
    if (m.passkey) view.append(h('button', { class: 'primary', disabled: busy, onclick: unlockPasskey }, icon('face'), ' Mit Face ID entsperren'));
    if (m.password) view.append(pw, h('button', { class: m.passkey ? 'secondary' : 'primary', disabled: busy, onclick: unlockPassword }, 'Mit Passwort entsperren'));
  });
  return view;
}

const unlockPasskey = () => withBusy(async () => { await store.vault.unlockWithPasskey(); await enterApp(); });

async function withBusy(fn: () => Promise<void>) {
  if (busy) return;
  busy = true;
  lockMessage = null;
  try {
    await fn();
  } catch (e) {
    if (e instanceof VaultError) {
      lockMessage = e.reason === 'wrong-password' ? 'Falsches Passwort.' : e.reason === 'cancelled' ? 'Entsperren abgebrochen.' : 'Entsperren fehlgeschlagen.';
    } else lockMessage = message(e);
  } finally {
    busy = false;
  }
  render();
}

async function enterApp() {
  screen = 'app';
  lockMessage = null;
  render();
  void requestPersistence();
  await store.loadStoredPlan();
  render();
}

function lock() {
  if (screen !== 'app') return;
  store.vault.lock();
  store.unload();
  for (const t of Object.keys(stacks) as Tab[]) stacks[t] = [];
  document.querySelectorAll('.fullscreen, .modal-backdrop').forEach((e) => e.remove());
  screen = 'locked';
  render();
}

// Beim Verlassen der App sofort sperren; Sichtschutz für den App-Umschalter
// (Ausnahme: Während die Dateiauswahl offen ist, gilt das nicht als Verlassen.)
let pickingFileSince = 0;
const pickingFile = () => pickingFileSince > 0 && Date.now() - pickingFileSince < 120_000;
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'hidden') {
    document.body.classList.add('shielded');
    if (!pickingFile() && !(store.externalSince && Date.now() - store.externalSince < 180_000)) lock();
  } else document.body.classList.remove('shielded');
});
window.addEventListener('pagehide', () => { document.body.classList.add('shielded'); lock(); });
window.addEventListener('pageshow', () => document.body.classList.remove('shielded'));

// ---------- Import ----------

const fileInput = h('input', { type: 'file', accept: '.xlsx,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', hidden: true,
  onchange: async (e: Event) => {
    pickingFileSince = 0;
    const input = e.target as HTMLInputElement;
    const file = input.files?.[0];
    input.value = '';
    if (file) await store.importFile(file);
  } }) as HTMLInputElement;
document.body.append(fileInput);

function pickFile() {
  pickingFileSince = Date.now();
  fileInput.click();
}
fileInput.addEventListener('cancel', () => { pickingFileSince = 0; });

function importScreen(): HTMLElement {
  return h('div', { class: 'page import', role: 'main' },
    h('div', { class: 'lock-hero' }, icon('doc', 'icon hero')),
    h('h1', { class: 'center' }, 'Rentenplanung importieren'),
    h('p', { class: 'sub' }, 'Wählt eure Rentenplanung als Excel-Datei (.xlsx) aus der Dateien-App – etwa aus Google Drive oder iCloud Drive. Die App liest alle Formeln und rechnet sie selbst auf dem iPhone nach – genau wie Google Sheets bzw. Excel.'),
    securityList(),
    store.errorMessage ? h('p', { class: 'error' }, store.errorMessage) : null,
    h('button', { class: 'primary', disabled: store.isLoading, onclick: pickFile }, icon('upload'), ' Excel-Datei auswählen'),
    store.isLoading ? h('div', { class: 'progress center' }, h('span', { class: 'spinner' }), h('span', null, store.progress || 'Datei wird gelesen und berechnet …')) : null,
    h('p', { class: 'caption' }, 'Tipp: In der Google-Sheets-App ⋮ → Teilen und exportieren → Kopie senden → Microsoft Excel (.xlsx) → „In Dateien sichern“. Danach hier auswählen. Bei einer neuen Version einfach erneut importieren.'));
}

function securityList(): HTMLElement {
  return h('div', { class: 'card stack small' },
    h('div', { class: 'row plain' }, icon('phone', 'icon accent'), 'Daten bleiben nur auf diesem Gerät'),
    h('div', { class: 'row plain' }, icon('lock', 'icon accent'), 'Verschlüsselt mit AES-256, Schlüssel nur per Face ID bzw. Passwort'),
    h('div', { class: 'row plain' }, icon('wifioff', 'icon accent'), 'Kein Upload, kein Server, keine Analyse-Tools'));
}

function securityInfo(): HTMLElement {
  const methods = h('div', { class: 'group-body' });
  void store.vault.methods().then(async (m) => {
    methods.append(
      h('div', { class: 'row plain' }, icon('phone', 'icon accent'), 'Daten nur auf diesem Gerät, verschlüsselt (AES-256)'),
      h('div', { class: 'row plain' }, icon('wifioff', 'icon accent'), 'Kein Netzwerkzugriff, keine Cloud, kein Tracking'),
      h('div', { class: 'row plain' }, icon('face', 'icon accent'), `Sperre bei jedem Öffnen: ${[m.passkey ? 'Face ID' : '', m.password ? 'Passwort' : ''].filter(Boolean).join(' oder ')}`));
    methods.append(h('div', { class: 'row caption' }, persistenceText(await isPersisted())));
    if (!m.password) {
      methods.append(h('button', { class: 'row link', onclick: addPassword }, icon('key', 'icon accent'), ' Zusätzlich ein Passwort festlegen (falls Face ID nicht geht)'));
    }
    if (!m.passkey && await platformAuthenticatorAvailable()) {
      methods.append(h('button', { class: 'row link', onclick: () => withBusy(async () => {
        try { await store.vault.setUpWithPasskey(); alert('Face ID ist eingerichtet.'); }
        catch (e) { if (e instanceof VaultError && e.reason === 'prf-unsupported') alert('Dieses Gerät kann Face ID nicht zum Verschlüsseln nutzen (ab iOS 18 möglich).'); else throw e; }
      }) }, icon('face', 'icon accent'), ' Face ID einrichten'));
    }
  });
  return h('section', { class: 'group' }, h('h2', { class: 'group-title' }, 'Datenschutz'), methods);
}

function addPassword() {
  const pw = prompt('Neues Passwort (mind. 8 Zeichen):');
  if (!pw) return;
  if (pw.length < 8) { alert('Das Passwort muss mindestens 8 Zeichen haben.'); return; }
  if (prompt('Passwort wiederholen:') !== pw) { alert('Die Passwörter stimmen nicht überein.'); return; }
  void withBusy(async () => { await store.vault.setUpWithPassword(pw); alert('Passwort ist eingerichtet.'); });
}

async function confirmDelete() {
  if (!confirm('Alle Daten löschen?\n\nDie importierte Kopie, gespeicherte Szenarien und die Schlüssel werden von diesem iPhone entfernt. Die Originaldatei bleibt unberührt.')) return;
  await store.deleteAllData();
  for (const t of Object.keys(stacks) as Tab[]) stacks[t] = [];
  tab = 'dashboard';
  screen = 'setup';
  render();
}

// ---------- Start ----------

// ---------- Neue Version ----------

/**
 * Offline-Zwischenspeicher einrichten und neue Versionen sofort holen: Die App prüft beim Start und jedes Mal, wenn sie
 * wieder in den Vordergrund kommt, ob es eine neue Version gibt. Ist sie geladen, wird die Seite neu geladen – im
 * gesperrten Zustand sofort, im entsperrten Zustand erst nach einem Tipp auf „Neu laden“ (damit nichts verloren geht).
 */
function watchForUpdates() {
  const sw = navigator.serviceWorker;
  // Beim allerersten Start übernimmt der Service Worker die Seite – das ist keine neue Version
  let firstInstall = !sw.controller;
  let reloading = false;
  sw.register('./sw.js', { scope: './', updateViaCache: 'none' }).then((reg) => {
    const check = () => { if (document.visibilityState === 'visible') reg.update().catch(() => { /* offline */ }); };
    document.addEventListener('visibilitychange', check);
  }).catch(() => { /* ohne Offline-Cache weiter */ });
  sw.addEventListener('controllerchange', () => {
    if (firstInstall) { firstInstall = false; return; }
    if (reloading) return;
    if (screen !== 'app') { reloading = true; location.reload(); return; }
    if (document.querySelector('.update-toast')) return;
    document.body.append(h('div', { class: 'toast update-toast', role: 'status' }, 'Neue Version verfügbar',
      h('button', { onclick: () => { reloading = true; location.reload(); } }, 'Neu laden')));
  });
}

async function boot() {
  render();
  // Offline-Zwischenspeicher im Hintergrund einrichten – der Start wartet nicht darauf
  if ('serviceWorker' in navigator) watchForUpdates();
  screen = (await store.vault.isSetUp()) ? 'locked' : 'setup';
  render();
}

void boot();
