// Point 6: driving a second view (the players' screen) from the game master's page.
// Three roads are tried towards every players' view the app holds: the native bridge, BroadcastChannel, and the
// `storage` event. Each view answers through its own report handler, which the app relays back here.
import { essayer, attendre, pont, mediane, centile } from '/modules/outils.js';

export default async function () {
  const d = {};
  const recus = [];
  const prets = new Map();
  window.__depuisJoueurs = (m) => {
    if (m.type === 'pret') prets.set(m.ecran, m);
    else recus.push({ ...m, retour: Date.now() });
  };

  const depuisLesJoueurs = [];
  const canal = new BroadcastChannel('essai-table');
  canal.onmessage = (e) => { if (e.data.type === 'retour') depuisLesJoueurs.push(e.data); };

  // Every view announces itself when its page is ready; ask again in case it was ready before us.
  await pont({ type: 'joueurs', charge: { type: 'qui' } });
  for (let i = 0; i < 40 && prets.size === 0; i++) { await attendre(250); if (i % 8 === 7) await pont({ type: 'joueurs', charge: { type: 'qui' } }); }
  const contexte = await pont({ type: 'contexte' });
  d.vues = { ok: prets.size > 0, vues_natives: contexte.vues_joueurs, ecran_externe_branche: contexte.ecran_externe,
    pretes: [...prets.values()].map((p) => ({ ecran: p.ecran, taille: p.taille, origine: p.origine, webgl2: p.webgl2 })) };
  if (prets.size === 0) return d;
  const ecrans = [...prets.keys()];
  const par = (liste, ecran) => liste.filter((m) => m.ecran === ecran);

  d.par_le_pont = await essayer(async () => {
    recus.length = 0;
    const N = 200;
    for (let i = 0; i < N; i++) {
      pont({ type: 'joueurs', charge: { type: 'vue', n: i, t: Date.now(), cap: i / 20 } });
      if (i % 2) await new Promise(requestAnimationFrame);      // about the pace of a camera drag
    }
    // Wait for the echoes (up to 5 s): a view still busy starting answers late, and late is not lost.
    const fin = performance.now();
    const tous = () => ecrans.every((e) => par(recus, e).filter((x) => x.canal === 'pont').length >= N);
    while (!tous() && performance.now() - fin < 5000) await attendre(50);
    const bilan = { attente_des_echos_ms: Math.round(performance.now() - fin) };
    let ok = true;
    for (const ecran of ecrans) {
      const m = par(recus, ecran).filter((x) => x.canal === 'pont');
      const ordre = m.every((x, i) => i === 0 || x.n > m[i - 1].n);
      const delais = m.map((x) => x.recu - x.t);
      bilan[ecran] = { recus: m.length, sur: N, ordre_garde: ordre, delai_median_ms: mediane(delais), delai_p95_ms: centile(delais, 0.95) };
      if (m.length !== N || !ordre) ok = false;
    }
    return { ok, ...bilan };
  });

  // Informative: which page-to-page roads exist between two WKWebViews of the same app and origin.
  d.broadcast_channel = await essayer(async () => {
    recus.length = 0;
    for (let i = 0; i < 20; i++) canal.postMessage({ type: 'vue', n: i, t: Date.now() });
    await attendre(1200);
    const bilan = {};
    for (const ecran of ecrans) bilan[ecran] = par(recus, ecran).filter((x) => x.canal === 'broadcast').length;
    const total = Object.values(bilan).reduce((a, b) => a + b, 0);
    return { constat: total > 0 ? 'des messages passent' : 'aucun message ne passe', recus_par_ecran: bilan, sur: 20,
      sens_joueurs_vers_mj: depuisLesJoueurs.length };
  });

  d.evenement_storage = await essayer(async () => {
    recus.length = 0;
    for (let i = 0; i < 5; i++) { localStorage.setItem('essai.vue', JSON.stringify({ n: i, t: Date.now() })); await attendre(60); }
    await attendre(1000);
    const bilan = {};
    for (const ecran of ecrans) bilan[ecran] = par(recus, ecran).filter((x) => x.canal === 'storage').length;
    const total = Object.values(bilan).reduce((a, b) => a + b, 0);
    return { constat: total > 0 ? 'des évènements passent' : 'aucun évènement ne passe', recus_par_ecran: bilan, sur: 5 };
  });

  // Keep the players' scene turning with ours, for the screenshots.
  setInterval(() => pont({ type: 'joueurs', charge: { type: 'vue', n: -1, t: Date.now(), cap: performance.now() / 900, texte: 'Le phare de Brume-Grise' } }), 50);
  return d;
}
