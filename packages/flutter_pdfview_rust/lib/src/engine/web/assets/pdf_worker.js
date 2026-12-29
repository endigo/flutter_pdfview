// Web Worker hosting the flutter_pdfview_engine WebAssembly module.
//
// Runs off the UI thread with no SharedArrayBuffer (no COOP/COEP required).
// The module has no imports and exports `memory` plus the fpv_* C ABI.
// Every call that allocates can grow linear memory and detach prior TypedArray
// views, so memory views are always re-created after every wasm call.
'use strict';

// Bump with _workerProtocolVersion in Dart when messages change incompatibly.
const WORKER_PROTOCOL_VERSION = 1;
const EXPECTED_ABI_VERSION = 5;
const ERR_INVALID = -1;
const ERR_ARGUMENT = -5;
const ERR_INTERNAL = -100;
const MAX_RENDER_DIM = 8192;

const REQUIRED_EXPORTS = [
  'fpv_abi_version',
  'fpv_alloc',
  'fpv_free',
  'fpv_open_buffer',
  'fpv_offer_fonts',
  'fpv_add_font',
  'fpv_missing_fonts',
  'fpv_refresh_fonts',
  'fpv_close',
  'fpv_page_count',
  'fpv_page_sizes',
  'fpv_render',
  'fpv_page_text',
  'fpv_page_links',
  'fpv_outline',
];

const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder('utf-8', { fatal: false });

const documents = new Set();
let compiled = null;
let exports = null;
let memory = null;
let dead = false;

function u8() {
  return new Uint8Array(memory.buffer);
}

function dv() {
  return new DataView(memory.buffer);
}

function alloc(len) {
  const ptr = exports.fpv_alloc(len) >>> 0;
  if (len > 0 && ptr === 0) {
    throw new RangeError('fpv_alloc returned null for ' + len + ' bytes');
  }
  return ptr;
}

function free(ptr, len) {
  if (ptr !== 0 && len > 0) {
    exports.fpv_free(ptr, len);
  }
}

function isWasmMagic(bytes) {
  return (
    bytes.byteLength >= 4 &&
    bytes[0] === 0x00 &&
    bytes[1] === 0x61 &&
    bytes[2] === 0x73 &&
    bytes[3] === 0x6d
  );
}

async function handleInit(msg) {
  const wasmUrl = msg.wasmUrl;
  let response;
  try {
    response = await fetch(wasmUrl);
  } catch (err) {
    return {
      id: msg.id,
      ok: false,
      errorCode: 'unavailable',
      message:
        'Failed to fetch PDF WebAssembly engine from ' +
        wasmUrl +
        ': ' +
        (err && err.message ? err.message : String(err)) +
        '. If building from source, run packages/flutter_pdfview_rust/tool/build_wasm.sh.',
    };
  }

  if (!response.ok) {
    return {
      id: msg.id,
      ok: false,
      errorCode: 'unavailable',
      message:
        'PDF WebAssembly engine not found at ' +
        wasmUrl +
        ' (HTTP ' +
        response.status +
        '). Run packages/flutter_pdfview_rust/tool/build_wasm.sh to build it.',
    };
  }

  let result;
  const contentType = (response.headers.get('content-type') || '').toLowerCase();
  try {
    if (
      contentType.includes('application/wasm') &&
      typeof WebAssembly.instantiateStreaming === 'function'
    ) {
      result = await WebAssembly.instantiateStreaming(response, {});
    } else {
      const buffer = await response.arrayBuffer();
      const head = new Uint8Array(buffer, 0, Math.min(4, buffer.byteLength));
      if (!isWasmMagic(head)) {
        return {
          id: msg.id,
          ok: false,
          errorCode: 'unavailable',
          message:
            'Resource at ' +
            wasmUrl +
            ' is not a valid WebAssembly binary (missing \\0asm header; ' +
            'the server may have returned an HTML fallback). ' +
            'Run packages/flutter_pdfview_rust/tool/build_wasm.sh to build it.',
        };
      }
      result = await WebAssembly.instantiate(buffer, {});
    }
  } catch (err) {
    return {
      id: msg.id,
      ok: false,
      errorCode: 'unavailable',
      message:
        'Failed to compile or instantiate PDF WebAssembly engine from ' +
        wasmUrl +
        ': ' +
        (err && err.message ? err.message : String(err)),
    };
  }

  const instExports = result.instance.exports;
  if (!(instExports.memory instanceof WebAssembly.Memory)) {
    return {
      id: msg.id,
      ok: false,
      errorCode: 'unavailable',
      message: 'PDF WebAssembly module does not export linear memory.',
    };
  }
  for (const name of REQUIRED_EXPORTS) {
    if (typeof instExports[name] !== 'function') {
      return {
        id: msg.id,
        ok: false,
        errorCode: 'unavailable',
        message: 'PDF WebAssembly module is missing required export "' + name + '".',
      };
    }
  }

  const abiVersion = instExports.fpv_abi_version() >>> 0;
  if (abiVersion !== EXPECTED_ABI_VERSION) {
    return {
      id: msg.id,
      ok: false,
      errorCode: 'unavailable',
      message:
        'PDF WebAssembly ABI version mismatch: got ' +
        abiVersion +
        ', expected ' +
        EXPECTED_ABI_VERSION +
        '.',
    };
  }

  compiled = result.module;
  exports = instExports;
  memory = instExports.memory;
  dead = false;
  return { id: msg.id, ok: true, protocolVersion: WORKER_PROTOCOL_VERSION, returnsInput: true };
}

function handleOpen(msg) {
  const bytes = new Uint8Array(msg.data);
  const dataAllocLen = bytes.byteLength;
  if (!dataAllocLen) return { reply: { id: msg.id, ok: false, abiError: -1 } };
  if (dataAllocLen > 512 * 1024 * 1024) {
    return { reply: { id: msg.id, ok: false, abiError: -6, message: 'PDF exceeds 512 MiB.' } };
  }
  const dataPtr = exports.fpv_alloc(dataAllocLen) >>> 0;
  if (!dataPtr) {
    return { reply: { id: msg.id, ok: false, abiError: -100, message: 'Cannot allocate PDF buffer.' } };
  }

  let pwPtr = 0;
  let pwLen = 0;
  let pwAllocLen = 0;
  let handle = 0;

  try {
    u8().set(bytes, dataPtr);

    if (msg.password !== null && msg.password !== undefined) {
      const pwBytes = textEncoder.encode(msg.password);
      pwLen = pwBytes.byteLength;
      // Non-null pointer distinguishes an explicit empty password "" from null.
      pwAllocLen = Math.max(1, pwLen);
      pwPtr = alloc(pwAllocLen);
      if (pwLen > 0) {
        u8().set(pwBytes, pwPtr);
      }
    }

    exports.fpv_offer_fonts(msg.fonts >>> 0);
    handle = exports.fpv_open_buffer(dataPtr, bytes.byteLength, pwPtr, pwLen) | 0;
  } finally {
    free(pwPtr, pwAllocLen);
    free(dataPtr, dataAllocLen);
  }

  if (handle <= 0) {
    return { reply: { id: msg.id, ok: false, abiError: handle } };
  }

  const pageCount = exports.fpv_page_count(handle) | 0;
  if (pageCount < 0) {
    exports.fpv_close(handle);
    return { reply: { id: msg.id, ok: false, abiError: pageCount } };
  }

  if (pageCount === 0) {
    const empty = new Float32Array(0);
    return {
      reply: { id: msg.id, ok: true, doc: handle, pageSizes: empty.buffer },
      transfer: [empty.buffer],
    };
  }

  const floatCount = pageCount * 2;
  const byteLen = floatCount * 4;
  // Allocate 4 extra bytes so we can pass a 4-byte-aligned float* even if the
  // underlying byte allocator returns an unaligned address.
  const rawPtr = alloc(byteLen + 4);
  const alignedPtr = (rawPtr + 3) & ~3;
  try {
    const written = exports.fpv_page_sizes(handle, alignedPtr, floatCount) | 0;
    if (written < 0) {
      exports.fpv_close(handle);
      return { reply: { id: msg.id, ok: false, abiError: written } };
    }
    const view = dv();
    const sizes = new Float32Array(written);
    for (let i = 0; i < written; i++) {
      sizes[i] = view.getFloat32(alignedPtr + i * 4, true);
    }
    return {
      reply: {
        id: msg.id,
        ok: true,
        doc: handle,
        pageSizes: sizes.buffer,
        missingFonts: Math.max(0, exports.fpv_missing_fonts(handle)),
      },
      transfer: [sizes.buffer],
    };
  } finally {
    free(rawPtr, byteLen + 4);
  }
}

function addFont(instance, bytes, scripts) {
  const ptr = instance.fpv_alloc(bytes.byteLength) >>> 0;
  if (!ptr) return ERR_INTERNAL;
  try {
    new Uint8Array(instance.memory.buffer).set(bytes, ptr);
    return instance.fpv_add_font(ptr, bytes.byteLength, scripts) | 0;
  } finally {
    instance.fpv_free(ptr, bytes.byteLength);
  }
}

function handleAddFont(msg) {
  const bytes = new Uint8Array(msg.data);
  const scripts = msg.fonts >>> 0;
  // A damaged font can trap, which would take every open document with it.
  let result;
  try {
    result = addFont(new WebAssembly.Instance(compiled).exports, bytes, scripts);
  } catch (err) {
    result = ERR_INVALID;
  }
  if (result > 0) result = addFont(exports, bytes, scripts);
  return { reply: result > 0 ? { id: msg.id, ok: true } : { id: msg.id, ok: false, abiError: result } };
}

function handleRefreshFonts(msg) {
  const missing = exports.fpv_refresh_fonts(msg.doc | 0) | 0;
  return {
    reply:
      missing < 0
        ? { id: msg.id, ok: false, abiError: missing }
        : { id: msg.id, ok: true, missingFonts: missing },
  };
}

function handleClose(msg) {
  exports.fpv_close(msg.doc | 0);
  return { reply: { id: msg.id, ok: true } };
}

// Multiplies opaque RGBA pixels with a 0xAARRGGBB color, like ffi/tint.dart.
function tintPixels(pixels, tint) {
  const channels = [16, 8, 0].map((shift) => {
    const factor = ((tint >>> shift) & 255) / 255;
    return Uint8Array.from({ length: 256 }, (_, value) => Math.round(value * factor));
  });
  for (let i = 0; i < pixels.length; i += 4) {
    pixels[i] = channels[0][pixels[i]];
    pixels[i + 1] = channels[1][pixels[i + 1]];
    pixels[i + 2] = channels[2][pixels[i + 2]];
  }
}

function renderAllocationError(id, bytes) {
  return {
    reply: {
      id, ok: false, abiError: -100,
      message: 'Cannot allocate render output (' + bytes + ' bytes). Try a smaller region.',
    },
  };
}

function handleRender(msg) {
  const width = msg.width | 0;
  const height = msg.height | 0;
  const scale = msg.scale;
  if (
    width < 1 ||
    width > MAX_RENDER_DIM ||
    height < 1 ||
    height > MAX_RENDER_DIM ||
    !Number.isFinite(scale) ||
    scale <= 0
  ) {
    return { reply: { id: msg.id, ok: false, abiError: ERR_ARGUMENT } };
  }

  const outLen = width * height * 4;
  const outPtr = exports.fpv_alloc(outLen) >>> 0;
  if (!outPtr) return renderAllocationError(msg.id, outLen);
  try {
    const rc =
      exports.fpv_render(
        msg.doc | 0,
        msg.page | 0,
        scale,
        msg.x | 0,
        msg.y | 0,
        width,
        height,
        msg.flags >>> 0,
        0,
        outPtr,
        outLen,
      ) | 0;
    if (rc < 0) {
      return { reply: { id: msg.id, ok: false, abiError: rc } };
    }
    // Copy out of linear memory into a standalone buffer so it can be
    // transferred back to the main thread with zero extra copies.
    let pixels;
    try {
      pixels = u8().slice(outPtr, outPtr + outLen);
    } catch (err) {
      if (err instanceof RangeError) return renderAllocationError(msg.id, outLen);
      throw err;
    }
    if (msg.tint) {
      tintPixels(pixels, msg.tint);
    }
    return {
      reply: { id: msg.id, ok: true, pixels: pixels.buffer },
      transfer: [pixels.buffer],
    };
  } finally {
    free(outPtr, outLen);
  }
}

function handleJsonOut(msg, fn) {
  // 12 bytes ensures room for two 4-byte-aligned u32 out-parameters.
  const rawPtr = alloc(12);
  const outPtrPtr = (rawPtr + 3) & ~3;
  const outLenPtr = outPtrPtr + 4;
  let bufPtr = 0;
  let bufLen = 0;

  try {
    const initView = dv();
    initView.setUint32(outPtrPtr, 0, true);
    initView.setUint32(outLenPtr, 0, true);

    const rc = fn(msg.doc | 0, msg.page | 0, outPtrPtr, outLenPtr) | 0;

    // Re-create view because the call allocates the output JSON buffer.
    const outView = dv();
    bufPtr = outView.getUint32(outPtrPtr, true);
    bufLen = outView.getUint32(outLenPtr, true);

    if (rc < 0) {
      return { reply: { id: msg.id, ok: false, abiError: rc } };
    }

    const json =
      bufPtr !== 0 && bufLen > 0
        ? textDecoder.decode(u8().subarray(bufPtr, bufPtr + bufLen))
        : '';
    return { reply: { id: msg.id, ok: true, json } };
  } finally {
    free(bufPtr, bufLen);
    free(rawPtr, 12);
  }
}

// Unpacks the JSON here: a full page has too many boxes to do it on the UI thread.
function handlePageText(msg) {
  const { reply } = handleJsonOut(msg, exports.fpv_page_text);
  // A tab opened before an update of the site gets this script too, and wants JSON.
  if (!reply.ok || !msg.packed) return { reply };
  const { text, boxes } = JSON.parse(reply.json);
  const edges = Float32Array.from(boxes).buffer;
  return { reply: { id: msg.id, ok: true, text, edges }, transfer: [edges] };
}

self.onmessage = async (event) => {
  const msg = event.data;
  if (!msg || typeof msg !== 'object') {
    return;
  }

  if (msg.type === 'init') {
    const reply = await handleInit(msg);
    self.postMessage(reply);
    return;
  }

  if (dead || !exports || !memory) {
    self.postMessage({
      id: msg.id,
      ok: false,
      trapped: true,
      message: 'WebAssembly instance is not alive.',
    });
    return;
  }

  try {
    let outcome;
    switch (msg.type) {
      case 'open':
        outcome = handleOpen(msg);
        if (outcome.reply.ok) documents.add(outcome.reply.doc);
        if (msg.returnInput) {
          outcome.reply.openBuffer = msg.data;
          (outcome.transfer ??= []).push(msg.data);
        }
        break;
      case 'close':
        outcome = handleClose(msg);
        documents.delete(msg.doc);
        break;
      case 'addFont':
        outcome = handleAddFont(msg);
        break;
      case 'trimMemory':
        exports.fpv_trim_memory?.(msg.doc | 0);
        outcome = { reply: { id: msg.id, ok: true } };
        break;
      case 'refreshFonts':
        outcome = handleRefreshFonts(msg);
        break;
      case 'render':
        outcome = handleRender(msg);
        break;
      case 'pageText':
        outcome = handlePageText(msg);
        break;
      case 'pageLinks':
        outcome = handleJsonOut(msg, exports.fpv_page_links);
        break;
      case 'outline':
        outcome = handleJsonOut(msg, (doc, _page, out, outLen) =>
          exports.fpv_outline(doc, out, outLen),
        );
        break;
      default:
        outcome = {
          reply: {
            id: msg.id,
            ok: false,
            abiError: ERR_ARGUMENT,
            message: 'Unknown worker command: ' + msg.type,
          },
        };
    }

    // Linear memory cannot shrink. Reuse the compiled code but release a
    // large heap as soon as no other document needs the instance.
    if (documents.size === 0 && memory.buffer.byteLength >= 128 * 1024 * 1024) {
      exports = new WebAssembly.Instance(compiled).exports;
      memory = exports.memory;
    }

    if (outcome.transfer) {
      self.postMessage(outcome.reply, outcome.transfer);
    } else {
      self.postMessage(outcome.reply);
    }
  } catch (err) {
    // A trap can leave Rust state inconsistent. Dart replaces this worker.
    dead = true;
    exports = null;
    memory = null;
    self.postMessage({
      id: msg.id,
      ok: false,
      trapped: true,
      message: err instanceof Error ? err.message : String(err),
    });
  }
};
