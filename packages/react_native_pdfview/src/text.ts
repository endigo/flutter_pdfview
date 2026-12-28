import type {PdfPoint, PdfRect} from './reader';

export type PdfTextPage = {text: string; boxes: readonly number[]};
export type PdfSelection = {page: number; start: number; end: number; text: string; rects: PdfRect[]};
export type PdfSearchResult = {matches: readonly PdfSelection[]; current: number; truncated: boolean};
export type PdfSearchOptions = {caseSensitive?: boolean};

const special: Record<string, string> = {'ß': 'ss', 'ẞ': 'ss', 'ς': 'σ'};
const ligatures: Record<string, string> = {
  'ﬀ': 'ff', 'ﬁ': 'fi', 'ﬂ': 'fl', 'ﬃ': 'ffi', 'ﬄ': 'ffl',
  'ﬅ': 'st', 'ﬆ': 'st',
};

function fold(text: string, sensitive: boolean) {
  const starts: number[] = [];
  const ends: number[] = [];
  let folded = '';
  let offset = 0;
  let space = false;
  for (const character of text) {
    const next = offset + character.length;
    const white = /\s/.test(character);
    if (white && space) ends[ends.length - 1] = next;
    else {
      const value = white ? ' ' : ligatures[character] ??
        (sensitive ? character : special[character] ?? character.toLowerCase());
      folded += value;
      for (let i = 0; i < value.length; i++) {
        starts.push(offset);
        ends.push(next);
      }
    }
    space = white;
    offset = next;
  }
  return {folded, starts, ends};
}

function range(page: number, data: PdfTextPage, start: number, end: number): PdfSelection {
  const rects: PdfRect[] = [];
  const {boxes, text} = data;
  for (let i = start; i < end; i++) {
    const left = boxes[4 * i];
    const top = boxes[4 * i + 1];
    const right = boxes[4 * i + 2];
    const bottom = boxes[4 * i + 3];
    if (!(right > left && bottom > top)) continue;
    const prev = rects[rects.length - 1];
    const height = bottom - top;
    if (prev && Math.min(prev[3], bottom) - Math.max(prev[1], top) > height * 0.5 &&
      Math.max(left - prev[2], prev[0] - right) < height) {
      rects[rects.length - 1] = [Math.min(left, prev[0]), Math.min(top, prev[1]),
        Math.max(right, prev[2]), Math.max(bottom, prev[3])];
    } else rects.push([left, top, right, bottom]);
  }
  return {page, start, end, text: text.slice(start, end), rects};
}

export async function findMatches(
  count: number, query: string, options: PdfSearchOptions,
  load: (page: number) => Promise<PdfTextPage>, check: () => void,
): Promise<PdfSearchResult> {
  const sensitive = options.caseSensitive ?? false;
  const needle = fold(query, sensitive).folded;
  const matches: PdfSelection[] = [];
  let units = 8 << 20;
  let rectangles = 250000;
  let truncated = false;
  pages: for (let page = 0; needle && page < count; page++) {
    check();
    const data = await load(page);
    check();
    const {folded, starts, ends} = fold(data.text, sensitive);
    let from = 0;
    while (from < folded.length) {
      const i = folded.indexOf(needle, from);
      if (i < 0) break;
      from = i + needle.length;
      const start = starts[i];
      const end = ends[from - 1];
      while (from < starts.length && starts[from] < end) from++;
      const match = range(page, data, start, end);
      units -= end - start;
      rectangles -= Math.max(1, match.rects.length);
      if (units < 0 || rectangles < 0) {
        truncated = true;
        break pages;
      }
      matches.push(match);
    }
  }
  return {matches, current: matches.length ? 0 : -1, truncated};
}

export function advance(result: PdfSearchResult, step: number): PdfSearchResult {
  const n = result.matches.length;
  return n ? {...result, current: (result.current + step + n) % n} : result;
}

export function selectAt(data: PdfTextPage, point: PdfPoint, action: string, previous?: PdfSelection) {
  const {text, boxes} = data;
  let nearest = -1;
  let distance = Infinity;
  for (let i = 0; i < text.length; i++) {
    const [left, top, right, bottom] = boxes.slice(i * 4, i * 4 + 4);
    if (!(right > left && bottom > top)) continue;
    const dx = Math.max(0, left - point.x, point.x - right);
    const dy = Math.max(0, top - point.y, point.y - bottom);
    const d = dx * dx + dy * dy;
    if (d < distance && (action !== 'word' || d < (bottom - top) ** 2 / 4)) {
      nearest = i;
      distance = d;
    }
  }
  if (nearest < 0) return;
  let start = nearest;
  let end = nearest + 1;
  if (action === 'word') {
    if (/\s/.test(text[start])) return;
    while (start > 0 && !/\s/.test(text[start - 1])) start--;
    while (end < text.length && !/\s/.test(text[end])) end++;
  } else if (previous?.page === point.page) {
    if (action === 'start') {
      end = previous.end;
      start = Math.min(start, end - 1);
    } else {
      start = previous.start;
      end = Math.max(end, start + 1);
    }
  } else return;
  if (start && /[\uDC00-\uDFFF]/.test(text[start])) start--;
  if (end < text.length && /[\uDC00-\uDFFF]/.test(text[end])) end++;
  return range(point.page, data, start, end);
}
