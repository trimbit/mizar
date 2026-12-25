import admin from './en.ts';
import play from '../../public/assets/locale/en.json' with { type: 'json' };

export default { ...admin, play: play.play };
