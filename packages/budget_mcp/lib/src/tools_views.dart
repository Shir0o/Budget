part of 'tools.dart';

// The cloud MCP server's summaries and edit requests (ADR 0004, amended).
//
// A Worker on Cloudflare's free plan has 10 ms of CPU a call, far too little
// to open and replay a whole budget. So after each sync the phone or the Mac
// leaves compact summaries of what the read tools answer in Drive, and the
// server reads only those. A write tool doesn't change the budget there: it
// leaves a request, which the app applies through its own engine the next
// time it opens, as `mcp:<client>`.

/// The summaries' format. A server that finds another refuses to read them.
const mcpViewVersion = 1;

/// How many items one list file holds, so a page opens one or two small
/// files.
const mcpViewChunk = 100;

/// How far back and ahead `get_month` and `list_targets` are summarized.
const mcpViewMonthsBack = 24;
const mcpViewMonthsAhead = 2;

/// How many Change History entries the summaries keep, newest first, for
/// every actor and for each kind of actor.
const mcpViewHistoryCap = 500;

/// How many applied requests the index remembers for `list_requests`.
const mcpViewRequestCap = 100;

/// The most months one `get_category_history` call returns.
const categoryHistoryMaxMonths = 24;

/// [months], one Category's history newest first, cut to [request]'s
/// window: `months` months back from `month`, which defaults to
/// [thisMonth].
Map<String, Object?> categoryHistoryWindow(
  List<Map<String, Object?>> months,
  ToolRequest request,
  CalendarMonth thisMonth,
) {
  final through = request.month('month', thisMonth);
  final count = request.intIn(
    'months',
    min: 1,
    max: categoryHistoryMaxMonths,
    fallback: 6,
  );
  final from = _shiftMonth(through, 1 - count);
  CalendarMonth monthOf(Map<String, Object?> month) =>
      CalendarMonth.parse(month['month'] as String);
  bool shows(CalendarMonth at) =>
      at.compareTo(from) >= 0 && at.compareTo(through) <= 0;

  return {
    'from': from.toIso(),
    'through': through.toIso(),
    'months': [
      for (final month in months)
        if (shows(monthOf(month))) month,
    ],
    'hasOlder': months.any((month) => monthOf(month).compareTo(from) < 0),
  };
}

/// What the app leaves in Drive for the cloud server: a small [index] and
/// [files], each named by what it holds (`m/2026-11` is November's month
/// view, `t/2026-11/1` the first 100 of its transactions).
final class McpViewSet {
  const McpViewSet(this.index, this.files);

  final Map<String, Object?> index;
  final Map<String, Map<String, Object?>> files;
}

/// Builds the summaries for [events], one budget's whole log, as the phone
/// or the Mac does after it syncs. [platform] is `android` or `mac`;
/// [requests] are the edit requests applied so far, newest first, which
/// `list_requests` reports. Every string is redacted, as the read tools'
/// answers are.
McpViewSet buildMcpViews({
  required List<Event> events,
  required String budgetId,
  required String platform,
  List<Map<String, Object?>> requests = const [],
  BudgetState? state,
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  final tools = BudgetTools(
    store: InMemoryMcpStore(),
    events: InMemoryEventSource(),
    writes: InMemoryBudgetWrites(),
    now: () => clock,
  );
  state ??= BudgetState.replay(events);
  final budget = McpBudget(
    id: budgetId,
    name: state.budget?.name ?? 'Budget',
    store: '',
  );
  final files = <String, Map<String, Object?>>{};
  final lists = <String, Object?>{};

  void list(String name, List<Map<String, Object?>> items) {
    final chunks = (items.length + mcpViewChunk - 1) ~/ mcpViewChunk;
    lists[name] = {'total': items.length, 'chunks': chunks};
    for (var i = 0; i < chunks; i++) {
      final end = (i + 1) * mcpViewChunk;
      files['$name/${i + 1}'] = {
        'items': items.sublist(
          i * mcpViewChunk,
          end < items.length ? end : items.length,
        ),
      };
    }
  }

  Map<String, Object?> redact(Map<String, Object?> content) =>
      tools._redact(content);

  // Transactions, newest first in search_transactions' order, a list a
  // month. The ids file maps each id's tail to its month for
  // get_transaction.
  final ordered = state.transactions.toList();
  final position = {for (final (i, t) in ordered.indexed) t.id: i};
  ordered.sort((a, b) {
    final byDate = b.date.compareTo(a.date);
    return byDate != 0 ? byDate : position[b.id]! - position[a.id]!;
  });
  final byMonth = <String, List<Map<String, Object?>>>{};
  final idTails = <String, List<String>>{};
  for (final transaction in ordered) {
    final month = CalendarMonth.of(transaction.date).toIso();
    byMonth
        .putIfAbsent(month, () => [])
        .add(redact(tools._transactionJson(state, transaction)));
    idTails.putIfAbsent(month, () => []).add(mcpIdTail(transaction.id));
  }
  for (final MapEntry(:key, :value) in byMonth.entries) {
    list('t/$key', value);
  }
  files['ids'] = {
    for (final MapEntry(:key, :value) in idTails.entries) key: value.join(','),
  };

  // Month views and targets, two years back to two months ahead.
  final thisMonth = tools._thisMonth();
  var first = _shiftMonth(thisMonth, -mcpViewMonthsBack);
  if (ordered.isNotEmpty) {
    final earliest = CalendarMonth.of(ordered.last.date);
    if (earliest.compareTo(first) > 0) first = earliest;
  }
  final last = _shiftMonth(thisMonth, mcpViewMonthsAhead);
  final monthViews = <String>[];
  for (var month = first; month.compareTo(last) <= 0;) {
    final request = ToolRequest('get_month', {'month': month.toIso()});
    files['m/${month.toIso()}'] = redact({
      'month': tools._month(state, budget, request),
      'targets': tools._targets(state, budget, request),
    });
    monthViews.add(month.toIso());
    month = _shiftMonth(month, 1);
  }

  // Forecasts from each of the next twelve months.
  files['f'] = {
    'byStart': {
      for (var i = 0; i < 12; i++)
        _shiftMonth(thisMonth, i).toIso(): redact(
          tools._forecast(
            state,
            budget,
            ToolRequest('get_forecast', {
              'month': _shiftMonth(thisMonth, i).toIso(),
              'months': 12,
            }),
          ),
        ),
    },
  };

  // Lines still to Review.
  list('u', [
    for (final item in state.reviewQueue)
      redact(tools._reviewItemJson(state, item)),
  ]);

  // The business report of every year with transactions.
  final years = <int>{
    clock.year,
    for (final transaction in ordered) transaction.date.year,
  };
  for (final year in years) {
    final report = state.businessReport(year);
    files['b/$year'] = redact(tools._businessSummary(budget, year, report));
    list('bl/$year', [
      for (final line in report.lines) redact(tools._businessLineJson(line)),
    ]);
  }

  // Change History, newest first, for everyone and each kind of actor.
  final history = ChangeHistory.of(events);
  final all = history.entries();
  final historyTotals = <String, int>{'all': all.length};
  list('h/all', [
    for (final entry in all.take(mcpViewHistoryCap))
      redact(tools._historyEntryJson(entry)),
  ]);
  for (final kind in ActorKind.values) {
    final entries = history.entries(filter: HistoryFilter(actors: {kind}));
    if (entries.isEmpty) continue;
    historyTotals[kind.name] = entries.length;
    list('h/${kind.name}', [
      for (final entry in entries.take(mcpViewHistoryCap))
        redact(tools._historyEntryJson(entry)),
    ]);
  }

  // Each Category's history from two years back on, for
  // get_category_history.
  final historyFrom = _shiftMonth(thisMonth, -mcpViewMonthsBack);
  final ids = [for (final category in state.categories) category.id];
  final histories = CategoryHistory.all(state, history, ids);
  for (final category in state.categories) {
    final months = histories[category.id]!.months;
    files['c/${category.id}'] = redact({
      'category': category.name,
      'months': [
        for (final month in months)
          if (month.month.compareTo(historyFrom) >= 0)
            tools._categoryMonthJson(state, month),
      ],
      'hasOlder': months.any((month) => month.month.compareTo(historyFrom) < 0),
    });
  }

  final index = <String, Object?>{
    'version': mcpViewVersion,
    'budgetId': budgetId,
    'name': redact({'name': budget.name})['name'],
    'builtAt': clock.toUtc().toIso8601String(),
    'builtBy': platform,
    'thisMonth': thisMonth.toIso(),
    'monthViews': monthViews,
    'months': {
      for (final MapEntry(:key, :value) in byMonth.entries) key: value.length,
    },
    'years': (years.toList()..sort()),
    'lists': lists,
    'historyTotals': historyTotals,
    // Each Category's history is in `c/<categoryId>`.
    'categoryHistory': true,
    'categories': redact(tools._categories(state, budget)),
    'accounts': redact(tools._accounts(state, budget)),
    'schedules': redact(tools._schedules(state, budget)),
    // The write tools this app applies, so a cloud server built before one
    // of them can still offer it (ADR 0004, amended).
    'writeTools': [for (final spec in BudgetTools.writeSpecs) spec.toJson()],
    'requests': [
      for (final request in requests.take(mcpViewRequestCap)) redact(request),
    ],
  };
  return McpViewSet(index, files);
}

CalendarMonth _shiftMonth(CalendarMonth month, int by) {
  final index = month.year * 12 + month.month - 1 + by;
  return CalendarMonth(index ~/ 12, index % 12 + 1);
}

/// The last eight characters of [id], which the ids file keys a
/// transaction's month by.
String mcpIdTail(String id) =>
    id.length <= 8 ? id : id.substring(id.length - 8);

/// The summaries the cloud server reads, as the Drive folder holds them.
abstract interface class McpViewFiles {
  /// The newest index, or null when no app has left one yet.
  Map<String, Object?>? get index;

  /// The file [name] (`m/2026-11`, `t/2026-11/1`), or null when the index
  /// names none.
  Future<Map<String, Object?>?> open(String name);
}

/// The read tools over the summaries alone, for the cloud server. Each call
/// opens the index and the one or two files it needs.
final class McpViewReads {
  McpViewReads({required this.files, required this.mode, DateTime? now})
    : _now = now ?? DateTime.now();

  final McpViewFiles files;
  final McpMode mode;
  final DateTime _now;

  /// How many list files one search may open, so a call stays small. A
  /// search that runs out says where it stopped.
  static const searchChunks = 3;

  static const noSummaries =
      'The budget has no summary for AI apps yet. Open Budget on the phone '
      'or the Mac with Encrypted sync on, then try again.';

  /// Runs read tool [request].
  Future<ToolResult> call(ToolRequest request) async {
    try {
      final index = files.index;
      if (index == null) return ToolResult.error(noSummaries);
      if (index['version'] != mcpViewVersion) {
        return ToolResult.error(
          'The budget’s summary is from another version of Budget. Update '
          'the app and this server to the same release.',
        );
      }
      final budgetId = index['budgetId'] as String;
      if (request.name == 'list_budgets') {
        return ToolResult({
          'budgets': [
            {'id': budgetId, 'name': index['name'], 'mode': mode.label},
          ],
          'asOf': index['builtAt'],
        });
      }
      if (request.requireString('budgetId') != budgetId) {
        throw const _Refusal('No budget with that id.');
      }
      final content = switch (request.name) {
        'get_month' => await _monthPart(index, request, 'month'),
        'list_targets' => await _monthPart(index, request, 'targets'),
        'list_categories' => _map(index['categories']),
        'list_accounts' => _map(index['accounts']),
        'list_schedules' => switch (index['schedules']) {
          final Map<Object?, Object?> schedules => _map(schedules),
          _ => throw const _Refusal(
            'The budget’s summary has no Scheduled Transactions yet. Update '
            'Budget on the phone or the Mac and open it, then try again.',
          ),
        },
        'search_transactions' => await _search(index, request),
        'get_transaction' => await _transaction(index, request),
        'list_unreviewed' => await _list(index, request, 'u', 'lines'),
        'get_forecast' => await _forecast(index, request),
        'get_business_report' => await _business(index, request),
        'get_change_history' => await _history(index, request),
        'get_category_history' => await _categoryHistory(index, request),
        _ => throw _Refusal('No tool named “${request.name}”.'),
      };
      return ToolResult({
        ...content,
        'budgetId': budgetId,
        'asOf': index['builtAt'],
      });
    } on _Refusal catch (refusal) {
      return ToolResult.error(refusal.message);
    }
  }

  CalendarMonth get _thisMonth =>
      CalendarMonth.of(CivilDate.fromDateTime(_now));

  Future<Map<String, Object?>> _monthPart(
    Map<String, Object?> index,
    ToolRequest request,
    String part,
  ) async {
    final month = request.month('month', _thisMonth).toIso();
    final body = await files.open('m/$month');
    if (body == null) {
      final months = (index['monthViews'] as List).cast<String>();
      throw _Refusal(
        'The summary covers ${months.first} to ${months.last}, not $month. '
        'Open Budget on the phone or the Mac to refresh it, or use the app '
        'for older months.',
      );
    }
    return _map(body[part]);
  }

  Future<Map<String, Object?>> _forecast(
    Map<String, Object?> index,
    ToolRequest request,
  ) async {
    final months = request.intIn('months', min: 1, max: 12, fallback: 12);
    final start = request.month('month', _thisMonth).toIso();
    final body = await files.open('f');
    final forecast = (body?['byStart'] as Map?)?[start];
    if (forecast is! Map) {
      throw _Refusal(
        'The summary has forecasts from ${index['thisMonth']} on, not from '
        '$start. Open Budget on the phone or the Mac to refresh it.',
      );
    }
    final content = forecast.cast<String, Object?>();
    return {
      ...content,
      'months': (content['months'] as List).take(months).toList(),
    };
  }

  /// One page of the list [name], under [key].
  Future<Map<String, Object?>> _list(
    Map<String, Object?> index,
    ToolRequest request,
    String name,
    String key, {
    int? total,
  }) async {
    final meta = (index['lists'] as Map)[name] as Map?;
    final stored = meta?['total'] as int? ?? 0;
    final (page, size) = _paging(request);
    final start = (page - 1) * size;
    final end = start + size < stored ? start + size : stored;
    final items = <Object?>[];
    if (start < end) {
      final firstChunk = start ~/ mcpViewChunk;
      final lastChunk = (end - 1) ~/ mcpViewChunk;
      final loaded = <Object?>[];
      for (var chunk = firstChunk; chunk <= lastChunk; chunk++) {
        final body = await files.open('$name/${chunk + 1}');
        loaded.addAll(body?['items'] as List? ?? const []);
      }
      final offset = start - firstChunk * mcpViewChunk;
      items.addAll(loaded.skip(offset).take(end - start));
    }
    final all = total ?? stored;
    return {
      'page': page,
      'pageSize': size,
      'total': all,
      'hasMore': page * size < stored,
      key: items,
      if (all > stored && end >= stored)
        'note':
            'The summary keeps the newest $stored of $all. The app has the '
            'rest.',
    };
  }

  (int, int) _paging(ToolRequest request) {
    final limit = request.integer('limit') ?? defaultPageSize;
    final page = request.integer('page') ?? 1;
    return (
      page < 1 ? 1 : page,
      limit < 1 ? 1 : (limit > maxPageSize ? maxPageSize : limit),
    );
  }

  Future<Map<String, Object?>> _business(
    Map<String, Object?> index,
    ToolRequest request,
  ) async {
    final year = request.integer('year') ?? _now.year;
    final summary = await files.open('b/$year');
    if (summary == null) {
      final years = (index['years'] as List).cast<int>();
      throw _Refusal(
        'The summary has business reports for ${years.join(', ')}, not '
        '$year.',
      );
    }
    final lines = await _list(index, request, 'bl/$year', 'lines');
    return {
      for (final entry in summary.entries)
        if (entry.key != 'warnings' && entry.key != 'footer')
          entry.key: entry.value,
      ...lines,
      'warnings': summary['warnings'],
      'footer': summary['footer'],
    };
  }

  Future<Map<String, Object?>> _history(
    Map<String, Object?> index,
    ToolRequest request,
  ) async {
    final actor = request.string('actor');
    if (actor != null && ActorKind.values.asNameMap()[actor] == null) {
      throw const _Refusal('“actor” must name a kind of Actor.');
    }
    final name = actor ?? 'all';
    final totals = (index['historyTotals'] as Map).cast<String, Object?>();
    return _list(
      index,
      request,
      'h/$name',
      'entries',
      total: totals[name] as int? ?? 0,
    );
  }

  Future<Map<String, Object?>> _categoryHistory(
    Map<String, Object?> index,
    ToolRequest request,
  ) async {
    final categoryId = request.requireString('categoryId');
    final body = await files.open('c/$categoryId');
    if (body == null) {
      if (index['categoryHistory'] != true) {
        throw const _Refusal(
          'The budget’s summary has no Category history yet. Update Budget '
          'on the phone or the Mac and open it, then try again.',
        );
      }
      throw const _Refusal('No Category with that id.');
    }
    final months = [
      for (final month in body['months'] as List)
        (month as Map).cast<String, Object?>(),
    ];
    final window = categoryHistoryWindow(months, request, _thisMonth);
    final kept = _shiftMonth(
      CalendarMonth.parse(index['thisMonth'] as String),
      -mcpViewMonthsBack,
    );
    final cut =
        body['hasOlder'] == true &&
        CalendarMonth.parse(window['from'] as String).compareTo(kept) < 0;
    return {
      'categoryId': categoryId,
      'category': body['category'],
      ...window,
      'hasOlder': window['hasOlder'] == true || body['hasOlder'] == true,
      if (cut)
        'note':
            'The summary keeps months from ${kept.toIso()} on. The app has '
            'the rest.',
    };
  }

  Future<Map<String, Object?>> _transaction(
    Map<String, Object?> index,
    ToolRequest request,
  ) async {
    final id = request.requireString('transactionId');
    final ids = await files.open('ids') ?? const {};
    final tail = mcpIdTail(id);
    final lists = index['lists'] as Map;
    for (final MapEntry(:key, :value) in ids.entries) {
      if (!(value as String).split(',').contains(tail)) continue;
      final chunks = (lists['t/$key'] as Map?)?['chunks'] as int? ?? 0;
      for (var chunk = 1; chunk <= chunks; chunk++) {
        final body = await files.open('t/$key/$chunk');
        for (final item in body?['items'] as List? ?? const []) {
          if (item is Map && item['id'] == id) return {'transaction': item};
        }
      }
    }
    throw const _Refusal('No transaction with that id.');
  }

  Future<Map<String, Object?>> _search(
    Map<String, Object?> index,
    ToolRequest request,
  ) async {
    final accountId = request.string('accountId');
    final categoryId = request.string('categoryId');
    final from = request.date('from');
    final to = request.date('to');
    final payee = request.string('payee')?.toLowerCase();
    final reviewed = request.boolean('reviewed');
    final (page, size) = _paging(request);
    final start = (page - 1) * size;
    final fromMonth = from == null ? null : CalendarMonth.of(from).toIso();
    final toMonth = to == null ? null : CalendarMonth.of(to).toIso();
    final counts = (index['months'] as Map).cast<String, Object?>();
    final lists = index['lists'] as Map;
    final onBudgetById = <String, bool>{
      for (final account
          in (index['accounts'] as Map)['accounts'] as List? ?? const [])
        if (account is Map && account['id'] is String)
          account['id'] as String: account['onBudget'] as bool? ?? true,
    };
    final months = [
      for (final month in counts.keys)
        if ((fromMonth == null || month.compareTo(fromMonth) >= 0) &&
            (toMonth == null || month.compareTo(toMonth) <= 0))
          month,
    ]..sort((a, b) => b.compareTo(a));
    final byField =
        accountId != null ||
        categoryId != null ||
        payee != null ||
        reviewed != null;

    bool matches(Map<Object?, Object?> t) {
      final date = t['date'] as String;
      if (from != null && date.compareTo(from.toIso()) < 0) return false;
      if (to != null && date.compareTo(to.toIso()) > 0) return false;
      if (accountId != null && t['accountId'] != accountId) return false;
      final lines = (t['lines'] as List).cast<Map<Object?, Object?>>();
      if (categoryId != null &&
          !lines.any((line) => line['categoryId'] == categoryId)) {
        return false;
      }
      if (payee != null &&
          !(t['payee'] as String).toLowerCase().contains(payee)) {
        return false;
      }
      if (reviewed != null &&
          (reviewed
              ? !lines.every((line) => line['reviewed'] == true)
              : t['transferAccountId'] != null ||
                    !(onBudgetById[t['accountId']] ?? true) ||
                    lines.every((line) => line['reviewed'] == true))) {
        return false;
      }
      return true;
    }

    Future<List<Object?>> chunk(String month, int number) async {
      final body = await files.open('t/$month/$number');
      return body?['items'] as List? ?? const [];
    }

    int chunksOf(String month) =>
        (lists['t/$month'] as Map?)?['chunks'] as int? ?? 0;

    final page_ = <Object?>[];
    if (!byField) {
      // Months wholly inside the dates are counted from the index, so only
      // the page's own files are opened; the first and last month of a date
      // range are opened and filtered.
      var seen = 0;
      for (final month in months) {
        // A month the dates cut into, not one they cover whole.
        final edge =
            (month == fromMonth && from!.day != 1) ||
            (month == toMonth &&
                to!.day != DateTime.utc(to.year, to.month + 1, 0).day);
        if (!edge) {
          final count = counts[month] as int;
          final pageEnd = start + size;
          if (seen + count > start && seen < pageEnd && page_.length < size) {
            final from_ = start > seen ? start - seen : 0;
            final to_ = pageEnd - seen < count ? pageEnd - seen : count;
            for (
              var c = from_ ~/ mcpViewChunk;
              c <= (to_ - 1) ~/ mcpViewChunk;
              c++
            ) {
              final items = await chunk(month, c + 1);
              for (var i = 0; i < items.length; i++) {
                final at = c * mcpViewChunk + i;
                if (at >= from_ && at < to_) page_.add(items[i]);
              }
            }
          }
          seen += count;
          continue;
        }
        for (var c = 1; c <= chunksOf(month); c++) {
          for (final item in await chunk(month, c)) {
            if (item is! Map || !matches(item)) continue;
            if (seen >= start && page_.length < size) page_.add(item);
            seen++;
          }
        }
      }
      return {
        'page': page,
        'pageSize': size,
        'total': seen,
        'hasMore': page * size < seen,
        'transactions': page_,
      };
    }

    // Filtered by account, Category, payee or Reviewed: read newest first,
    // a few files at most, and say where the search stopped.
    final wanted = start + size;
    var found = 0;
    var opened = 0;
    String? stoppedAt;
    outer:
    for (final month in months) {
      for (var c = 1; c <= chunksOf(month); c++) {
        if (found > wanted) break outer;
        if (opened == searchChunks) {
          stoppedAt = month;
          break outer;
        }
        opened++;
        for (final item in await chunk(month, c)) {
          if (item is! Map || !matches(item)) continue;
          if (found >= start && page_.length < size) page_.add(item);
          found++;
        }
      }
    }
    final finished = stoppedAt == null && found <= wanted;
    return {
      'page': page,
      'pageSize': size,
      'total': finished ? found : null,
      'hasMore': !finished,
      'transactions': page_,
      if (stoppedAt != null)
        'note':
            'This search read only the newest transactions and stopped in '
            '$stoppedAt. Add “to” with an earlier date to search further '
            'back, or ask for the next page.',
    };
  }

  static Map<String, Object?> _map(Object? value) =>
      (value as Map).cast<String, Object?>();
}

/// The cloud server's one extra tool: what became of the edits it saved.
const listRequestsSpec = ToolSpec(
  name: 'list_requests',
  description:
      'Edits this server saved for the Budget app, which applies them the '
      'next time it opens on the phone or the Mac: pending ones, then '
      'applied or refused ones with why, newest first.',
  arguments: {'budgetId': BudgetTools._budgetId},
  required: ['budgetId'],
);

/// Checks a write call the cloud server is about to save as a request, as
/// far as it can without the budget: the tool, its arguments, and that it
/// stores no card or account number. Null when it may be saved; otherwise
/// the refusal to answer. [published] is a write tool the app listed in its
/// summary that this build doesn't know: only its required arguments and
/// numbers are checked here, and the app's engine checks the rest.
ToolResult? checkMcpRequest(
  ToolRequest request, {
  DateTime? now,
  ToolSpec? published,
}) {
  final tools = BudgetTools(
    store: InMemoryMcpStore(),
    events: InMemoryEventSource(),
    writes: InMemoryBudgetWrites(),
    now: now == null ? null : () => now,
  );
  final tool = tools._writeTool(request.name);
  if (tool == null && published == null) {
    return ToolResult.error('No tool named “${request.name}”.');
  }
  try {
    tools._checkNumbers(request.arguments);
    if (tool != null) {
      tool.build(request, tools._thisMonth());
    } else {
      for (final name in published!.required) {
        if (request.arguments[name] == null) {
          return ToolResult.error('“$name” is required.');
        }
      }
    }
    return null;
  } on _Refusal catch (refusal) {
    return ToolResult.error(refusal.message);
  } on StateError catch (error) {
    return ToolResult.error(error.message);
  }
}

/// Applies one edit request a cloud server saved, through [tools] (the
/// app's engine, Read-write), as `mcp:<client>`, and returns its outcome
/// for the index: `applied` with the group id `revert_change` takes, or
/// `refused` with why. [platform] is this device's, `android` or `mac`.
Future<Map<String, Object?>> applyMcpRequest({
  required BudgetTools tools,
  required String budgetId,
  required Map<String, Object?> request,
  required String platform,
  DateTime? now,
}) async {
  final tool = request['tool'] as String? ?? '';
  final client = McpClient(request['client'] as String? ?? '');
  final arguments = {
    ...?(request['arguments'] as Map?)?.cast<String, Object?>(),
    'budgetId': budgetId,
  };
  final result = BudgetTools.writeToolNames.contains(tool)
      ? await tools.call(ToolRequest(tool, arguments), client: client)
      : ToolResult.error('“$tool” isn’t an edit.');
  return {
    'requestId': request['id'],
    'tool': tool,
    'client': client.name,
    'queuedAt': request['queuedAt'],
    'status': result.isError ? 'refused' : 'applied',
    if (result.isError) 'message': result.content['error'],
    if (!result.isError) 'groupId': result.content['groupId'],
    if (!result.isError && result.content['summary'] != null)
      'summary': result.content['summary'],
    'appliedAt': (now ?? DateTime.now()).toUtc().toIso8601String(),
    'appliedBy': platform,
  };
}
