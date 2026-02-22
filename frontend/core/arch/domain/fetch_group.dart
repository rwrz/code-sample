import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:grpc/grpc.dart';
import 'package:logging/logging.dart';
import 'package:mutex/mutex.dart';
import 'package:worker_manager/worker_manager.dart';

import '../data/local_db/drift/database.dart';
import '../data/local_db/drift/tables/sync_manager_helper.dart';
import 'request_context.dart';

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------

/// Errors specific to the FetchGroup lifecycle, separate from [CoreError].
/// These are caught by the Query layer and translated into [AppResult.error].
sealed class FetchGroupError {
  FetchGroupError(this.message, [this.stackTrace]);

  factory FetchGroupError.notFound(String message, [StackTrace? stackTrace]) = FetchNotFoundError;
  factory FetchGroupError.unknown(String message, [StackTrace? stackTrace]) = FetchUnknownError;

  final String message;
  final StackTrace? stackTrace;
}

final class FetchNotFoundError extends FetchGroupError {
  FetchNotFoundError(super.message, [super.stackTrace]);
}

final class FetchUnknownError extends FetchGroupError {
  FetchUnknownError(super.message, [super.stackTrace]);
}

// ---------------------------------------------------------------------------
// Cache keys
// ---------------------------------------------------------------------------

/// Composite key used to track sync state in the [SyncTable].
///
/// The SyncTable has two levels of caching:
/// - **Query cache**: "was this specific query (name + id) fetched recently?"
/// - **Entity cache**: "was this entity (name + id) updated recently by ANY query?"
///
/// This dual-layer design prevents redundant network calls:
/// e.g. if `GetLesson("abc")` already synced entity "abc", then
/// `ListLessons` won't re-fetch "abc" again until it's stale.
final class CacheKeys {
  CacheKeys({required this.queryName, required this.queryId, required this.entityName});

  /// Unique name for this query type, e.g.: "course.GetLesson"
  final String queryName;

  /// Unique ID derived from the request params, e.g.: the lesson ID
  final String queryId;

  /// Entity table name for entity-level cache, e.g.: "lessonTable"
  final String entityName;
}

// ---------------------------------------------------------------------------
// Type aliases
// ---------------------------------------------------------------------------

/// Closure that converts a gRPC response into Drift models and inserts them
/// via a [Batch]. Returns the list of entity IDs that were saved, so the
/// FetchGroup can update the entity-level sync timestamps.
typedef SaveRemoteFunction<TRemoteResponse> = List<String> Function(
    SampleDatabase database, Batch batch, TRemoteResponse remote);

// ---------------------------------------------------------------------------
// FetchGroup
// ---------------------------------------------------------------------------

/// **FetchGroup** is the core data synchronization primitive in the architecture.
///
/// ## Why it exists
///
/// Every read operation in the app follows the same offline-first pattern:
/// try local first, decide if a remote sync is needed, fetch if so, persist,
/// then map to a domain entity. Without FetchGroup, this logic would be
/// duplicated across every repository method.
///
/// ## Generic parameters
///
/// - **TEntity**: The domain model returned to the caller (e.g. `Lesson`).
/// - **TLocalResponse**: The Drift data class (e.g. `LessonData`).
/// - **TRemoteResponse**: The gRPC response (e.g. `GetLessonResponse`).
/// - **TParams**: The gRPC request / parameters (e.g. `GetLessonRequest`).
///
/// ## Lifecycle (what [execute] does)
///
/// ```
///  1. Acquire per-query mutex (prevents duplicate in-flight fetches)
///  2. Try local DB via [localQuery] + [mapLocalToEntity]
///  3. Decide if remote sync is needed via [_shouldSync]
///     - SyncPolicy.forceRemote  → always sync
///     - SyncPolicy.localOnly    → never sync
///     - SyncPolicy.smartSync    → check SyncTable timestamps
///  4. If sync needed:
///     a. No local data OR list → sync in foreground (await)
///     b. Has local data (single entity) → return local immediately,
///        sync in background (unawaited)
///  5. Save remote to local DB via [saveRemoteToLocal]
///  6. Update SyncTable timestamps (both query-level and entity-level)
///  7. Map and return domain entity
/// ```
///
/// ## Cancellation checkpoints
///
/// The [RequestContext] is checked at 9 strategic points to ensure we stop
/// work as early as possible when the user navigates away:
///
/// 1. After acquiring mutex — prevents stale work from a queued request
/// 2. Before sync decision — skips expensive _shouldSync logic
/// 3. Before local query — prevents unnecessary DB read
/// 4. Before remote fetch — **critical**: stops the gRPC call from firing
/// 5. After remote fetch, before DB save — **critical**: prevents a race
///    condition where cancelled data overwrites fresher data from a new request
/// 6. After local query, before mapping — stops expensive isolate work
/// 7. After query sync lookup — stops mid-_shouldSync
/// 8. After entity sync lookup — stops mid-_shouldSync
/// 9. After DB save, before entity mapping — stops expensive remoteToEntity
///
/// ## Mutex strategy
///
/// A per-query mutex (keyed by [CacheKeys.queryId]) ensures that if two
/// widgets request the same data simultaneously, only one network call is made.
/// The second caller waits on the mutex and then reads from local DB.
abstract class FetchGroup<TEntity, TLocalResponse, TRemoteResponse, TParams> {
  FetchGroup({this.syncThreshold = const Duration(minutes: 15)});

  Logger get _loggerService => Logger(runtimeType.toString());
  final Map<String, Mutex> _mutexes = {};

  /// Get or create a mutex for the given cache key.
  /// Each unique query ID gets its own mutex, so `GetLesson("a")` and
  /// `GetLesson("b")` can execute in parallel, but two concurrent
  /// `GetLesson("a")` calls will serialize.
  Mutex _getMutex(String cacheKey) {
    return _mutexes.putIfAbsent(cacheKey, () => Mutex());
  }

  /// Remove the mutex from the map once it's no longer needed,
  /// preventing unbounded memory growth in long-lived sessions.
  void _cleanupMutex(String cacheKey) {
    final mutex = _mutexes[cacheKey];
    if (mutex != null && !mutex.isLocked) {
      _mutexes.remove(cacheKey);
    }
  }

  /// Lazy access to the Drift database via GetIt.
  /// Throws a descriptive error if the DB was disposed (e.g. after sign-out)
  /// but a FetchGroup is still running — a signal that cancellation was missed.
  SampleDatabase get db {
    if (!GetIt.instance.isRegistered<SampleDatabase>()) {
      throw StateError(
        'SampleDatabase is not registered. '
        'This usually means a query was not properly cancelled during sign-out/sign-in.',
      );
    }
    return GetIt.instance.get<SampleDatabase>();
  }

  /// How long before cached data is considered stale and triggers a remote sync.
  /// Default: 15 minutes. Can be overridden per FetchGroup for hot vs. cold data.
  final Duration syncThreshold;

  // -------------------------------------------------------------------------
  // Abstract methods — implemented by each feature's FetchGroup
  // -------------------------------------------------------------------------

  /// Makes the gRPC call to the backend.
  ///
  /// Implementations should:
  /// - Register `context?.registerCancellationCallback(() => call.cancel())`
  ///   so in-flight gRPC calls are aborted when the user navigates away.
  /// - Throw [FetchGroupError.notFound] if the response indicates missing data.
  /// - Throw [FetchGroupError.unknown] for business-logic errors.
  Future<TRemoteResponse> fetchRemote(TParams params, {RequestContext? context});

  /// Returns a Drift [BaseSelectStatement] that queries the local database.
  ///
  /// For single entities, return a filtered select:
  /// ```dart
  /// db.select(db.lessonTable)..where((t) => t.id.equals(params.lessonId))
  /// ```
  ///
  /// For lists, return the full (or filtered) select — the FetchGroup
  /// automatically calls `.get()` vs `.getSingleOrNull()` based on [TEntity].
  FutureOr<BaseSelectStatement> localQuery(TParams params);

  /// Converts the gRPC response into Drift data classes and inserts them
  /// into the database via a [Batch] (single transaction, no partial writes).
  ///
  /// Returns the list of entity IDs that were saved — these are used to
  /// update entity-level sync timestamps in the SyncTable.
  ///
  /// Returns a closure (rather than being a direct method) so the FetchGroup
  /// can wrap it inside `db.batch()` alongside the SyncTable updates.
  SaveRemoteFunction<TRemoteResponse> saveRemoteToLocal();

  /// Fallback conversion when no local data exists yet.
  ///
  /// After the first remote fetch, data is saved locally and subsequent
  /// reads go through [mapLocalToEntity]. This method is only used for
  /// the very first fetch to avoid an extra DB round-trip.
  Future<TEntity> remoteToEntity(TRemoteResponse remote);

  /// Maps a Drift data class to the domain entity on a worker isolate.
  ///
  /// Runs via `worker_manager` to keep the main isolate free for rendering.
  /// Returns a [Cancelable] so the work can be aborted if the request
  /// is cancelled mid-mapping.
  Cancelable<TEntity> mapLocalToEntity(TLocalResponse localData);

  /// Generates the [CacheKeys] used for SyncTable lookups.
  ///
  /// Must produce stable, deterministic keys from the request params.
  /// Example:
  /// ```dart
  /// CacheKeys(
  ///   queryName: 'course.GetLesson',   // identifies the query type
  ///   queryId: params.lessonId,         // identifies the specific call
  ///   entityName: 'lessonTable',        // identifies the entity table
  /// )
  /// ```
  CacheKeys getQueryCacheKey(TParams params);

  /// Extracts entity IDs from the domain result for entity-level sync tracking.
  ///
  /// For single entities: `[data.id]`
  /// For lists: `data.map((e) => e.id).toList()`
  List<String> getEntityCacheIds(TEntity data);

  // -------------------------------------------------------------------------
  // execute — the main entry point
  // -------------------------------------------------------------------------

  /// Executes the full offline-first lifecycle for this query.
  ///
  /// Called by the repository layer. The [syncPolicy] can be overridden
  /// per-call (e.g. pull-to-refresh uses [SyncPolicy.forceRemote]).
  /// The [context] enables cancellation when the widget is disposed.
  Future<TEntity> execute(TParams params, {SyncPolicy? syncPolicy, RequestContext? context}) async {
    bool hasLocalData = true;
    TEntity? resultData;

    final String cacheKey = getQueryCacheKey(params).queryId;
    final Mutex mutex = _getMutex(cacheKey);

    // If the request is cancelled while waiting for the mutex,
    // release it so the next caller can proceed.
    context?.registerCancellationCallback(() {
      if (mutex.isLocked) mutex.release();
    });
    await mutex.acquire();

    try {
      // Checkpoint #1: After acquiring mutex — user may have cancelled while queued
      context?.throwIfCancelled();
      resultData = await executeLocal(params, context: context);
    } on FetchNotFoundError {
      hasLocalData = false;
    } on RequestCancelledException {
      if (mutex.isLocked) mutex.release();
      _cleanupMutex(cacheKey);
      rethrow;
    } on GrpcError catch (e) {
      // Translate gRPC cancellation into our own exception type
      if (e.code == StatusCode.cancelled) {
        if (mutex.isLocked) mutex.release();
        _cleanupMutex(cacheKey);
        throw RequestCancelledException(context?.requestId ?? 'unknown');
      }
      mutex.release();
      _cleanupMutex(cacheKey);
      rethrow;
    } catch (_) {
      mutex.release();
      _cleanupMutex(cacheKey);
      rethrow;
    }

    // Checkpoint #2: Before sync decision — skip expensive _shouldSync if cancelled
    try {
      context?.throwIfCancelled();
    } on RequestCancelledException {
      if (mutex.isLocked) mutex.release();
      _cleanupMutex(cacheKey);
      rethrow;
    }

    if (await _shouldSync(params, resultData,
        syncPolicy: syncPolicy ?? SyncPolicy.smartSync, hasLocalData: hasLocalData, context: context)) {
      //
      // Sync strategy depends on what we have locally:
      //
      // - No local data → MUST wait for remote (nothing to show)
      // - Local data is a list → MUST wait (stale list could be missing entities)
      // - Local data is a single entity → return local NOW, sync in background
      //   (the watch stream will pick up the update once DB is written)
      //
      if (!hasLocalData || resultData is Iterable) {
        try {
          resultData = await _performRemoteSync(params, context: context);
        } on RequestCancelledException {
          if (mutex.isLocked) mutex.release();
          _cleanupMutex(cacheKey);
          rethrow;
        } on GrpcError catch (e) {
          if (e.code == StatusCode.cancelled) {
            if (mutex.isLocked) mutex.release();
            _cleanupMutex(cacheKey);
            throw RequestCancelledException(context?.requestId ?? 'unknown');
          }
          // If we have local data, gracefully degrade to it on network errors
          if (!hasLocalData) {
            mutex.release();
            _cleanupMutex(cacheKey);
            rethrow;
          }
        } catch (_) {
          mutex.release();
          _cleanupMutex(cacheKey);
          rethrow;
        }
      } else {
        // Background sync — return local data immediately.
        // The Drift watch stream will emit the updated entity once the
        // background sync writes to the DB, keeping the UI eventually consistent.
        unawaited(_performRemoteSync(params, context: context).catchError((err, __) {
          // Silent — background sync failures are not critical
        }));
      }
    }

    if (mutex.isLocked) mutex.release();
    _cleanupMutex(cacheKey);

    if ((resultData is Iterable) ? resultData.isEmpty : (resultData == null)) {
      throw FetchGroupError.notFound('not found');
    }

    return resultData!;
  }

  // -------------------------------------------------------------------------
  // executeLocal — local DB read + mapping
  // -------------------------------------------------------------------------

  /// Reads from the local Drift database and maps the result to a domain entity.
  ///
  /// Automatically handles single vs. list queries based on [TEntity].
  /// If no local data is found, throws [FetchNotFoundError] so the caller
  /// knows to fall through to remote.
  Future<TEntity> executeLocal(TParams params, {RequestContext? context}) async {
    // Checkpoint #3: Before local query
    context?.throwIfCancelled();

    dynamic localResult;
    // Runtime type check to determine single vs. list query.
    // Drift's `.get()` returns a list, `.getSingleOrNull()` returns a single row.
    if (TEntity.toString().startsWith('List<')) {
      localResult = await (await localQuery(params)).get();
    } else {
      localResult = await (await localQuery(params)).getSingleOrNull();
    }

    if ((localResult is Iterable) ? localResult.isEmpty : localResult == null) {
      throw FetchGroupError.notFound('not found');
    }

    // Checkpoint #6: After local query, before expensive isolate mapping
    context?.throwIfCancelled();

    // Map on a worker isolate to keep the main thread free for rendering.
    // The Cancelable allows aborting mid-mapping if the user navigates away.
    final Cancelable<TEntity> cancelable = mapLocalToEntity(localResult);
    context?.registerCancellationCallback(() => cancelable.cancel());

    return await cancelable.future;
  }

  // -------------------------------------------------------------------------
  // _shouldSync — smart cache decision
  // -------------------------------------------------------------------------

  /// Determines whether a remote sync is needed, using the SyncTable.
  ///
  /// Two-rule strategy:
  ///
  /// **Rule 1 — Query cache**: Was this exact query (name + id) executed
  /// within the [syncThreshold]? If yes, skip sync entirely.
  ///
  /// **Rule 2 — Entity cache** (single entities only): Even if the query
  /// cache is stale, check if the entity itself was updated recently by
  /// a different query. This prevents redundant fetches when multiple
  /// queries touch the same entity (e.g. `GetLesson` and `ListLessons`
  /// both update the same Lesson entity).
  ///
  /// Lists skip Rule 2 because a stale list might be missing entities
  /// that were added server-side — we can't know from the entity cache alone.
  Future<bool> _shouldSync(
    TParams params,
    TEntity? localData, {
    required SyncPolicy syncPolicy,
    required bool hasLocalData,
    RequestContext? context,
  }) async {
    if (syncPolicy == SyncPolicy.forceRemote) return true;
    if (syncPolicy == SyncPolicy.localOnly) return false;

    final CacheKeys syncKey = getQueryCacheKey(params);

    // Rule 1: Query-level freshness check
    final SyncData? lastSync = await (db.select(db.syncTable)
          ..where(($SyncTableTable t) => Expression.and(<Expression<bool>>[
                t.name.equals(syncKey.queryName),
                t.id.equals(syncKey.queryId),
                t.type.equalsValue(SyncType.QUERY)
              ])))
        .getSingleOrNull();

    // Checkpoint #7: After query sync lookup
    context?.throwIfCancelled();

    // Never synced before → must sync
    if (lastSync == null) return true;

    final bool querySync = DateTime.now().difference(lastSync.lastTimeUpdated) > syncThreshold;
    // Query is fresh → no sync needed
    if (!querySync) return false;

    // Rule 2: Entity-level freshness check (single entities only)
    final bool validLocalData = localData != null && (localData is Iterable) ? localData.isNotEmpty : localData != null;
    final bool isList = validLocalData && (localData is Iterable);

    if (hasLocalData && validLocalData && !isList) {
      // Find the OLDEST entity sync timestamp among our local data.
      // If even the oldest one is fresh, we can skip the remote sync.
      final entityOldestSync = await (db.select(db.syncTable)
            ..where(($SyncTableTable t) => Expression.and(<Expression<bool>>[
                  t.name.equals(syncKey.entityName),
                  t.id.isIn(getEntityCacheIds(localData)),
                  t.type.equalsValue(SyncType.ENTITY)
                ]))
            ..orderBy(<OrderClauseGenerator<$SyncTableTable>>[
              ($SyncTableTable t) => OrderingTerm.asc(t.lastTimeUpdated)
            ])
            ..limit(1, offset: 0))
          .getSingleOrNull();

      // Checkpoint #8: After entity sync lookup
      context?.throwIfCancelled();

      if (entityOldestSync != null) {
        final bool entitySync = DateTime.now().difference(entityOldestSync.lastTimeUpdated) > syncThreshold;
        // Entity was recently updated by another query → no sync needed
        if (!entitySync) return false;
      }
    }

    return true;
  }

  // -------------------------------------------------------------------------
  // _performRemoteSync — fetch, save, track
  // -------------------------------------------------------------------------

  /// Fetches from the gRPC backend, saves to local DB, and updates sync timestamps.
  ///
  /// All DB writes happen inside a single [Batch] (atomic transaction):
  /// 1. Insert/replace entity data via [saveRemoteToLocal]
  /// 2. Upsert entity-level sync timestamps
  /// 3. Upsert query-level sync timestamp
  ///
  /// This ensures the SyncTable is always consistent with the actual data.
  Future<TEntity?> _performRemoteSync(TParams params, {RequestContext? context}) async {
    final CacheKeys syncKeys = getQueryCacheKey(params);
    try {
      // Checkpoint #4: Before remote fetch — last chance to avoid a network call
      context?.throwIfCancelled();

      final TRemoteResponse response = await fetchRemote(params, context: context);

      // Checkpoint #5: After remote fetch, before DB save
      // CRITICAL: If the user navigated away and a NEW request is already
      // running, writing stale data here would overwrite the newer request's
      // data. This checkpoint prevents that race condition.
      context?.throwIfCancelled();

      final saveRemoteFunc = saveRemoteToLocal();

      final batchFunc = (SampleDatabase database, Batch batch) {
        // Step 1: Save entities to their Drift tables
        final List<String> entityIds = saveRemoteFunc(database, batch, response);

        // Step 2: Update entity-level sync timestamps
        batch.insertAll(
            database.syncTable,
            entityIds.map((id) =>
                SyncData(id: id, name: syncKeys.entityName, type: SyncType.ENTITY, lastTimeUpdated: DateTime.now())),
            mode: InsertMode.insertOrReplace);

        // Step 3: Update query-level sync timestamp
        batch.insert(
            database.syncTable,
            SyncData(
                type: SyncType.QUERY, name: syncKeys.queryName, id: syncKeys.queryId, lastTimeUpdated: DateTime.now()),
            mode: InsertMode.insertOrReplace);
      };

      // All writes in a single batch = atomic transaction
      await db.batch((Batch batch) => batchFunc(db, batch));

      // Checkpoint #9: After DB save, before expensive remoteToEntity mapping
      context?.throwIfCancelled();

      return await remoteToEntity(response);
    } on RequestCancelledException {
      rethrow;
    } on GrpcError catch (e) {
      if (e.code != StatusCode.cancelled) rethrow;
    } catch (e) {
      if (e is! FetchNotFoundError) rethrow;
    }
    return null;
  }
}

// ---------------------------------------------------------------------------
// SyncPolicy
// ---------------------------------------------------------------------------

/// Controls how [FetchGroup.execute] handles data synchronization.
///
/// Used by the repository layer to let callers influence caching behavior:
/// - UI pull-to-refresh → [forceRemote]
/// - Offline mode → [localOnly]
/// - Default → [smartSync] (let FetchGroup decide based on SyncTable)
enum SyncPolicy {
  /// Always fetch from remote, ignoring cache timestamps.
  /// Use for: pull-to-refresh, after a mutation, critical data.
  forceRemote,

  /// Only use local data, never hit the network.
  /// Use for: offline mode, background tabs, non-critical reads.
  localOnly,

  /// Let FetchGroup decide based on SyncTable timestamps and [syncThreshold].
  /// This is the default and handles 90% of cases optimally.
  smartSync,
}