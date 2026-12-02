// Starts the reactor and gives the app its small, fixed set of controls: window.STARK.
// The page never reaches out: it loads no network resources and only reports one status back.
import { createReactorScene } from './scene.js';
import { isState } from './params.js';

function report(value) {
  try {
    window.webkit?.messageHandlers?.starkStatus?.postMessage({ type: 'status', value });
  } catch {
    // Opened outside the app (for example in a browser while developing); nothing to tell.
  }
}

const canvas = document.getElementById('reactor');
const scene = createReactorScene(canvas, { onUnsupported: () => report('unsupported') });

if (scene) {
  window.STARK = {
    setState: (name) => { if (isState(name)) scene.setState(name); },
    setLevel: (value) => scene.setLevel(value),
    clearLevel: () => scene.clearLevel(),
    pulse: (strength) => scene.pulse(strength),
    setActive: (active) => scene.setActive(Boolean(active)),
    describe: () => scene.describe(),
  };
  if (new URLSearchParams(location.search).has('debug')) window.STARK_DEBUG = { setPartVisible: (n, v) => scene.setPartVisible(n, v) };
  scene.setActive(true);
  report('ready');
}
