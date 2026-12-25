// Plays the studio: starts node, puts it in a job that dies with this process, then passes lines on.
// usage: dart studio.dart job|nojob <node.exe> <script> [args]
import 'dart:convert'; import 'dart:ffi'; import 'dart:io';
final k = DynamicLibrary.open('kernel32.dll');
final alloc = k.lookupFunction<Pointer<Uint8> Function(Uint32, IntPtr), Pointer<Uint8> Function(int, int)>('LocalAlloc');
final createJob = k.lookupFunction<IntPtr Function(Pointer<Void>, Pointer<Void>), int Function(Pointer<Void>, Pointer<Void>)>('CreateJobObjectW');
final setInfo = k.lookupFunction<Int32 Function(IntPtr, Int32, Pointer<Uint8>, Uint32), int Function(int, int, Pointer<Uint8>, int)>('SetInformationJobObject');
final openProcess = k.lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>('OpenProcess');
final assign = k.lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>('AssignProcessToJobObject');
final inJob = k.lookupFunction<Int32 Function(IntPtr, IntPtr, Pointer<Uint8>), int Function(int, int, Pointer<Uint8>)>('IsProcessInJob');
final closeHandle = k.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
void main(List<String> a) async {
  final p = await Process.start(a[1], a.sublist(2)); var job = 0;
  if (a[0] == 'job') {
    job = createJob(nullptr, nullptr); final info = alloc(0x40, 144); (info + 16).cast<Uint32>().value = 0x2000; // kill on close, nothing else
    final h = openProcess(0x101, 0, p.pid); if (job == 0 || setInfo(job, 9, info, 144) == 0 || h == 0 || assign(job, h) == 0) { stderr.writeln('JOB FAILED'); p.kill(); exit(9); } closeHandle(h);
  }
  p.stdout.listen(stdout.add); p.stderr.listen(stderr.add); stdout.writeln(jsonEncode({'studio': pid, 'helper': p.pid})); p.exitCode.then((c) => stdout.writeln(jsonEncode({'helperEnded': c})));
  stdin.transform(utf8.decoder).transform(const LineSplitter()).listen((l) { if (l.startsWith('!injob ')) { final out = alloc(0x40, 4); final r = {}; for (final id in l.substring(7).split(' ')) { final h = openProcess(0x1000, 0, int.parse(id)); out.cast<Int32>().value = 0; final ok = h == 0 ? 0 : inJob(h, job, out); r[id] = ok == 0 ? null : out.cast<Int32>().value == 1; if (h != 0) closeHandle(h); } stdout.writeln(jsonEncode({'id': 'injob', 'ok': r})); } else { p.stdin.writeln(l); } }, onDone: () async { await p.stdin.close(); await p.exitCode; exit(0); });
}
