// Point 3: WebGL2 and a small animated three.js scene, three.js served by the app.
import { essayer, attendre } from '/modules/outils.js';
import * as THREE from '/vendor/three/three.module.min.js';

export default async function () {
  const d = {};

  d.contexte_webgl2 = await essayer(async () => {
    const gl = document.createElement('canvas').getContext('webgl2', { antialias: false, alpha: false, premultipliedAlpha: false, preserveDrawingBuffer: true });
    if (!gl) return { ok: false, constat: 'pas de contexte webgl2' };
    const info = gl.getExtension('WEBGL_debug_renderer_info');
    return { ok: true, version: gl.getParameter(gl.VERSION), glsl: gl.getParameter(gl.SHADING_LANGUAGE_VERSION),
      rendu: info ? gl.getParameter(info.UNMASKED_RENDERER_WEBGL) : null,
      texture_max: gl.getParameter(gl.MAX_TEXTURE_SIZE),
      flottant: !!gl.getExtension('EXT_color_buffer_float'), demi_flottant: !!gl.getExtension('EXT_color_buffer_half_float') };
  });

  d.scene_three = await essayer(async () => {
    const toile = document.getElementById('scene');
    const rendu = new THREE.WebGLRenderer({ canvas: toile, antialias: true, preserveDrawingBuffer: true });
    rendu.setPixelRatio(Math.min(devicePixelRatio, 2));
    rendu.setSize(480, 300, false);
    const scene = new THREE.Scene();
    scene.background = new THREE.Color(0x05070d);
    const camera = new THREE.PerspectiveCamera(50, 480 / 300, 0.1, 100);
    camera.position.set(0, 0.6, 4);
    scene.add(new THREE.AmbientLight(0x8899bb, 0.6));
    const soleil = new THREE.DirectionalLight(0xffffff, 2.2);
    soleil.position.set(3, 4, 5);
    scene.add(soleil);
    const astre = new THREE.Mesh(new THREE.IcosahedronGeometry(1.1, 2), new THREE.MeshStandardMaterial({ color: 0x4f8fd9, flatShading: true, roughness: 0.6 }));
    scene.add(astre);
    const anneau = new THREE.Mesh(new THREE.TorusGeometry(1.8, 0.05, 12, 96), new THREE.MeshStandardMaterial({ color: 0xe0b060 }));
    anneau.rotation.x = 1.2;
    scene.add(anneau);
    const points = new Float32Array(900);
    for (let i = 0; i < points.length; i++) points[i] = (Math.sin(i * 12.9898) * 43758.5453 % 1) * 12;
    const etoiles = new THREE.BufferGeometry();
    etoiles.setAttribute('position', new THREE.BufferAttribute(points, 3));
    scene.add(new THREE.Points(etoiles, new THREE.PointsMaterial({ color: 0xffffff, size: 0.04 })));

    window.__images = 0;
    window.__cap = 0;           // set by the players' trial: a heading pushed from elsewhere
    const debut = performance.now();
    function image(t) {
      window.__images++;
      astre.rotation.y = (t - debut) / 900 + window.__cap;
      astre.rotation.x = (t - debut) / 2300;
      anneau.rotation.z = (t - debut) / 1500;
      rendu.render(scene, camera);
      requestAnimationFrame(image);
    }
    requestAnimationFrame(image);

    // The first frame can come late on a cold launch: time it, then count two full seconds.
    while (window.__images === 0 && performance.now() - debut < 8000) await attendre(20);
    const premiere = Math.round(performance.now() - debut);
    const avant = window.__images;
    await attendre(2000);
    const images = window.__images - avant;
    const gl = rendu.getContext();
    const lire = () => { const p = new Uint8Array(4); gl.readPixels(gl.drawingBufferWidth / 2, gl.drawingBufferHeight / 2, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, p); return Array.from(p); };
    const a = lire();
    await attendre(400);
    const b = lire();
    const depart = window.__images;
    await attendre(1000);
    const regime = window.__images - depart;
    return { ok: images > 30 && a[0] + a[1] + a[2] > 0, premiere_image_ms: premiere, images_en_2s: images, images_par_seconde_au_depart: Math.round(images / 2), images_par_seconde_en_regime: regime,
      pixel_centre: a, pixel_centre_plus_tard: b, pixel_a_change: a.join() !== b.join(),
      webgl2: gl instanceof WebGL2RenderingContext, three: THREE.REVISION, tampon: [gl.drawingBufferWidth, gl.drawingBufferHeight] };
  });

  return d;
}
