import {useCallback, useLayoutEffect, useMemo, useRef, useState} from 'react';
import {failure, type PdfError, type PdfPoint} from './reader';
import {
  advance, findMatches, selectAt, type PdfSearchOptions, type PdfSearchResult,
  type PdfSelection, type PdfTextPage,
} from './text';

const empty: PdfSearchResult = {matches: [], current: -1, truncated: false};

export interface TextProps {
  enableSelection?: boolean;
  enableCopy?: boolean;
  onTextSelectionChanged?: (selection: PdfSelection | null) => void;
  onSearchResultChanged?: (result: PdfSearchResult) => void;
}

export interface TextMethods {
  getPageText(page: number): Promise<PdfTextPage>;
  searchText(query: string, options?: PdfSearchOptions): Promise<PdfSearchResult>;
  nextMatch(): PdfSearchResult;
  previousMatch(): PdfSearchResult;
  clearSearch(): void;
  clearSelection(): void;
  copySelection(): boolean;
}

type TextOptions = TextProps & {
  load: (page: number) => Promise<PdfTextPage>;
  show: (where: PdfPoint) => void;
  copy: (text: string) => void;
  onError?: (error: PdfError) => void;
};

export function useText(options: TextOptions, version: number) {
  const latest = useRef(options);
  useLayoutEffect(() => { latest.current = options; });
  const count = useRef(0);
  const documentVersion = useRef(version);
  const pending = useRef({search: 0, selection: 0}).current;
  const data = useRef<PdfTextPage | undefined>(undefined);
  const selected = useRef<PdfSelection | undefined>(undefined);
  const result = useRef(empty);
  const [search, setSearch] = useState(empty);
  const [selection, setSelection] = useState<PdfSelection>();

  useLayoutEffect(() => () => { pending.search++; pending.selection++; }, [version, pending]);

  useLayoutEffect(() => {
    if (documentVersion.current === version) return;
    documentVersion.current = version;
    count.current = 0;
    const hadSearch = result.current.matches.length > 0 || result.current.truncated;
    const hadSelection = selected.current != null;
    result.current = empty;
    data.current = selected.current = undefined;
    setSearch(empty);
    setSelection(undefined);
    if (hadSearch) latest.current.onSearchResultChanged?.(empty);
    if (hadSelection) latest.current.onTextSelectionChanged?.(null);
  }, [version]);

  const select = useCallback((value?: PdfSelection) => {
    selected.current = value;
    setSelection(value);
    latest.current.onTextSelectionChanged?.(value ?? null);
  }, []);

  const methods = useMemo<TextMethods>(() => {
    function show(next: PdfSearchResult) {
      result.current = next;
      setSearch(next);
      const active = next.matches[next.current];
      if (active) {
        const [left, top, right] = active.rects[0] ?? [0, 0, 0];
        latest.current.show({page: active.page, x: (left + right) / 2, y: Math.max(0, top - 32)});
      }
      latest.current.onSearchResultChanged?.(next);
      return next;
    }

    return {
      getPageText: page => latest.current.load(page),
      async searchText(query, settings = {}) {
        if (!count.current) throw failure('notReady', 'No open PDF');
        const id = ++pending.search;
        const check = () => {
          if (pending.search !== id) throw failure('cancelled', 'Search replaced');
        };
        const found = await findMatches(count.current, query, settings, latest.current.load, check);
        check();
        return show(found);
      },
      nextMatch: () => show(advance(result.current, 1)),
      previousMatch: () => show(advance(result.current, -1)),
      clearSearch() {
        pending.search++;
        show(empty);
      },
      clearSelection() {
        pending.selection++;
        data.current = undefined;
        if (selected.current) select();
      },
      copySelection() {
        if (!selected.current || latest.current.enableCopy === false) return false;
        latest.current.copy(selected.current.text);
        return true;
      },
    };
  }, [select, pending]);

  useLayoutEffect(() => {
    if (options.enableSelection === false) methods.clearSelection();
  }, [methods, options.enableSelection]);

  async function gesture(event: PdfPoint & {action: string}) {
    if (event.action === 'copy') return methods.copySelection();
    if (options.enableSelection === false) return;
    const id = ++pending.selection;
    try {
      if (event.action === 'word') {
        const page = await options.load(event.page);
        if (id !== pending.selection) return;
        data.current = page;
      }
      if (!data.current) return;
      const next = selectAt(data.current, event, event.action, selected.current);
      if (next || event.action === 'word') select(next);
    } catch (error) {
      if (id === pending.selection) options.onError?.(error as PdfError);
    }
  }

  const highlights = useMemo(() => JSON.stringify(search.matches.flatMap((match, index) =>
    match.rects.map(rect => [match.page, index, ...rect]))), [search.matches]);
  const handles = useMemo(() => selection ?
    JSON.stringify({page: selection.page, rects: selection.rects, copy: options.enableCopy !== false}) : '',
  [selection, options.enableCopy]);
  return {count, methods, gesture, highlights, handles, current: search.current};
}
