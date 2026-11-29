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
  const lower: string = cmd.trim().toLowerCase();
  for (let i = 0; i < DANGEROUS_PATTERNS.length; i++) {
    const pattern: string = DANGEROUS_PATTERNS[i];
    if (lower.includes(pattern)) {
      return `检测到高危指令特征「${pattern}」，直接执行可能导致数据丢失或服务中断。`;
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

export function delayMs(ms: number): Promise<void> {
  return new Promise<void>((resolve) => {
    setTimeout(() => {
      resolve();
    }, ms);
  });
}
