// Kleine DOM-Helfer und deutsche Formatierung.

type Child = Node | string | number | null | undefined | false | Child[];
type Attrs = Record<string, unknown> & { class?: string; style?: string };

export function h(tag: string, attrs: Attrs | null = null, ...children: Child[]): HTMLElement {
  const el = document.createElement(tag);
  if (attrs) {
    for (const [k, v] of Object.entries(attrs)) {
      if (v === undefined || v === null || v === false) continue;
      if (k.startsWith('on') && typeof v === 'function') el.addEventListener(k.slice(2).toLowerCase(), v as EventListener);
      else if (k === 'class') el.className = String(v);
      else if (k === 'style') el.setAttribute('style', String(v));
      else if (k === 'value' && (el instanceof HTMLInputElement || el instanceof HTMLSelectElement || el instanceof HTMLTextAreaElement)) el.value = String(v);
      else if (k === 'checked' && el instanceof HTMLInputElement) el.checked = !!v;
      else if (v === true) el.setAttribute(k, '');
      else el.setAttribute(k, String(v));
    }
  }
  append(el, children);
  return el;
}

function append(el: Node, children: Child[]) {
  for (const c of children) {
    if (c === null || c === undefined || c === false) continue;
    if (Array.isArray(c)) append(el, c);
    else el.appendChild(c instanceof Node ? c : document.createTextNode(String(c)));
  }
}

const SVG_NS = 'http://www.w3.org/2000/svg';
export function svg(tag: string, attrs: Record<string, string | number> = {}, ...children: Node[]): SVGElement {
  const el = document.createElementNS(SVG_NS, tag);
  for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, String(v));
  children.forEach((c) => el.appendChild(c));
  return el;
}

/** Kleine Symbole (inline SVG, keine externen Dateien). */
const ICONS: Record<string, string> = {
  lock: 'M7 10V7a5 5 0 0 1 10 0v3M5 10h14v11H5z',
  shield: 'M12 2l8 3v6c0 5-3.5 9.5-8 11-4.5-1.5-8-6-8-11V5z',
  check: 'M5 12l5 5 9-10',
  warn: 'M12 3l10 18H2zM12 10v5M12 18v.5',
  chart: 'M4 20V10M10 20V4M16 20v-7M22 20H2',
  sliders: 'M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12M20 18h0M16 4v4M10 10v4M18 16v4',
  pulse: 'M2 12h4l3-8 4 16 3-8h6',
  list: 'M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01',
  doc: 'M6 2h9l5 5v15H6zM14 2v6h6M9 13h7M9 17h7',
  back: 'M15 18l-6-6 6-6',
  expand: 'M15 3h6v6M9 21H3v-6M21 3l-7 7M3 21l7-7',
  close: 'M6 6l12 12M18 6L6 18',
  info: 'M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20zM12 16v-5M12 8h.01',
  undo: 'M9 14L4 9l5-5M4 9h11a5 5 0 0 1 0 10h-3',
  trash: 'M3 6h18M8 6V4h8v2M6 6l1 15h10l1-15',
  upload: 'M12 15V3M7 8l5-5 5 5M4 15v6h16v-6',
  dice: 'M4 4h16v16H4zM9 9h.01M15 15h.01M15 9h.01M9 15h.01',
  calendar: 'M4 5h16v16H4zM4 10h16M9 3v4M15 3v4',
  people: 'M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM2 21v-1a7 7 0 0 1 14 0v1M17 3a4 4 0 0 1 0 8M22 21v-1a6 6 0 0 0-4-5.6',
  down: 'M3 3l7 9 4-5 7 13',
  briefcase: 'M3 7h18v13H3zM9 7V4h6v3',
  person: 'M12 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21a8 8 0 0 1 16 0',
  clock: 'M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20zM12 6v6l4 2',
  bank: 'M3 10l9-6 9 6M5 10v8M9 10v8M15 10v8M19 10v8M3 21h18',
  gift: 'M4 11h16v10H4zM2 7h20v4H2zM12 7v14M12 7C9 2 5 4 8 7M12 7c3-5 7-3 4 0',
  house: 'M3 11l9-8 9 8M5 9v12h14V9',
  target: 'M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20zM12 17a5 5 0 1 0 0-10 5 5 0 0 0 0 10zM12 12h.01',
  face: 'M4 8V4h4M16 4h4v4M20 16v4h-4M8 20H4v-4M9 9v1M15 9v1M12 9v4h-1M9 16c2 1.5 4 1.5 6 0',
  touch: 'M6 19c1.5-2 2-4.5 2-7a4 4 0 0 1 8 0c0 3-.5 6-1.5 8M12 12c0 3.5-.7 6-2.2 8.5M4 15c.7-1.5 1-2.5 1-4a7 7 0 0 1 11-5.7M19 9c.4 3 .2 6-.5 9',
  key: 'M15 7a4 4 0 1 1-3.9 5H3v3h3v3h3v-3h2.1A4 4 0 0 1 15 7z',
  wifioff: 'M2 2l20 20M8.5 16.5a5 5 0 0 1 7 0M5 13a10 10 0 0 1 5-2.7M19 13a10 10 0 0 0-2.5-1.8M12 20h.01',
  plus: 'M12 5v14M5 12h14',
  effects: 'M12 3v18M12 6h8M12 12H5M12 18h4',
  scope: 'M12 19a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM12 2v6M12 16v6M2 12h6M16 12h6',
  compare: 'M4 4h4v16H4zM10 4h4v16h-4zM16 4h4v16h-4z',
  fx: 'M12 4c-3 0-3 2-3.5 5L7 20M5 10h7M13 12l6 7M19 12l-6 7',
  phone: 'M7 2h10v20H7zM11 18h2',
};

export function icon(name: string, cls = 'icon'): SVGElement {
  const el = svg('svg', { viewBox: '0 0 24 24', class: cls, fill: 'none', stroke: 'currentColor', 'stroke-width': 2, 'stroke-linecap': 'round', 'stroke-linejoin': 'round', 'aria-hidden': 'true' });
  el.appendChild(svg('path', { d: ICONS[name] ?? ICONS.info }));
  return el;
}

// ---------- Formatierung ----------

const de = (digits: number, min = digits) => new Intl.NumberFormat('de-DE', { minimumFractionDigits: min, maximumFractionDigits: digits });
const cache = new Map<string, Intl.NumberFormat>();
function nf(digits: number, min = digits) {
  const k = `${digits}-${min}`;
  let f = cache.get(k);
  if (!f) { f = de(digits, min); cache.set(k, f); }
  return f;
}

export const Fmt = {
  euro(v: number): string { return nf(0).format(Math.round(v) === 0 ? 0 : v) + ' €'; },
  compact(v: number): string {
    const m = Math.abs(v);
    if (m >= 1e6) return nf(2).format(v / 1e6) + ' Mio. €';
    if (m >= 1e4) return nf(0).format(v / 1e3) + ' Tsd. €';
    return Fmt.euro(v);
  },
  axis(v: number): string {
    const scaled = (amount: number, maxDigits: number, unit: string) => {
      let digits = 0, shifted = amount;
      while (digits < maxDigits && Math.abs(shifted - Math.round(shifted)) > 1e-6) { digits++; shifted *= 10; }
      return nf(digits).format(amount) + unit;
    };
    const m = Math.abs(v);
    if (m >= 1e6) return scaled(v / 1e6, 2, ' Mio.');
    if (m >= 1e3) return scaled(v / 1e3, 1, ' Tsd.');
    return nf(0).format(v);
  },
  percent(v: number, digits = 1): string { return nf(digits).format(v * 100) + ' %'; },
  number(v: number, digits = 2): string { return nf(digits).format(v); },
  numberFlexible(v: number, maxDigits: number): string { return nf(maxDigits, 0).format(v); },
  date(ms: number): string { return new Date(ms).toLocaleDateString('de-DE', { day: '2-digit', month: '2-digit', year: 'numeric' }); },
  int(v: number): string { return nf(0).format(v); },
};

/** Liest eine deutsch geschriebene Zahl („1.234,5“). */
export function parseGerman(text: string): number | null {
  const t = text.trim().replace(/\s/g, '').replace(/€|%/g, '');
  if (!t) return null;
  let s = t;
  if (s.includes(',')) s = s.replaceAll('.', '').replace(',', '.');
  else if (/^[-−]?\d{1,3}(\.\d{3})+$/.test(s)) s = s.replaceAll('.', ''); // „268.000“ = 268 Tausend
  s = s.replace('−', '-');
  const n = Number(s);
  return isFinite(n) ? n : null;
}
