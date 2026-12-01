import { promptAction } from '@kit.ArkUI';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { common, Want } from '@kit.AbilityKit';
import { DANGEROUS_PATTERNS } from './Constants';

export function showToast(message: string): void {
  try {
    promptAction.showToast({
      message: message,
      duration: 2000
    });
  } catch (_err) {
    // Ignore toast error when UI context is absent
  }
}

export function copyToClipboard(text: string, tip: string = '已复制到剪贴板'): void {
  try {
    const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    const systemBoard: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
    systemBoard.setData(data).then(() => {
      showToast(tip);
    }).catch((err: BusinessError) => {
      showToast(`复制失败: ${err.message}`);
    });
  } catch (err) {
    const e: BusinessError = err as BusinessError;
    showToast(`复制异常: ${e.message}`);
  }
}

export function formatTimestamp(ms: number): string {
  const d: Date = new Date(ms);
  const year: number = d.getFullYear();
  const month: string = padTwo(d.getMonth() + 1);
  const day: string = padTwo(d.getDate());
  const hour: string = padTwo(d.getHours());
  const minute: string = padTwo(d.getMinutes());
  const second: string = padTwo(d.getSeconds());
  return `${year}-${month}-${day} ${hour}:${minute}:${second}`;
}

export function formatShortTime(ms: number): string {
  const d: Date = new Date(ms);
  const month: string = padTwo(d.getMonth() + 1);
  const day: string = padTwo(d.getDate());
  const hour: string = padTwo(d.getHours());
  const minute: string = padTwo(d.getMinutes());
  return `${month}-${day} ${hour}:${minute}`;
}

export function padTwo(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

export function formatBytes(bytes: number): string {
  if (bytes < 1024) {
    return `${bytes} B`;
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`;
  }
  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
}

export function isDangerousCommand(cmd: string): string {
  const normalized: string = cmd.trim().toLowerCase().replace(/\s+/g, ' ');
  for (let i = 0; i < DANGEROUS_PATTERNS.length; i++) {
    const pattern: string = DANGEROUS_PATTERNS[i];
    if (normalized.includes(pattern)) {
      return `检测到高危指令特征「${pattern}」，直接执行可能导致数据丢失或服务中断。`;
    }
  }
  const extraRegexes: RegExp[] = [
    /\brm\s+(?:-[a-z]*r[a-z]*\s+-[a-z]*f[a-z]*|-[a-z]*f[a-z]*\s+-[a-z]*r[a-z]*|-[a-z]*(?:rf|fr)[a-z]*)\b/,
    /\bchmod\s+-r\s+777\s+\//,
    /\bkill\s+-9\s+-1\b/,
    /\b(halt|init\s+0)\b/
  ];
  for (let i = 0; i < extraRegexes.length; i++) {
    if (extraRegexes[i].test(normalized)) {
      return '检测到高危指令特征，直接执行可能导致数据丢失或系统中断。';
    }
  }
  return '';
}

export function openExternalUrl(context: common.UIAbilityContext, url: string): void {
  const cleanUrl: string = url.trim();
  if (!cleanUrl.startsWith('http://') && !cleanUrl.startsWith('https://')) {
    showToast('无效的 URL 地址');
    return;
  }
  const want: Want = {
    action: 'ohos.want.action.viewData',
    entities: ['entity.system.browsable'],
    uri: cleanUrl
  };
  context.startAbility(want).catch(() => {
    copyToClipboard(cleanUrl, '未检测到浏览器，已复制链接');
  });
}

export function formatErrorMessage(err: Object | string | number | boolean | null | undefined, fallback: string = '未知异常'): string {
  if (err === null || err === undefined) {
    return fallback;
  }
  if (typeof err === 'string') {
    const clean: string = err.trim();
    return clean !== '' ? clean : fallback;
  }
  if (typeof err === 'number' || typeof err === 'boolean') {
    return `${err}`;
  }
  const errObj: Error = err as Error;
  if (typeof errObj.message === 'string' && errObj.message.trim() !== '') {
    return errObj.message.trim();
  }
  const bizErr: BusinessError = err as BusinessError;
  if (bizErr.code !== undefined) {
    return `错误码 ${bizErr.code}`;
  }
  try {
    const serialized: string = JSON.stringify(err);
    if (serialized !== '' && serialized !== '{}') {
      return serialized;
    }
  } catch (_jsonErr) {
    // Fallback below
  }
  return fallback;
}

export function delayMs(ms: number): Promise<void> {
  return new Promise<void>((resolve) => {
    setTimeout(() => {
      resolve();
    }, ms);
  });
}
