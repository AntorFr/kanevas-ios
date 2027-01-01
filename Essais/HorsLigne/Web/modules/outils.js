// Shared helpers of the trial page.
export const MARQUE = 'outils-importe';

const natif = globalThis.webkit?.messageHandlers?.essai;   // absent in a worker
export const pont = (message) => natif.postMessage(message);
export const rapport = (point, donnees) => pont({ type: 'rapport', point, donnees });

export const attendre = (ms) => new Promise((r) => setTimeout(r, ms));

export function avecDelai(promesse, ms, quoi) {
  return Promise.race([promesse, new Promise((_, rejet) => setTimeout(() => rejet(new Error(`délai dépassé (${ms} ms) : ${quoi}`)), ms))]);
}

export async function chrono(f) {
  const t0 = performance.now();
  const valeur = await f();
  return { ms: Math.round((performance.now() - t0) * 10) / 10, valeur };
}

export function mediane(valeurs) {
  const v = [...valeurs].sort((a, b) => a - b);
  return v.length ? v[Math.floor(v.length / 2)] : null;
}

export function centile(valeurs, p) {
  const v = [...valeurs].sort((a, b) => a - b);
  return v.length ? v[Math.min(v.length - 1, Math.floor(v.length * p))] : null;
}

// Runs one check and never throws: { ok, ...detail } or { ok: false, erreur }.
export async function essayer(f) {
  try {
    const r = await f();
    return r && typeof r === 'object' && 'ok' in r ? r : { ok: true, valeur: r };
  } catch (e) {
    return { ok: false, erreur: `${e?.name ?? 'Erreur'}: ${e?.message ?? e}` };
  }
}
