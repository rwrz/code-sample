import 'package:uuid/uuid.dart';

/// A lightweight cancellation token for requests.
///
/// Provides a mechanism to cancel in-flight requests at 9 strategic checkpoints
/// within the FetchGroup lifecycle. Does NOT track user information — purely for cancellation.
class RequestContext {
  RequestContext({String? requestId})
      : requestId = requestId ?? const Uuid().v4(),
        createdAt = DateTime.now(),
        _cancelled = false;

  final String requestId;
  final DateTime createdAt;
  bool _cancelled;
  final List<void Function()> _onCancelledCallbacks = <void Function()>[];

  bool get isValid => !_cancelled;
  bool get isCancelled => _cancelled;

  /// Register a callback to be executed when this context is cancelled.
  /// If already cancelled, the callback executes immediately.
  void registerCancellationCallback(void Function() callback) {
    if (_cancelled) {
      try {
        callback();
      } catch (_) {}
    } else {
      _onCancelledCallbacks.add(callback);
    }
  }

  /// Cancel this request and execute all registered callbacks.
  void cancel() {
    if (!_cancelled) {
      _cancelled = true;
      for (final void Function() callback in _onCancelledCallbacks) {
        try {
          callback();
        } catch (_) {}
      }
      _onCancelledCallbacks.clear();
    }
  }

  /// Throws [RequestCancelledException] if this context has been cancelled.
  void throwIfCancelled() {
    if (_cancelled) {
      throw RequestCancelledException(requestId);
    }
  }

  @override
  String toString() =>
      'RequestContext(requestId: $requestId, cancelled: $_cancelled, age: ${DateTime.now().difference(createdAt)})';
}

class RequestCancelledException implements Exception {
  RequestCancelledException(this.requestId);
  final String requestId;

  @override
  String toString() => 'RequestCancelledException: Request $requestId was cancelled';
}
