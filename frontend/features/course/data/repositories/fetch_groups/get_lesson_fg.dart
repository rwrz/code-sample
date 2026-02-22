import 'package:drift/drift.dart';
import 'package:grpc/grpc.dart';
import 'package:worker_manager/worker_manager.dart';

import '../../../../../core/arch/data/local_db/drift/database.dart';
import '../../../../../core/arch/domain/fetch_group.dart';
import '../../../../../core/arch/domain/request_context.dart';
import '../../mappers/lesson_mapper.dart';
import '../../sources/course.pb.dart';
import '../../sources/course_grpc.dart';
import '../constants/cache_constants.dart';

/// FetchGroup implementation for the GetLesson query.
///
/// This is a concrete example of how each query gets its own FetchGroup
/// that wires together the 7 abstract methods with feature-specific logic.
///
/// Generic params:
/// - `Lesson`            → domain entity returned to the UI
/// - `LessonData`        → Drift row type (auto-generated from course.proto via protoc-gen-drift)
/// - `GetLessonResponse` → gRPC response (auto-generated from course.proto via protoc)
/// - `GetLessonRequest`  → gRPC request params
class GetLessonFG extends FetchGroup<
    Lesson, // TEntity — domain model
    LessonData, // TLocalResponse — Drift model
    GetLessonResponse, // TRemoteResponse — gRPC response
    GetLessonRequest // TParams — gRPC request
    > {
  GetLessonFG(this._grpcSource, {super.syncThreshold});

  final CourseGrpc _grpcSource;

  /// Calls the gRPC backend to fetch a lesson by ID.
  ///
  /// The [ResponseFuture] is registered with the [RequestContext] so that
  /// if the user navigates away, the in-flight HTTP/2 stream is cancelled
  /// immediately — no wasted bandwidth or server work.
  @override
  Future<GetLessonResponse> fetchRemote(GetLessonRequest params, {RequestContext? context}) async {
    final ResponseFuture<GetLessonResponse> call = _grpcSource.getLesson(params);

    // Wire cancellation: when context.cancel() is called (e.g. widget disposed),
    // this aborts the underlying HTTP/2 stream via gRPC's built-in cancellation.
    context?.registerCancellationCallback(() => call.cancel());

    final GetLessonResponse response = await call;

    // Business-logic errors from the backend (e.g. validation failures)
    if (!response.success) {
      throw FetchGroupError.unknown(response.error);
    }

    // Missing data — translates to NotFoundError in the Query layer
    if (!response.hasLesson()) {
      throw FetchGroupError.notFound('Lesson not found for id: ${params.lessonId}');
    }

    return response;
  }

  /// Returns a Drift SELECT statement filtered by lesson ID.
  ///
  /// The FetchGroup base class will call `.getSingleOrNull()` on this
  /// (since TEntity is `Lesson`, not `List<Lesson>`).
  /// This query is also used by `watchGet()` in the repository, where
  /// `.watchSingle()` is called to create a reactive stream.
  @override
  SimpleSelectStatement<$LessonTableTable, LessonData> localQuery(GetLessonRequest params) {
    return (db.select(db.lessonTable)..where(($LessonTableTable t) => t.id.equals(params.lessonId)));
  }

  /// Converts the gRPC response into a Drift row and inserts it via batch.
  ///
  /// Returns a closure (not a direct method) because FetchGroup wraps this
  /// inside `db.batch()` alongside SyncTable updates — all in one atomic write.
  ///
  /// Uses `InsertMode.insertOrReplace` so re-fetching the same lesson
  /// overwrites stale data without needing a separate update path.
  ///
  /// Returns the entity IDs so the FetchGroup can update entity-level
  /// sync timestamps (enabling cross-query cache deduplication).
  @override
  SaveRemoteFunction<GetLessonResponse> saveRemoteToLocal() {
    return (SampleDatabase database, Batch batch, GetLessonResponse remote) {
      final LessonMapper mapper = LessonMapper();
      final LessonData entity = mapper.convert<Lesson, LessonData>(remote.lesson);

      batch.insert(database.lessonTable, entity, mode: InsertMode.insertOrReplace);

      return <String>[entity.id];
    };
  }

  /// Direct conversion from gRPC response to domain entity.
  ///
  /// Used only on the very first fetch when no local data exists yet.
  /// After that, data flows through localQuery → mapLocalToEntity.
  @override
  Future<Lesson> remoteToEntity(GetLessonResponse remote) async {
    return remote.lesson;
  }

  /// Maps a Drift `LessonData` row to a domain `Lesson` on a worker isolate.
  ///
  /// Even though this mapping is simple for Lesson (3 fields), we run it
  /// on an isolate for consistency — complex entities with nested relations
  /// benefit significantly from off-main-thread mapping.
  ///
  /// The returned [Cancelable] allows the FetchGroup to abort the isolate
  /// work if the request is cancelled mid-mapping (checkpoint #6).
  @override
  Cancelable<Lesson> mapLocalToEntity(LessonData localData) {
    return workerManager.execute(
      () {
        final LessonMapper mapper = LessonMapper();
        return mapper.convert<LessonData, Lesson>(localData);
      },
      priority: WorkPriority.immediately,
    );
  }

  /// Generates cache keys for SyncTable tracking.
  ///
  /// - `queryName`: identifies this query type across the app
  /// - `queryId`: the specific lesson being fetched (enables per-entity mutex)
  /// - `entityName`: the Drift table name (enables cross-query entity dedup)
  @override
  CacheKeys getQueryCacheKey(GetLessonRequest params) {
    return CacheKeys(
      queryName: CourseCacheConstants.getLessonQuery,
      queryId: params.lessonId,
      entityName: CourseCacheConstants.lessonTable,
    );
  }

  /// Returns the lesson ID for entity-level sync tracking.
  ///
  /// For a single-entity FetchGroup this is trivial. For list FetchGroups,
  /// this would return all IDs in the list — enabling the SyncTable to
  /// know that "these N entities were all refreshed at time T".
  @override
  List<String> getEntityCacheIds(Lesson data) {
    return <String>[data.id];
  }
}