// Module worker: proves that a worker of type "module" loads, imports, and can run the Wasm core.
import { MARQUE } from '/modules/outils.js';
import initCoeur, { hash32 } from '/vendor/coeur/coeur.js';

self.onmessage = async (e) => {
  try {
    if (e.data === 'ping') { self.postMessage({ ok: true, marque: MARQUE }); return; }
    if (e.data === 'wasm') {
      await initCoeur();
      self.postMessage({ ok: true, hash: hash32('kanevas') });
    }
  } catch (err) {
    self.postMessage({ ok: false, erreur: String(err) });
  }
};
