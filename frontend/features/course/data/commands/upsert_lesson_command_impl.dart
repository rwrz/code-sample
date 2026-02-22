import '../../../../core/arch/domain/app_result.dart';
import '../../../../core/arch/domain/core_error.dart';
import '../../data/sources/course.pb.dart';
import '../../domain/commands/upsert_lesson_command.dart';
import '../../domain/repositories/lesson_repository.dart';
import 'package:get_it/get_it.dart';

class UpsertLessonCommandImpl implements UpsertLessonCommand {
  UpsertLessonCommandImpl();

  LessonRepository get _repository => GetIt.instance.get();

  @override
  Future<AppResult<Lesson>> call(UpsertLessonCommandParams params) async {
    try {
      return AppResult<Lesson>.data(await _repository.upsert(params));
    } on CoreError catch (err) {
      return AppResult<Lesson>.error(err);
    } catch (err, stack) {
      return AppResult<Lesson>.error(UnknownError(err.toString(), stack));
    }
  }
}
