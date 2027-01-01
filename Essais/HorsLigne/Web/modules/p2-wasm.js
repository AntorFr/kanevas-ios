// Point 2: WebAssembly from the local scheme. Streaming needs `application/wasm`; the ArrayBuffer road must work too.
import { essayer, chrono, avecDelai } from '/modules/outils.js';
import initCoeur, * as coeur from '/vendor/coeur/coeur.js';
import initExemple, * as exemple from '/vendor/exemple/exemple.js';
import initBattlemap, * as battlemap from '/vendor/battlemap_core/battlemap_core.js';

export default async function () {
  const d = {};
  const avertissements = [];
  const warn = console.warn;
  console.warn = (...a) => { avertissements.push(a.map(String).join(' ').slice(0, 160)); warn.apply(console, a); };

  const exempleWasm = '/vendor/exemple/exemple_bg.wasm';

  d.flux_bon_type = await essayer(async () => {
    const { ms, valeur } = await chrono(() => WebAssembly.compileStreaming(fetch(exempleWasm)));
    return { ok: valeur instanceof WebAssembly.Module, ms };
  });

  // The classic trap, shown on purpose: the wrong type makes streaming fail.
  d.flux_mauvais_type_refuse = await essayer(async () => {
    try {
      await WebAssembly.compileStreaming(fetch(`${exempleWasm}?mime=octet`));
      return { ok: false, constat: 'accepté malgré application/octet-stream' };
    } catch (e) {
      return { ok: true, erreur_attendue: `${e.name}: ${e.message}` };
    }
  });

  d.repli_arraybuffer = await essayer(async () => {
    const { ms, valeur } = await chrono(async () => WebAssembly.compile(await (await fetch(`${exempleWasm}?mime=octet`)).arrayBuffer()));
    return { ok: valeur instanceof WebAssembly.Module, ms };
  });

  // The generated glue, as the site uses it: default init = fetch next to the module + instantiateStreaming.
  d.coeur_par_la_colle = await essayer(async () => {
    const avant = avertissements.length;
    const { ms } = await chrono(() => initCoeur());
    const classes = JSON.parse(coeur.classes_etoile());
    const suite = Array.from(coeur.rng_suite(42, 3));
    const h = coeur.hash32('kanevas');
    return { ok: classes.length === 7 && suite.length === 3 && Number.isInteger(h) && avertissements.length === avant,
      ms, hash32: h, classes: classes.map((c) => c.lettre).join(''), rng: suite, version_rendu: coeur.version_rendu(),
      avertissements: avertissements.length - avant };
  });

  d.coeur_dessine_un_astre = await essayer(async () => {
    const catalogue = JSON.parse(coeur.types_catalogue());
    const types = Object.keys(catalogue);
    const type = types.find((t) => /tellur|roche|gaz/i.test(t)) ?? types[0];
    const cote = 128;
    const { ms, valeur } = await chrono(async () => coeur.dessiner_astre(JSON.stringify({ type, ...catalogue[type] }), cote, coeur.version_rendu()));
    const toile = document.getElementById('astre');
    toile.getContext('2d').putImageData(new ImageData(new Uint8ClampedArray(valeur), cote, cote), 0, 0);
    let allumes = 0;
    for (let i = 0; i < valeur.length; i += 4) if (valeur[i] + valeur[i + 1] + valeur[i + 2] > 0) allumes++;
    return { ok: valeur.length === cote * cote * 4 && allumes > 500, ms, type, octets: valeur.length, pixels_allumes: allumes, types: types.length };
  });

  // The glue given bytes instead of an address (the road to take if streaming ever fails with the right type).
  d.exemple_par_octets = await essayer(async () => {
    const octets = await (await fetch(exempleWasm)).arrayBuffer();
    await initExemple({ module_or_path: octets });
    const h = exemple.fnv1a('abc');
    return { ok: h === 0x1a47e90b, fnv1a_abc: h, attendu: 0x1a47e90b, version: exemple.version() };
  });

  // The glue's own fallback: wrong type -> warning, then ArrayBuffer.
  d.colle_repli_mauvais_type = await essayer(async () => {
    const avant = avertissements.length;
    const { ms } = await chrono(() => initBattlemap({ module_or_path: '/vendor/battlemap_core/battlemap_core_bg.wasm?mime=octet' }));
    const limites = JSON.parse(battlemap.limites());
    return { ok: avertissements.length === avant + 1 && typeof limites === 'object', ms, avertissement: avertissements[avant], limites: Object.keys(limites).slice(0, 4) };
  });

  d.wasm_dans_un_ouvrier = await essayer(async () => {
    const w = new Worker('/modules/ouvrier.js', { type: 'module' });
    const rep = await avecDelai(new Promise((r, j) => { w.onmessage = (e) => r(e.data); w.onerror = (e) => j(new Error(e.message || 'erreur ouvrier')); w.postMessage('wasm'); }), 8000, 'ouvrier wasm');
    w.terminate();
    return { ok: rep.ok && rep.hash === coeur.hash32('kanevas'), hash: rep.hash, erreur: rep.erreur };
  });

  console.warn = warn;
  return d;
}
