import { AppColors } from './Constants';

export interface TerminalLine {
  id: number;
  text: string;
  color: string;
  rawText?: string;
}

export interface StreamChunkResult {
  completedLines: TerminalLine[];
  pendingLine: TerminalLine | null;
  nextId: number;
}

function resolveSemanticColor(line: string, ansiColor: string): string {
  if (ansiColor !== '') {
    return ansiColor;
  }
  const lower: string = line.toLowerCase();
  if (
    lower.includes('[error]') ||
    lower.includes('error') ||
    lower.includes('[crit]') ||
    lower.includes('failed') ||
    lower.includes('98%') ||
    lower.includes('out of memory') ||
    lower.includes('refused')
  ) {
    return '#FCA5A5';
  }
  if (lower.includes('[warn]') || lower.includes('warning') || lower.includes('拦截')) {
    return '#FCD34D';
  }
  if (lower.includes('[ok]') || lower.includes('active (running)') || lower.includes('connected')) {
    return AppColors.TEXT_TERMINAL_GREEN;
  }
  if (line.includes('$ ') || line.startsWith('[OpsPocket')) {
    return AppColors.TEXT_TERMINAL_CYAN;
  }
  return AppColors.TEXT_TERMINAL;
}

function detectSgrColor(rawLine: string): string {
  const sgrRegex: RegExp = /\x1b\[([0-9;]*)m/g;
  let match: RegExpExecArray | null = sgrRegex.exec(rawLine);
  let color: string = '';
  while (match !== null) {
    const codes: string[] = match[1].split(';');
    for (let i = 0; i < codes.length; i++) {
      const code: string = codes[i];
      if (code === '0' || code === '') {
        color = '';
      } else if (code === '31' || code === '91') {
        color = '#FCA5A5';
      } else if (code === '32' || code === '92') {
        color = AppColors.TEXT_TERMINAL_GREEN;
      } else if (code === '33' || code === '93') {
        color = '#FCD34D';
      } else if (code === '34' || code === '36' || code === '94' || code === '96') {
        color = AppColors.TEXT_TERMINAL_CYAN;
      } else if (code === '35' || code === '95') {
        color = '#E879F9';
      }
    }
    match = sgrRegex.exec(rawLine);
  }
  return color;
}

function processTerminalControls(rawLine: string): string {
  // Preserve clear-line CSI sequences (\x1b[K / \x1b[0K / \x1b[2K) as control tokens before stripping CSI
  const withMarkers: string = rawLine
    .replace(/\x1b\[2K/g, '\x02')
    .replace(/\x1b\[0?K/g, '\x01');
  const noOsc: string = withMarkers.replace(/\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g, '');
  const noCsi: string = noOsc.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '');
  const noEsc: string = noCsi.replace(/\x1b[()][A-Za-z0-9]/g, '').replace(/\x1b/g, '');

  if (!noEsc.includes('\r') && !noEsc.includes('\x08') && !noEsc.includes('\x01') && !noEsc.includes('\x02')) {
    return noEsc;
  }

  const chars: string[] = [];
  let cursor: number = 0;
  for (let i = 0; i < noEsc.length; i++) {
    const ch: string = noEsc.charAt(i);
    if (ch === '\r') {
      cursor = 0;
    } else if (ch === '\x08') {
      if (cursor > 0) {
        cursor -= 1;
      }
    } else if (ch === '\x01') {
      chars.length = cursor;
    } else if (ch === '\x02') {
      chars.length = 0;
      cursor = 0;
    } else {
      if (cursor < chars.length) {
        chars[cursor] = ch;
      } else {
        chars.push(ch);
      }
      cursor += 1;
    }
  }
  return chars.join('');
}

export function parseAnsiTextToLines(raw: string, nextIdStart: number): TerminalLine[] {
  const normalized: string = raw.replace(/\r\n/g, '\n');
  const rawLines: string[] = normalized.split('\n');
  const out: TerminalLine[] = [];
  let currentId: number = nextIdStart;

  for (let i = 0; i < rawLines.length; i++) {
    const seg: string = rawLines[i];
    if (i === rawLines.length - 1 && seg === '') {
      continue;
    }
    const ansiColor: string = detectSgrColor(seg);
    const cleanText: string = processTerminalControls(seg);
    out.push({
      id: currentId,
      text: cleanText,
      color: resolveSemanticColor(cleanText, ansiColor)
    });
    currentId += 1;
  }
  return out;
}

export function appendAnsiStreamChunk(
  rawChunk: string,
  prevPending: TerminalLine | null,
  nextIdStart: number
): StreamChunkResult {
  const normalized: string = rawChunk.replace(/\r\n/g, '\n');
  const endsWithNewline: boolean = normalized.endsWith('\n');
  const prefixRaw: string = prevPending !== null
    ? (prevPending.rawText !== undefined ? prevPending.rawText : prevPending.text)
    : '';
  const combined: string = `${prefixRaw}${normalized}`;
  const segments: string[] = combined.split('\n');
  const completed: TerminalLine[] = [];
  let currentId: number = nextIdStart;

  const completedEnd: number = endsWithNewline ? segments.length : segments.length - 1;
  for (let i = 0; i < completedEnd; i++) {
    const seg: string = segments[i];
    if (i === completedEnd - 1 && seg === '' && endsWithNewline) {
      continue;
    }
    const ansiColor: string = detectSgrColor(seg);
    const cleanText: string = processTerminalControls(seg);
    completed.push({
      id: currentId,
      text: cleanText,
      color: resolveSemanticColor(cleanText, ansiColor)
    });
    currentId += 1;
  }

  let nextPending: TerminalLine | null = null;
  if (!endsWithNewline && segments.length > 0) {
    const tailSeg: string = segments[segments.length - 1];
    if (tailSeg !== '') {
      const ansiColor: string = detectSgrColor(tailSeg);
      const cleanTail: string = processTerminalControls(tailSeg);
      nextPending = {
        id: prevPending !== null ? prevPending.id : currentId,
        text: cleanTail,
        color: resolveSemanticColor(cleanTail, ansiColor),
        rawText: tailSeg
      };
      if (prevPending === null) {
        currentId += 1;
      }
    }
  }

  return {
    completedLines: completed,
    pendingLine: nextPending,
    nextId: currentId
  };
}
