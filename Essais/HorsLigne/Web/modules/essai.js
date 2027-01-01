// Entry of the trial page: plays the seven points in order, shows each verdict, sends the report to the app.
import { MARQUE, pont, rapport, attendre } from '/modules/outils.js';

const liste = document.getElementById('points');
const etapes = [
  ['p1_schema', '1. Schéma local', '/modules/p1-schema.js'],
  ['p2_wasm', '2. Wasm', '/modules/p2-wasm.js'],
  ['p3_webgl', '3. WebGL2 et three.js', '/modules/p3-webgl.js'],
  ['p4_son', '4. Son', '/modules/p4-son.js'],
  ['p5_stockage', '5. Stockage local', '/modules/p5-stockage.js'],
  ['p6_ecran', '6. Second écran', '/modules/p6-ecran.js'],
  ['p7_temps', '7. Taille et temps', '/modules/p7-temps.js'],
];

function ligne(titre) {
  const li = document.createElement('li');
  li.innerHTML = `<b></b> <span></span><pre></pre>`;
  li.querySelector('span').textContent = titre;
  liste.append(li);
  return li;
}

function resume(donnees) {
  return Object.entries(donnees)
    .map(([cle, v]) => `${v && v.ok === false ? '✘' : v && v.ok === true ? '✔' : '·'} ${cle}`)
    .join('   ');
}

const contexte = await pont({ type: 'contexte' });
document.getElementById('contexte').textContent =
  `lancement n° ${contexte.lancement} — ${location.origin}${location.pathname} — module ${MARQUE}`;
window.__contexte = contexte;
window.__moduleDebut = performance.now();

const seul = new URLSearchParams(location.search).get('seul');
for (const [cle, titre, adresse] of etapes) {
  if (seul && !seul.split(',').includes(cle)) continue;
  const li = ligne(titre);
  li.querySelector('b').textContent = '…';
  let donnees;
  const t0 = performance.now();
  try {
    const module = await import(adresse);
    donnees = await module.default(contexte);
  } catch (e) {
    donnees = { exception: { ok: false, erreur: `${e?.name}: ${e?.message}`, pile: String(e?.stack ?? '').slice(0, 400) } };
  }
  donnees._duree_ms = Math.round(performance.now() - t0);
  const rate = Object.entries(donnees).filter(([, v]) => v && v.ok === false).map(([k]) => k);
  li.className = rate.length ? 'ko' : 'ok';
  li.querySelector('b').textContent = rate.length ? `✘ (${rate.length})` : '✔';
  li.querySelector('b').className = rate.length ? 'ko' : 'ok';
  li.querySelector('pre').textContent = resume(donnees);
  await rapport(cle, donnees);
}
await pont({ type: 'fin' });

// After the end: a one-second chronicle, so a trip to the background shows what kept running.
const debut = Date.now();
let fige = 0, dernier = null, relances = 0;
for (let i = 0; i < 180; i++) {
  await attendre(1000);
  const s = window.__son ?? {};
  // A playing element whose position no longer moves while the page is visible: note it, then kick it once.
  if (s.element && !document.hidden && !s.element.paused) {
    fige = s.element.currentTime === dernier ? fige + 1 : 0;
    dernier = s.element.currentTime;
    if (fige === 5) { relances++; s.element.pause(); s.element.play().catch(() => {}); }
  }
  pont({
    type: 'chronique',
    donnees: {
      t: Date.now() - debut, cache: document.hidden, visibilite: document.visibilityState,
      audio_temps: s.element ? Math.round(s.element.currentTime * 100) / 100 : null,
      audio_pause: s.element ? s.element.paused : null,
      ctx_etat: s.ctx ? s.ctx.state : null,
      ctx_temps: s.ctx ? Math.round(s.ctx.currentTime * 100) / 100 : null,
      images: window.__images ?? null, fige, relances,
    },
  });
}
