import 'package:mcp_dart/mcp_dart.dart';

/// Keeps the last [limit] MCP messages, so an agent whose connection broke
/// can pick up where it left off, without keeping every message for as long
/// as the studio runs. The library's InMemoryEventStore keeps them all.
///
/// A replay asked for an event that has dropped off fails as an unknown
/// event does, and the agent starts a new request.
class BoundedEventStore implements EventStore {
  BoundedEventStore({this.limit = defaultLimit})
    : assert(limit > 0, 'limit must be 1 or more');

  /// Messages kept when no limit is given.
  static const defaultLimit = 500;

  final int limit;

  int _counter = 0;

  // Every kept event in the order it came, oldest first.
  final _events = <EventId, _Event>{};

  // Each stream's kept events, oldest first.
  final _streams = <StreamId, List<EventId>>{};

  /// How many messages are kept now.
  int get length => _events.length;

  @override
  Future<EventId> storeEvent(StreamId streamId, JsonRpcMessage message) async {
    final id = (++_counter).toString();
    _events[id] = _Event(streamId, message);
    (_streams[streamId] ??= []).add(id);
    while (_events.length > limit) {
      final oldest = _events.keys.first;
      final e = _events.remove(oldest)!;
      final ids = _streams[e.stream]!..remove(oldest);
      if (ids.isEmpty) _streams.remove(e.stream);
    }
    return id;
  }

  @override
  Future<StreamId> replayEventsAfter(
    EventId lastEventId, {
    required Future<void> Function(EventId eventId, JsonRpcMessage message)
    send,
  }) async {
    final last = _events[lastEventId];
    if (last == null) {
      throw StateError('Event ID not found: $lastEventId');
    }
    // A copy, so events stored while sending don't change what is replayed.
    final ids = List.of(_streams[last.stream]!);
    for (final id in ids.skip(ids.indexOf(lastEventId) + 1)) {
      final e = _events[id];
      if (e != null) await send(id, e.message);
    }
    return last.stream;
  }
}

class _Event {
  const _Event(this.stream, this.message);
  final StreamId stream;
  final JsonRpcMessage message;
}
