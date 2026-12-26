/** Clients show covers upright, 3 to 4, and stretch any other shape. */
const COVER = { width: 600, height: 800 };

function canvasOf(width: number, height: number) {
  const canvas = document.createElement('canvas');
  canvas.width = width;
  canvas.height = height;
  const context = canvas.getContext('2d', { willReadFrequently: true });
  if (!context) throw new Error('No canvas');
  return { canvas, context };
}

/** Part of an image that is not transparent. Shadows do not count. Null when there is none. */
export function opaqueArea({ data, width, height }: Pick<ImageData, 'data' | 'width' | 'height'>) {
  let left = width, top = height, right = -1, bottom = -1;
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      if (data[(y * width + x) * 4 + 3] < 200) continue;
      left = Math.min(left, x);
      right = Math.max(right, x);
      top = Math.min(top, y);
      bottom = y;
    }
  }
  return right < 0 ? null : { x: left, y: top, width: right - left + 1, height: bottom - top + 1 };
}

/** Cover with the icon of an application in the middle, as wide as the cover allows. Returns a data URL. */
export async function iconCover(icon: Blob): Promise<string> {
  const image = await createImageBitmap(icon);
  const source = canvasOf(image.width, image.height).context;
  source.drawImage(image, 0, 0);
  const area = opaqueArea(source.getImageData(0, 0, image.width, image.height)) ?? { x: 0, y: 0, width: image.width, height: image.height };
  const { canvas, context } = canvasOf(COVER.width, COVER.height);
  const scale = Math.min(COVER.width / area.width, COVER.height / area.height);
  const width = area.width * scale;
  const height = area.height * scale;
  context.imageSmoothingQuality = 'high';
  context.drawImage(image, area.x, area.y, area.width, area.height, (COVER.width - width) / 2, (COVER.height - height) / 2, width, height);
  return canvas.toDataURL('image/png');
}

/** Any image as PNG, the only format clients show. Returns a data URL. */
export async function pngCover(file: Blob): Promise<string> {
  const image = await createImageBitmap(file);
  const scale = Math.min(1, 1024 / Math.max(image.width, image.height));
  const { canvas, context } = canvasOf(Math.round(image.width * scale), Math.round(image.height * scale));
  context.drawImage(image, 0, 0, canvas.width, canvas.height);
  return canvas.toDataURL('image/png');
}
