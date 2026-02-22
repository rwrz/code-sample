/// Provides a sealed class hierarchy to represent the outcome of asynchronous operations.
/// Supports loading, data, and error states, aiding in error handling and state management.
///
/// Usage:
/// ```dart
/// AppResult<User> profileResult = await fetchUserProfile();
/// switch (profileResult) {
///   case AppLoading():
///     // Show loading indicator
///   case AppData(data: final user):
///     // Display user data
///   case AppError(failure: final error):
///     // Handle the error
/// }
/// ```
import 'core_error.dart';

sealed class AppResult<T> {
  const AppResult();

  const factory AppResult.loading() = AppLoading<T>;
  const factory AppResult.error(CoreError error) = AppError<T>;
  const factory AppResult.data(T data) = AppData<T>;
}

class AppLoading<T> extends AppResult<T> {
  const AppLoading();
}

class AppData<T> extends AppResult<T> {
  const AppData(this.data);
  final T data;
}

class AppError<T> extends AppResult<T> {
  const AppError(this.failure);
  final CoreError failure;
}
