import 'package:auto_mappr_annotation/auto_mappr_annotation.dart';

import '../../../../core/arch/data/local_db/drift/database.dart';
import '../sources/course.pb.dart';

import 'lesson_mapper.auto_mappr.dart';

/// Auto-generated bidirectional mapper between Drift LessonData and Proto Lesson.
///
/// `auto_mappr` generates the implementation at build time, eliminating
/// hand-written mapping boilerplate while preserving type safety.
@AutoMappr(<MapType<Object, Object>>[
  MapType<LessonData, Lesson>(reverse: true),
])
class LessonMapper extends $LessonMapper {}
