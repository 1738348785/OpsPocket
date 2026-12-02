export type RedirectMode = 'none' | 'overwrite' | 'append';
export type ChainOp = 'none' | 'and' | 'semi';

export interface ParsedCommandStage {
  cmd: string;
  args: string[];
}

export interface ParsedPipeline {
  stages: ParsedCommandStage[];
  redirectMode: RedirectMode;
  redirectTarget: string;
  error: string;
}

export interface ParsedCommandChainItem {
  pipeline: ParsedPipeline;
  nextOp: ChainOp;
}

export interface ParsedCommandList {
  items: ParsedCommandChainItem[];
  error: string;
}

export const LOCAL_BUILTIN_COMMANDS: string[] = [
  'help',
  'ping',
  'tcping',
  'dns',
  'dig',
  'nslookup',
  'scan',
  'nc',
  'curl',
  'http',
  'tls',
  'ssl',
  'ifconfig',
  'ip',
  'netstat',
  'netcheck',
  'sysinfo',
  'uname',
  'df',
  'date',
  'ts',
  'id',
  'env',
  'export',
  'pwd',
  'cd',
  'ls',
  'cat',
  'head',
  'tail',
  'grep',
  'wc',
  'sort',
  'uniq',
  'mkdir',
  'touch',
  'rm',
  'cp',
  'mv',
  'stat',
  'find',
  'echo',
  'cidr',
  'chmod',
  'cron',
  'base64',
  'hash',
  'uuid',
  'hosts',
  'probe',
  'known_hosts',
  'history',
  'clear'
];

export const TOP_SCAN_PORTS: number[] = [
  21, 22, 25, 53, 80, 110, 143, 443, 465, 587, 993, 1433, 3306, 5432, 6379, 8080, 8443, 9000, 27017
];

interface RawToken {
  text: string;
  quoted: boolean;
}

function tokenizeShellLine(line: string): RawToken[] | string {
  const tokens: RawToken[] = [];
  let cur: string = '';
  let hasToken: boolean = false;
  let curQuoted: boolean = false;
  let quoteChar: string = '';

  for (let i = 0; i < line.length; i++) {
    const ch: string = line.charAt(i);
    if (quoteChar !== '') {
      if (ch === '\\' && quoteChar === '"' && i + 1 < line.length) {
        const nextCh: string = line.charAt(i + 1);
        if (nextCh === '"' || nextCh === '\\') {
          cur += nextCh;
          i += 1;
          continue;
        }
      }
      if (ch === quoteChar) {
        quoteChar = '';
      } else {
        cur += ch;
      }
      continue;
    }

    if (ch === '"' || ch === '\'') {
      quoteChar = ch;
      hasToken = true;
      curQuoted = true;
      continue;
    }

    if (ch === '\\' && i + 1 < line.length) {
      cur += line.charAt(i + 1);
      hasToken = true;
      i += 1;
      continue;
    }

    if (ch === ' ' || ch === '\t') {
      if (hasToken) {
        tokens.push({ text: cur, quoted: curQuoted });
        cur = '';
        hasToken = false;
        curQuoted = false;
      }
      continue;
    }

    if (ch === '|') {
      if (hasToken) {
        tokens.push({ text: cur, quoted: curQuoted });
        cur = '';
        hasToken = false;
        curQuoted = false;
      }
      tokens.push({ text: '|', quoted: false });
      continue;
    }

    if (ch === ';') {
      if (hasToken) {
        tokens.push({ text: cur, quoted: curQuoted });
        cur = '';
        hasToken = false;
        curQuoted = false;
      }
      tokens.push({ text: ';', quoted: false });
      continue;
    }

    if (ch === '&' && i + 1 < line.length && line.charAt(i + 1) === '&') {
      if (hasToken) {
        tokens.push({ text: cur, quoted: curQuoted });
        cur = '';
        hasToken = false;
        curQuoted = false;
      }
      tokens.push({ text: '&&', quoted: false });
      i += 1;
      continue;
    }

    if (ch === '>') {
      if (hasToken) {
        tokens.push({ text: cur, quoted: curQuoted });
        cur = '';
        hasToken = false;
        curQuoted = false;
      }
      if (i + 1 < line.length && line.charAt(i + 1) === '>') {
        tokens.push({ text: '>>', quoted: false });
        i += 1;
      } else {
        tokens.push({ text: '>', quoted: false });
      }
      continue;
    }

    cur += ch;
    hasToken = true;
  }

  if (quoteChar !== '') {
    return `语法错误：未闭合的引号 ${quoteChar}`;
  }
  if (hasToken) {
    tokens.push({ text: cur, quoted: curQuoted });
  }
  return tokens;
}

function parsePipelineTokens(tokens: RawToken[]): ParsedPipeline {
  if (tokens.length === 0) {
    return {
      stages: [],
      redirectMode: 'none',
      redirectTarget: '',
      error: ''
    };
  }

  let redirectMode: RedirectMode = 'none';
  let redirectTarget: string = '';
  const bodyTokens: RawToken[] = [];

  for (let i = 0; i < tokens.length; i++) {
    const tok: RawToken = tokens[i];
    if (!tok.quoted && (tok.text === '>' || tok.text === '>>')) {
      if (i + 1 >= tokens.length || (!tokens[i + 1].quoted && (tokens[i + 1].text === '|' || tokens[i + 1].text === '>' || tokens[i + 1].text === '>>'))) {
        return {
          stages: [],
          redirectMode: 'none',
          redirectTarget: '',
          error: `语法错误：重定向符号 ${tok.text} 缺少目标文件名`
        };
      }
      redirectMode = tok.text === '>>' ? 'append' : 'overwrite';
      redirectTarget = tokens[i + 1].text;
      i += 1;
      continue;
    }
    bodyTokens.push(tok);
  }

  const stages: ParsedCommandStage[] = [];
  let curArgs: string[] = [];
  for (let i = 0; i < bodyTokens.length; i++) {
    const tok: RawToken = bodyTokens[i];
    if (!tok.quoted && tok.text === '|') {
      if (curArgs.length === 0) {
        return {
          stages: [],
          redirectMode: 'none',
          redirectTarget: '',
          error: '语法错误：管道符 | 两侧不能为空命令'
        };
      }
      stages.push({ cmd: curArgs[0], args: curArgs.slice(1) });
      curArgs = [];
      continue;
    }
    curArgs.push(tok.text);
  }

  if (curArgs.length === 0) {
    return {
      stages: [],
      redirectMode: 'none',
      redirectTarget: '',
      error: '语法错误：管道末尾缺少命令'
    };
  }
  stages.push({ cmd: curArgs[0], args: curArgs.slice(1) });

  return {
    stages: stages,
    redirectMode: redirectMode,
    redirectTarget: redirectTarget,
    error: ''
  };
}

export function parseShellPipeline(rawLine: string): ParsedPipeline {
  const tokenized: RawToken[] | string = tokenizeShellLine(rawLine.trim());
  if (typeof tokenized === 'string') {
    return {
      stages: [],
      redirectMode: 'none',
      redirectTarget: '',
      error: tokenized
    };
  }
  return parsePipelineTokens(tokenized);
}

export function parseShellCommandList(rawLine: string): ParsedCommandList {
  const tokenized: RawToken[] | string = tokenizeShellLine(rawLine.trim());
  if (typeof tokenized === 'string') {
    return { items: [], error: tokenized };
  }
  if (tokenized.length === 0) {
    return { items: [], error: '' };
  }

  const items: ParsedCommandChainItem[] = [];
  let chunk: RawToken[] = [];
  for (let i = 0; i < tokenized.length; i++) {
    const tok: RawToken = tokenized[i];
    if (!tok.quoted && (tok.text === '&&' || tok.text === ';')) {
      const op: ChainOp = tok.text === '&&' ? 'and' : 'semi';
      if (chunk.length === 0) {
        return {
          items: [],
          error: `语法错误：${tok.text} 前缺少命令`
        };
      }
      const parsed: ParsedPipeline = parsePipelineTokens(chunk);
      if (parsed.error !== '') {
        return { items: [], error: parsed.error };
      }
      items.push({ pipeline: parsed, nextOp: op });
      chunk = [];
      continue;
    }
    chunk.push(tok);
  }

  if (chunk.length === 0) {
    const lastOp: ChainOp = items.length > 0 ? items[items.length - 1].nextOp : 'none';
    if (lastOp === 'and') {
      return { items: [], error: '语法错误：&& 末尾缺少命令' };
    }
    if (items.length > 0) {
      items[items.length - 1].nextOp = 'none';
    }
    return { items: items, error: '' };
  }

  const tailParsed: ParsedPipeline = parsePipelineTokens(chunk);
  if (tailParsed.error !== '') {
    return { items: [], error: tailParsed.error };
  }
  items.push({ pipeline: tailParsed, nextOp: 'none' });
  return { items: items, error: '' };
}

export function normalizeSandboxPath(cwd: string, rawTarget: string): string {
  let target: string = rawTarget.trim();
  if (target === '' || target === '~') {
    return '/';
  }
  if (target.startsWith('~/')) {
    target = '/' + target.substring(2);
  } else if (!target.startsWith('/')) {
    target = cwd === '/' ? `/${target}` : `${cwd}/${target}`;
  }
  const parts: string[] = target.split('/');
  const stack: string[] = [];
  for (let i = 0; i < parts.length; i++) {
    const seg: string = parts[i];
    if (seg === '' || seg === '.') {
      continue;
    }
    if (seg === '..') {
      if (stack.length > 0) {
        stack.pop();
      }
    } else {
      stack.push(seg);
    }
  }
  return stack.length === 0 ? '/' : `/${stack.join('/')}`;
}

export function parsePortSpec(rawSpec: string, maxPorts: number = 128): number[] {
  const limit: number = !isNaN(maxPorts) && maxPorts > 0 ? Math.floor(maxPorts) : 128;
  const clean: string = rawSpec.trim().toLowerCase();
  if (clean === '' || clean === 'top') {
    return TOP_SCAN_PORTS.slice(0, limit);
  }
  const seen: Set<number> = new Set<number>();
  const out: number[] = [];
  const parts: string[] = clean.split(',');
  for (let i = 0; i < parts.length; i++) {
    const token: string = parts[i].trim();
    if (token === '') {
      continue;
    }
    const dashIdx: number = token.indexOf('-');
    if (dashIdx > 0) {
      const startStr: string = token.substring(0, dashIdx).trim();
      const endStr: string = token.substring(dashIdx + 1).trim();
      const startNum: number = parseInt(startStr, 10);
      const endNum: number = parseInt(endStr, 10);
      if (!/^\d+$/.test(startStr) || !/^\d+$/.test(endStr) || isNaN(startNum) || isNaN(endNum)) {
        continue;
      }
      const lo: number = Math.max(1, Math.min(startNum, endNum));
      const hi: number = Math.min(65535, Math.max(startNum, endNum));
      for (let p = lo; p <= hi && out.length < limit; p++) {
        if (!seen.has(p)) {
          seen.add(p);
          out.push(p);
        }
      }
    } else if (/^\d+$/.test(token)) {
      const p: number = parseInt(token, 10);
      if (p >= 1 && p <= 65535 && !seen.has(p) && out.length < limit) {
        seen.add(p);
        out.push(p);
      }
    }
  }
  return out;
}

export function getPortServiceLabel(port: number): string {
  switch (port) {
    case 21: return 'FTP';
    case 22: return 'SSH';
    case 23: return 'Telnet';
    case 25: return 'SMTP';
    case 53: return 'DNS';
    case 80: return 'HTTP';
    case 110: return 'POP3';
    case 143: return 'IMAP';
    case 443: return 'HTTPS';
    case 465: return 'SMTPS';
    case 587: return 'Submission';
    case 993: return 'IMAPS';
    case 1433: return 'MSSQL';
    case 3306: return 'MySQL';
    case 5432: return 'PostgreSQL';
    case 6379: return 'Redis';
    case 8080: return 'HTTP-Alt';
    case 8443: return 'HTTPS-Alt';
    case 9000: return 'Sonar/PHP';
    case 27017: return 'MongoDB';
    default: return 'TCP';
  }
}

export function applyTextPipelineStage(input: string, cmdName: string, args: string[]): string | null {
  const normLines: string[] = input.endsWith('\n')
    ? input.slice(0, -1).split('\n')
    : (input === '' ? [] : input.split('\n'));

  if (cmdName === 'grep') {
    let ignoreCase: boolean = false;
    let showLineNum: boolean = false;
    let invert: boolean = false;
    let pattern: string = '';
    for (let i = 0; i < args.length; i++) {
      const a: string = args[i];
      if (a.startsWith('-') && a.length > 1) {
        if (a.includes('i')) {
          ignoreCase = true;
        }
        if (a.includes('n')) {
          showLineNum = true;
        }
        if (a.includes('v')) {
          invert = true;
        }
      } else if (pattern === '') {
        pattern = a;
      }
    }
    if (pattern === '') {
      return '用法: grep [-i] [-n] [-v] <pattern>';
    }
    const needle: string = ignoreCase ? pattern.toLowerCase() : pattern;
    const out: string[] = [];
    for (let i = 0; i < normLines.length; i++) {
      const hay: string = ignoreCase ? normLines[i].toLowerCase() : normLines[i];
      const matched: boolean = hay.includes(needle);
      if ((matched && !invert) || (!matched && invert)) {
        out.push(showLineNum ? `${i + 1}:${normLines[i]}` : normLines[i]);
      }
    }
    return out.join('\n');
  }

  if (cmdName === 'head' || cmdName === 'tail') {
    let count: number = 10;
    for (let i = 0; i < args.length; i++) {
      if (args[i] === '-n' && i + 1 < args.length) {
        const parsed: number = parseInt(args[i + 1], 10);
        if (!isNaN(parsed) && parsed > 0) {
          count = parsed;
        }
        i += 1;
      } else if (/^-\d+$/.test(args[i])) {
        const parsed: number = parseInt(args[i].substring(1), 10);
        if (!isNaN(parsed) && parsed > 0) {
          count = parsed;
        }
      }
    }
    const sliced: string[] = cmdName === 'head' ? normLines.slice(0, count) : normLines.slice(-count);
    return sliced.join('\n');
  }

  if (cmdName === 'wc') {
    const lineCnt: number = normLines.length;
    const trimmedWords: string = input.trim();
    const wordCnt: number = trimmedWords === '' ? 0 : trimmedWords.split(/\s+/).length;
    const charCnt: number = input.length;
    if (args.includes('-l')) {
      return `${lineCnt}`;
    }
    if (args.includes('-w')) {
      return `${wordCnt}`;
    }
    if (args.includes('-c')) {
      return `${charCnt}`;
    }
    return `${lineCnt} lines, ${wordCnt} words, ${charCnt} chars`;
  }

  if (cmdName === 'sort') {
    const reverse: boolean = args.includes('-r');
    const copy: string[] = normLines.slice();
    copy.sort((a: string, b: string) => reverse ? b.localeCompare(a) : a.localeCompare(b));
    return copy.join('\n');
  }

  if (cmdName === 'uniq') {
    const out: string[] = [];
    for (let i = 0; i < normLines.length; i++) {
      if (i === 0 || normLines[i] !== normLines[i - 1]) {
        out.push(normLines[i]);
      }
    }
    return out.join('\n');
  }

  return null;
}

export function matchLocalAutocomplete(prefix: string, dirEntries: string[]): string {
  if (prefix === '') {
    return '';
  }
  const endsWithSpace: boolean = /\s$/.test(prefix);
  const parts: string[] = prefix.trim().split(/\s+/);
  if (!endsWithSpace && parts.length <= 1) {
    const tok: string = parts.length === 1 ? parts[0] : '';
    const hits: string[] = [];
    for (let i = 0; i < LOCAL_BUILTIN_COMMANDS.length; i++) {
      if (LOCAL_BUILTIN_COMMANDS[i].startsWith(tok)) {
        hits.push(LOCAL_BUILTIN_COMMANDS[i]);
      }
    }
    if (hits.length === 1) {
      return `${hits[0]} `;
    }
    return tok;
  }

  const lastTok: string = endsWithSpace ? '' : parts[parts.length - 1];
  const fileHits: string[] = [];
  for (let i = 0; i < dirEntries.length; i++) {
    if (lastTok === '' || dirEntries[i].startsWith(lastTok)) {
      fileHits.push(dirEntries[i]);
    }
  }
  if (fileHits.length === 1) {
    if (endsWithSpace) {
      return `${prefix}${fileHits[0]}`;
    }
    const basePrefix: string = prefix.substring(0, prefix.length - lastTok.length);
    return `${basePrefix}${fileHits[0]}`;
  }
  return prefix;
}

export function isValidIpAddress(rawAddr: string): boolean {
  const addr: string = rawAddr.trim();
  if (addr === '' || addr === '*' || addr === '::' || addr === '0.0.0.0') {
    return false;
  }
  if (/^\d{1,3}(\.\d{1,3}){3}$/.test(addr)) {
    const parts: string[] = addr.split('.');
    for (let i = 0; i < 4; i++) {
      const n: number = parseInt(parts[i], 10);
      if (isNaN(n) || n < 0 || n > 255) {
        return false;
      }
    }
    return true;
  }
  const cleanV6: string = addr.includes('%') ? addr.split('%')[0] : addr;
  return cleanV6.includes(':') && /^[0-9a-fA-F:]+$/.test(cleanV6);
}

export function netmaskToPrefix(netmask: string, family: string): string {
  const clean: string = netmask.trim();
  if (clean === '') {
    return '';
  }
  if (family === 'IPv4' || clean.includes('.')) {
    const parts: string[] = clean.split('.');
    if (parts.length !== 4) {
      return '';
    }
    let bits: number = 0;
    for (let i = 0; i < 4; i++) {
      const octet: number = parseInt(parts[i], 10);
      if (isNaN(octet) || octet < 0 || octet > 255) {
        return '';
      }
      for (let b = 7; b >= 0; b--) {
        if ((octet & (1 << b)) !== 0) {
          bits += 1;
        }
      }
    }
    return `/${bits}`;
  }
  if (clean.includes(':')) {
    const lower: string = clean.toLowerCase();
    const halves: string[] = lower.split('::');
    const groups: string[] = [];
    if (halves[0] !== '') {
      const left: string[] = halves[0].split(':');
      for (let i = 0; i < left.length; i++) {
        groups.push(left[i]);
      }
    }
    if (halves.length > 1 && halves[1] !== '') {
      const right: string[] = halves[1].split(':');
      for (let i = 0; i < right.length; i++) {
        groups.push(right[i]);
      }
    }
    let bits: number = 0;
    for (let i = 0; i < groups.length; i++) {
      const val: number = parseInt(groups[i], 16);
      if (isNaN(val)) {
        return '';
      }
      for (let b = 15; b >= 0; b--) {
        if ((val & (1 << b)) !== 0) {
          bits += 1;
        }
      }
    }
    return `/${bits}`;
  }
  return '';
}

export function formatLatencyMs(ms: number): string {
  if (isNaN(ms) || ms < 0) {
    return '-';
  }
  if (ms === 0) {
    return '< 0.1 ms';
  }
  if (ms < 1) {
    return `${ms.toFixed(1)} ms`;
  }
  if (ms < 100) {
    return `${(Math.round(ms * 10) / 10).toFixed(1)} ms`;
  }
  return `${Math.round(ms)} ms`;
}
