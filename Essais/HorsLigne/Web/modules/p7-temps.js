// Point 7: how long the first display takes. Sizes are measured on disk by the run script.
import { essayer, pont } from '/modules/outils.js';

export default async function (contexte) {
  const d = {};
  d.premier_affichage = await essayer(async () => {
    const n = performance.getEntriesByType('navigation')[0] ?? {};
    const peintures = Object.fromEntries(performance.getEntriesByType('paint').map((e) => [e.name, Math.round(e.startTime)]));
    const ressources = performance.getEntriesByType('resource');
    return { ok: true, reponse_ms: Math.round(n.responseStart ?? 0), dom_pret_ms: Math.round(n.domContentLoadedEventEnd ?? 0),
      charge_ms: Math.round(n.loadEventEnd ?? 0), peintures, module_principal_ms: Math.round(window.__moduleDebut ?? 0),
      natif_au_premier_message_ms: Math.round(contexte.ms_natif), ressources: ressources.length,
      plus_lentes: ressources.sort((a, b) => b.duration - a.duration).slice(0, 5).map((e) => `${Math.round(e.duration)} ms ${new URL(e.name).pathname}`) };
  });
  d.memoire = await essayer(async () => ({ ok: true, echo: await pont({ type: 'echo', charge: 'fin' }) }));
  return d;
}
