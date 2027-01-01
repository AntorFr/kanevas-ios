// Point 4: MP3 served by the scheme. Range requests, two sounds at once, volume, and what survives the background.
import { essayer, attendre, avecDelai } from '/modules/outils.js';

const evenement = (cible, nom, ms = 6000) => avecDelai(new Promise((r) => cible.addEventListener(nom, r, { once: true })), ms, nom);
const journal = async (chemin) => (await fetch(`/_essai/journal?chemin=${encodeURIComponent(chemin)}`)).json();

// Level of one frequency in dB, through an analyser.
function niveau(analyseur, hz, ctx) {
  const donnees = new Float32Array(analyseur.frequencyBinCount);
  analyseur.getFloatFrequencyData(donnees);
  const i = Math.round(hz / (ctx.sampleRate / analyseur.fftSize));
  return Math.round(Math.max(donnees[i - 1], donnees[i], donnees[i + 1]) * 10) / 10;
}

export default async function () {
  const d = {};
  const son = (window.__son = {});

  // An <audio> element on a ten-minute file: WebKit must stream it by ranges, not swallow it whole.
  const long = new Audio();
  long.preload = 'auto';
  d.element_audio_plages = await essayer(async () => {
    long.src = '/sons/long.mp3';
    await evenement(long, 'loadedmetadata');
    const duree = long.duration;
    let lecture = 'ok';
    try { await long.play(); } catch (e) { lecture = `${e.name}: ${e.message}`; }
    await attendre(1200);
    const t1 = long.currentTime;
    long.currentTime = 400;
    await evenement(long, 'seeked');
    await attendre(800);
    const t2 = long.currentTime;
    const vus = (await journal('/sons/long.mp3')).filter((r) => r.requete === '');
    const plages = vus.filter((r) => r.plage);
    return { ok: lecture === 'ok' && t1 > 0.3 && t2 > 400 && plages.length > 0 && plages.every((r) => r.statut === 206),
      lecture_sans_geste: lecture, duree, avance: t1, apres_saut_a_400s: t2,
      requetes: vus.length, avec_plage: plages.length, statuts: [...new Set(vus.map((r) => r.statut))],
      exemples: plages.slice(0, 6).map((r) => `${r.plage} -> ${r.statut} (${r.octets})`),
      octets_servis: vus.reduce((s, r) => s + r.octets, 0), taille_fichier: 9600984 };
  });
  long.pause();

  // The trap itself: the same file, the handler ignoring Range and always answering 200.
  d.sans_plages = await essayer(async () => {
    const a = new Audio();
    a.preload = 'auto';
    a.src = '/sons/long.mp3?sansplage=1';
    let charge = 'métadonnées lues';
    try { await evenement(a, 'loadedmetadata', 5000); } catch (e) { charge = a.error ? `erreur média ${a.error.code} ${a.error.message}` : e.message; }
    let saut = null;
    if (charge === 'métadonnées lues') {
      try { await a.play(); a.currentTime = 400; await evenement(a, 'seeked', 5000); await attendre(500); saut = a.currentTime; } catch (e) { saut = `échec : ${e.message}`; }
    }
    const duree = a.duration;
    a.pause(); a.removeAttribute('src'); a.load();
    const vus = (await journal('/sons/long.mp3')).filter((r) => r.requete === 'sansplage=1');
    // Informative: no verdict, the point is to see what WebKit does when Range is not honoured.
    return { constat: charge, duree: String(duree), saut_a_400s: saut, requetes: vus.length,
      octets_servis: vus.reduce((s, r) => s + r.octets, 0), exemples: vus.map((r) => `${r.plage} -> ${r.statut} (${r.octets})`).slice(0, 5) };
  });

  // Two <audio> elements at once: a looping background and an effect.
  const fond = new Audio('/sons/fond.mp3');
  fond.loop = true;
  son.element = fond;
  d.deux_elements_ensemble = await essayer(async () => {
    const bruit = new Audio('/sons/bruitage.mp3');
    await Promise.all([fond.play(), bruit.play()]);
    await attendre(1500);
    const r = { fond: fond.currentTime, bruit: bruit.currentTime, fond_pause: fond.paused, bruit_pause: bruit.paused };
    bruit.pause();
    return { ok: r.fond > 0.5 && r.bruit > 0.5 && !r.fond_pause && !r.bruit_pause, ...r };
  });

  d.boucle_element = await essayer(async () => {
    // fond.mp3 lasts 8 s: jump near the end and watch the position wrap.
    fond.currentTime = 7.3;
    await attendre(1600);
    const apres = fond.currentTime;
    return { ok: apres < 3 && !fond.paused && !fond.ended, position_apres_la_fin: apres };
  });

  // Known on iPad: the element's volume is read-only. Stated, not judged.
  d.volume_element = await essayer(async () => {
    fond.volume = 0.2;
    await attendre(100);
    // Read back only: whether the loudness really changes has to be heard on the device.
    return { constat: fond.volume === 0.2 ? 'valeur acceptée à la relecture' : 'valeur ignorée (reste à ' + fond.volume + ')', relu: fond.volume };
  });
  fond.pause();

  // Web Audio: decoded buffers, a gain per sound, an analyser to prove what is really in the mix.
  const ctx = new AudioContext();
  son.ctx = ctx;
  const analyseur = ctx.createAnalyser();
  analyseur.fftSize = 8192;
  analyseur.smoothingTimeConstant = 0;       // each reading stands alone: a smoothed one would mix before and after
  const general = ctx.createGain();
  general.connect(analyseur);
  analyseur.connect(ctx.destination);

  d.web_audio_contexte = await essayer(async () => {
    const avant = ctx.state;
    if (ctx.state !== 'running') await avecDelai(ctx.resume(), 3000, 'resume');
    return { ok: ctx.state === 'running', etat_initial: avant, etat: ctx.state, frequence: ctx.sampleRate };
  });

  let gainFond, gainBruit;
  d.web_audio_deux_sons = await essayer(async () => {
    const charger = async (adresse) => ctx.decodeAudioData(await (await fetch(adresse)).arrayBuffer());
    const [tFond, tBruit] = await Promise.all([charger('/sons/fond.mp3'), charger('/sons/bruitage.mp3')]);
    const sFond = ctx.createBufferSource(); sFond.buffer = tFond; sFond.loop = true;
    gainFond = ctx.createGain(); sFond.connect(gainFond).connect(general); sFond.start();
    await attendre(700);
    const seul = { hz220: niveau(analyseur, 220, ctx), hz880: niveau(analyseur, 880, ctx) };
    const sBruit = ctx.createBufferSource(); sBruit.buffer = tBruit;
    gainBruit = ctx.createGain(); sBruit.connect(gainBruit).connect(general); sBruit.start();
    await attendre(700);
    const ensemble = { hz220: niveau(analyseur, 220, ctx), hz880: niveau(analyseur, 880, ctx) };
    son.source = sFond;
    return { ok: ensemble.hz220 > -70 && ensemble.hz880 > -70 && seul.hz880 < ensemble.hz880 - 20,
      fond_seul_dB: seul, fond_et_bruitage_dB: ensemble, durees: [tFond.duration, tBruit.duration] };
  });

  d.web_audio_volume = await essayer(async () => {
    const avant = niveau(analyseur, 220, ctx);
    gainFond.gain.value = 0.25;                 // -12 dB expected
    await attendre(700);
    const apres = niveau(analyseur, 220, ctx);
    gainFond.gain.value = 1;
    const ecart = Math.round((apres - avant) * 10) / 10;
    return { ok: ecart < -9 && ecart > -15, avant_dB: avant, apres_dB: apres, ecart_dB: ecart, attendu_dB: -12 };
  });

  // A streamed element routed into Web Audio: the way to get a volume on a file too big to decode whole.
  d.element_vers_web_audio = await essayer(async () => {
    const source = ctx.createMediaElementSource(long);
    const gain = ctx.createGain();
    source.connect(gain).connect(general);
    long.currentTime = 30;
    await long.play();
    await attendre(900);
    const plein = niveau(analyseur, 330, ctx);
    gain.gain.value = 0.25;
    await attendre(700);
    const baisse = niveau(analyseur, 330, ctx);
    long.pause();
    const ecart = Math.round((baisse - plein) * 10) / 10;
    return { ok: plein > -70 && ecart < -9 && ecart > -15, hz330_dB: plein, apres_gain_025_dB: baisse, ecart_dB: ecart };
  });

  // Left running for the chronicle: the looping element and the looping Web Audio source.
  await fond.play().catch(() => {});
  document.addEventListener('visibilitychange', () => {
    (son.visibilite ??= []).push({ t: Date.now(), etat: document.visibilityState, ctx: ctx.state, pause: fond.paused });
  });
  return d;
}
