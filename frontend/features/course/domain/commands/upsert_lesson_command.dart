import '../../../../core/arch/domain/cqrs/command.dart';
import '../../data/sources/course.pb.dart';

abstract class UpsertLessonCommand extends Command<Lesson, UpsertLessonCommandParams> {}

class UpsertLessonCommandParams extends CommandNoParams {
  const UpsertLessonCommandParams({
    this.id,
    required this.name,
    required this.description,
  });

  final String? id; // Null for create, provided for update
  final String name;
  final String description;

  @override
  List<Object?> get props => <Object?>[id, name, description];
}
