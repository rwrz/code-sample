import 'package:equatable/equatable.dart';

import '../app_result.dart';

abstract class Command<Type, Params extends CommandNoParams> {
  /// [call] will execute the command and return its response [Type]
  Future<AppResult<Type>> call(Params params);
}

abstract class CommandNoParams extends Equatable {
  const CommandNoParams();

  @override
  List<Object?> get props => <Object?>[];
}
