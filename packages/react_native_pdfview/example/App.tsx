import React, {useRef, useState} from 'react';
import {
  ActivityIndicator, Alert, Pressable, StatusBar, StyleSheet, Text, View,
} from 'react-native';
import {SafeAreaProvider, SafeAreaView} from 'react-native-safe-area-context';
import {PdfView, getPageText, type PdfViewRef} from 'react-native-pdfview';

const documents = [
  {tab: 'Text', title: 'Searchable text', source: 'asset:///demo-text.pdf'},
  {tab: 'Guide', title: 'Reading guide', source: 'asset:///demo.pdf'},
  {
    tab: 'Online',
    title: 'Document outline',
    source: 'https://raw.githubusercontent.com/endigo/flutter_pdfview/d9fbdfb7b566efcf27ebe71900d79df99acec905/packages/flutter_pdfview/example/assets/demo-outline.pdf',
  },
];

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
  const [reading, setReading] = useState(false);

  async function showText() {
    setReading(true);
    try {
      const text = await getPageText(document.source, page);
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
          page={0}
          spacing={12}
          minZoom={1}
          maxZoom={6}
          backgroundColor="#d8deda"
          onLoad={e => setCount(e.pageCount)}
          onPageChanged={e => {setPage(e.page); setTap('');}}
          onTap={e => setTap(`Page ${e.page + 1}  ·  ${e.x.toFixed(1)}, ${e.y.toFixed(1)} pt`)}
          onError={e => setError(`${e.message} (${e.code})`)}
        />
        {!count && !error && <ActivityIndicator style={StyleSheet.absoluteFill} color="#156552" />}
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
        {tap || 'Tap for coordinates  ·  Double tap to zoom'}
      </Text>
      <View style={s.actions}>
        <Button label="Prev" disabled={page === 0} press={() => view.current?.setPage(page - 1)} />
        <Button label="Next" disabled={page + 1 >= count} press={() => view.current?.setPage(page + 1)} />
        <Button label="1×" press={() => view.current?.setZoom(1)} />
        <Button label="3×" press={() => view.current?.setZoom(3)} />
        <Button label={reading ? '…' : 'Text'} disabled={!count || reading} press={showText} />
      </View>
    </>
  );
}

export default function App() {
  const [selected, select] = useState(0);
  return (
    <SafeAreaProvider>
      <StatusBar barStyle="dark-content" />
      <SafeAreaView style={s.page}>
        <View style={s.tabs}>
          {documents.map(({tab}, i) => (
            <Pressable
              key={tab}
              testID={`tab-${tab}`}
              accessibilityRole="tab"
              accessibilityState={{selected: selected === i}}
              style={[s.tab, selected === i && s.selected]}
              onPress={() => select(i)}>
              <Text style={[s.tabText, selected === i && s.light]}>{tab}</Text>
            </Pressable>
          ))}
        </View>
        <Reader key={selected} document={documents[selected]} />
      </SafeAreaView>
    </SafeAreaProvider>
  );
}

const s = StyleSheet.create({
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
