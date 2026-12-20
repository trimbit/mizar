// Zero-dependency QR Code generator (Byte mode, Error Correction Level M, Versions 1..10)
// Produces real, ISO/IEC 18004 compliant QR matrices and crisp SVG paths.

interface VersionSpec {
  version: number;
  size: number;
  totalCodewords: number;
  ecCodewordsPerBlock: number;
  blocks: number[]; // data codeword count per block
  alignment: number[];
}

const VERSION_SPECS: VersionSpec[] = [
  { version: 1, size: 21, totalCodewords: 26, ecCodewordsPerBlock: 10, blocks: [16], alignment: [] },
  { version: 2, size: 25, totalCodewords: 44, ecCodewordsPerBlock: 16, blocks: [28], alignment: [6, 18] },
  { version: 3, size: 29, totalCodewords: 70, ecCodewordsPerBlock: 26, blocks: [44], alignment: [6, 22] },
  { version: 4, size: 33, totalCodewords: 100, ecCodewordsPerBlock: 18, blocks: [32, 32], alignment: [6, 26] },
  { version: 5, size: 37, totalCodewords: 134, ecCodewordsPerBlock: 24, blocks: [43, 43], alignment: [6, 30] },
  { version: 6, size: 41, totalCodewords: 172, ecCodewordsPerBlock: 16, blocks: [27, 27, 27, 27], alignment: [6, 34] },
  { version: 7, size: 45, totalCodewords: 196, ecCodewordsPerBlock: 18, blocks: [31, 31, 31, 31], alignment: [6, 22, 38] },
  { version: 8, size: 49, totalCodewords: 242, ecCodewordsPerBlock: 22, blocks: [38, 38, 39, 39], alignment: [6, 24, 42] },
  { version: 9, size: 53, totalCodewords: 292, ecCodewordsPerBlock: 22, blocks: [36, 36, 36, 37, 37], alignment: [6, 26, 46] },
  { version: 10, size: 57, totalCodewords: 346, ecCodewordsPerBlock: 26, blocks: [43, 43, 43, 43, 44], alignment: [6, 28, 50] },
];

// GF(256) with primitive polynomial 0x11D
const GF_EXP = new Uint8Array(512);
const GF_LOG = new Uint8Array(256);
(() => {
  let x = 1;
  for (let i = 0; i < 255; i++) {
    GF_EXP[i] = x;
    GF_LOG[x] = i;
    x <<= 1;
    if (x & 0x100) x ^= 0x11d;
  }
  for (let i = 255; i < 512; i++) {
    GF_EXP[i] = GF_EXP[i - 255];
  }
})();

function gfMul(a: number, b: number): number {
  if (a === 0 || b === 0) return 0;
  return GF_EXP[GF_LOG[a] + GF_LOG[b]];
}

function rsGeneratorPoly(degree: number): Uint8Array {
  let poly = new Uint8Array([1]);
  for (let i = 0; i < degree; i++) {
    const next = new Uint8Array(poly.length + 1);
    const root = GF_EXP[i];
    for (let j = 0; j < poly.length; j++) {
      next[j] ^= poly[j];
      next[j + 1] ^= gfMul(poly[j], root);
    }
    poly = next;
  }
  return poly;
}

function rsComputeEcc(data: Uint8Array, ecCount: number): Uint8Array {
  const gen = rsGeneratorPoly(ecCount);
  const rem = new Uint8Array(ecCount);
  for (let i = 0; i < data.length; i++) {
    const factor = data[i] ^ rem[0];
    rem.copyWithin(0, 1);
    rem[ecCount - 1] = 0;
    if (factor !== 0) {
      for (let j = 0; j < ecCount; j++) {
        rem[j] ^= gfMul(gen[j + 1], factor);
      }
    }
  }
  return rem;
}

function pushBits(bits: number[], value: number, length: number): void {
  for (let i = length - 1; i >= 0; i--) {
    bits.push((value >>> i) & 1);
  }
}

function utf8Bytes(text: string): Uint8Array {
  return new TextEncoder().encode(text);
}

function selectVersion(byteLen: number): VersionSpec {
  for (const spec of VERSION_SPECS) {
    const dataCapBytes = spec.blocks.reduce((sum, n) => sum + n, 0);
    const countBits = spec.version <= 9 ? 8 : 16;
    const headerBits = 4 + countBits;
    if (headerBits + byteLen * 8 <= dataCapBytes * 8) {
      return spec;
    }
  }
  throw new Error('QR payload exceeds supported length (max 213 bytes)');
}

function encodeDataCodewords(bytes: Uint8Array, spec: VersionSpec): Uint8Array {
  const dataCapBytes = spec.blocks.reduce((sum, n) => sum + n, 0);
  const countBits = spec.version <= 9 ? 8 : 16;
  const bits: number[] = [];

  pushBits(bits, 0b0100, 4); // Byte mode
  pushBits(bits, bytes.length, countBits);
  for (let i = 0; i < bytes.length; i++) {
    pushBits(bits, bytes[i], 8);
  }

  const maxBits = dataCapBytes * 8;
  const terminator = Math.min(4, maxBits - bits.length);
  pushBits(bits, 0, terminator);
  while (bits.length % 8 !== 0) bits.push(0);

  const out = new Uint8Array(dataCapBytes);
  let idx = 0;
  for (let i = 0; i < bits.length; i += 8) {
    let byte = 0;
    for (let b = 0; b < 8; b++) {
      byte = (byte << 1) | bits[i + b];
    }
    out[idx++] = byte;
  }

  let padToggle = 0;
  while (idx < dataCapBytes) {
    out[idx++] = padToggle === 0 ? 0xec : 0x11;
    padToggle ^= 1;
  }
  return out;
}

function buildFinalCodewords(data: Uint8Array, spec: VersionSpec): Uint8Array {
  const dataBlocks: Uint8Array[] = [];
  const eccBlocks: Uint8Array[] = [];
  let offset = 0;
  for (const len of spec.blocks) {
    const slice = data.slice(offset, offset + len);
    offset += len;
    dataBlocks.push(slice);
    eccBlocks.push(rsComputeEcc(slice, spec.ecCodewordsPerBlock));
  }

  const maxDataLen = Math.max(...spec.blocks);
  const out = new Uint8Array(spec.totalCodewords);
  let pos = 0;
  for (let i = 0; i < maxDataLen; i++) {
    for (const blk of dataBlocks) {
      if (i < blk.length) out[pos++] = blk[i];
    }
  }
  for (let i = 0; i < spec.ecCodewordsPerBlock; i++) {
    for (const blk of eccBlocks) {
      out[pos++] = blk[i];
    }
  }
  return out;
}

function formatBits(mask: number): number {
  // ECC level M = 0b00
  const data = (0b00 << 3) | mask;
  let rem = data << 10;
  for (let i = 14; i >= 10; i--) {
    if ((rem >>> i) & 1) {
      rem ^= 0x537 << (i - 10);
    }
  }
  return ((data << 10) | rem) ^ 0x5412;
}

function versionBits(version: number): number {
  let rem = version << 12;
  for (let i = 17; i >= 12; i--) {
    if ((rem >>> i) & 1) {
      rem ^= 0x1f25 << (i - 12);
    }
  }
  return (version << 12) | rem;
}

function createMatrix(size: number): { modules: boolean[][]; isFunc: boolean[][] } {
  const modules = Array.from({ length: size }, () => Array<boolean>(size).fill(false));
  const isFunc = Array.from({ length: size }, () => Array<boolean>(size).fill(false));
  return { modules, isFunc };
}

function setFuncModule(modules: boolean[][], isFunc: boolean[][], x: number, y: number, val: boolean): void {
  if (y < 0 || y >= modules.length || x < 0 || x >= modules.length) return;
  modules[y][x] = val;
  isFunc[y][x] = true;
}

function drawFinder(modules: boolean[][], isFunc: boolean[][], ox: number, oy: number): void {
  for (let dy = -1; dy <= 7; dy++) {
    for (let dx = -1; dx <= 7; dx++) {
      const x = ox + dx;
      const y = oy + dy;
      if (x < 0 || y < 0 || x >= modules.length || y >= modules.length) continue;
      const inOuter = dx >= 0 && dx <= 6 && dy >= 0 && dy <= 6;
      const isDark =
        inOuter &&
        (dx === 0 || dx === 6 || dy === 0 || dy === 6 || (dx >= 2 && dx <= 4 && dy >= 2 && dy <= 4));
      setFuncModule(modules, isFunc, x, y, isDark);
    }
  }
}

function drawAlignment(modules: boolean[][], isFunc: boolean[][], cx: number, cy: number): void {
  for (let dy = -2; dy <= 2; dy++) {
    for (let dx = -2; dx <= 2; dx++) {
      const isDark = Math.max(Math.abs(dx), Math.abs(dy)) !== 1;
      setFuncModule(modules, isFunc, cx + dx, cy + dy, isDark);
    }
  }
}

function placeFormat(modules: boolean[][], isFunc: boolean[][], bits: number): void {
  const n = modules.length;
  for (let i = 0; i <= 5; i++) setFuncModule(modules, isFunc, 8, i, Boolean((bits >>> i) & 1));
  setFuncModule(modules, isFunc, 8, 7, Boolean((bits >>> 6) & 1));
  setFuncModule(modules, isFunc, 8, 8, Boolean((bits >>> 7) & 1));
  setFuncModule(modules, isFunc, 7, 8, Boolean((bits >>> 8) & 1));
  for (let i = 9; i < 15; i++) setFuncModule(modules, isFunc, 14 - i, 8, Boolean((bits >>> i) & 1));

  for (let i = 0; i < 8; i++) setFuncModule(modules, isFunc, n - 1 - i, 8, Boolean((bits >>> i) & 1));
  for (let i = 8; i < 15; i++) setFuncModule(modules, isFunc, 8, n - 15 + i, Boolean((bits >>> i) & 1));
  setFuncModule(modules, isFunc, 8, n - 8, true); // dark module
}

function placeVersion(modules: boolean[][], isFunc: boolean[][], version: number): void {
  if (version < 7) return;
  const n = modules.length;
  const bits = versionBits(version);
  for (let i = 0; i < 18; i++) {
    const bit = Boolean((bits >>> i) & 1);
    const a = n - 11 + (i % 3);
    const b = Math.floor(i / 3);
    setFuncModule(modules, isFunc, a, b, bit);
    setFuncModule(modules, isFunc, b, a, bit);
  }
}

function maskBit(mask: number, x: number, y: number): boolean {
  switch (mask) {
    case 0: return (x + y) % 2 === 0;
    case 1: return y % 2 === 0;
    case 2: return x % 3 === 0;
    case 3: return (x + y) % 3 === 0;
    case 4: return (Math.floor(y / 2) + Math.floor(x / 3)) % 2 === 0;
    case 5: return ((x * y) % 2) + ((x * y) % 3) === 0;
    case 6: return (((x * y) % 2) + ((x * y) % 3)) % 2 === 0;
    default: return (((x + y) % 2) + ((x * y) % 3)) % 2 === 0;
  }
}

function computePenalty(modules: boolean[][]): number {
  const n = modules.length;
  let score = 0;

  // N1: adjacent same-color modules in row/col
  for (let r = 0; r < n; r++) {
    let runLen = 1;
    for (let c = 1; c < n; c++) {
      if (modules[r][c] === modules[r][c - 1]) {
        runLen++;
      } else {
        if (runLen >= 5) score += 3 + (runLen - 5);
        runLen = 1;
      }
    }
    if (runLen >= 5) score += 3 + (runLen - 5);
  }
  for (let c = 0; c < n; c++) {
    let runLen = 1;
    for (let r = 1; r < n; r++) {
      if (modules[r][c] === modules[r - 1][c]) {
        runLen++;
      } else {
        if (runLen >= 5) score += 3 + (runLen - 5);
        runLen = 1;
      }
    }
    if (runLen >= 5) score += 3 + (runLen - 5);
  }

  // N2: 2x2 blocks
  for (let r = 0; r < n - 1; r++) {
    for (let c = 0; c < n - 1; c++) {
      const v = modules[r][c];
      if (v === modules[r][c + 1] && v === modules[r + 1][c] && v === modules[r + 1][c + 1]) {
        score += 3;
      }
    }
  }

  // N3: finder-like pattern
  const matchPattern = (arr: boolean[], start: number): boolean => {
    const p1 = [true, false, true, true, true, false, true, false, false, false, false];
    const p2 = [false, false, false, false, true, false, true, true, true, false, true];
    let ok1 = true;
    let ok2 = true;
    for (let i = 0; i < 11; i++) {
      if (arr[start + i] !== p1[i]) ok1 = false;
      if (arr[start + i] !== p2[i]) ok2 = false;
    }
    return ok1 || ok2;
  };
  for (let r = 0; r < n; r++) {
    for (let c = 0; c <= n - 11; c++) {
      if (matchPattern(modules[r], c)) score += 40;
    }
  }
  const col = new Array<boolean>(n);
  for (let c = 0; c < n; c++) {
    for (let r = 0; r < n; r++) col[r] = modules[r][c];
    for (let r = 0; r <= n - 11; r++) {
      if (matchPattern(col, r)) score += 40;
    }
  }

  // N4: dark ratio deviation
  let dark = 0;
  for (let r = 0; r < n; r++) {
    for (let c = 0; c < n; c++) {
      if (modules[r][c]) dark++;
    }
  }
  const percent = (dark * 100) / (n * n);
  const k = Math.floor(Math.abs(percent - 50) / 5);
  score += k * 10;

  return score;
}

export interface QrMatrixResult {
  version: number;
  size: number;
  mask: number;
  modules: boolean[][];
}

export function encodeQrMatrix(text: string): QrMatrixResult {
  const bytes = utf8Bytes(String(text ?? ''));
  const spec = selectVersion(bytes.length);
  const data = encodeDataCodewords(bytes, spec);
  const codewords = buildFinalCodewords(data, spec);
  const { modules, isFunc } = createMatrix(spec.size);

  drawFinder(modules, isFunc, 0, 0);
  drawFinder(modules, isFunc, spec.size - 7, 0);
  drawFinder(modules, isFunc, 0, spec.size - 7);

  for (let i = 8; i < spec.size - 8; i++) {
    const dark = i % 2 === 0;
    setFuncModule(modules, isFunc, i, 6, dark);
    setFuncModule(modules, isFunc, 6, i, dark);
  }

  if (spec.alignment.length > 0) {
    const last = spec.alignment.length - 1;
    for (let r = 0; r <= last; r++) {
      for (let c = 0; c <= last; c++) {
        if ((r === 0 && c === 0) || (r === 0 && c === last) || (r === last && c === 0)) continue;
        drawAlignment(modules, isFunc, spec.alignment[c], spec.alignment[r]);
      }
    }
  }

  // Reserve format info cells before placing data
  placeFormat(modules, isFunc, 0);
  placeVersion(modules, isFunc, spec.version);

  // Place data bits in zigzag column pairs
  let bitIdx = 0;
  const totalBits = codewords.length * 8;
  for (let right = spec.size - 1; right >= 1; right -= 2) {
    if (right === 6) right = 5;
    for (let vert = 0; vert < spec.size; vert++) {
      const goingUp = ((right + 1) & 2) === 0;
      const y = goingUp ? spec.size - 1 - vert : vert;
      for (let j = 0; j < 2; j++) {
        const x = right - j;
        if (!isFunc[y][x]) {
          let dark = false;
          if (bitIdx < totalBits) {
            dark = Boolean((codewords[bitIdx >>> 3] >>> (7 - (bitIdx & 7))) & 1);
            bitIdx++;
          }
          modules[y][x] = dark;
        }
      }
    }
  }

  let bestMask = 0;
  let bestScore = Infinity;
  let bestModules: boolean[][] = modules;

  for (let mask = 0; mask < 8; mask++) {
    const candidate = modules.map((row) => row.slice());
    for (let y = 0; y < spec.size; y++) {
      for (let x = 0; x < spec.size; x++) {
        if (!isFunc[y][x] && maskBit(mask, x, y)) {
          candidate[y][x] = !candidate[y][x];
        }
      }
    }
    const fmt = formatBits(mask);
    placeFormat(candidate, isFunc.map((row) => row.slice()), fmt);
    const score = computePenalty(candidate);
    if (score < bestScore) {
      bestScore = score;
      bestMask = mask;
      bestModules = candidate;
    }
  }

  return {
    version: spec.version,
    size: spec.size,
    mask: bestMask,
    modules: bestModules,
  };
}

export function qrToSvgData(text: string, margin = 4): { viewBox: string; path: string; size: number; version: number } {
  const { modules, size, version } = encodeQrMatrix(text);
  const full = size + margin * 2;
  const parts: string[] = [];
  for (let y = 0; y < size; y++) {
    const row = modules[y];
    let x = 0;
    while (x < size) {
      if (!row[x]) {
        x++;
        continue;
      }
      let run = 1;
      while (x + run < size && row[x + run]) run++;
      parts.push(`M${x + margin},${y + margin}h${run}v1h-${run}z`);
      x += run;
    }
  }
  return {
    viewBox: `0 0 ${full} ${full}`,
    path: parts.join(''),
    size: full,
    version,
  };
}
