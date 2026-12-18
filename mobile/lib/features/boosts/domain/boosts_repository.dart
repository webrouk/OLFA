import '../../../shared/models/models.dart';

/// Boost credits, the running boost, and the member's exposure.
abstract interface class BoostsRepository {
  /// Credits held, the next one, the running/last boost and today's exposure.
  Future<BoostStatus> status();

  /// Spends the credit that expires first and boosts the profile now.
  Future<BoostStatus> start();
}
