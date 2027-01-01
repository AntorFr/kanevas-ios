// Raw OPFS from a worker: the synchronous access handle is the only write road that every WebKit with OPFS has.
self.onmessage = async (e) => {
  const r = {};
  try {
    const racine = await navigator.storage.getDirectory();
    const fichier = await racine.getFileHandle('essai-brut.bin', { create: true });
    const acces = await fichier.createSyncAccessHandle();
    r.taille_au_demarrage = acces.getSize();
    const bloc = new Uint8Array(1024 * 1024).fill(7);
    const t0 = performance.now();
    acces.truncate(0);
    for (let i = 0; i < 8; i++) acces.write(bloc, { at: i * bloc.length });
    acces.flush();
    r.ecrire_8_Mo_ms = Math.round(performance.now() - t0);
    const relu = new Uint8Array(16);
    acces.read(relu, { at: 5 * bloc.length });
    r.relu_juste = relu.every((x) => x === 7);
    r.taille = acces.getSize();
    acces.close();
    r.ok = r.relu_juste && r.taille === 8 * bloc.length;
  } catch (err) {
    r.ok = false;
    r.erreur = `${err?.name}: ${err?.message ?? err}`;
  }
  self.postMessage(r);
};
