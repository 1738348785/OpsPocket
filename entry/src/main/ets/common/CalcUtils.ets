export function ipToInt(ip: string): number {
  const parts: string[] = ip.trim().split('.');
  if (parts.length !== 4) {
    return -1;
  }
  let acc: number = 0;
  for (let i = 0; i < 4; i++) {
    const seg: string = parts[i].trim();
    if (!/^\d{1,3}$/.test(seg)) {
      return -1;
    }
    const n: number = parseInt(seg, 10);
    if (isNaN(n) || n < 0 || n > 255) {
      return -1;
    }
    acc = ((acc << 8) | n) >>> 0;
  }
  return acc;
}

export function intToIp(val: number): string {
  const u: number = val >>> 0;
  return `${(u >>> 24) & 255}.${(u >>> 16) & 255}.${(u >>> 8) & 255}.${u & 255}`;
}

export function intToBinaryIp(val: number): string {
  const u: number = val >>> 0;
  const segs: string[] = [];
  for (let shift = 24; shift >= 0; shift -= 8) {
    const octet: number = (u >>> shift) & 255;
    segs.push(octet.toString(2).padStart(8, '0'));
  }
  return segs.join('.');
}

export function detectIpScope(ipInt: number): string {
  const first: number = (ipInt >>> 24) & 255;
  const second: number = (ipInt >>> 16) & 255;
  if (first === 127) {
    return '回环地址段 (Loopback)';
  }
  if (first === 10 || (first === 172 && second >= 16 && second <= 31) || (first === 192 && second === 168)) {
    return 'RFC1918 私有内网段';
  }
  return '公网 / 常规网段';
}

export function computeCidrSummaryText(cidrIp: string, cidrPrefix: number): string {
  const ipInt: number = ipToInt(cidrIp);
  if (ipInt < 0) {
    return '请输入合法 IPv4 地址（例如 192.168.1.100）';
  }
  const p: number = Math.max(1, Math.min(32, Math.round(cidrPrefix)));
  const mask: number = (0xffffffff << (32 - p)) >>> 0;
  const network: number = (ipInt & mask) >>> 0;
  const broadcast: number = (network | (~mask >>> 0)) >>> 0;
  const total: number = p >= 31 ? (p === 32 ? 1 : 2) : Math.pow(2, 32 - p) - 2;
  const firstHost: string = p >= 31 ? intToIp(network) : intToIp((network + 1) >>> 0);
  const lastHost: string = p >= 31 ? intToIp(broadcast) : intToIp((broadcast - 1) >>> 0);
  return `地址性质：${detectIpScope(ipInt)}\n子网掩码：${intToIp(mask)}\n掩码二进制：${intToBinaryIp(mask)}\n网络地址：${intToIp(network)}\n广播地址：${intToIp(broadcast)}\n可用范围：${firstHost} ~ ${lastHost}\n可用主机数：${total}`;
}

export function parseBaseInput(rawInput: string, baseMode: string): number {
  let raw: string = rawInput.trim().replace(/_/g, '');
  if (raw === '' || raw === '-') {
    return NaN;
  }
  let negative: boolean = false;
  if (raw.startsWith('-')) {
    negative = true;
    raw = raw.substring(1);
  } else if (raw.startsWith('+')) {
    raw = raw.substring(1);
  }
  if (raw === '') {
    return NaN;
  }

  let radix: number = 10;
  if (baseMode === 'HEX') {
    radix = 16;
    if (raw.toLowerCase().startsWith('0x')) {
      raw = raw.substring(2);
    }
    if (!/^[0-9a-fA-F]+$/.test(raw)) {
      return NaN;
    }
  } else if (baseMode === 'BIN') {
    radix = 2;
    if (raw.toLowerCase().startsWith('0b')) {
      raw = raw.substring(2);
    }
    if (!/^[01]+$/.test(raw)) {
      return NaN;
    }
  } else if (baseMode === 'OCT') {
    radix = 8;
    if (raw.toLowerCase().startsWith('0o')) {
      raw = raw.substring(2);
    }
    if (!/^[0-7]+$/.test(raw)) {
      return NaN;
    }
  } else {
    if (!/^[0-9]+$/.test(raw)) {
      return NaN;
    }
  }

  const parsed: number = parseInt(raw, radix);
  if (isNaN(parsed) || !isFinite(parsed)) {
    return NaN;
  }
  return negative && parsed !== 0 ? -parsed : parsed;
}

export function formatBaseValue(num: number, targetMode: string): string {
  if (isNaN(num) || !isFinite(num)) {
    return '';
  }
  const intVal: number = Math.trunc(num);
  const sign: string = intVal < 0 ? '-' : '';
  const absVal: number = Math.abs(intVal);
  if (targetMode === 'HEX') {
    return `${sign}${absVal.toString(16).toUpperCase()}`;
  }
  if (targetMode === 'BIN') {
    return `${sign}${absVal.toString(2)}`;
  }
  if (targetMode === 'OCT') {
    return `${sign}${absVal.toString(8)}`;
  }
  return `${intVal}`;
}

export function computeBaseSummaryText(rawInput: string, baseMode: string): string {
  const num: number = parseBaseInput(rawInput, baseMode);
  if (isNaN(num)) {
    return `请输入有效的 ${baseMode} 整数（支持负数与 0x/0b/0o 前缀；HEX 支持 FF，BIN 支持 1101）`;
  }
  const sign: string = num < 0 ? '-' : '';
  const absVal: number = Math.abs(num);
  const fullHex: string = `${sign}0x${absVal.toString(16).toUpperCase()}`;
  const fullOct: string = `${sign}0o${absVal.toString(8)}`;
  const fullBin: string = `${sign}0b${absVal.toString(2)}`;

  let orig8: string = '溢出(超出 -128~127)';
  let ones8: string = '溢出(超出 -128~127)';
  let twos8: string = '溢出(超出 -128~127)';
  if (num >= -128 && num <= 127) {
    twos8 = (num & 0xff).toString(2).padStart(8, '0');
    if (absVal <= 127) {
      const signBit: string = num < 0 ? '1' : '0';
      const mag7: string = (absVal & 0x7f).toString(2).padStart(7, '0');
      orig8 = `${signBit}${mag7}`;
      if (num < 0) {
        let flipped: string = '1';
        for (let i = 0; i < mag7.length; i++) {
          flipped += mag7.charAt(i) === '0' ? '1' : '0';
        }
        ones8 = flipped;
      } else {
        ones8 = orig8;
      }
    } else {
      // -128 has no 8-bit sign-magnitude or one's complement representation
      orig8 = '无 8 位原码(-128 溢出)';
      ones8 = '无 8 位反码(-128 溢出)';
    }
  }

  const twos16: string = (num >= -32768 && num <= 32767)
    ? (num & 0xffff).toString(2).padStart(16, '0')
    : '溢出(超出 -32768~32767)';

  return (
    `十进制 (DEC)：${num}\n` +
    `十六进制 (HEX)：${fullHex}\n` +
    `八进制 (OCT)：${fullOct}\n` +
    `二进制 (BIN)：${fullBin}\n` +
    `8位 原码：${orig8}\n` +
    `8位 反码：${ones8}\n` +
    `8位 补码：${twos8}\n` +
    `16位 补码：${twos16}`
  );
}

export function stringToUtf8Bytes(str: string): Uint8Array {
  const bytes: number[] = [];
  for (let i = 0; i < str.length; i++) {
    let code: number = str.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff && i + 1 < str.length) {
      const low: number = str.charCodeAt(i + 1);
      if (low >= 0xdc00 && low <= 0xdfff) {
        code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
        i += 1;
      }
    }
    if (code < 0x80) {
      bytes.push(code);
    } else if (code < 0x800) {
      bytes.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
    } else if (code < 0x10000) {
      bytes.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    } else {
      bytes.push(
        0xf0 | (code >> 18),
        0x80 | ((code >> 12) & 0x3f),
        0x80 | ((code >> 6) & 0x3f),
        0x80 | (code & 0x3f)
      );
    }
  }
  return new Uint8Array(bytes);
}

export function utf8BytesToString(bytes: number[]): string {
  let out: string = '';
  let i: number = 0;
  while (i < bytes.length) {
    const b0: number = bytes[i];
    if ((b0 & 0x80) === 0) {
      out += String.fromCharCode(b0);
      i += 1;
    } else if ((b0 & 0xe0) === 0xc0 && i + 1 < bytes.length) {
      const cp: number = ((b0 & 0x1f) << 6) | (bytes[i + 1] & 0x3f);
      out += String.fromCharCode(cp);
      i += 2;
    } else if ((b0 & 0xf0) === 0xe0 && i + 2 < bytes.length) {
      const cp: number = ((b0 & 0x0f) << 12) | ((bytes[i + 1] & 0x3f) << 6) | (bytes[i + 2] & 0x3f);
      out += String.fromCharCode(cp);
      i += 3;
    } else if ((b0 & 0xf8) === 0xf0 && i + 3 < bytes.length) {
      const cp: number =
        ((b0 & 0x07) << 18) |
        ((bytes[i + 1] & 0x3f) << 12) |
        ((bytes[i + 2] & 0x3f) << 6) |
        (bytes[i + 3] & 0x3f);
      const offset: number = cp - 0x10000;
      out += String.fromCharCode(0xd800 + (offset >> 10), 0xdc00 + (offset & 0x3ff));
      i += 4;
    } else {
      i += 1;
    }
  }
  return out;
}

export function bytesToBase64(bytes: Uint8Array): string {
  const table: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  let out: string = '';
  for (let i = 0; i < bytes.length; i += 3) {
    const b0: number = bytes[i];
    const b1: number = i + 1 < bytes.length ? bytes[i + 1] : 0;
    const b2: number = i + 2 < bytes.length ? bytes[i + 2] : 0;
    const triplet: number = (b0 << 16) | (b1 << 8) | b2;
    out += table.charAt((triplet >> 18) & 63);
    out += table.charAt((triplet >> 12) & 63);
    out += i + 1 < bytes.length ? table.charAt((triplet >> 6) & 63) : '=';
    out += i + 2 < bytes.length ? table.charAt(triplet & 63) : '=';
  }
  return out;
}

export function base64ToBytes(b64: string): Uint8Array | null {
  const table: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  const clean: string = b64.replace(/\s+/g, '');
  if (clean.length === 0 || clean.length % 4 !== 0) {
    return null;
  }
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(clean)) {
    return null;
  }
  const bytes: number[] = [];
  for (let i = 0; i < clean.length; i += 4) {
    const c0: number = table.indexOf(clean.charAt(i));
    const c1: number = table.indexOf(clean.charAt(i + 1));
    const ch2: string = clean.charAt(i + 2);
    const ch3: string = clean.charAt(i + 3);
    const c2: number = ch2 === '=' ? 0 : table.indexOf(ch2);
    const c3: number = ch3 === '=' ? 0 : table.indexOf(ch3);
    if (c0 < 0 || c1 < 0 || (ch2 !== '=' && c2 < 0) || (ch3 !== '=' && c3 < 0)) {
      return null;
    }
    const triplet: number = (c0 << 18) | (c1 << 12) | (c2 << 6) | c3;
    bytes.push((triplet >> 16) & 0xff);
    if (ch2 !== '=') {
      bytes.push((triplet >> 8) & 0xff);
    }
    if (ch3 !== '=') {
      bytes.push(triplet & 0xff);
    }
  }
  return new Uint8Array(bytes);
}

export function toBase64(str: string): string {
  return bytesToBase64(stringToUtf8Bytes(str));
}

export function fromBase64(b64: string): string {
  const clean: string = b64.replace(/\s+/g, '');
  if (clean.length === 0 || clean.length % 4 !== 0) {
    return '[错误] 不是有效的 Base64 字符串';
  }
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(clean)) {
    return '[错误] 包含非法 Base64 字符或填充格式错误';
  }
  const decoded: Uint8Array | null = base64ToBytes(clean);
  if (decoded === null) {
    return '[错误] 包含非法 Base64 字符';
  }
  const nums: number[] = [];
  for (let i = 0; i < decoded.length; i++) {
    nums.push(decoded[i]);
  }
  return utf8BytesToString(nums);
}

export function parseLocalDateTimeMs(raw: string): number {
  const clean: string = raw.trim();
  const localMatch: RegExpMatchArray | null = clean.match(
    /^(\d{4})-(\d{1,2})-(\d{1,2})(?:[ T](\d{1,2}):(\d{1,2})(?::(\d{1,2}))?)?$/
  );
  if (localMatch !== null) {
    const year: number = parseInt(localMatch[1], 10);
    const month: number = parseInt(localMatch[2], 10);
    const day: number = parseInt(localMatch[3], 10);
    const hour: number = localMatch[4] !== undefined ? parseInt(localMatch[4], 10) : 0;
    const minute: number = localMatch[5] !== undefined ? parseInt(localMatch[5], 10) : 0;
    const second: number = localMatch[6] !== undefined ? parseInt(localMatch[6], 10) : 0;
    if (month < 1 || month > 12 || day < 1 || day > 31 || hour > 23 || minute > 59 || second > 59) {
      return NaN;
    }
    const d: Date = new Date(year, month - 1, day, hour, minute, second, 0);
    if (
      d.getFullYear() !== year ||
      d.getMonth() !== month - 1 ||
      d.getDate() !== day ||
      d.getHours() !== hour ||
      d.getMinutes() !== minute ||
      d.getSeconds() !== second
    ) {
      return NaN;
    }
    return d.getTime();
  }
  return Date.parse(clean);
}
