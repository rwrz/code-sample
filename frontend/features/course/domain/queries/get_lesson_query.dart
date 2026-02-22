import '../../../../core/arch/domain/cqrs/query.dart';
import '../../data/sources/course.pb.dart';

abstract class GetLessonQuery extends Query<Lesson, GetLessonQueryParams> {}

class GetLessonQueryParams extends QueryNoParams {
  const GetLessonQueryParams({required this.id}) : super();

  final String id;

  @override
  List<Object> get props => <Object>[id];
}
