// SQLite compiled to Wasm, on OPFS, in a module worker. The `opfs-sahpool` VFS needs neither SharedArrayBuffer nor
// cross-origin isolation; the plain `opfs` VFS does, so its presence is only reported.
import sqlite3InitModule from '/vendor/sqlite/sqlite3.mjs';

const chrono = (f) => { const t0 = performance.now(); const v = f(); return [Math.round((performance.now() - t0) * 10) / 10, v]; };

self.onmessage = async (e) => {
  const { n, unitaires, lancement } = e.data;
  const r = {};
  try {
    const t0 = performance.now();
    const sqlite3 = await sqlite3InitModule({ print: () => {}, printErr: () => {} });
    r.version = sqlite3.version.libVersion;
    r.vfs_opfs_classique = !!sqlite3.capi.sqlite3_vfs_find('opfs');
    const bassin = await sqlite3.installOpfsSAHPoolVfs({ name: 'essai-bassin' });
    const db = new bassin.OpfsSAHPoolDb('/essai.sqlite3');
    r.ouverture_ms = Math.round(performance.now() - t0);
    db.exec('CREATE TABLE IF NOT EXISTS lignes (id INTEGER PRIMARY KEY, partie TEXT NOT NULL, rang INTEGER NOT NULL, entree TEXT NOT NULL)');
    db.exec('CREATE TABLE IF NOT EXISTS meta (cle TEXT PRIMARY KEY, valeur TEXT NOT NULL)');
    r.lancement_precedent = db.selectValue("SELECT valeur FROM meta WHERE cle = 'lancement'") ?? null;
    r.lignes_au_demarrage = db.selectValue('SELECT count(*) FROM lignes');
    db.exec('DELETE FROM lignes');

    const entree = (i) => JSON.stringify({ type: 'deplacer', pion: `pion-${i % 12}`, x: i % 40, y: (i * 7) % 30, note: 'ligne inventée pour la mesure' });
    [r.ecrire_lot_ms] = chrono(() => {
      db.exec('BEGIN IMMEDIATE');
      const s = db.prepare('INSERT INTO lignes (id, partie, rang, entree) VALUES (?,?,?,?)');
      for (let i = 0; i < n; i++) { s.bind([i, 'demo', i, entree(i)]); s.step(); s.reset(); }
      s.finalize();
      db.exec('COMMIT');
    });
    let lues;
    [r.relire_ms, lues] = chrono(() => db.selectArrays('SELECT id, partie, rang, entree FROM lignes ORDER BY id'));
    r.relues = lues.length;
    r.derniere_juste = lues.length === n && lues[n - 1][3] === entree(n - 1);

    const durees = [];
    const s = db.prepare('INSERT INTO lignes (id, partie, rang, entree) VALUES (?,?,?,?)');
    for (let i = 0; i < unitaires; i++) {
      const t = performance.now();
      s.bind([n + i, 'demo', n + i, entree(i)]); s.step(); s.reset();     // autocommit: one transaction per line
      durees.push(performance.now() - t);
    }
    s.finalize();
    durees.sort((a, b) => a - b);
    // The clock of a page ticks by the millisecond: the mean says more than the median.
    r.unitaire_moyenne_ms = Math.round(durees.reduce((a, b) => a + b, 0) / durees.length * 100) / 100;
    r.unitaire_p95_ms = Math.round(durees[Math.floor(durees.length * 0.95)] * 100) / 100;
    r.unitaire_max_ms = Math.round(durees[durees.length - 1] * 100) / 100;

    db.exec({ sql: "INSERT OR REPLACE INTO meta (cle, valeur) VALUES ('lancement', ?)", bind: [String(lancement)] });
    r.fichiers = bassin.getFileNames();
    db.close();
    r.ok = true;
  } catch (err) {
    r.ok = false;
    r.erreur = `${err?.name}: ${err?.message ?? err}`;
  }
  self.postMessage(r);
};
