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

export async function readFromClipboard(): Promise<string> {
  try {
    const systemBoard: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
    const data: pasteboard.PasteData = await systemBoard.getData();
    const text: string = data.getPrimaryText();
    return typeof text === 'string' ? text : '';
  } catch (_err) {
    return '';
  }
}

export function convertStickyCtrlInput(rawData: string): string | null {
  if (rawData.length !== 1) {
    return null;
  }
  const code: number = rawData.charCodeAt(0);
  if (code >= 97 && code <= 122) {
    return String.fromCharCode(code - 96);
  }
  if (code >= 65 && code <= 90) {
    return String.fromCharCode(code - 64);
  }
  if (rawData === '[') {
    return '\x1b';
  }
  if (rawData === '\\') {
    return '\x1c';
  }
  if (rawData === ']') {
    return '\x1d';
  }
  if (rawData === '^') {
    return '\x1e';
  }
  if (rawData === '_') {
    return '\x1f';
  }
  if (rawData === '@' || rawData === ' ') {
    return '\x00';
  }
  return null;
}

export function trimReplayBuffer(buf: string, maxChars: number = 160 * 1024): string {
  if (buf.length <= maxChars) {
    return buf;
  }
  const tail: string = buf.slice(buf.length - maxChars);
  const nlIdx: number = tail.indexOf('\n');
  if (nlIdx >= 0 && nlIdx < 512) {
    return tail.slice(nlIdx + 1);
  }
  return tail;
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

function hasDangerousRmFlags(segment: string): boolean {
  const rmMatch: RegExpMatchArray | null = segment.match(/(?:^|\s)(?:sudo\s+)?(?:\/[a-z0-9_.-]+\/)*rm\s+([^\n]+)/);
  if (rmMatch === null || rmMatch.length < 2) {
    return false;
  }
  const tokens: string[] = rmMatch[1].split(/\s+/);
  let hasRecursive: boolean = false;
  let hasForce: boolean = false;
  let targetsRoot: boolean = false;
  for (let i = 0; i < tokens.length; i++) {
    const tok: string = tokens[i];
    if (tok === '--recursive') {
      hasRecursive = true;
    } else if (tok === '--force') {
      hasForce = true;
    } else if (tok.startsWith('-') && !tok.startsWith('--')) {
      if (tok.includes('r') || tok.includes('R')) {
        hasRecursive = true;
      }
      if (tok.includes('f')) {
        hasForce = true;
      }
    } else if (tok === '/' || tok === '/*' || tok === '/etc' || tok === '/usr' || tok === '/var' || tok === '/boot') {
      targetsRoot = true;
    }
  }
  return (hasRecursive && hasForce) || (hasRecursive && targetsRoot);
}

function hasDangerousChmod(segment: string): boolean {
  if (!/(?:^|\s)(?:sudo\s+)?(?:\/[a-z0-9_.-]+\/)*chmod\b/.test(segment)) {
    return false;
  }
  const tokens: string[] = segment.split(/\s+/);
  let hasRecursive: boolean = false;
  let has777: boolean = false;
  for (let i = 0; i < tokens.length; i++) {
    const tok: string = tokens[i];
    if (tok === '-r' || tok === '--recursive') {
      hasRecursive = true;
    } else if (tok === '777' || tok === '0777' || tok === 'a+rwx') {
      has777 = true;
    }
  }
  return hasRecursive && has777;
}

export function isDangerousCommand(cmd: string): string {
  // Collapse whitespace and strip simple quote/backslash obfuscation (e.g. r\m, "rm")
  const normalized: string = cmd
    .trim()
    .replace(/['"\\]/g, '')
    .toLowerCase()
    .replace(/\s+/g, ' ');
  if (normalized === '') {
    return '';
  }

  for (let i = 0; i < DANGEROUS_PATTERNS.length; i++) {
    const pattern: string = DANGEROUS_PATTERNS[i];
    if (normalized.includes(pattern)) {
      return `检测到高危指令特征「${pattern}」，直接执行可能导致数据丢失或服务中断。`;
    }
  }

  if (/\b(?:curl|wget)\b[^|\n]*\|\s*(?:sudo\s+)?(?:ba|z|da|a)?sh\b/.test(normalized)) {
    return '检测到高危远程脚本管道执行（curl/wget | sh），请先下载脚本审计后再执行。';
  }

  const segments: string[] = normalized.split(/(?:&&|\|\||[;\n|])/);
  for (let i = 0; i < segments.length; i++) {
    const seg: string = segments[i].trim();
    if (seg === '') {
      continue;
    }
    if (hasDangerousRmFlags(seg)) {
      return '检测到高危递归/强制删除指令（rm -rf / rm -Rf 等），直接执行可能导致不可逆数据丢失。';
    }
    if (hasDangerousChmod(seg)) {
      return '检测到高危递归放开权限指令（chmod -R 777），可能破坏系统与服务安全边界。';
    }
  }

  const extraRegexes: RegExp[] = [
    /(?:^|\s)(?:sudo\s+)?(shutdown|reboot|poweroff|halt|telinit\s+[06]|init\s+[06]|systemctl\s+(?:poweroff|halt|reboot|kexec))\b/,
    /(?:^|\s)(?:sudo\s+)?kill\s+(?:-[a-z0-9]+\s+)*-1\b/,
    /(?:^|\s)(?:sudo\s+)?killall\s+-9\b/,
    /(?:^|\s)(?:sudo\s+)?(?:mkfs(?:\.[a-z0-9]+)?|wipefs|shred)\b/,
    /(?:^|\s)(?:sudo\s+)?dd\s+[^\n]*\bof=\/dev\//,
    />\s*\/dev\/(?:sd|hd|vd|nvme|mmcblk|xvd)/,
    />\s*\/etc\/(?:passwd|shadow|sudoers|fstab)\b/,
    /(?:^|\s)(?:sudo\s+)?mv\s+\/\S*\s+\/dev\/null\b/,
    /:\s*\(\s*\)\s*\{/
  ];
  for (let i = 0; i < extraRegexes.length; i++) {
    if (extraRegexes[i].test(normalized)) {
      return '检测到高危系统操作特征，直接执行可能导致数据丢失或主机中断。';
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
