import { useI18n } from 'vue-i18n';

/**
 * Built-in layouts and the button library store their texts in Chinese, and layouts are saved
 * with those texts. Translating on display keeps saved layouts untouched and lets them follow
 * the interface language. Anything the user typed is not listed here and stays as it is.
 */
export const LAYOUT_TEXT_EN = Object.freeze({
  // Profiles
  '桌面 · 防拦截快捷键': 'Desktop · Shortcuts',
  '桌面 · 极简角标': 'Desktop · Minimal',
  '桌面 · Windows 快捷键': 'Desktop · Win shortcuts',
  '桌面 · Windows 极简角标': 'Desktop · Win minimal',
  '移动 · 极简单手': 'Mobile · One-handed',
  '移动 · 办公全键': 'Mobile · Office',
  '移动 · 终端与代码': 'Mobile · Terminal',
  '移动 · Windows 极简单手': 'Mobile · Win one-handed',
  '移动 · Windows 办公全键': 'Mobile · Win office',
  '移动 · Windows 终端与代码': 'Mobile · Win terminal',
  // Docks
  窗口: 'Window',
  更多: 'More',
  扩展: 'Extra',
  修饰: 'Modifiers',
  编辑: 'Edit',
  方向: 'Arrows',
  // Buttons
  L锁: 'L lock',
  '↑滚轮': '↑ Wheel',
  '↓滚轮': '↓ Wheel',
  '←滚轮': '← Wheel',
  '→滚轮': '→ Wheel',
  全选复制: 'Copy all',
  复制: 'Copy',
  粘贴: 'Paste',
  文本: 'Text',
  // Library descriptions
  中断: 'Interrupt',
  任务管理器: 'Task Manager',
  任务视图: 'Task View',
  保存: 'Save',
  全屏截图: 'Full screenshot',
  全选: 'Select all',
  关标签: 'Close tab',
  关闭窗口: 'Close window',
  切应用: 'Switch app',
  切换全屏: 'Full screen',
  切窗口: 'Switch window',
  切触控模式: 'Touch mode',
  刷新: 'Refresh',
  剪切: 'Cut',
  剪贴板历史: 'Clipboard history',
  区域截图: 'Area screenshot',
  双向同步剪贴板: 'Sync clipboard',
  右桌面: 'Desktop right',
  同步本地并粘贴: 'Sync and paste',
  固定文本输入: 'Type fixed text',
  复制并同步: 'Copy and sync',
  左桌面: 'Desktop left',
  应用窗口: 'App windows',
  强制退出: 'Force quit',
  截图: 'Screenshot',
  撤销: 'Undo',
  放大: 'Zoom in',
  新建: 'New',
  新标签: 'New tab',
  显示桌面: 'Show desktop',
  查找: 'Find',
  缩小: 'Zoom out',
  聚焦搜索: 'Spotlight',
  '自动全选+复制': 'Select all and copy',
  调度中心: 'Mission Control',
  资源管理器: 'File Explorer',
  软键盘: 'Soft keyboard',
  退出: 'Quit',
  重做: 'Redo',
  重置缩放: 'Reset zoom',
  隐藏: 'Hide',
  隐藏全部按键: 'Hide all buttons',
  默认缩放: 'Default zoom',
});

/** Key groups in the key picker are the other way round: English in the data. */
const KEY_GROUP_ZH = Object.freeze({
  Modifiers: '修饰键',
  'Navigation & Editing': '导航与编辑',
  'Letters (A-Z)': '字母 (A-Z)',
  'Digits (0-9)': '数字 (0-9)',
  'Symbols & Punctuation': '符号与标点',
  Numpad: '小键盘',
  'Function (F1-F24)': '功能键 (F1-F24)',
  'Media & Browser': '媒体与浏览器',
  'IME / Language': '输入法与语言',
});

const MIGRATED_SUFFIX = ' (自定义)';

/** Imported layouts without a name are saved with these. Several of them are numbered. */
const DEFAULT_NAME_ZH = Object.freeze({
  'Custom Layout': '自定义方案',
  'Imported Layout': '导入的方案',
});

/**
 * @param {unknown} text
 * @param {string} locale
 */
export function layoutText(text, locale) {
  const raw = String(text ?? '');
  if (locale.startsWith('zh')) {
    return raw.replace(/^(Custom Layout|Imported Layout)(?= \d+$|$)/, (name) => DEFAULT_NAME_ZH[name]);
  }
  if (raw.endsWith(MIGRATED_SUFFIX)) {
    const base = LAYOUT_TEXT_EN[raw.slice(0, -MIGRATED_SUFFIX.length)];
    if (base) return `${base} (custom)`;
  }
  return LAYOUT_TEXT_EN[raw] ?? raw;
}

/**
 * @param {string} group
 * @param {string} locale
 */
export function keyGroupText(group, locale) {
  return (locale.startsWith('zh') && KEY_GROUP_ZH[group]) || group;
}

/** Both translators, bound to the current interface language. */
export function useLayoutText() {
  const { locale } = useI18n();
  return {
    layoutLabel: (/** @type {unknown} */ text) => layoutText(text, String(locale.value)),
    keyGroupLabel: (/** @type {string} */ group) => keyGroupText(group, String(locale.value)),
  };
}
