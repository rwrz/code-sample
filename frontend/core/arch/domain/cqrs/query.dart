import 'dart:async';

import 'package:drift/drift.dart';
import 'package:equatable/equatable.dart';
import 'package:get_it/get_it.dart';
import 'package:rxdart/rxdart.dart';

import '../../data/local_db/drift/database.dart';
import '../app_result.dart';
import '../core_error.dart';
import '../fetch_group.dart';
import '../request_context.dart';

abstract class Query<Type, Params extends QueryNoParams> {
  /// [stream] will query and keep watching for changes
  Stream<AppResult<Type>> stream(
    Params params, {
    bool fireImmediately = true,
    SyncPolicy? syncPolicy,
    RequestContext? context,
  });

  /// [once] should query just once — if not found, raises [NotFoundError]
  Future<AppResult<Type>> once(
    Params params, {
    SyncPolicy? syncPolicy,
    RequestContext? context,
  });
}

abstract class QueryNoParams extends Equatable {
  const QueryNoParams();

  @override
  List<Object?> get props => <Object?>[];
}

/// Creates a managed stream that combines an initial fetch with an ongoing watch stream.
///
/// Handles the complete lifecycle: initial fetch, watch for changes, null handling,
/// cancellation, stream subscriptions, and cleanup.
Stream<AppResult<T>> watchWithInitialResult<T>({
  required FutureOr<AppResult<T>> Function(SyncPolicy? syncPolicy) initialFetch,
  required Stream<T?> Function() watch,
  required AppResult<T> Function() onNotFound,
  bool fireImmediately = true,
  List<ResultSetImplementation>? listenForUpdatesOn,
  Duration throttleTimeForChanges = const Duration(seconds: 1),
  RequestContext? context,
}) {
  late StreamController<AppResult<T>> controller;
  StreamSubscription<T?>? _subWatch;
  StreamSubscription<Set<TableUpdate>>? _subTables;

  Future<void> start() async {
    if (context?.isCancelled ?? false) return;

    _subWatch?.cancel();
    _subWatch = null;
    _subTables?.cancel();
    _subTables = null;

    bool _hadErrors = false;
    if (fireImmediately) {
      if (context?.isCancelled ?? false) return;

      final AppResult<T> result = await initialFetch(null);

      if (context?.isCancelled ?? false) return;

      if (!controller.isClosed) {
        if (result is AppError<T> && result.failure is CancelledError) {
          _hadErrors = false;
        } else {
          controller.add(result);
          if (result is AppError<T>) {
            _hadErrors = true;
          }
        }
      }
    }

    _subWatch = watch().throttleTime(const Duration(milliseconds: 100), trailing: true).listen((T? result) async {
      if (!controller.isClosed) {
        if (result == null || (result is Iterable && result.isEmpty)) {
          if (_hadErrors) {
            final AppResult<T> onceResult = await initialFetch(null);

            if (onceResult is AppError<T> && onceResult.failure is CancelledError) {
              _hadErrors = false;
            } else {
              controller.add(onceResult);
              if (onceResult is! AppError<T>) {
                _hadErrors = false;
              }
            }
            return;
          }
          controller.add(onNotFound());
        } else {
          controller.add(AppResult<T>.data(result));
        }
      }
    }, onError: (error, StackTrace stack) {
      if (!controller.isClosed) {
        if (error is! AppError<T>) {
          controller.add(AppResult<T>.error(CoreError.unknown(error.toString(), stack)));
          return;
        }
        controller.add(error);
      }
    });

    if (listenForUpdatesOn != null && listenForUpdatesOn.isNotEmpty) {
      final db = GetIt.instance.get<SampleDatabase>();
      _subTables = db
          .tableUpdates(TableUpdateQuery.onAllTables(listenForUpdatesOn))
          .throttleTime(throttleTimeForChanges)
          .listen((_) async {
        if (!controller.isClosed) {
          await initialFetch(SyncPolicy.forceRemote);
        }
      }, onError: (error, StackTrace stack) {
        if (!controller.isClosed) {
          controller.add(AppResult<T>.error(CoreError.unknown(error.toString(), stack)));
        }
      });
    }
  }

  void stop() {
    context?.cancel();
    _subWatch?.cancel();
    _subWatch = null;
    _subTables?.cancel();
    _subTables = null;
  }

  void pause() {
    _subWatch?.pause();
    _subTables?.pause();
  }

  void resume() {
    _subWatch?.resume();
    _subTables?.resume();
  }

  controller = StreamController<AppResult<T>>(
    onListen: start,
    onPause: pause,
    onResume: resume,
    onCancel: stop,
  );

  return controller.stream;
}
