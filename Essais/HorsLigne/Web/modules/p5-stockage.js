// Point 5: where a local base can live. IndexedDB, OPFS, SQLite-Wasm on OPFS, native SQLite behind the bridge.
// Same measure everywhere: write then read back N small lines, a burst of one-line transactions, and a mark that
// the next launch must find.
import { essayer, chrono, avecDelai, pont, mediane, centile } from '/modules/outils.js';

const N = 10000;
const UNITAIRES = 500;
const entree = (i) => JSON.stringify({ type: 'deplacer', pion: `pion-${i % 12}`, x: i % 40, y: (i * 7) % 30, note: 'ligne inventée pour la mesure' });
const arrondi = (x) => Math.round(x * 100) / 100;
const demande = (r) => new Promise((ok, ko) => { r.onsuccess = () => ok(r.result); r.onerror = () => ko(r.error); });
const fini = (tx) => new Promise((ok, ko) => { tx.oncomplete = ok; tx.onerror = () => ko(tx.error); tx.onabort = () => ko(tx.error ?? new Error('abandon')); });
const ouvrier = (adresse, message, ms) => {
  const w = new Worker(adresse, { type: 'module' });
  return avecDelai(new Promise((r, j) => { w.onmessage = (e) => r(e.data); w.onerror = (e) => j(new Error(e.message || `erreur de ${adresse}`)); w.postMessage(message); }), ms, adresse).finally(() => w.terminate());
};

export default async function (contexte) {
  const d = {};
  const lancement = contexte.lancement;

  d.quota_et_persistance = await essayer(async () => {
    const avant = await navigator.storage.persisted();
    const demandee = await navigator.storage.persist();
    const e = await navigator.storage.estimate();
    return { ok: true, origine: location.origin, persistant_avant: avant, persist_accorde: demandee,
      quota_Mo: Math.round((e.quota ?? 0) / 1048576), utilise_Mo: arrondi((e.usage ?? 0) / 1048576) };
  });

  d.local_storage = await essayer(async () => {
    const avant = localStorage.getItem('essai.marque');
    localStorage.setItem('essai.marque', String(lancement));
    return { ok: true, lancement_precedent: avant, survit: lancement === 1 ? null : avant === String(lancement - 1) };
  });

  d.indexeddb = await essayer(async () => {
    const ouvrir = indexedDB.open('essai', 1);
    ouvrir.onupgradeneeded = () => { ouvrir.result.createObjectStore('lignes', { keyPath: 'id' }); ouvrir.result.createObjectStore('meta'); };
    const db = await demande(ouvrir);
    const meta = db.transaction('meta', 'readonly').objectStore('meta');
    const precedent = (await demande(meta.get('lancement'))) ?? null;
    const auDemarrage = await demande(db.transaction('lignes').objectStore('lignes').count());
    { const tx = db.transaction('lignes', 'readwrite'); tx.objectStore('lignes').clear(); await fini(tx); }

    const ecrire = await chrono(async () => {
      const tx = db.transaction('lignes', 'readwrite', { durability: 'strict' });
      const s = tx.objectStore('lignes');
      for (let i = 0; i < N; i++) s.put({ id: i, partie: 'demo', rang: i, entree: entree(i) });
      await fini(tx);
    });
    const relire = await chrono(() => demande(db.transaction('lignes').objectStore('lignes').getAll()));
    const durees = [];
    for (let i = 0; i < UNITAIRES; i++) {
      const t = performance.now();
      const tx = db.transaction('lignes', 'readwrite', { durability: 'strict' });
      tx.objectStore('lignes').put({ id: N + i, partie: 'demo', rang: N + i, entree: entree(i) });
      await fini(tx);
      durees.push(performance.now() - t);
    }
    { const tx = db.transaction('meta', 'readwrite'); tx.objectStore('meta').put(lancement, 'lancement'); await fini(tx); }
    db.close();
    const lues = relire.valeur;
    return { ok: lues.length === N && lues[N - 1].entree === entree(N - 1),
      ecrire_lot_ms: ecrire.ms, relire_ms: relire.ms, relues: lues.length,
      unitaire_moyenne_ms: arrondi(durees.reduce((a, b) => a + b, 0) / durees.length), unitaire_p95_ms: arrondi(centile(durees, 0.95)), unitaire_max_ms: arrondi(Math.max(...durees)),
      lancement_precedent: precedent, lignes_au_demarrage: auDemarrage,
      survit: lancement === 1 ? null : precedent === lancement - 1 && auDemarrage === N + UNITAIRES };
  });

  d.opfs_brut = await essayer(async () => {
    if (!navigator.storage?.getDirectory) return { ok: false, constat: 'navigator.storage.getDirectory absent' };
    const racine = await navigator.storage.getDirectory();
    let precedent = null;
    try { precedent = await (await (await racine.getFileHandle('marque.txt')).getFile()).text(); } catch { /* first launch */ }
    const marque = await racine.getFileHandle('marque.txt', { create: true });
    let ecritureFil = 'createWritable';
    try {
      const flux = await marque.createWritable();
      await flux.write(String(lancement));
      await flux.close();
    } catch (e) { ecritureFil = `createWritable refusé (${e.name})`; }
    const brut = await ouvrier('/modules/opfs-ouvrier.js', {}, 15000);
    return { ok: brut.ok, ecriture_fil_principal: ecritureFil, lancement_precedent: precedent,
      survit: lancement === 1 ? null : precedent === String(lancement - 1) && brut.taille_au_demarrage === 8 * 1048576, ...brut };
  });

  d.sqlite_wasm_opfs = await essayer(async () => {
    const r = await ouvrier('/modules/sqlite-ouvrier.js', { n: N, unitaires: UNITAIRES, lancement }, 60000);
    return { ...r, survit: lancement === 1 ? null : r.lancement_precedent === String(lancement - 1) && r.lignes_au_demarrage === N + UNITAIRES };
  });

  d.sqlite_natif_pont = await essayer(async () => {
    const precedent = await pont({ type: 'meta_lire', cle: 'lancement' });
    const auDemarrage = await pont({ type: 'sql_compte' });
    await pont({ type: 'sql_vider' });
    const lignes = Array.from({ length: N }, (_, i) => [i, 'demo', i, entree(i)]);
    const ecrire = await chrono(() => pont({ type: 'sql_lot', lignes }));
    const relire = await chrono(() => pont({ type: 'sql_lire' }));
    const lues = relire.valeur;
    const mesurer = async (depart) => {
      const durees = [];
      for (let i = 0; i < UNITAIRES; i++) {
        const t = performance.now();
        await pont({ type: 'sql_lot', lignes: [[depart + i, 'demo', depart + i, entree(i)]] });   // answered after COMMIT
        durees.push(performance.now() - t);
      }
      return { moyenne_ms: arrondi(durees.reduce((a, b) => a + b, 0) / durees.length), p95_ms: arrondi(centile(durees, 0.95)), max_ms: arrondi(Math.max(...durees)) };
    };
    const complet = await mesurer(N);                       // synchronous=FULL
    await pont({ type: 'sql_synchro', mode: 'NORMAL' });
    const normal = await mesurer(N);                        // same ids: replaced, the count stays N + UNITAIRES
    await pont({ type: 'sql_synchro', mode: 'FULL' });
    const echos = [];
    for (let i = 0; i < 300; i++) { const t = performance.now(); await pont({ type: 'echo', charge: i }); echos.push(performance.now() - t); }
    await pont({ type: 'meta_ecrire', cle: 'lancement', valeur: String(lancement) });
    return { ok: lues.length === N && lues[N - 1][3] === entree(N - 1),
      ecrire_lot_ms: ecrire.ms, relire_ms: relire.ms, relues: lues.length,
      unitaire_synchronous_full: complet, unitaire_synchronous_normal: normal,
      pont_aller_retour_vide_moyenne_ms: arrondi(echos.reduce((a, b) => a + b, 0) / echos.length),
      lancement_precedent: precedent, lignes_au_demarrage: auDemarrage,
      survit: lancement === 1 ? null : precedent === String(lancement - 1) && auDemarrage === N + UNITAIRES };
  });

  return d;
}
