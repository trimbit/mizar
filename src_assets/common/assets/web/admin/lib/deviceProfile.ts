import type { DeviceProfile } from './api';

export function defaultProfile(): DeviceProfile {
  return { width: 0, height: 0, fps: 0, maxKbps: 0, keyboard: true, mouse: true, controller: true, clipboard: true, files: true };
}

export function validProfile(p: DeviceProfile): boolean {
  const integer = (x: number, min: number, max: number) => Number.isInteger(x) && x >= min && x <= max;
  const dimensions = p.width === 0 && p.height === 0 ||
    (integer(p.width, 320, 8192) && integer(p.height, 200, 8192) && p.width % 2 === 0 && p.height % 2 === 0);
  return dimensions && (p.fps === 0 || integer(p.fps, 1, 240)) && (p.maxKbps === 0 || integer(p.maxKbps, 2000, 800000));
}
