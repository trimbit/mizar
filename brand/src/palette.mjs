// Mizar is an A2 star: its spectrum is ruled by the hydrogen Balmer lines, so
// the palette is named after them. Values are tuned for screens; they are not a
// colorimetric rendering of each wavelength.

export const color = {
  night: '#0A0820', // the sky between stars
  indigo: '#17105A',
  delta: '#2A14C8', // H-δ 410 nm
  gamma: '#3D2BFF', // H-γ 434 nm, primary brand colour
  azure: '#1E8BFF',
  beta: '#3FE3FF', // H-β 486 nm, light in motion
  starlight: '#FFFFFF',
  alpha: '#FF3D5A', // H-α 656 nm, live / recording accent, never on the icon
  // Supporting tints
  haze: '#8F8AFF', // gamma for text and controls on night
  mist: '#D9D8FF',
  frost: '#F4F4FF', // light-mode ground
};

/** Isophote fills, from the darkest sky to the stellar core. */
export const bands = [color.night, color.indigo, color.delta, color.gamma, color.azure, color.beta, color.starlight];
export const bandsLight = ['#DDDCFF', '#CFCDFF', '#B7B4FF', '#918BFF', '#5F54FF', color.delta, color.night];
