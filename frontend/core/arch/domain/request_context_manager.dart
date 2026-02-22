import 'dart:async';

import 'package:logging/logging.dart';

import 'request_context.dart';

enum RequestContextEventType { added, removed, clearedAll }

class RequestContextEvent {
  const RequestContextEvent({
    required this.type,
    this.requestIds = const <String>[],
  });

  final RequestContextEventType type;
  final List<String> requestIds;
}

/// Manages all active request contexts.
///
/// Provides global operations like cancelling all requests on sign-out.
/// Singleton to ensure consistent state across the application.
class RequestContextManager {
  RequestContextManager._();

  static final RequestContextManager instance = RequestContextManager._();

  final Map<String, RequestContext> _activeContexts = <String, RequestContext>{};
  final Logger _logger = Logger('RequestContextManager');
  final StreamController<RequestContextEvent> _eventController =
      StreamController<RequestContextEvent>.broadcast();

  Stream<RequestContextEvent> get events => _eventController.stream;

  RequestContext createContext({String? requestId}) {
    final RequestContext context = RequestContext(requestId: requestId);
    final bool isNew = !_activeContexts.containsKey(context.requestId);
    _activeContexts[context.requestId] = context;
    _logger.finest('Created and registered context ${context.requestId}');

    if (isNew) {
      _eventController.add(RequestContextEvent(
        type: RequestContextEventType.added,
        requestIds: <String>[context.requestId],
      ));
    }
    return context;
  }

  void unregister(String requestId) {
    if (_activeContexts.remove(requestId) != null) {
      _logger.finest('Unregistered context $requestId');
      _eventController.add(RequestContextEvent(
        type: RequestContextEventType.removed,
        requestIds: <String>[requestId],
      ));
    }
  }

  /// Cancel all active contexts — typically called during sign-out.
  void cancelAll({String? reason}) {
    _logger.info('Cancelling all ${_activeContexts.length} contexts. Reason: $reason');
    for (final RequestContext context in _activeContexts.values) {
      context.cancel();
    }
    _activeContexts.clear();
    _eventController.add(const RequestContextEvent(
      type: RequestContextEventType.clearedAll,
    ));
  }

  int get activeCount => _activeContexts.length;
  List<String> get activeRequestIds => _activeContexts.keys.toList();
}
