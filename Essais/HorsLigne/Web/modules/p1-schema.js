// Point 1: a page served by the app's own scheme. ES modules, absolute paths, single-page routing, MIME types,
// and the proof that the view has no network.
import { MARQUE, essayer, avecDelai, pont } from '/modules/outils.js';

async function tete(adresse, options) {
  const r = await fetch(adresse, options);
  return { statut: r.status, type: r.headers.get('Content-Type'), longueur: r.headers.get('Content-Length'), r };
}

export default async function () {
  const d = {};

  d.contexte = {
    href: location.href, origine: location.origin, chemin: location.pathname,
    contexte_sur: isSecureContext, uuid: typeof crypto.randomUUID, subtil: !!crypto.subtle,
    en_ligne: navigator.onLine, isole: self.crossOriginIsolated, sab: typeof SharedArrayBuffer,
    service_worker: 'serviceWorker' in navigator, cookies: navigator.cookieEnabled,
    agent: navigator.userAgent,
  };

  // The page was opened on a deep address with no file behind it: being here proves the fallback to index.html.
  d.routage_monopage = await essayer(async () => {
    const r = await tete('/une/route/inconnue');
    const texte = await r.r.text();
    const avant = location.pathname;
    history.pushState({}, '', '/table/autre/ecran');
    const pousse = location.pathname;
    history.replaceState({}, '', avant);
    return { ok: r.statut === 200 && texte.includes('essai-index-marker') && avant !== '/' && avant !== '/index.html',
      chemin_de_depart: avant, statut: r.statut, type: r.type, pushState: pousse };
  });

  d.fichier_absent_404 = await essayer(async () => {
    const a = await tete('/assets/absent.js');
    const b = await tete('/modules/absent.js');
    return { ok: a.statut === 404 && b.statut === 404, assets: a.statut, modules: b.statut };
  });

  d.module_statique = { ok: MARQUE === 'outils-importe', adresse: import.meta.url };
  d.module_dynamique = await essayer(async () => {
    const m = await import('/modules/dynamique.js');
    return { ok: m.valeur === 'import-dynamique', adresse: m.adresse };
  });

  d.types_mime = await essayer(async () => {
    const attendus = {
      '/index.html': 'text/html', '/modules/essai.js': 'text/javascript', '/styles/essai.css': 'text/css',
      '/donnees/demo.json': 'application/json', '/images/pion.svg': 'image/svg+xml',
      '/vendor/coeur/coeur_bg.wasm': 'application/wasm', '/sons/fond.mp3': 'audio/mpeg',
      '/vendor/sqlite/sqlite3.mjs': 'text/javascript',
    };
    const vus = {};
    let ok = true;
    for (const [adresse, type] of Object.entries(attendus)) {
      const r = await tete(adresse, { method: 'HEAD' });
      vus[adresse] = `${r.statut} ${r.type} (${r.longueur})`;
      if (r.statut !== 200 || !String(r.type).startsWith(type)) ok = false;
    }
    return { ok, vus };
  });

  d.json = await essayer(async () => {
    const j = await (await fetch('/donnees/demo.json')).json();
    return { ok: j.pions.length === 2, titre: j.titre };
  });

  d.css = await essayer(async () => {
    const s = getComputedStyle(document.getElementById('temoin-css'));
    return { ok: s.backgroundColor === 'rgb(1, 2, 3)' && s.width === '37px', couleur: s.backgroundColor };
  });

  d.image_svg = await essayer(async () => {
    const img = document.getElementById('pion');
    if (!img.complete) await avecDelai(new Promise((r, j) => { img.onload = r; img.onerror = j; }), 3000, 'image');
    return { ok: img.naturalWidth > 0, largeur: img.naturalWidth };
  });

  d.ouvrier_module = await essayer(async () => {
    const w = new Worker('/modules/ouvrier.js', { type: 'module' });
    const rep = await avecDelai(new Promise((r, j) => { w.onmessage = (e) => r(e.data); w.onerror = (e) => j(new Error(e.message || 'erreur ouvrier')); w.postMessage('ping'); }), 5000, 'ouvrier');
    w.terminate();
    return { ok: rep.ok && rep.marque === 'outils-importe' };
  });

  d.stockage_simple = await essayer(async () => {
    const avant = localStorage.getItem('essai.lancements');
    localStorage.setItem('essai.lancements', String(Number(avant ?? 0) + 1));
    document.cookie = 'essai=1; path=/';
    return { ok: true, local_storage_avant: avant, cookie_relu: document.cookie };
  });

  // The network is cut for this view: an https request must fail, and nothing but the local scheme was ever loaded.
  d.reseau_coupe = await essayer(async () => {
    let fetchHttps = 'a répondu';
    try { await avecDelai(fetch('https://example.com/', { mode: 'no-cors' }), 4000, 'fetch https'); } catch (e) { fetchHttps = `refusé (${e.name}: ${e.message})`; }
    const image = await avecDelai(new Promise((r) => { const i = new Image(); i.onload = () => r('chargée'); i.onerror = () => r('refusée'); i.src = 'https://example.com/x.png'; }), 4000, 'image https').catch((e) => e.message);
    let ws = 'ouvert';
    try {
      ws = await avecDelai(new Promise((r) => { const s = new WebSocket('wss://example.com/'); s.onopen = () => r('ouvert'); s.onerror = () => r('refusé'); }), 4000, 'websocket');
    } catch (e) { ws = `refusé (${e.message})`; }
    const ressources = performance.getEntriesByType('resource').map((e) => e.name);
    const horsSchema = ressources.filter((n) => !n.startsWith('kanevas-local:'));
    return { ok: fetchHttps.startsWith('refusé') && image === 'refusée' && ws.startsWith('refusé') && navigationLocale(),
      fetch_https: fetchHttps, image_https: image, websocket: ws, ressources: ressources.length, hors_schema: horsSchema };
  });

  // Request bodies through the scheme (the bridge is the planned road for writes; this says whether a POST would do).
  d.corps_post = await essayer(async () => {
    const fd = new FormData(); fd.append('a', 'b');
    const vus = {};
    for (const [nom, body, attendu] of [['texte', '{"a":1}', 7], ['blob', new Blob(['abcde']), 5], ['formulaire', fd, null], ['octets', new Uint8Array(2048), 2048]]) {
      try {
        const j = await (await fetch('/_essai/corps', { method: 'POST', body })).json();
        vus[nom] = { ...j, attendu };
      } catch (e) { vus[nom] = { erreur: String(e) }; }
    }
    // Text and bytes are the verdict; what happens to a Blob or a form is stated (the bridge is the planned road).
    const ok = vus.texte?.octets === 7 && vus.octets?.octets === 2048;
    return { ok, blob_arrive: vus.blob?.octets === 5, formulaire_arrive: vus.formulaire?.octets > 0, vus };
  });

  d.methode_refusee = await essayer(async () => {
    const r = await fetch('/donnees/demo.json', { method: 'PUT', body: 'x' });
    return { ok: r.status === 405, statut: r.status };
  });

  // Cancelled loads: talking to a stopped scheme task would kill the app. Still here afterwards = the registry holds.
  d.annulations = await essayer(async () => {
    const issues = await Promise.allSettled(Array.from({ length: 120 }, (_, i) => {
      const a = new AbortController();
      setTimeout(() => a.abort(), i % 15);
      return fetch(`/sons/long.mp3?i=${i}`, { signal: a.signal }).then((r) => r.arrayBuffer());
    }));
    const lecteur = (await fetch('/sons/long.mp3?flux=1')).body.getReader();
    await lecteur.read();
    await lecteur.cancel();
    const encoreLa = await pont({ type: 'echo', charge: 'vivant' });
    return { ok: encoreLa === 'vivant', coupees: issues.filter((x) => x.status === 'rejected').length, finies: issues.filter((x) => x.status === 'fulfilled').length };
  });

  // The bridge is visible from every frame: a sandboxed frame can call it, and the app sees it is not the main frame.
  d.cadre_isole = await essayer(async () => {
    const cadre = document.createElement('iframe');
    cadre.setAttribute('sandbox', 'allow-scripts');
    cadre.style.display = 'none';
    cadre.srcdoc = `<script>
      (async () => { let r; try { r = await webkit.messageHandlers.essai.postMessage({ type: 'contexte' }); } catch (e) { r = { erreur: String(e) }; }
        parent.postMessage({ essaiCadre: r }, '*'); })();
    <\/script>`;
    const rep = avecDelai(new Promise((r) => addEventListener('message', (e) => { if (e.data?.essaiCadre) r(e.data.essaiCadre); })), 4000, 'cadre');
    document.body.append(cadre);
    const r = await rep;
    cadre.remove();
    return { ok: r.cadre_principal === false, pont_visible: !r.erreur, cadre_principal: r.cadre_principal, origine: r.origine, erreur: r.erreur };
  });

  return d;
}

function navigationLocale() {
  const n = performance.getEntriesByType('navigation')[0];
  return !n || n.name.startsWith('kanevas-local:');
}
