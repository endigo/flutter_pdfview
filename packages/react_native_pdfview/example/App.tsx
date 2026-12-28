import {toByteArray} from 'base64-js';
import React, {useEffect, useRef, useState} from 'react';
import {
  ActivityIndicator, Alert, Platform, Pressable, ScrollView, StatusBar, StyleSheet, Text, TextInput, View,
} from 'react-native';
import {sample} from './sample';
import {SafeAreaProvider, SafeAreaView} from 'react-native-safe-area-context';
import {PdfView, getPageText, type PdfOutline, type PdfSource, type PdfViewProps, type PdfViewRef} from 'react-native-pdfview';

const outlineSource = 'asset:///demo-outline.pdf';
type Demo = {tab: string; title: string; source: PdfSource; options?: Partial<PdfViewProps>; hint?: string};
const documents: Demo[] = [
  {tab: 'Text', title: 'Searchable text', source: 'asset:///demo-text.pdf'},
  {tab: 'Guide', title: 'Reading guide', source: 'asset:///demo.pdf'},
  {
    tab: 'Online',
    title: 'Document outline',
    source: {cache: true, headers: {Accept: 'application/pdf'},
      uri: 'https://raw.githubusercontent.com/endigo/flutter_pdfview/d9fbdfb7b566efcf27ebe71900d79df99acec905/packages/flutter_pdfview/example/assets/demo-outline.pdf'},
  },
  {tab: 'Links', title: 'Document links', source: outlineSource, hint: 'Tap a blue link. Web links ask permission.'},
  {tab: 'Outline', title: 'Table of contents', source: outlineSource},
  {tab: 'Scroll', title: 'Horizontal scroll', source: outlineSource, options: {horizontal: true, spacing: 22}},
  {tab: 'Paging', title: 'One page at a time', source: outlineSource,
    options: {horizontal: true, enablePaging: true, fitPolicy: 'page', initialPage: 2}, hint: 'Starts at page 3. Swipe either way.'},
  {tab: 'RTL', title: 'Right to left', source: 'asset:///demo-rtl.pdf',
    options: {horizontal: true, enablePaging: true, fitPolicy: 'page', rtl: true}, hint: 'Swipe right to turn the page.'},
  {tab: 'Fit', title: 'Fit and spacing', source: outlineSource, options: {initialPage: 3}},
  {tab: 'Zoom', title: 'Zoom limits', source: 'asset:///demo.pdf',
    options: {minZoom: 0.75, maxZoom: 2}, hint: 'Pinch or double tap. Zoom range 0.75–2×.'},
  {tab: 'Password', title: 'Password retry', source: {asset: 'demo-protected.pdf'}},
  {tab: 'Bytes', title: 'PDF from bytes', source: {bytes: toByteArray(sample)}},
  {tab: 'Base64', title: 'PDF from base64', source: {base64: sample}},
  {tab: 'Asset', title: 'Bundled asset', source: {asset: 'demo-outline.pdf'}},
  ...(Platform.OS === 'android' ? [{tab: 'Content', title: 'Content URI', source: 'content://dev.fpvtest.rnpdf.documents/samples/demo-text.pdf'}] : []),
  {tab: 'Cache', title: 'Network and cache', source: {cache: true, headers: {Accept: 'application/pdf'},
    uri: 'https://raw.githubusercontent.com/endigo/flutter_pdfview/d9fbdfb7b566efcf27ebe71900d79df99acec905/packages/flutter_pdfview/example/assets/demo.pdf'}},
  {tab: 'Stress', title: 'Open and close', source: outlineSource},
];

function contents(items: PdfOutline[], depth = 0): Array<{item: PdfOutline; depth: number}> {
  return items.flatMap(item => [{item, depth}, ...contents(item.children ?? [], depth + 1)]);
}

function Button({label, press, disabled = false}: {
  label: string;
  press: () => void;
  disabled?: boolean;
}) {
  return (
    <Pressable
      testID={`action-${label}`}
      accessibilityRole="button"
      disabled={disabled}
      onPress={press}
      style={({pressed}) => [s.button, pressed && s.pressed, disabled && s.disabled]}>
      <Text style={s.action}>{label}</Text>
    </Pressable>
  );
}

function Reader({document}: {document: (typeof documents)[number]}) {
  const view = useRef<PdfViewRef>(null);
  const [page, setPage] = useState(0);
  const [count, setCount] = useState(0);
  const [tap, setTap] = useState('');
  const [error, setError] = useState('');
  const [attempt, setAttempt] = useState(0);
  const [locked, setLocked] = useState('');
  const [password, setPassword] = useState('');
  const [progress, setProgress] = useState('');
  const [outline, setOutline] = useState<PdfOutline[]>([]);
  const [fit, setFit] = useState<PdfViewProps['fitPolicy']>('width');
  const [gap, setGap] = useState(12);
  const [reading, setReading] = useState(false);

  async function showText() {
    setReading(true);
    try {
      const text = await getPageText(document.source, page, password || undefined);
      Alert.alert(`Page ${page + 1}`, text.trim() || 'No text on this page.');
    } catch (err) {
      Alert.alert('Text unavailable', String(err));
    } finally {
      setReading(false);
    }
  }

  return (
    <>
      <View style={s.heading}>
        <Text numberOfLines={1} style={s.title}>{document.title}</Text>
        <Text testID="count" style={s.count}>{count ? `${page + 1} / ${count}` : '…'}</Text>
      </View>
      <View style={s.paper}>
        <PdfView
          testID="pdf"
          key={attempt}
          ref={view}
          style={s.fill}
          source={document.source}
          fitPolicy={fit}
          spacing={gap}
          minZoom={1}
          maxZoom={6}
          backgroundColor="#d8deda"
          {...document.options}
          onLoadProgress={e => setProgress(`${e.status} · ${e.loaded.toLocaleString()} bytes`)}
          onPasswordRequired={e => setLocked(e.incorrect ? 'Incorrect password. Try again.' : 'Enter the document password')}
          onPressLink={link => {
            if (!link.uri) return true;
            const uri = link.uri;
            return new Promise<boolean>(resolve => Alert.alert('Open in browser?', uri, [
              {text: 'Stay here', onPress: () => {setTap('Web link stopped'); resolve(false);}},
              {text: 'Open', onPress: () => resolve(true)},
            ]));
          }}
          onLoad={e => {
            setLocked('');
            setCount(e.pageCount);
            if (document.tab === 'Outline') void view.current?.getOutline().then(setOutline);
          }}
          onPageChanged={e => {setPage(e.page); setTap('');}}
          onTap={e => setTap(`Page ${e.page + 1}  ·  ${e.x.toFixed(1)}, ${e.y.toFixed(1)} pt`)}
          onError={e => setError(`${e.message} (${e.code})`)}
        />
        {!!locked && (
          <View style={s.failure}>
            <Text style={s.title}>{locked}</Text>
            <Text style={s.hint}>The sample password is hunter2</Text>
            <TextInput style={s.field} testID="password" secureTextEntry placeholder="Password"
              value={password} onChangeText={setPassword} onSubmitEditing={() => view.current?.unlock(password)} />
            <View style={s.actions}>
              <Button label="Try wrong" press={() => {setPassword('wrong'); view.current?.unlock('wrong');}} />
              <Button label="Use sample" press={() => {setPassword('hunter2'); view.current?.unlock('hunter2');}} />
              <Button label="Unlock" press={() => view.current?.unlock(password)} />
            </View>
          </View>
        )}
        {!!outline.length && (
          <ScrollView style={s.menu}>
            {contents(outline).map(({item, depth}, index) => (
              <Pressable key={index} testID={`outline-${index}`} style={s.row}
                disabled={item.page == null && !item.uri}
                onPress={() => {setOutline([]); void view.current?.followLink(item);}}>
                <Text style={[s.action, {paddingLeft: depth * 20}]}>{item.title}</Text>
                <Text style={s.count}>{item.page == null ? '' : item.page + 1}</Text>
              </Pressable>
            ))}
          </ScrollView>
        )}
        {!count && !error && !locked && <ActivityIndicator style={StyleSheet.absoluteFill} color="#156552" />}
        {!!error && (
          <View style={s.failure}>
            <Text testID="error" style={s.message}>{error}</Text>
            <Button label="Try again" press={() => {
              setCount(0);
              setError('');
              setAttempt(attempt + 1);
            }} />
          </View>
        )}
      </View>
      <Text testID="hint" style={s.hint} numberOfLines={1}>
        {tap || progress || document.hint || 'Tap for coordinates  ·  Double tap to zoom'}
      </Text>
      {document.tab === 'Cache' && (
        <Button label="Check server" press={() => {setError(''); setCount(0); setProgress('Checking…'); setAttempt(attempt + 1);}} />
      )}
      {document.tab === 'Fit' && (
        <View style={s.actions}>
          {(['width', 'height', 'page'] as const).map(mode =>
            <Button key={mode} label={mode} press={() => {setFit(mode); setTap('Fit ' + mode);}} />)}
          <Button label={`Gap ${gap}`} press={() => setGap(gap === 12 ? 36 : 12)} />
        </View>
      )}
      <View style={s.actions}>
        <Button label="Prev" disabled={page === 0} press={() => view.current?.setPage(page - 1)} />
        <Button label="Next" disabled={page + 1 >= count} press={() => view.current?.setPage(page + 1)} />
        <Button label="1×" press={() => view.current?.setZoom(1)} />
        <Button label="3×" press={() => view.current?.setZoom(3)} />
        {document.tab === 'Outline' ? (
          <Button label="List" press={() => void view.current?.getOutline().then(setOutline)} />
        ) : <Button label={reading ? '…' : 'Text'} disabled={!count || reading} press={showText} />}
      </View>
    </>
  );
}

function Stress() {
  const [step, setStep] = useState(0);
  const loaded = useRef(0);
  const errors = useRef(0);
  useEffect(() => {
    const timer = setInterval(() => setStep(value => {
      if (value === 899) clearInterval(timer);
      return value + 1;
    }), 65);
    return () => clearInterval(timer);
  }, []);
  return (
    <View style={s.fill}>
      <View style={s.heading}>
        <Text style={s.title}>Open, replace, close</Text>
        <Text testID="cycles" style={s.count}>{Math.floor(step / 3)} / 300</Text>
      </View>
      {step < 900 && step % 3 < 2 ? (
        <PdfView style={s.fill} source={step % 3 === 0 ? outlineSource : 'asset:///demo.pdf'}
          onLoad={() => loaded.current++} onError={() => errors.current++} />
      ) : <View style={s.fill} />}
      <Text testID="stress-result" style={s.hint}>{loaded.current} loads · {errors.current} errors</Text>
    </View>
  );
}

export default function App() {
  const [selected, select] = useState(0);
  const tabs = [...documents.slice(0, 3).map(d => d.tab), 'More'];
  return (
    <SafeAreaProvider>
      <StatusBar barStyle="dark-content" />
      <SafeAreaView style={s.page}>
        <View style={s.tabs}>
          {tabs.map((tab, i) => (
            <Pressable
              key={tab}
              testID={`tab-${tab}`}
              accessibilityRole="tab"
              accessibilityState={{selected: selected === i || (i === 3 && selected >= 3)}}
              style={[s.tab, (selected === i || (i === 3 && (selected < 0 || selected >= 3))) && s.selected]}
              onPress={() => select(i === 3 ? -1 : i)}>
              <Text style={[s.tabText, (selected === i || (i === 3 && (selected < 0 || selected >= 3))) && s.light]}>{tab}</Text>
            </Pressable>
          ))}
        </View>
        {selected < 0 ? (
          <ScrollView contentContainerStyle={s.list}>
            <Text style={s.menuTitle}>Reader features</Text>
            {documents.slice(3).map(({title, tab}, i) => (
              <Pressable key={tab} testID={`demo-${tab}`} style={s.row} onPress={() => select(i + 3)}>
                <Text style={s.action}>{title}</Text><Text style={s.action}>›</Text>
              </Pressable>
            ))}
          </ScrollView>
        ) : documents[selected].tab === 'Stress' ? <Stress /> : <Reader key={selected} document={documents[selected]} />}
      </SafeAreaView>
    </SafeAreaProvider>
  );
}

const s = StyleSheet.create({
  field: {fontSize: 17, color: '#182e25', borderWidth: 1, borderColor: '#bdd0c5',
    borderRadius: 8, padding: 12, width: '85%', marginTop: 20},
  list: {padding: 20},
  menuTitle: {fontWeight: '700', fontSize: 24, marginBottom: 8, color: '#182e25'},
  menu: {...StyleSheet.absoluteFill, backgroundColor: '#f7f8f5', paddingHorizontal: 18},
  row: {flexDirection: 'row', justifyContent: 'space-between', paddingVertical: 14,
    borderBottomWidth: StyleSheet.hairlineWidth, borderColor: '#bdd0c5'},
  page: {flex: 1, backgroundColor: '#f7f8f5'},
  fill: {flex: 1},
  tabs: {flexDirection: 'row', padding: 4, marginHorizontal: 16, marginTop: 8, borderRadius: 12, backgroundColor: '#e7ece7'},
  tab: {flex: 1, alignItems: 'center', paddingVertical: 10, borderRadius: 9},
  tabText: {fontSize: 14, fontWeight: '600', color: '#44584e'},
  selected: {backgroundColor: '#185746'},
  light: {color: '#fff'},
  heading: {flexDirection: 'row', alignItems: 'center', paddingHorizontal: 18, paddingVertical: 13},
  title: {flex: 1, fontSize: 20, fontWeight: '700', color: '#182e25'},
  count: {fontSize: 14, color: '#52635c', fontVariant: ['tabular-nums']},
  paper: {flex: 1, backgroundColor: '#d8deda'},
  failure: {...StyleSheet.absoluteFill, backgroundColor: '#f7f8f5', justifyContent: 'center', alignItems: 'center', padding: 24, gap: 12},
  message: {textAlign: 'center', color: '#923519'},
  hint: {fontSize: 13, textAlign: 'center', color: '#53645c', marginTop: 10},
  actions: {flexDirection: 'row', alignItems: 'center', justifyContent: 'space-evenly', paddingVertical: 6},
  button: {minHeight: 44, minWidth: 46, alignItems: 'center', justifyContent: 'center', borderRadius: 8, paddingHorizontal: 8},
  action: {fontSize: 16, fontWeight: '600', color: '#135541'},
  pressed: {backgroundColor: '#dfe8df'},
  disabled: {opacity: 0.35},
});
