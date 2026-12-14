// Headless checks for the animation engine: repeated-letter release and
// frame-rate independence. Run with `node tool/saniya/engine_test.mjs`.
import * as THREE from 'three';
import poses from './poses.json' with { type: 'json' };
import { createEngine } from './engine.js';

const names = Object.keys(poses.welcome);
const library = Object.fromEntries(
  Object.entries(poses).map(([name, q]) => [
    name,
    names.map((b) => new THREE.Quaternion().fromArray(q[b])),
  ]),
);

function run(fps, words) {
  const bones = names.map(() => ({ quaternion: new THREE.Quaternion() }));
  let done = false;
  const engine = createEngine({
    THREE,
    bones,
    names,
    library,
    face: null,
    onLetter: () => {},
    onDone: () => {
      done = true;
    },
  });
  engine.play(words, 1);
  const dt = 1 / fps;
  let elapsed = 0;
  let guard = 0;
  while (!done && guard++ < 100000) {
    engine.update(dt);
    elapsed += dt;
  }
  return { elapsed, bones, done };
}

const hello = run(60, ['hello', 'hello']);
console.log('60 fps HELLO HELLO:', hello.elapsed.toFixed(2), 's');
console.log('15 fps HELLO HELLO:', run(15, ['hello', 'hello']).elapsed.toFixed(2), 's');
console.log('10 fps HELLO HELLO:', run(10, ['hello', 'hello']).elapsed.toFixed(2), 's');

// The release pose for L should reach the distal finger bones between the
// two L steps. Track the closest approach to the release quaternion.
const lIndex = names.indexOf('index_03_r');
const release = library.l[lIndex].clone().slerp(library.welcome[lIndex], 0.55);
const bones = names.map(() => ({ quaternion: new THREE.Quaternion() }));
let done = false;
const engine = createEngine({
  THREE,
  bones,
  names,
  library,
  face: null,
  onLetter: () => {},
  onDone: () => {
    done = true;
  },
});
engine.play(['hello'], 1);
let closest = Infinity;
let guard = 0;
while (!done && guard++ < 100000) {
  engine.update(1 / 60);
  const angle = bones[lIndex].quaternion.angleTo(release);
  if (angle < closest) closest = angle;
}
console.log(
  'closest index_03_r to release pose:',
  closest.toFixed(3),
  'rad',
  closest < 0.12 ? 'PASS' : 'FAIL',
);
