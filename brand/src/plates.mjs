// Contour plates for the key visual: node plates.mjs <out.json>
import fs from 'node:fs';
import { contours, SADDLE } from './isophote.mjs';

const STEP = 0.25; // magnitudes per plate
const ALCOR_TOP = 1.25; // the companion peak ends lower, which gives the "M" skyline
const plates = [];
for (let m = -11; m <= 2; m += STEP) {
  contours(SADDLE * 10 ** (0.4 * m), { steps: 220 }).forEach((contour, i) => {
    if (i === 1 && m > ALCOR_TOP) return;
    plates.push({ m, points: contour.map((p) => [+p.x.toFixed(4), +p.y.toFixed(4)]) });
  });
}
fs.writeFileSync(process.argv[2], JSON.stringify(plates));
