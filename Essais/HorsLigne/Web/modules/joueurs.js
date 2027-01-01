// The players' page of the trial: shows what it receives and says by which road it came.
import * as THREE from '/vendor/three/three.module.min.js';

const ecran = new URLSearchParams(location.search).get('ecran') ?? 'inconnu';
const dire = (m) => window.webkit.messageHandlers.joueurs.postMessage({ ...m, ecran });
const etat = document.getElementById('etat');
const compte = { pont: 0, broadcast: 0, storage: 0 };
let cap = 0;

function recu(canal, m) {
  compte[canal]++;
  if (typeof m.cap === 'number') cap = m.cap;
  if (m.texte) document.getElementById('titre').textContent = m.texte;
  etat.textContent = `${ecran} — pont ${compte.pont} · broadcast ${compte.broadcast} · storage ${compte.storage}`;
  if (m.n >= 0) dire({ type: 'recu', canal, n: m.n, t: m.t, recu: Date.now() });
}

const toile = document.getElementById('scene');
let webgl2 = false;
try {
  const rendu = new THREE.WebGLRenderer({ canvas: toile, antialias: true });
  webgl2 = rendu.getContext() instanceof WebGL2RenderingContext;
  const scene = new THREE.Scene();
  const camera = new THREE.PerspectiveCamera(50, 16 / 9, 0.1, 100);
  camera.position.z = 4;
  scene.add(new THREE.AmbientLight(0x8899bb, 0.6));
  const soleil = new THREE.DirectionalLight(0xffffff, 2.2);
  soleil.position.set(3, 4, 5);
  scene.add(soleil);
  const astre = new THREE.Mesh(new THREE.IcosahedronGeometry(1.2, 2), new THREE.MeshStandardMaterial({ color: 0xd9824f, flatShading: true }));
  scene.add(astre);
  const image = () => {
    const l = toile.clientWidth, h = toile.clientHeight;
    if (toile.width !== l || toile.height !== h) { rendu.setSize(l, h, false); camera.aspect = l / h; camera.updateProjectionMatrix(); }
    astre.rotation.y = cap;           // only moves when the game master's page says so
    rendu.render(scene, camera);
    requestAnimationFrame(image);
  };
  requestAnimationFrame(image);
} catch (e) {
  etat.textContent = `WebGL : ${e.message}`;
}

const pret = () => dire({ type: 'pret', taille: [innerWidth, innerHeight], origine: location.origin, webgl2 });

window.__recevoir = (m) => { if (m.type === 'qui') pret(); else recu('pont', m); };
const canal = new BroadcastChannel('essai-table');
canal.onmessage = (e) => { if (e.data.type !== 'vue') return; recu('broadcast', e.data); if (e.data.n === 0) canal.postMessage({ type: 'retour', ecran }); };
addEventListener('storage', (e) => { if (e.key === 'essai.vue' && e.newValue) recu('storage', JSON.parse(e.newValue)); });

pret();
canal.postMessage({ type: 'bonjour', ecran });
