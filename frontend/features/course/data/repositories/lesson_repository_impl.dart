import 'package:drift/drift.dart';
import 'package:get_it/get_it.dart';
import 'package:worker_manager/worker_manager.dart';

import '../../../../core/arch/data/local_db/drift/database.dart';
import '../../../../core/arch/data/local_db/drift/tables/sync_manager_helper.dart';
import '../../../../core/arch/domain/core_error.dart';
import '../../../../core/arch/domain/fetch_group.dart';
import '../../../../core/arch/domain/request_context.dart';
import '../../domain/commands/upsert_lesson_command.dart';
import '../../domain/queries/get_lesson_query.dart';
import '../../domain/repositories/lesson_repository.dart';
import '../mappers/lesson_mapper.dart';
import '../sources/course.pb.dart';
import '../sources/course_grpc.dart';
import 'constants/cache_constants.dart';
import 'fetch_groups/get_lesson_fg.dart';

class LessonRepositoryImpl extends LessonRepository {
  // Dependencies
  SampleDatabase get _db => GetIt.instance.get();
  final CourseGrpc _grpc = GetIt.instance.get();

  // Fetch group for read operations
  late final GetLessonFG _getFG = GetLessonFG(_grpc);

  // READ OPERATIONS (using Fetch Groups)

  @override
  Future<Lesson> get(GetLessonQueryParams params, {SyncPolicy? syncPolicy, RequestContext? context}) async {
    return _getFG.execute(GetLessonRequest(lessonId: params.id), syncPolicy: syncPolicy, context: context);
  }

  @override
  Stream<Lesson> watchGet(GetLessonQueryParams params) {
    return _getFG.localQuery(GetLessonRequest(lessonId: params.id)).watchSingle().asyncMap((data) {
      final Cancelable<Lesson> cancelable = workerManager.execute(
        () {
          final mapper = LessonMapper();
          return mapper.convert<LessonData, Lesson>(data);
        },
        priority: WorkPriority.immediately,
      );
      return cancelable.future;
    });
  }

  // MUTATION OPERATIONS (Commands)

  @override
  Future<Lesson> upsert(UpsertLessonCommandParams params) async {
    // 1. Make the gRPC call
    final response = await _grpc.upsertLesson(
      UpsertLessonRequest(
        id: params.id,
        name: params.name,
        description: params.description,
      ),
    );

    // 2. Handle potential errors
    if (!response.success) {
      throw CoreError.unknown('Error upserting Lesson ${params.id}: ${response.error}');
    }

    // 3. Invalidate cache and update local DB
    await _invalidateCachesAndUpdateLocal(response.lesson);

    return response.lesson;
  }

  /// Handles cache invalidation and local DB updates after a mutation.
  Future<void> _invalidateCachesAndUpdateLocal(Lesson entity) async {
    final batchFunc = (SampleDatabase db, Batch batch) {
      final mapper = LessonMapper();
      final entityData = mapper.convert<Lesson, LessonData>(entity);

      // 1. Update local entity table
      batch.insert(db.lessonTable, entityData, mode: InsertMode.insertOrReplace);

      // 2. Update this entity's sync timestamp
      batch.insert(
          db.syncTable,
          SyncData(
              id: entity.id,
              name: CourseCacheConstants.lessonTable,
              type: SyncType.ENTITY,
              lastTimeUpdated: DateTime.now()),
          mode: InsertMode.insertOrReplace);

      // 3. Invalidate related query caches (forces re-fetch on next access)
      batch.deleteWhere(
          db.syncTable,
          ($SyncTableTable t) => Expression.or([
                t.name.equals(CourseCacheConstants.getLessonQuery),
              ]));
    };

    await _db.batch((batch) => batchFunc(_db, batch));
  }
}
