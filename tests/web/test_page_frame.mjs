import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';
import en from '../../src_assets/common/assets/web/admin/i18n/en.ts';
import zh from '../../src_assets/common/assets/web/admin/i18n/zh.ts';
import { PAGES, settingsPage } from '../../src_assets/common/assets/web/admin/lib/pages.ts';
import { consoleEntries, playEntries, searchEntries } from '../../src_assets/common/assets/web/admin/lib/searchIndex.ts';
import { PLAY_SECTIONS } from '../../src_assets/common/assets/web/play/play_sections.ts';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const WEB = path.join(ROOT, 'src_assets/common/assets/web');
const read = (file) => fs.readFileSync(path.join(WEB, file), 'utf8');
const vueFiles = (dir) => fs.readdirSync(path.join(WEB, dir), { recursive: true })
  .filter((file) => file.endsWith('.vue')).map((file) => path.join(dir, file));

const messages = {
  zh: { ...zh, play: JSON.parse(read('public/assets/locale/zh.json')).play },
  en: { ...en, play: JSON.parse(read('public/assets/locale/en.json')).play },
};
const textIn = (current) => (key, language = current) => key.split('.').reduce((at, part) => at?.[part], messages[language]) ?? '';

const PAGE_FILES = {
  overview: 'admin/views/OverviewView.vue',
  devices: 'admin/views/DevicesView.vue',
  apps: 'admin/views/AppsView.vue',
  settings: 'admin/views/SettingsView.vue',
  network: 'admin/views/SettingsView.vue',
  diagnostics: 'admin/views/DiagnosticsView.vue',
  logs: 'admin/views/LogsView.vue',
  play: 'play/PlayConnectForm.vue',
};

test('every page starts with the same row of tabs and has at least two of them', () => {
  assert.deepEqual(Object.keys(PAGE_FILES).sort(), Object.keys(PAGES).sort());
  for (const [page, file] of Object.entries(PAGE_FILES)) {
    const template = read(file).split('<template>')[1];
    assert.match(template, /^\s*<\w+ class="mz-stack"[^>]*>\s*<PageTabs /, `${file} must start with PageTabs`);
    const tabs = PAGES[page].sections.filter((section) => !section.native);
    assert.ok(tabs.length >= 2, `${page} needs tabs in a browser too`);
    assert.equal(new Set(tabs.map((tab) => tab.id)).size, tabs.length);
  }
  const own = [...vueFiles('admin/views'), 'play/PlayConnectForm.vue'].filter((file) => /<nav\b|mz-page-bar/.test(read(file)));
  assert.deepEqual(own, [], 'pages have no navigation besides PageTabs.vue');
});

test('the search in the top bar is the only one on a page', () => {
  assert.match(read('admin/components/AppShell.vue'), /<GlobalSearch /);
  const others = vueFiles('admin').filter((file) => !file.endsWith('GlobalSearch.vue'))
    .filter((file) => /type="search"|role="search|searchPlaceholder/.test(read(file)));
  // The dialog covers the top bar and searches the apps installed on the Mac, which are not part of the console.
  assert.deepEqual(others.map((file) => file.split('/').pop()), ['AddAppDialog.vue']);
});

test('images from the API go through HostImage, which the window of the app can sign in for', () => {
  const direct = vueFiles('admin').filter((file) => /<img\b/.test(read(file))).map((file) => file.split('/').pop());
  assert.deepEqual(direct.sort(), ['HostImage.vue', 'MizarLogo.vue']);
});

test('pages, tabs and the things on them have a name in both languages, and the target exists', () => {
  const views = [...vueFiles('admin')].map(read).join('\n');
  for (const [page, { sections }] of Object.entries(PAGES)) {
    for (const key of ['nav.' + page, ...sections.flatMap((s) => [s.label, ...(s.items ?? []).map((item) => item.label)])]) {
      for (const language of ['zh', 'en']) assert.ok(textIn(language)(key), `${language} ${key}`);
    }
    for (const { focus } of sections.flatMap((section) => section.items ?? [])) {
      const id = focus.startsWith('permission-') ? `:id="'permission-' + perm.kind"` : `id="${focus}"`;
      assert.ok(views.includes(id), focus);
    }
  }
});

test('every group of settings the host sends has a tab', () => {
  const schema = fs.readFileSync(path.join(ROOT, 'src/config_schema.cpp'), 'utf8');
  const groups = new Set([...schema.matchAll(/\.group = "(\w+)"/g)].map((m) => m[1]));
  assert.ok(groups.size >= 8);
  for (const group of groups) {
    assert.ok(PAGES[settingsPage(group)].sections.some((section) => section.id === group), group);
  }
});

test('the list of web streaming settings matches the connect page', () => {
  const idle = read('play/PlayIdleSettings.vue').split('<template>')[1];
  const template = read('play/PlayConnectForm.vue').split('<script setup>')[0].replace(/<PlayIdleSettings [^>]*>/, () => idle);
  const parts = template.split(/data-section="(\w+)"/).slice(1);
  const found = {};
  for (let i = 0; i < parts.length; i += 2) {
    found[parts[i]] = [...parts[i + 1].matchAll(/<PlayForm(?:Row|Select|Switch)(?:[^">]|"[^"]*")*?\sid="([\w-]+)"/g)].map((m) => m[1])
      .concat([...parts[i + 1].matchAll(/input-id="([\w-]+)"/g)].map((m) => m[1]));
  }
  // Fields that only show up next to another setting, or not on a Mac host
  const partOfOthers = ['play-custom-w', 'play-custom-h', 'play-screen-mode'];
  assert.deepEqual(PLAY_SECTIONS.map((section) => section.id), Object.keys(found));
  for (const section of PLAY_SECTIONS) {
    const listed = Object.keys(section.settings);
    for (const id of listed) assert.ok(template.includes(`id="${id}"`), id);
    if (section.id !== 'connect') assert.deepEqual(listed.sort(), found[section.id].filter((id) => !partOfOthers.includes(id)).sort(), section.id);
    for (const key of [section.tab, ...Object.values(section.settings)]) {
      for (const language of ['zh', 'en']) assert.ok(textIn(language)(key), `${language} ${key}`);
    }
  }
});

const sources = {
  fields: [{ key: 'max_bitrate', group: 'encoding' }, { key: 'min_threads', group: 'encoding' }, { key: 'upnp', group: 'network' }],
  apps: [{ name: 'Desktop' }, { name: 'Steam', cmd: 'open -a Steam' }], appIds: ['7', '8'],
  clients: [{ uuid: 'u1', name: 'iPad' }],
  browsers: [{ id: 'g1', deviceId: 'd1', browser: 'Chrome', platform: 'Windows', scope: 'play', current: false, createdAt: 1 }],
};
const find = (query, { language = 'zh', native = false } = {}) => searchEntries(consoleEntries(sources, textIn(language), native), query);

test('settings are found by name, explanation and key in both languages and open the right tab', () => {
  for (const query of ['最高码率', 'max_bitrate', 'bitrate cap', 'MAX  bitrate']) {
    assert.deepEqual(find(query)[0].target, { route: 'settings', tab: 'encoding', focus: 'setting-max_bitrate' }, query);
  }
  assert.equal(find('upnp')[0].target.route, 'network');
  assert.equal(find('锐化')[0].target.focus, 'play-sharpness');
  assert.equal(find('sharpening', { language: 'zh' })[0]?.target.focus, 'play-sharpness');
});

test('apps, clients, pages and actions are found as well', () => {
  assert.deepEqual(find('steam').map((e) => e.target), [{ route: 'apps', tab: 'all', focus: 'app-1' }]);
  assert.deepEqual(find('ipad').map((e) => e.target.focus), ['client-moonlight:u1']);
  assert.equal(find('windows chrome')[0].target.focus, 'client-webrtc:d1');
  assert.deepEqual(find('重启引擎')[0].target, { route: 'logs', tab: 'maintenance', focus: 'restart-engine' });
  assert.equal(find('PIN')[0].target.tab, 'pair');
});

test('a matching name comes first, and a place alone does not list the whole page', () => {
  const titles = find('码率').map((entry) => entry.title);
  assert.equal(titles[0], '码率');
  assert.ok(!titles.includes('分辨率'));
  // The place still narrows a search down.
  assert.deepEqual(find('声音 码率').map((entry) => entry.target.tab), ['audio', 'audio']);
  assert.deepEqual(find('   '), []);
});

test('what a browser or a play-only login cannot open is not offered', () => {
  assert.equal(find('屏幕录制').length, 0);
  assert.equal(find('屏幕录制', { native: true })[0].target.focus, 'permission-screenRecording');
  assert.ok(playEntries(textIn('zh')).every((entry) => entry.target.route === 'play'));
});

test('console texts are punctuated like the web streaming texts', () => {
  const flat = (texts, path = '') => Object.entries(texts).flatMap(([key, text]) =>
    (typeof text === 'string' ? [[path + key, text]] : flat(text, `${path}${key}.`)));
  const offenders = [];
  for (const [language, texts] of [['zh', zh], ['en', en]]) {
    for (const [key, raw] of flat(texts)) {
      const text = raw.replaceAll('e.g.', '');
      const ends = (language === 'zh' ? text.match(/[。！？]/g) : text.match(/[.!?…](?=\s|$)/g))?.length ?? 0;
      const closed = /[。！？.!?…]$/.test(text);
      if (ends === 1 && /[。.]$/.test(text)) offenders.push(`${language}.${key}: period after a single sentence`);
      if (ends > 1 && !closed) offenders.push(`${language}.${key}: last sentence is not closed`);
      if (language === 'zh' && /；|「|」|[\u4e00-\u9fff] ?\([^)]*\)|\([^)]*[\u4e00-\u9fff][^)]*\)/.test(text)) offenders.push(`zh.${key}: ${text}`);
    }
  }
  assert.deepEqual(offenders, []);
});
