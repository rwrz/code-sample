import '../../../../core/arch/domain/fetch_group.dart';
import '../../../../core/arch/domain/request_context.dart';
import '../../data/sources/course.pb.dart';
import '../commands/upsert_lesson_command.dart';
import '../queries/get_lesson_query.dart';

abstract class LessonRepository {
  // Query operations — Future based
  Future<Lesson> get(GetLessonQueryParams params, {SyncPolicy? syncPolicy, RequestContext? context});

  // Query operations — Stream based (watch local DB for changes)
  Stream<Lesson> watchGet(GetLessonQueryParams params);

  // Command operations
  Future<Lesson> upsert(UpsertLessonCommandParams params);
}
