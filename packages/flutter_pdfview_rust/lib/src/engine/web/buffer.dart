import 'dart:js_interop';
import 'dart:typed_data';

extension on JSArrayBuffer {
  @JS('transfer')
  external JSFunction? get transferFunction;
  external JSArrayBuffer transfer(int length);
}

/// Discards a private buffer once the consumer has copied it.
void releaseBuffer(Uint8List bytes) {
  if (bytes.offsetInBytes != 0 || bytes.lengthInBytes != bytes.buffer.lengthInBytes) return;
  final buffer = bytes.buffer.toJS;
  if (buffer.transferFunction == null) return;
  try {
    buffer.transfer(0);
  } on Object {
    // Some hosts, including WebAssembly, reserve the right to detach their buffers.
  }
}
