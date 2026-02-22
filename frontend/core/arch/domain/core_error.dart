sealed class CoreError implements Exception {
  CoreError(this.message, [this.stackTrace]);

  factory CoreError.network(String message, [StackTrace? stackTrace]) = NetworkError;
  factory CoreError.database(String message, [StackTrace? stackTrace]) = DatabaseError;
  factory CoreError.unknown(String message, [StackTrace? stackTrace]) = UnknownError;
  factory CoreError.cancelled(String requestId, [StackTrace? stackTrace]) = CancelledError;

  final String message;
  final StackTrace? stackTrace;

  @override
  String toString() => message;
}

final class NetworkError extends CoreError {
  NetworkError(super.message, [super.stackTrace]);
}

final class DatabaseError extends CoreError {
  DatabaseError(super.message, [super.stackTrace]);
}

final class UnknownError extends CoreError {
  UnknownError(super.message, [super.stackTrace]);
}

final class CancelledError extends CoreError {
  CancelledError(this.requestId, [StackTrace? stackTrace])
      : super('Request $requestId was cancelled', stackTrace);

  final String requestId;
}

final class NotFoundError<P> extends CoreError {
  NotFoundError(super.message, this.params, [super.stackTrace]);

  final P params;
}

class BaseAggError extends CoreError {
  BaseAggError(this.errors, [StackTrace? _])
      : super(errors.nonNulls.map((CoreError e) => e.message).join(', '),
            StackTrace.fromString(errors.nonNulls.map((CoreError e) => e.stackTrace?.toString()).join('\n')));

  final List<CoreError?> errors;

  T getErrorAt<T extends CoreError?>(int index) => errors[index] as T;
  List<T> getErrorsOfType<T extends CoreError>() => errors.whereType<T>().toList();
  bool hasErrorOfType<T extends CoreError>() => errors.any((CoreError? e) => e is T);
}
