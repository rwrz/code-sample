import 'package:drift/drift.dart';

@DataClassName('SyncData')
class SyncTable extends Table {
  /// Unique key of the table reference
  TextColumn get id => text()();

  /// Database table or query name
  TextColumn get name => text()();

  /// QUERY | ENTITY
  TextColumn get type => text().map(const SyncTypeConverter())();

  DateTimeColumn get lastTimeUpdated => dateTime()();

  @override
  Set<Column> get primaryKey => {id, name, type};
}

enum SyncType { ENTITY, QUERY }

class SyncTypeConverter extends TypeConverter<SyncType, String> {
  const SyncTypeConverter();

  @override
  SyncType fromSql(String fromDb) {
    switch (fromDb) {
      case 'QUERY':
        return SyncType.QUERY;
      case 'ENTITY':
        return SyncType.ENTITY;
      default:
        throw Exception('Unknown SyncType value: $fromDb');
    }
  }

  @override
  String toSql(SyncType value) => value.name;
}
