/**
 * Chat limits and document rules (v0.60): 1,500-character messages, up to 4
 * photos or documents per message, disappearing-message timers.
 */
export const MAX_MESSAGE_CHARS = 1500;

const graphemes = new Intl.Segmenter(undefined, { granularity: 'grapheme' });
/** Characters as a person counts them (the app counts the same way): "👨‍👩‍👧" or "é" is one. */
export function charCount(text: string): number {
  let n = 0;
  for (const _ of graphemes.segment(text)) n++;
  return n;
}

/** Disappearing-message timers in seconds: 1 min · 2 min · 5 min · 1 h · 1 day · 1 week. */
export const DISAPPEAR_OPTIONS = [60, 120, 300, 3600, 86_400, 604_800] as const;

/** Allowed document types by extension → MIME. Nothing executable, no archives. */
export const FILE_TYPES: Record<string, string[]> = {
  pdf: ['application/pdf'],
  doc: ['application/msword'],
  docx: ['application/vnd.openxmlformats-officedocument.wordprocessingml.document'],
  xls: ['application/vnd.ms-excel'],
  xlsx: ['application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'],
  ppt: ['application/vnd.ms-powerpoint'],
  pptx: ['application/vnd.openxmlformats-officedocument.presentationml.presentation'],
  txt: ['text/plain'],
  csv: ['text/csv', 'text/plain'],
};

const EXT_FOR_MIME: Record<string, string> = Object.fromEntries(Object.entries(FILE_TYPES).map(([ext, m]) => [m[0], ext]));

/**
 * A name that is safe to show and to download under: no folders, no control or
 * bidi-override characters, at most 120 characters, ending in the extension of its type.
 */
export function safeFileName(raw: string, mime: string): string {
  // eslint-disable-next-line no-control-regex
  let n = raw.split(/[\\/]/).pop()!.replace(/[\u0000-\u001f\u007f‪-‮⁦-⁩"<>:|?*]/g, '').replace(/\s+/g, ' ').trim();
  const dot = n.lastIndexOf('.');
  let base = dot > 0 ? n.slice(0, dot) : n;
  let ext = dot > 0 ? n.slice(dot + 1).toLowerCase() : '';
  if (!FILE_TYPES[ext]?.includes(mime)) ext = EXT_FOR_MIME[mime] ?? ext;
  base = [...(base || 'document')].slice(0, 110).join('').replace(/^\.+/, '') || 'document';
  n = `${base}.${ext}`;
  return n;
}

export function isAllowedFile(name: string, mime: string): boolean {
  const ext = name.slice(name.lastIndexOf('.') + 1).toLowerCase();
  return !!FILE_TYPES[ext]?.includes(mime);
}

/**
 * What the bytes really are (the declared type is not trusted): PDF, Office
 * (OLE2 for .doc/.xls/.ppt, OOXML zip for .docx/.xlsx/.pptx) or plain UTF-8 text.
 */
export function sniffDocument(buf: Buffer, mime: string): boolean {
  if (mime === 'application/pdf') return buf.subarray(0, 5).toString('latin1') === '%PDF-';
  if (['application/msword', 'application/vnd.ms-excel', 'application/vnd.ms-powerpoint'].includes(mime))
    return buf.subarray(0, 8).equals(Buffer.from([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]));
  if (mime.startsWith('application/vnd.openxmlformats-officedocument.')) {
    if (!(buf[0] === 0x50 && buf[1] === 0x4b && buf[2] === 0x03 && buf[3] === 0x04)) return false;
    const head = buf.subarray(0, Math.min(buf.length, 65_536)).toString('latin1');
    // Office packages list their parts in [Content_Types].xml; macro-enabled ones are refused
    return head.includes('[Content_Types].xml') && !/vbaProject\.bin/.test(buf.toString('latin1'));
  }
  if (mime === 'text/plain' || mime === 'text/csv') {
    if (buf.includes(0)) return false;
    try {
      new TextDecoder('utf-8', { fatal: true }).decode(buf);
      return true;
    } catch {
      return false;
    }
  }
  return false;
}
