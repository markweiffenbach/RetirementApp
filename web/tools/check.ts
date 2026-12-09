// Abgleich am Rechner: node dist-tools/check.js <datei.xlsx> [--details]
// Die Ausgabe bleibt lokal.
import { readFileSync } from 'node:fs';
import { loadWorkbook } from '../src/core/loader';
import { Calculation } from '../src/core/calc';
import { consistencySummary, runConsistency } from '../src/core/consistency';

async function main() {
  const file = process.argv[2];
  const details = process.argv.includes('--details');
  const t0 = performance.now();
  const wb = await loadWorkbook(new Uint8Array(readFileSync(file)));
  const t1 = performance.now();
  const calc = new Calculation(wb);
  const report = runConsistency(wb, calc);
  const t2 = performance.now();
  console.log(`Laden: ${(t1 - t0).toFixed(0)} ms, Rechnen+Abgleich: ${(t2 - t1).toFixed(0)} ms, Formeln: ${wb.formulas.length}, Zellen berechnet: ${calc.evaluatedCells}`);
  console.log(consistencySummary(report));
  if (details) {
    for (const m of report.mismatches.slice(0, 60)) {
      console.log(`${m.sheetName}!${m.address}: App ${m.appText} · Datei ${m.fileText}\n   ${m.formula.slice(0, 300)}`);
    }
  }
}
main().catch((e) => { console.error(e); process.exit(1); });
