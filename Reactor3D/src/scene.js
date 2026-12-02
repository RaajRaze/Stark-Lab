// The 3D reactor. Glow is built from additive shapes rather than post-processing, so the canvas
// stays transparent over STARK's own backdrop and the scene is cheap enough for a small MacBook.
import * as THREE from 'three';
import { OrbitControls } from 'three/addons/controls/OrbitControls.js';
import {
  MOODS, clamp01, ease, easeColor, targetEnergy, Pulse, nextPixelRatio, sanitiseLevel, isState,
} from './params.js';

const TAU = Math.PI * 2;

/** Adds colour and alpha together, which stays correct on a transparent canvas. */
function additive(parameters = {}) {
  return {
    transparent: true,
    depthWrite: false,
    // The shader scales colour by transparency first, so a faint glow adds only a little light.
    premultipliedAlpha: true,
    blending: THREE.CustomBlending,
    blendEquation: THREE.AddEquation,
    blendSrc: THREE.OneFactor,
    blendDst: THREE.OneFactor,
    blendSrcAlpha: THREE.OneFactor,
    blendDstAlpha: THREE.OneFactor,
    ...parameters,
  };
}

/**
 * Sprites don't scale their colour by transparency in their own shader (other shapes do), so they
 * use Three's standard additive blend, which multiplies by alpha itself.
 */
function glowSprite(map, opacity = 1) {
  return new THREE.SpriteMaterial({
    map, color: 0xffffff, opacity, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending,
  });
}

function radialTexture(stops) {
  const size = 256;
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = size;
  const context = canvas.getContext('2d');
  const gradient = context.createRadialGradient(size / 2, size / 2, 0, size / 2, size / 2, size / 2);
  for (const [at, alpha] of stops) gradient.addColorStop(at, `rgba(255,255,255,${alpha})`);
  context.fillStyle = gradient;
  context.fillRect(0, 0, size, size);
  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  return texture;
}

const CORE_VERTEX = /* glsl */ `
  varying vec3 vNormal;
  varying vec3 vView;
  varying vec3 vPosition;
  void main() {
    vec4 world = modelViewMatrix * vec4(position, 1.0);
    vNormal = normalize(normalMatrix * normal);
    vView = normalize(-world.xyz);
    vPosition = position;
    gl_Position = projectionMatrix * world;
  }
`;

// A bright core with a plasma shimmer and a rim that glows more as the fresnel angle grows.
const CORE_FRAGMENT = /* glsl */ `
  uniform vec3 uColor;
  uniform float uTime;
  uniform float uEnergy;
  varying vec3 vNormal;
  varying vec3 vView;
  varying vec3 vPosition;
  void main() {
    float fresnel = pow(1.0 - clamp(dot(normalize(vNormal), normalize(vView)), 0.0, 1.0), 2.2);
    vec3 p = vPosition * 3.2;
    float plasma = 0.5 + 0.25 * sin(p.x * 2.1 + uTime * 1.7) + 0.25 * sin(p.y * 2.7 - uTime * 1.3 + p.z)
                 + 0.15 * sin((p.x + p.y + p.z) * 3.0 + uTime * 2.4);
    vec3 hot = mix(uColor, vec3(1.0), 0.75);
    vec3 colour = mix(hot, uColor, fresnel) * (0.75 + plasma * (0.35 + uEnergy * 0.5));
    colour += uColor * fresnel * (0.6 + uEnergy);
    gl_FragColor = vec4(colour, 1.0);
  }
`;

const SHELL_FRAGMENT = /* glsl */ `
  uniform vec3 uColor;
  uniform float uStrength;
  varying vec3 vNormal;
  varying vec3 vView;
  void main() {
    float rim = pow(clamp(dot(normalize(vNormal), normalize(vView)), 0.0, 1.0), 2.4);
    float a = rim * uStrength;
    gl_FragColor = vec4(uColor * a, a);
  }
`;

export function createReactorScene(canvas, { onUnsupported } = {}) {
  let renderer;
  try {
    renderer = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: true, premultipliedAlpha: true, powerPreference: 'default' });
  } catch (error) {
    onUnsupported?.(error);
    return null;
  }
  renderer.setClearColor(0x000000, 0);
  renderer.outputColorSpace = THREE.SRGBColorSpace;

  const reducedMotion = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;
  let pixelRatio = Math.min(window.devicePixelRatio || 1, 2);
  renderer.setPixelRatio(pixelRatio);

  const scene = new THREE.Scene();
  const camera = new THREE.PerspectiveCamera(36, 1, 0.1, 100);
  camera.position.set(0, -4.6, 13.2);

  const controls = new OrbitControls(camera, canvas);
  controls.enableDamping = true;
  controls.dampingFactor = 0.07;
  controls.enablePan = false;
  controls.minDistance = 9;
  controls.maxDistance = 20;
  controls.minPolarAngle = 0.55;
  controls.maxPolarAngle = Math.PI - 0.55;
  controls.autoRotate = !reducedMotion;
  controls.autoRotateSpeed = 0.45;
  controls.rotateSpeed = 0.6;

  // Lights: a faint ambient, and a point light inside the core that takes its colour.
  scene.add(new THREE.AmbientLight(0x5a7fb0, 0.55));
  const coreLight = new THREE.PointLight(0x3dc8ff, 8, 14, 1.6);
  scene.add(coreLight);
  const rimLight = new THREE.DirectionalLight(0x6a8cff, 0.7);
  rimLight.position.set(-4, 3, 6);
  scene.add(rimLight);

  // Everything that has a colour, so it can all be tinted together.
  const tinted = { basic: [], emissive: [], uniforms: [] };

  // ----- The core ------------------------------------------------------------------------
  const coreUniforms = { uColor: { value: new THREE.Color() }, uTime: { value: 0 }, uEnergy: { value: 0 } };
  const core = new THREE.Mesh(
    new THREE.IcosahedronGeometry(0.62, 5),
    new THREE.ShaderMaterial({ uniforms: coreUniforms, vertexShader: CORE_VERTEX, fragmentShader: CORE_FRAGMENT }),
  );
  scene.add(core);

  const shellUniforms = { uColor: { value: new THREE.Color() }, uStrength: { value: 1 } };
  const shell = new THREE.Mesh(
    new THREE.SphereGeometry(1.02, 48, 32),
    new THREE.ShaderMaterial(additive({
      uniforms: shellUniforms, vertexShader: CORE_VERTEX, fragmentShader: SHELL_FRAGMENT, side: THREE.FrontSide,
    })),
  );
  scene.add(shell);

  const glowTexture = radialTexture([[0, 1], [0.25, 0.45], [0.6, 0.1], [1, 0]]);
  const halo = new THREE.Sprite(glowSprite(glowTexture));
  halo.scale.setScalar(6.2);
  scene.add(halo);
  tinted.basic.push(halo.material);

  // ----- The reactor blades --------------------------------------------------------------
  const blades = new THREE.Group();
  const bladeCount = 10;
  const bladeMeshes = [];
  const inner = 1.0;
  const outer = 1.68;
  for (let index = 0; index < bladeCount; index += 1) {
    const a0 = (index / bladeCount) * TAU + 0.05;
    const a1 = ((index + 1) / bladeCount) * TAU - 0.05;
    const shape = new THREE.Shape();
    shape.moveTo(Math.cos(a0) * inner, Math.sin(a0) * inner);
    shape.absarc(0, 0, outer, a0, a1, false);
    shape.lineTo(Math.cos(a1) * inner, Math.sin(a1) * inner);
    shape.absarc(0, 0, inner, a1, a0, true);
    const geometry = new THREE.ExtrudeGeometry(shape, {
      depth: 0.16, bevelEnabled: true, bevelThickness: 0.025, bevelSize: 0.02, bevelSegments: 2, curveSegments: 10,
    });
    geometry.translate(0, 0, -0.08);
    const material = new THREE.MeshStandardMaterial({
      color: 0x0b2036, metalness: 0.75, roughness: 0.32, emissive: 0x1f85ff, emissiveIntensity: 0.25,
    });
    const mesh = new THREE.Mesh(geometry, material);
    const edges = new THREE.LineSegments(
      new THREE.EdgesGeometry(geometry, 28),
      new THREE.LineBasicMaterial(additive({ color: 0x3de6ff, opacity: 0.9 })),
    );
    mesh.add(edges);
    tinted.emissive.push(material);
    tinted.basic.push(edges.material);
    blades.add(mesh);
    bladeMeshes.push({ mesh, phase: index / bladeCount });
  }
  scene.add(blades);

  // ----- Gyroscope rings -----------------------------------------------------------------
  const gyro = [];
  for (const [radius, tube, tilt, speed] of [[2.15, 0.014, 0.0, 0.5], [2.55, 0.016, 1.05, -0.38], [2.95, 0.014, -0.8, 0.28]]) {
    const material = new THREE.MeshBasicMaterial(additive({ color: 0x3de6ff, opacity: 0.8 }));
    const ring = new THREE.Mesh(new THREE.TorusGeometry(radius, tube, 12, 220), material);
    const holder = new THREE.Group();
    holder.rotation.x = tilt;
    holder.add(ring);
    // A bright bead riding the ring, so the turning can be seen.
    const bead = new THREE.Mesh(new THREE.SphereGeometry(0.06, 16, 12), new THREE.MeshBasicMaterial(additive({ color: 0xffffff })));
    bead.position.set(radius, 0, 0);
    ring.add(bead);
    scene.add(holder);
    tinted.basic.push(material);
    gyro.push({ ring, speed });
  }

  // ----- Heavy arcs and the tick ring ----------------------------------------------------
  const arcs = new THREE.Group();
  for (let index = 0; index < 3; index += 1) {
    const material = new THREE.MeshBasicMaterial(additive({ color: 0x3de6ff, opacity: 0.85 }));
    const arc = new THREE.Mesh(new THREE.TorusGeometry(3.35, 0.05, 10, 90, TAU / 3 - 0.5), material);
    arc.rotation.z = (index / 3) * TAU;
    arcs.add(arc);
    tinted.basic.push(material);
  }
  scene.add(arcs);

  const tickCount = 120;
  const tickMaterial = new THREE.MeshBasicMaterial(additive({ color: 0x3de6ff, opacity: 0.8 }));
  const ticks = new THREE.InstancedMesh(new THREE.BoxGeometry(0.02, 0.2, 0.02), tickMaterial, tickCount);
  const dummy = new THREE.Object3D();
  for (let index = 0; index < tickCount; index += 1) {
    const angle = (index / tickCount) * TAU;
    const long = index % 5 === 0;
    dummy.position.set(Math.cos(angle) * 3.85, Math.sin(angle) * 3.85, 0);
    dummy.rotation.z = angle + Math.PI / 2;
    dummy.scale.set(long ? 1.6 : 1, long ? 1.9 : 1, 1);
    dummy.updateMatrix();
    ticks.setMatrixAt(index, dummy.matrix);
  }
  scene.add(ticks);
  tinted.basic.push(tickMaterial);

  // ----- Ripples that leave the core while it listens or speaks --------------------------
  const ripples = [];
  for (let index = 0; index < 3; index += 1) {
    const material = new THREE.MeshBasicMaterial(additive({ color: 0x3de6ff, opacity: 0, side: THREE.DoubleSide }));
    const mesh = new THREE.Mesh(new THREE.RingGeometry(0.97, 1, 96), material);
    scene.add(mesh);
    tinted.basic.push(material);
    ripples.push({ mesh, material, offset: index / 3 });
  }

  // ----- Orbiting nodes, shown while thinking --------------------------------------------
  const orbiters = [];
  for (let index = 0; index < 6; index += 1) {
    const material = glowSprite(glowTexture, 0);
    const sprite = new THREE.Sprite(material);
    sprite.scale.setScalar(0.5);
    scene.add(sprite);
    tinted.basic.push(material);
    orbiters.push({ sprite, material, radius: 2.4 + (index % 3) * 0.45, tilt: (index * 0.9) % 1.6 - 0.8, speed: 1.4 + index * 0.18, phase: index * 1.1 });
  }

  // ----- Drifting particles --------------------------------------------------------------
  const particleCount = 1600;
  const positions = new Float32Array(particleCount * 3);
  for (let index = 0; index < particleCount; index += 1) {
    const radius = 4.6 + Math.random() * 7;
    const theta = Math.random() * TAU;
    const phi = Math.acos(2 * Math.random() - 1);
    positions[index * 3] = radius * Math.sin(phi) * Math.cos(theta);
    positions[index * 3 + 1] = radius * Math.sin(phi) * Math.sin(theta);
    positions[index * 3 + 2] = radius * Math.cos(phi);
  }
  const particleGeometry = new THREE.BufferGeometry();
  particleGeometry.setAttribute('position', new THREE.BufferAttribute(positions, 3));
  const dotTexture = radialTexture([[0, 1], [0.4, 0.6], [1, 0]]);
  const particleMaterial = new THREE.PointsMaterial(additive({
    map: dotTexture, size: 0.09, sizeAttenuation: true, color: 0x3de6ff, opacity: 0.7,
  }));
  const particles = new THREE.Points(particleGeometry, particleMaterial);
  scene.add(particles);
  tinted.basic.push(particleMaterial);

  // ----- State, easing and the frame loop ------------------------------------------------
  let stateName = 'idle';
  let measuredLevel = null;
  const pulse = new Pulse();
  const colour = new THREE.Color();
  const view = {
    color: [...MOODS.idle.color], spin: MOODS.idle.spin, energy: MOODS.idle.energy,
    glow: MOODS.idle.glow, orbit: 0,
  };
  let running = false;
  let lastFrame = 0;
  let sinceRender = 0;
  let frameMsAverage = 1;  // How many frame budgets a frame really takes; 1 is on time.
  let slowFrames = 0;
  let spinAngle = 0;
  let framesDrawn = 0;

  function resize() {
    const width = Math.max(canvas.clientWidth, 1);
    const height = Math.max(canvas.clientHeight, 1);
    renderer.setSize(width, height, false);
    camera.aspect = width / height;
    // Keep the whole reactor in view in a narrow window by backing the camera away.
    camera.fov = camera.aspect < 1 ? 36 / Math.max(camera.aspect, 0.55) : 36;
    camera.updateProjectionMatrix();
  }
  const observer = new ResizeObserver(resize);
  observer.observe(canvas);
  resize();

  function frame(now) {
    if (!running) return;
    requestAnimationFrame(frame);
    const seconds = now / 1000;
    const mood = MOODS[stateName];
    const elapsed = lastFrame ? seconds - lastFrame : 1 / 60;
    sinceRender += elapsed;
    lastFrame = seconds;
    // Idle needs few frames. Skip the ones in between to save energy.
    const budget = 1 / (reducedMotion ? 15 : mood.fps);
    if (sinceRender < budget * 0.92) return;
    const dt = Math.min(sinceRender, 0.1);
    sinceRender = 0;

    // Watch the cost of a frame and lower the sharpness if it's too slow.
    // Compared with the time it was allowed (idle draws only 30 frames a second on purpose).
    frameMsAverage = frameMsAverage * 0.92 + (dt / budget) * 0.08;
    slowFrames = frameMsAverage > 1.7 ? slowFrames + 1 : 0;
    if (slowFrames > 90) {
      const lower = nextPixelRatio(pixelRatio, frameMsAverage, 1.7);
      if (lower !== pixelRatio) { pixelRatio = lower; renderer.setPixelRatio(pixelRatio); resize(); }
      slowFrames = 0;
    }

    // Ease toward the mood so changes glide.
    view.color = easeColor(view.color, mood.color, dt, 4.5);
    view.spin = ease(view.spin, reducedMotion ? 0 : mood.spin, dt, 4);
    view.glow = ease(view.glow, mood.glow, dt, 4);
    view.orbit = ease(view.orbit, mood.orbit, dt, 3);
    view.energy = ease(view.energy, targetEnergy(stateName, seconds, measuredLevel), dt, 9);
    const burst = pulse.step(dt);
    const level = view.energy + burst * 0.6;

    colour.setRGB(view.color[0], view.color[1], view.color[2], THREE.SRGBColorSpace);
    for (const material of tinted.basic) material.color.copy(colour);
    for (const material of tinted.emissive) {
      material.emissive.copy(colour);
      material.emissiveIntensity = 0.12 + level * 0.7;
    }
    coreUniforms.uColor.value.copy(colour);
    shellUniforms.uColor.value.copy(colour);
    coreUniforms.uTime.value = reducedMotion ? 0 : seconds;
    coreUniforms.uEnergy.value = level;
    shellUniforms.uStrength.value = 0.35 + view.glow * 0.45 + level * 0.4;
    coreLight.color.copy(colour);
    coreLight.intensity = 5 + level * 22;
    halo.material.opacity = 0.05 + view.glow * 0.1 + level * 0.16;

    spinAngle += dt * view.spin;
    core.scale.setScalar(1 + level * 0.1);
    shell.scale.setScalar(1 + level * 0.12);
    blades.rotation.z = spinAngle * 0.5;
    for (const { mesh, phase } of bladeMeshes) {
      // A wave of lift travels around the ring; louder voice, bigger lift.
      const wave = 0.5 + 0.5 * Math.sin(seconds * 2.2 - phase * TAU);
      mesh.position.z = reducedMotion ? 0 : wave * (0.05 + level * 0.28);
      const out = 1 + level * 0.07;
      mesh.scale.set(out, out, 1);
    }
    for (const { ring, speed } of gyro) ring.rotation.z += dt * speed * (0.6 + view.spin);
    arcs.rotation.z = -spinAngle * 0.8;
    ticks.rotation.z = spinAngle * 0.18;
    particles.rotation.y += dt * 0.025 * (0.5 + view.spin);
    particles.rotation.x += dt * 0.008;
    particleMaterial.opacity = 0.45 + view.glow * 0.25;

    const rippleStrength = stateName === 'listening' ? 0.5 + level * 0.5 : clamp01(burst);
    for (const ripple of ripples) {
      const phase = (seconds * 0.55 + ripple.offset) % 1;
      ripple.mesh.scale.setScalar(1.7 + phase * 2.3);
      ripple.material.opacity = (1 - phase) * 0.5 * rippleStrength;
    }
    for (const item of orbiters) {
      const angle = seconds * item.speed + item.phase;
      const x = Math.cos(angle) * item.radius;
      const y = Math.sin(angle) * item.radius;
      item.sprite.position.set(x, y * Math.cos(item.tilt), y * Math.sin(item.tilt));
      item.material.opacity = view.orbit * 0.95;
      item.sprite.visible = view.orbit > 0.02;
    }

    controls.autoRotate = !reducedMotion && stateName !== 'thinking';
    controls.update(dt);
    renderer.render(scene, camera);
    framesDrawn += 1;
  }

  return {
    setState(name) { if (isState(name)) stateName = name; },
    setLevel(value) { measuredLevel = sanitiseLevel(value); },
    clearLevel() { measuredLevel = null; },
    pulse(strength = 1) { pulse.kick(sanitiseLevel(strength) * 2); },
    setActive(active) {
      if (active && !running) {
        running = true;
        lastFrame = 0;
        requestAnimationFrame(frame);
      } else if (!active) {
        running = false;
      }
    },
    /** Hides or shows one named part, for finding which shape causes a visual problem. Not used by the app. */
    setPartVisible(name, visible) {
      const parts = { core, shell, halo, blades, particles, ticks, arcs, gyro: gyro.map((g) => g.ring.parent), ripples: ripples.map((r) => r.mesh), orbiters: orbiters.map((o) => o.sprite) };
      for (const object of [parts[name]].flat()) if (object) object.visible = visible;
    },
    /** For checking pictures and tests: where the scene is right now. */
    describe() { return { state: stateName, color: [...view.color], energy: view.energy, pixelRatio, running, frames: framesDrawn, visibility: document.visibilityState }; },
    dispose() {
      running = false;
      observer.disconnect();
      controls.dispose();
      renderer.dispose();
    },
  };
}
