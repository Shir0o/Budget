import 'civil_date.dart';
import 'money.dart';

/// Where an Asset is in its life.
enum AssetStatus { active, retired, sold }

/// A physical durable good tracked as an analytical overlay. It never
/// changes cash, envelope or Ready to Assign math (ticket 19).
final class Asset {
  const Asset({
    required this.id,
    required this.name,
    this.status = AssetStatus.active,
    required this.acquiredDate,
    required this.initialCost,
    this.resaleProceeds = Money.zero,
    this.expectedLifespanDays,
    this.retiredDate,
    this.memo = '',
    this.linkedTransactionLineIds = const {},
    this.replacementTargetCategoryId,
  });

  factory Asset.fromJson(Map<String, Object?> json) => Asset(
    id: json['assetId'] as String? ?? json['id'] as String,
    name: json['name'] as String,
    status: AssetStatus.values.byName(
      json['status'] as String? ?? AssetStatus.active.name,
    ),
    acquiredDate: CivilDate.parse(json['acquiredDate'] as String),
    initialCost: Money(json['initialCostCents'] as int),
    resaleProceeds: Money(json['resaleProceedsCents'] as int? ?? 0),
    expectedLifespanDays: json['expectedLifespanDays'] as int?,
    retiredDate: switch (json['retiredDate']) {
      final String iso => CivilDate.parse(iso),
      _ => null,
    },
    memo: json['memo'] as String? ?? '',
    linkedTransactionLineIds:
        (json['linkedTransactionLineIds'] as List?)?.cast<String>().toSet() ??
        const {},
    replacementTargetCategoryId: json['replacementTargetCategoryId'] as String?,
  );

  final String id;
  final String name;
  final AssetStatus status;
  final CivilDate acquiredDate;
  final Money initialCost;
  final Money resaleProceeds;
  final int? expectedLifespanDays;
  final CivilDate? retiredDate;
  final String memo;
  final Set<String> linkedTransactionLineIds;
  final String? replacementTargetCategoryId;

  Asset copyWith({
    String? name,
    AssetStatus? status,
    CivilDate? acquiredDate,
    Money? initialCost,
    Money? resaleProceeds,
    int? expectedLifespanDays,
    bool clearExpectedLifespan = false,
    CivilDate? retiredDate,
    bool clearRetiredDate = false,
    String? memo,
    Set<String>? linkedTransactionLineIds,
    String? replacementTargetCategoryId,
    bool clearReplacementTarget = false,
  }) => Asset(
    id: id,
    name: name ?? this.name,
    status: status ?? this.status,
    acquiredDate: acquiredDate ?? this.acquiredDate,
    initialCost: initialCost ?? this.initialCost,
    resaleProceeds: resaleProceeds ?? this.resaleProceeds,
    expectedLifespanDays: clearExpectedLifespan
        ? null
        : expectedLifespanDays ?? this.expectedLifespanDays,
    retiredDate: clearRetiredDate ? null : retiredDate ?? this.retiredDate,
    memo: memo ?? this.memo,
    linkedTransactionLineIds:
        linkedTransactionLineIds ?? this.linkedTransactionLineIds,
    replacementTargetCategoryId: clearReplacementTarget
        ? null
        : replacementTargetCategoryId ?? this.replacementTargetCategoryId,
  );

  Map<String, Object?> toJson() => {
    'assetId': id,
    'name': name,
    'status': status.name,
    'acquiredDate': acquiredDate.toIso(),
    'initialCostCents': initialCost.cents,
    'resaleProceedsCents': resaleProceeds.cents,
    if (expectedLifespanDays case final int days) 'expectedLifespanDays': days,
    if (retiredDate case final CivilDate date) 'retiredDate': date.toIso(),
    'memo': memo,
    'linkedTransactionLineIds': linkedTransactionLineIds.toList(),
    if (replacementTargetCategoryId case final String id)
      'replacementTargetCategoryId': id,
  };
}

/// One logged use of an Asset.
final class AssetUse {
  const AssetUse({
    required this.id,
    required this.assetId,
    required this.loggedAt,
    this.note = '',
  });

  final String id;
  final String assetId;
  final DateTime loggedAt;
  final String note;
}

/// Cost-of-ownership numbers for one Asset. Every amount is in whole cents;
/// per-day and per-month figures are rounded to the nearest cent.
final class AssetMetrics {
  const AssetMetrics({
    required this.totalCost,
    required this.netCost,
    required this.daysActive,
    required this.costPerDay,
    required this.costPerMonth,
    required this.lifespanProgress,
    required this.totalUses,
    required this.costPerUse,
  });

  final Money totalCost;
  final Money netCost;
  final int daysActive;
  final Money costPerDay;
  final Money costPerMonth;

  /// 0 to 100, or null when the Asset has no expected lifespan.
  final int? lifespanProgress;
  final int totalUses;

  /// Net cost per use, or total cost while no use is logged.
  final Money? costPerUse;
}

/// Computes [AssetMetrics] from an Asset, the sum of its linked upgrade and
/// repair lines, its use count, and today's date.
AssetMetrics assetMetrics(
  Asset asset, {
  required Money linkedCost,
  required int totalUses,
  required CivilDate today,
}) {
  final end = asset.retiredDate ?? today;
  final rawDays = _dayNumber(end) - _dayNumber(asset.acquiredDate) + 1;
  final days = rawDays < 1 ? 1 : rawDays;
  final total = asset.initialCost + linkedCost;
  final net = total - asset.resaleProceeds;
  final perDay = (net.cents / days).round();
  final perMonth = (net.cents * 36525 / (1200 * days)).round();
  final progress = asset.expectedLifespanDays == null
      ? null
      : (days * 100 ~/ asset.expectedLifespanDays!).clamp(0, 100);
  return AssetMetrics(
    totalCost: total,
    netCost: net,
    daysActive: days,
    costPerDay: Money(perDay),
    costPerMonth: Money(perMonth),
    lifespanProgress: progress,
    totalUses: totalUses,
    costPerUse: totalUses == 0 ? total : Money((net.cents / totalUses).round()),
  );
}

int _dayNumber(CivilDate date) =>
    DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;
