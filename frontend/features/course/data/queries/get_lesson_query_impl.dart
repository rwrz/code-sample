import '../../../../core/arch/domain/app_result.dart';
import '../../../../core/arch/domain/core_error.dart';
import '../../../../core/arch/domain/cqrs/query.dart';
import '../../../../core/arch/domain/fetch_group.dart';
import '../../../../core/arch/domain/request_context.dart';
import '../../data/sources/course.pb.dart';
import '../../domain/queries/get_lesson_query.dart';
import '../../domain/repositories/lesson_repository.dart';
import 'package:get_it/get_it.dart';

class GetLessonQueryImpl implements GetLessonQuery {
  GetLessonQueryImpl();

  final LessonRepository _repository = GetIt.instance.get();

  @override
  Future<AppResult<Lesson>> once(GetLessonQueryParams params,
      {SyncPolicy? syncPolicy, RequestContext? context}) async {
    try {
      final Lesson result = await _repository.get(params, syncPolicy: syncPolicy, context: context);
      return AppResult<Lesson>.data(result);
    } on FetchNotFoundError {
      return _notFoundError(params);
    } catch (err, stack) {
      return AppResult<Lesson>.error(CoreError.unknown(err.toString(), stack));
    }
  }

  @override
  Stream<AppResult<Lesson>> stream(GetLessonQueryParams params,
      {bool fireImmediately = true, SyncPolicy? syncPolicy, RequestContext? context}) {
    return watchWithInitialResult<Lesson>(
      initialFetch: (SyncPolicy? fetchSyncPolicy) => once(
        params,
        syncPolicy: fetchSyncPolicy ?? syncPolicy,
        context: context,
      ),
      watch: () => _repository.watchGet(params),
      onNotFound: () => _notFoundError(params),
      fireImmediately: fireImmediately,
      context: context,
    );
  }

  AppResult<Lesson> _notFoundError(GetLessonQueryParams params) {
    return AppResult<Lesson>.error(
      NotFoundError<GetLessonQueryParams>('not found', params, StackTrace.current),
    );
  }
}
