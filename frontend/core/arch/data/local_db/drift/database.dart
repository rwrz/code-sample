import 'package:drift/drift.dart';

// Tables: Sync infrastructure
import 'tables/sync_manager_helper.dart';

// Tables: Course (auto-generated from course.proto via protoc-gen-drift)
import 'tables/course/course.drift.dart';

// NOTE: In production, this file includes 50+ tables from all services.
// This sample shows only the course service tables.

@DriftDatabase(tables: <Type>[
  // Sync infrastructure
  SyncTable,

  // SERVICE: Course
  LessonTable,
])
class SampleDatabase extends _$SampleDatabase {
  SampleDatabase(super.e);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      onCreate: (Migrator m) async {
        await m.createAll();
      },
      onUpgrade: (Migrator m, int from, int to) async {
        // Schema migrations go here
      },
    );
  }
}
