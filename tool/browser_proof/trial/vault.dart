// Trial vault: one Windows-encrypted file per site, over stdin/stdout. usage: dart vault.dart save|load <file>
import 'dart:ffi'; import 'dart:io'; import 'dart:typed_data';
final class Blob extends Struct { @Uint32() external int n; external Pointer<Uint8> p; }
final k = DynamicLibrary.open('kernel32.dll'), c = DynamicLibrary.open('crypt32.dll');
final alloc = k.lookupFunction<Pointer<Uint8> Function(Uint32, IntPtr), Pointer<Uint8> Function(int, int)>('LocalAlloc');
final free = k.lookupFunction<Pointer<Uint8> Function(Pointer<Uint8>), Pointer<Uint8> Function(Pointer<Uint8>)>('LocalFree');
typedef N = Int32 Function(Pointer<Blob>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<Blob>); typedef D = int Function(Pointer<Blob>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, int, Pointer<Blob>);
final protect = c.lookupFunction<N, D>('CryptProtectData'), unprotect = c.lookupFunction<N, D>('CryptUnprotectData');
Uint8List? go(D f, List<int> data) { final i = alloc(0x40, 16).cast<Blob>(), o = alloc(0x40, 16).cast<Blob>(); final p = alloc(0x40, data.isEmpty ? 1 : data.length); p.asTypedList(data.length).setAll(0, data); i.ref.n = data.length; i.ref.p = p; final ok = f(i, nullptr, nullptr, nullptr, nullptr, 1, o); p.asTypedList(data.length).fillRange(0, data.length, 0); free(p); if (ok == 0) return null; final r = Uint8List.fromList(o.ref.p.asTypedList(o.ref.n)); o.ref.p.asTypedList(o.ref.n).fillRange(0, o.ref.n, 0); free(o.ref.p); return r; }
void main(List<String> a) async { final f = File(a[1]);
  if (a[0] == 'save') { final b = BytesBuilder(); await stdin.forEach(b.add); final e = go(protect, b.takeBytes()); if (e == null) exit(3); final t = File('${f.path}.part'); await t.writeAsBytes(e, flush: true); await t.rename(f.path); exit(0); }
  final r = go(unprotect, await f.readAsBytes()); if (r == null) { stderr.write('unreadable'); exit(4); } stdout.add(r); await stdout.flush(); exit(0); }
