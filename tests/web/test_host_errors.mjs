import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { createI18n } from 'vue-i18n';

import en from '../../src_assets/common/assets/web/admin/i18n/en.ts';
import zh from '../../src_assets/common/assets/web/admin/i18n/zh.ts';
import { ApiError } from '../../src_assets/common/assets/web/admin/lib/api.ts';
import { errorText } from '../../src_assets/common/assets/web/admin/lib/errorText.ts';
import { CONSOLE_HOST_REASONS } from '../../src_assets/common/assets/web/admin/lib/hostErrors.ts';
import {
  LayoutImportError,
  parseImportedProfilesJson,
} from '../../src_assets/common/assets/web/play/custom_buttons.js';
import { layoutText } from '../../src_assets/common/assets/web/play/custom_buttons_text.js';
import { PLAY_HOST_REASONS } from '../../src_assets/common/assets/web/play/host_errors.ts';
import { RequestError, requestErrorText } from '../../src_assets/common/assets/web/play/play_http.js';

const ROOT = new URL('../../', import.meta.url);
const WEB = new URL('src_assets/common/assets/web/', ROOT);
const read = (relative, base = ROOT) => fs.readFileSync(new URL(relative, base), 'utf8');
const play = (locale) => JSON.parse(read(`public/assets/locale/${locale}.json`, WEB));

// Without the console's texts, a key that only the console has cannot slip into `/play`.
const playOnly = (locale) => createI18n({ legacy: false, locale, messages: { [locale]: play(locale) } }).global;
const consoleI18n = (locale, own) =>
  createI18n({ legacy: false, locale, messages: { [locale]: { ...own, ...play(locale) } } }).global;

test('every translated host reason is still what the host says', () => {
  const host = ['src/confighttp.cpp', 'src/web_files/web_files.cpp', 'src/webrtc_transport.cpp'].map((f) => read(f)).join('\n');
  assert.deepEqual([...CONSOLE_HOST_REASONS.keys()].filter((reason) => !host.includes(`"${reason}`)), []);
});

test('every host reason has a text in both languages', () => {
  for (const [reasons, i18n] of [
    [PLAY_HOST_REASONS, playOnly],
    [CONSOLE_HOST_REASONS, (locale) => consoleI18n(locale, locale === 'zh' ? zh : en)],
  ]) {
    for (const locale of ['zh', 'en']) {
      const { t, te } = i18n(locale);
      for (const key of new Set(reasons.values())) {
        assert.ok(te(key), `${locale} ${key}`);
        assert.equal(/[\u4e00-\u9fff]/.test(t(key)), locale === 'zh', `${locale} ${key}`);
      }
    }
  }
});

test('known host reasons follow the language and unknown ones stay as they are', () => {
  const refused = (reason) => new RequestError(reason, { status: 403, reason });
  const inPlay = (reason) => requestErrorText(refused(reason), playOnly('zh').t, 'play.ft_load_failed');
  assert.equal(inPlay('Permission denied'), '主机没有访问这个位置的权限');
  assert.equal(inPlay('Failed to create directory: Read-only file system'), '主机没能写入文件，请检查磁盘空间和权限');
  assert.equal(inPlay('Something new: 42'), 'Something new: 42');

  const { t } = consoleI18n('zh', zh);
  assert.equal(errorText(new ApiError('Password Mismatch', 400), t), '新密码为空，或两次输入不一致');
  assert.equal(errorText(new ApiError('Unauthorized', 401), t), '登录已失效，请重新登录');
});

test('a layout that cannot be imported says why in the language of the page', () => {
  const { t } = playOnly('zh');
  const problem = (content) => {
    try {
      parseImportedProfilesJson(content);
    } catch (err) {
      assert.ok(err instanceof LayoutImportError, String(err));
      return t(err.key, err.params);
    }
    return assert.fail('the import should fail');
  };
  assert.equal(problem('{ "buttons": ['), '内容不是有效的 JSON');
  assert.equal(problem('42'), '内容不是有效的 JSON');
  assert.equal(problem('{ "schema": "other.v1", "buttons": [] }'), '不支持这种布局格式');
  assert.equal(problem('{ "name": "x" }'), '内容中没有找到按键方案');
  assert.match(problem(`"${'x'.repeat(4 * 1024 * 1024)}"`), /^内容超过 \d+ KB，无法导入$/);
});

test('imported layouts without a name are named in the language of the page', () => {
  assert.equal(layoutText('Imported Layout', 'zh'), '导入的方案');
  assert.equal(layoutText('Imported Layout 2', 'zh-CN'), '导入的方案 2');
  assert.equal(layoutText('Custom Layout', 'zh'), '自定义方案');
  assert.equal(layoutText('Imported Layout', 'en'), 'Imported Layout');
  assert.equal(layoutText('Imported Layout of mine', 'zh'), 'Imported Layout of mine');
});

test('labels, tooltips and placeholders are never written in English in a template', () => {
  const offenders = [];
  for (const file of fs.readdirSync(WEB, { recursive: true }).filter((name) => name.endsWith('.vue'))) {
    const template = read(file.split(path.sep).join('/'), WEB).replace(/<(script|style)\b[\s\S]*?<\/\1>/g, '');
    for (const [match] of template.matchAll(/(?<=\s)(?:aria-label|title|placeholder|alt)="[^"]*[A-Za-z]{3,}[^"]*"/g)) {
      offenders.push(`${file}: ${match}`);
    }
  }
  assert.deepEqual(offenders, []);
});
