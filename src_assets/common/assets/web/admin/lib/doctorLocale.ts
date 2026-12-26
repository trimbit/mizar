import type { DoctorCheck } from './api.ts';
import { formatUptime } from './validators.ts';

const CATEGORY_LABELS_ZH: Record<string, string> = {
  security: '安全',
  permissions: '权限',
  capture: '画面采集',
  encoder: '编码器',
  audio: '音频',
  network: '网络',
  storage: '存储',
  host: '主机',
};

const CATEGORY_LABELS_EN: Record<string, string> = {
  security: 'Security',
  permissions: 'Permissions',
  capture: 'Capture',
  encoder: 'Encoder',
  audio: 'Audio',
  network: 'Network',
  storage: 'Storage',
  host: 'Host',
};

function isZhLocale(locale: string): boolean {
  return String(locale ?? '').trim().toLowerCase().startsWith('zh');
}

function mapOriginPolicyZh(value: string): string {
  const v = value.trim().toLowerCase();
  if (v === 'pc') return '仅本机 (pc)';
  if (v === 'lan') return '局域网与本机 (lan)';
  if (v === 'wan') return '公网 (wan)';
  return value;
}

function mapFlagZh(value: string): string {
  const v = value.trim().toLowerCase();
  if (v === 'auto') return '自动';
  if (v === 'available') return '可用';
  if (v === 'enabled') return '已启用';
  if (v === 'disabled') return '未启用';
  return value;
}

function mapAudioFlagZh(value: string): string {
  const v = value.trim().toLowerCase();
  if (v === 'enabled') return '已开启';
  if (v === 'disabled') return '已关闭';
  return value;
}

function mapEncryptionModeZh(value: string): string {
  const v = value.trim();
  if (v === '0') return '关闭 (0)';
  if (v === '1') return '按需加密 (1)';
  if (v === '2') return '强制加密 (2)';
  return v;
}

export function localizeDoctorCategory(category: string, locale: string): string {
  const key = String(category ?? '').trim().toLowerCase();
  const table = isZhLocale(locale) ? CATEGORY_LABELS_ZH : CATEGORY_LABELS_EN;
  return table[key] ?? category;
}

export function formatDoctorTimestamp(isoTime: string | undefined, locale: string): string {
  if (!isoTime) return '';
  const date = new Date(isoTime);
  if (Number.isNaN(date.getTime())) return isoTime;
  try {
    return new Intl.DateTimeFormat(isZhLocale(locale) ? 'zh-CN' : 'en-US', {
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
      second: '2-digit',
      hour12: false,
    }).format(date);
  } catch (_) {
    return isoTime;
  }
}

export function localizeDoctorCheck(check: DoctorCheck, locale: string): DoctorCheck {
  const category = localizeDoctorCategory(check.category, locale);
  if (!isZhLocale(locale)) {
    return {
      ...check,
      category,
    };
  }

  const rawDetail = String(check.detail ?? '');
  const rawRemediation = String(check.remediation ?? '');
  let title = check.title;
  let detail = rawDetail;
  let remediation = rawRemediation;

  switch (check.id) {
    case 'security.credentials':
      title = '远程管理员凭据';
      if (check.status === 'pass') {
        detail = '已配置远程管理员账号与密码，允许受信任网络浏览器登录与访问 /play。';
      } else {
        detail = '本机控制台已由 local-auth.token 保护；远程管理员凭据未配置，远程浏览器登录与 /play 保持关闭。';
        if (rawRemediation) remediation = '如需从局域网或远程浏览器访问，请在“设置 → 远程管理员凭据”中创建账号。';
      }
      break;

    case 'security.local_token':
      title = '本机回环认证令牌';
      if (rawDetail.includes('not currently active')) {
        detail = '本机回环认证令牌当前未启用。';
        if (rawRemediation) remediation = '请确保 Mizar 有权限在配置目录中写入 local-auth.token。';
      } else if (check.status === 'pass') {
        detail = rawDetail.includes('0600')
          ? '已启用，文件权限仅当前用户可读写（0600）。'
          : '已启用。';
      } else {
        detail = '令牌文件权限不是 0600 或文件缺失。';
        if (rawRemediation) remediation = '请重启 Mizar，以重新生成权限为 0600 的 local-auth.token。';
      }
      break;

    case 'security.origin_policy': {
      title = '控制台访问来源策略';
      const match = rawDetail.match(/origin_web_ui_allowed is set to '([^']+)'/);
      if (match) {
        detail = `当前允许访问控制台的来源范围：${mapOriginPolicyZh(match[1])}。`;
      }
      if (rawRemediation) {
        remediation = '除非确需远程 HTTPS 访问控制台，建议将访问来源限制为「局域网与本机」或「仅本机」。';
      }
      break;
    }

    case 'security.tls_cert': {
      const isCustom = check.title === 'Custom Web UI TLS certificate' || rawDetail.includes('Custom');
      if (isCustom) {
        title = '自定义控制台 TLS 证书';
        if (check.status === 'pass') {
          detail = '自定义 SNI 证书与私钥均正常可读。';
        } else {
          detail = '自定义控制台证书或私钥缺失/不可读，已回退至默认自签名证书。';
          if (rawRemediation) remediation = '请在设置中核对 Web UI 证书与私钥路径是否正确。';
        }
      } else {
        title = '主机 TLS 证书';
        if (check.status === 'pass') {
          detail = '默认 TLS 证书与私钥正常存在。';
        } else {
          detail = '默认 TLS 证书或私钥缺失。';
          if (rawRemediation) remediation = '请重启 Mizar 以重新生成 TLS 证书与私钥。';
        }
      }
      break;
    }

    case 'permissions.screen_recording':
      title = '屏幕录制权限';
      if (check.status === 'pass') {
        detail = '已授予屏幕录制权限。';
      } else {
        detail = '未授予屏幕录制权限。';
        if (rawRemediation) {
          remediation = '请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中允许 Mizar，然后重启应用。';
        }
      }
      break;

    case 'capture.displays': {
      title = '显示器检测';
      const match = rawDetail.match(/^(\d+) display\(s\) detected\.$/);
      if (match) {
        detail = `已检测到 ${match[1]} 台活动显示器。`;
      } else if (check.status !== 'pass') {
        detail = '未检测到活动显示器。';
        if (rawRemediation) remediation = '请连接实体显示器或启用虚拟显示器支持。';
      }
      break;
    }

    case 'vdd.helper':
      title = '虚拟显示器助手';
      if (check.status === 'pass') {
        detail = '虚拟显示器助手（vd_helper）存在且可执行。';
      } else {
        detail = '未在主程序同级目录找到虚拟显示器助手（vd_helper）。';
        if (rawRemediation) remediation = '请重新构建或安装 Mizar.app，确保 vd_helper 与主引擎一并打包。';
      }
      break;

    case 'encoder.hardware': {
      title = '视频编码能力';
      const match = rawDetail.match(/^encoder=([^,]+),\s*H\.264=([^,]+),\s*HEVC=([^,]+),\s*AV1=(.+)$/);
      if (match) {
        detail = `编码器：${mapFlagZh(match[1])}，H.264：${mapFlagZh(match[2])}，HEVC：${mapFlagZh(match[3])}，AV1：${mapFlagZh(match[4])}`;
      }
      if (rawDetail === 'No active display.') detail = '当前没有活动显示器。';
      if (rawDetail === 'Encoder probe pending.') detail = '编码器尚未完成检测。';
      if (rawDetail === 'No usable display or encoder.') detail = '没有可用的显示器或编码器。';
      if (rawRemediation) {
        remediation = '请检查显示器是否处于活动状态、屏幕录制权限是否开启，再查看编码设置。';
      }
      break;
    }

    case 'audio.streaming': {
      title = '音频串流';
      const match = rawDetail.match(/^system_audio=([^,]+),\s*microphone_redirect=(.+)$/);
      if (match) {
        detail = `系统音频：${mapAudioFlagZh(match[1])}，麦克风回传：${mapAudioFlagZh(match[2])}`;
      }
      if (rawRemediation) {
        remediation = '如需远程传输声音，请在设置中开启音频串流。';
      }
      break;
    }

    case 'network.listeners': {
      title = '本机 TCP 监听';
      const count = rawDetail.match(/Missing TCP listeners: (\d+)/)?.[1];
      detail = count == null ? '暂时无法读取监听状态。' : '未监听的 TCP 端口数为 ' + count;
      remediation = '检查绑定地址与端口冲突。部分 UDP 端口仅在串流期间使用。';
      break;
    }
    case 'network.ice':
      title = 'WebRTC ICE 配置';
      detail = rawDetail.replace('authenticated=', '已配置凭据的 TURN 数量=');
      remediation = '检查网络设置中的 ICE 服务器地址和 UDP 端口范围。';
      break;
    case 'network.ports': {
      title = '串流与控制台端口';
      const match = rawDetail.match(/^web=(\d+),\s*nvhttp_https=(\d+),\s*rtsp=(\d+),\s*bind=([^\s(]+)(.*)$/);
      if (match) {
        const companion = match[5].includes('loopback 127.0.0.1 companion')
          ? '（含 127.0.0.1 本机伴随监听）'
          : '';
        detail = `控制台：${match[1]}，串流 HTTPS：${match[2]}，RTSP：${match[3]}，绑定地址：${match[4]}${companion}`;
      }
      if (rawRemediation) {
        remediation = '请将基础端口设为 1029 及以上，确保所有映射端口均大于 1023。';
      }
      break;
    }

    case 'network.endpoints': {
      title = '可用网络接口';
      const match = rawDetail.match(/^(\d+) endpoint\(s\) discovered\.$/);
      if (match) {
        detail = `已发现 ${match[1]} 个本机网络地址。`;
      }
      if (rawRemediation) {
        remediation = '请连接 Wi-Fi、有线网络或 Tailscale，以便其他设备连接串流。';
      }
      break;
    }

    case 'network.encryption': {
      title = '串流加密';
      const match = rawDetail.match(/^lan_encryption_mode=(\d+),\s*wan_encryption_mode=(\d+)$/);
      if (match) {
        detail = `局域网加密：${mapEncryptionModeZh(match[1])}，公网加密：${mapEncryptionModeZh(match[2])}`;
      }
      if (rawRemediation) {
        remediation = '建议在设置中将「广域网加密模式」设为「按需加密」或「强制加密」，以提升远程串流安全性；如果远程连接已走加密通道（如 Tailscale、WireGuard 或 VPN），则无需重复开启。';
      }
      break;
    }

    case 'storage.config_dir': {
      title = '配置目录存储空间';
      if (rawDetail.includes('not writable')) {
        detail = '配置目录不可写。';
        if (rawRemediation) remediation = '请检查 Mizar 配置目录的文件系统归属与写入权限。';
      } else {
        const match = rawDetail.match(/^(\d+) MiB free and writable\.$/);
        if (match) {
          detail = `配置目录可写，剩余可用空间 ${match[1]} MiB。`;
        } else if (rawDetail === 'Configuration directory is writable.') {
          detail = '配置目录可写。';
        }
        if (rawRemediation) remediation = '请清理磁盘空间，避免配置或日志写入失败。';
      }
      break;
    }

    case 'storage.log_file': {
      title = '运行日志健康状态';
      if (rawDetail === 'File logging is disabled.') {
        detail = '未开启文件日志记录。';
      } else {
        const match = rawDetail.match(/^(\d+) recent line\(s\) checked,\s*(\d+) fatal entry\/entries\.$/);
        if (match) {
          detail = `已检查最近 ${match[1]} 行日志，发现 ${match[2]} 条严重错误（Fatal）。`;
        }
      }
      if (rawRemediation) {
        remediation = '请前往「日志与维护」页面查看最近的严重错误记录。';
      }
      break;
    }

    case 'host.recent_crash': {
      title = '近期崩溃';
      const match = rawDetail.match(/^(.+) crashed at (.+)\.$/);
      detail = match ? `${match[1]} 曾在 ${match[2]} 崩溃。` : '最近 24 小时没有崩溃。';
      if (rawRemediation) {
        remediation = '请导出诊断信息，其中包含崩溃摘要和上一次运行的日志。';
      }
      break;
    }

    case 'host.config_files':
      title = '应用列表配置';
      if (check.status === 'pass') {
        detail = '应用配置文件（apps.json）存在且可读。';
      } else {
        detail = '无法读取应用配置文件（apps.json）。';
        if (rawRemediation) remediation = '请打开「应用」页面或重启 Mizar 以初始化 apps.json。';
      }
      break;

    case 'host.runtime': {
      title = '主机运行摘要';
      const match = rawDetail.match(
        /^Mizar\s+([^,]+),\s*uptime\s+(\d+)s,\s*(\d+) paired device\(s\),\s*(\d+) active session\(s\)\.$/,
      );
      if (match) {
        detail = `Mizar ${match[1]}，已运行 ${formatUptime(Number(match[2]), 'zh')}，已配对 ${match[3]} 台设备，当前 ${match[4]} 个活跃会话。`;
      }
      break;
    }

    default:
      break;
  }

  return {
    ...check,
    category,
    title,
    detail,
    remediation,
  };
}
