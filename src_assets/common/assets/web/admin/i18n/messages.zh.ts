import admin from './zh.ts';
import play from '../../public/assets/locale/zh.json' with { type: 'json' };

export default { ...admin, play: play.play };
