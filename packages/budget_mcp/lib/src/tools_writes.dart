part of 'tools.dart';

// Ticket 13's write tools, and the shapes one call works in: the client that
// sent it, the tool, and the one Event group it appends.

/// The MCP client that sent a call. Its announced name becomes the Actor
/// `mcp:<name>` on every Event it writes (ticket 13), so Change History shows
/// which AI app made a change.
final class McpClient {
  McpClient(String name) : name = _clientName(name);

  const McpClient._(this.name);

  /// The client whose name the server never learned.
  static const unknown = McpClient._('unknown');

  /// Trimmed, with runs of whitespace collapsed, at most 64 characters.
  final String name;

  /// `mcp:<name>`, the Actor on this client's groups.
  Actor get actor => Actor.fromValue('mcp:$name');

  static String _clientName(String name) {
    final cleaned = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    // A name that already reads `mcp:` isn't doubled.
    final withoutPrefix = cleaned.startsWith('mcp:')
        ? cleaned.substring('mcp:'.length)
        : cleaned;
    if (withoutPrefix.isEmpty) return unknown.name;
    return withoutPrefix.length > 64
        ? withoutPrefix.substring(0, 64)
        : withoutPrefix;
  }
}

/// One write tool: what the server lists a client, and the one Command a call
/// runs. One Command is one Event group, so a call is one revertable change.
final class WriteTool {
  const WriteTool({
    required this.name,
    required this.description,
    this.arguments = const {},
    this.required = const [],
    this.destructive = false,
    required this.build,
  });

  final String name;
  final String description;
  final Map<String, Object?> arguments;
  final List<String> required;

  /// Whether it removes something, such as a transaction. Even then the
  /// removal is one change that `revert_change` brings back.
  final bool destructive;

  /// The Command one call runs, or a refusal for its arguments.
  final Command Function(ToolRequest request, CalendarMonth thisMonth) build;

  ToolSpec get spec => ToolSpec(
    name: name,
    description: description,
    arguments: arguments,
    required: required,
    writes: true,
    destructive: destructive,
  );
}

/// One write tool call's answer: the single Event group it appended (ticket
/// 13). [id] is what `revert_change` takes, and Change History lists the same
/// group as one revertable entry.
final class ToolCallGroup {
  const ToolCallGroup({
    required this.budgetId,
    required this.id,
    required this.client,
    required this.events,
    this.summary,
  });

  final String budgetId;
  final String id;
  final McpClient client;
  final List<Event> events;

  /// How Change History reads the group, or null if it can't.
  final String? summary;

  Map<String, Object?> toJson() => {
    'budgetId': budgetId,
    'groupId': id,
    'actor': client.actor.value,
    'changes': events.length,
    'summary': ?summary,
  };
}

const _accountId = {'type': 'string', 'description': 'An account id.'};
const _categoryId = {
  'type': 'string',
  'description': 'A Category id, or readyToAssign for income.',
};
const _monthArgument = {
  'type': 'string',
  'description': 'YYYY-MM. Defaults to this month.',
};
const _amount = {
  'type': 'integer',
  'description': 'Whole cents. Negative for an outflow.',
};
const _accountType = {
  'type': 'string',
  'enum': ['checking', 'savings', 'cash', 'creditCard', 'tracking'],
};
const _interval = {
  'type': 'string',
  'enum': ['days', 'weeks', 'months', 'years'],
};

const _line = {
  'type': 'object',
  'properties': {
    'amountCents': _amount,
    'categoryId': _categoryId,
    'business': {
      'type': 'string',
      'enum': ['personal', 'business'],
    },
    'businessTag': {'type': 'string'},
    'memo': {'type': 'string'},
    'recipient': {'type': 'string', 'description': 'For a gift line.'},
  },
  'required': ['amountCents'],
  'additionalProperties': false,
};

const _part = {
  'type': 'object',
  'properties': {
    'amountCents': {
      'type': 'integer',
      'description': 'Whole cents, with the same sign as the line.',
    },
    'business': {
      'type': 'string',
      'enum': ['personal', 'business'],
    },
    'businessTag': {'type': 'string'},
    'recipient': {'type': 'string', 'description': 'For a gift part.'},
    'recipientNeeded': {
      'type': 'boolean',
      'description':
          'For a gift part whose recipient the person will name later in the '
          'app. It counts as \$0 on the Business report until then.',
    },
    'memo': {
      'type': 'string',
      'description': 'Left out, the part keeps the line’s memo.',
    },
  },
  'required': ['amountCents', 'business'],
  'additionalProperties': false,
};

/// Ticket 13's write tools, in its order. `revert_change` undoes one group
/// MCP itself wrote. No tool deletes anything, and the only one that marks
/// lines Reviewed is `mark_imported_reviewed`, for lines a one-time import
/// brought in (ADR 0003, amended).
final writeTools = <WriteTool>[
  WriteTool(
    name: 'create_transaction',
    description:
        'Adds an Unreviewed transaction. Its lines must add up to '
        'amountCents. Only a person marks a line Reviewed.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'accountId': _accountId,
      'date': {'type': 'string', 'description': 'YYYY-MM-DD.'},
      'amountCents': _amount,
      'payee': {'type': 'string'},
      'memo': {'type': 'string'},
      'lines': {'type': 'array', 'items': _line, 'minItems': 1},
    },
    required: ['budgetId', 'accountId', 'date', 'amountCents', 'lines'],
    build: _createTransaction,
  ),
  WriteTool(
    name: 'update_transaction',
    description:
        'Changes a transaction’s payee, date, memo, cleared status or '
        'amount. Fields left out stay as they are. amountCents works on a '
        'transaction with one line; for a split, use split_transaction.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'transactionId': {'type': 'string'},
      'payee': {'type': 'string'},
      'date': {'type': 'string', 'description': 'YYYY-MM-DD.'},
      'memo': {'type': 'string'},
      'cleared': {
        'type': 'string',
        'enum': ['uncleared', 'cleared', 'reconciled'],
      },
      'amountCents': _amount,
    },
    required: ['budgetId', 'transactionId'],
    build: _updateTransaction,
  ),
  WriteTool(
    name: 'split_transaction',
    description:
        'Replaces a transaction’s whole line set. The lines must add up to '
        'amountCents.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'transactionId': {'type': 'string'},
      'amountCents': _amount,
      'lines': {'type': 'array', 'items': _line, 'minItems': 1},
    },
    required: ['budgetId', 'transactionId', 'amountCents', 'lines'],
    build: _splitTransaction,
  ),
  WriteTool(
    name: 'assign',
    description:
        'Sets a Category’s Assigned for a month, instead of adding to it. '
        'Recorded as a delta in Change History.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'categoryId': _categoryId,
      'month': _monthArgument,
      'amountCents': _amount,
    },
    required: ['budgetId', 'categoryId', 'amountCents'],
    build: _assign,
  ),
  WriteTool(
    name: 'move_money',
    description:
        'Moves money of one month’s Available between Categories, or back to '
        'Ready to Assign with toCategoryId readyToAssign.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'fromCategoryId': _categoryId,
      'toCategoryId': _categoryId,
      'month': _monthArgument,
      'amountCents': {
        'type': 'integer',
        'description': 'Whole cents, above 0.',
      },
    },
    required: ['budgetId', 'fromCategoryId', 'toCategoryId', 'amountCents'],
    build: _moveMoney,
  ),
  WriteTool(
    name: 'create_schedule',
    description:
        'Adds a Scheduled Transaction. It counts in nothing until '
        'somebody enters it.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'accountId': _accountId,
      'payee': {'type': 'string'},
      'amountCents': _amount,
      'categoryId': _categoryId,
      'every': {'type': 'integer', 'minimum': 1},
      'interval': _interval,
      'nextDue': {'type': 'string', 'description': 'YYYY-MM-DD.'},
      'memo': {'type': 'string'},
    },
    required: [
      'budgetId',
      'accountId',
      'payee',
      'amountCents',
      'categoryId',
      'every',
      'interval',
      'nextDue',
    ],
    build: _createSchedule,
  ),
  WriteTool(
    name: 'update_schedule',
    description:
        'Changes a Scheduled Transaction’s fields. Fields left out stay as '
        'they are.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'scheduleId': {'type': 'string'},
      'accountId': _accountId,
      'payee': {'type': 'string'},
      'amountCents': _amount,
      'categoryId': _categoryId,
      'every': {'type': 'integer', 'minimum': 1},
      'interval': _interval,
      'nextDue': {'type': 'string', 'description': 'YYYY-MM-DD.'},
      'memo': {'type': 'string'},
    },
    required: ['budgetId', 'scheduleId'],
    build: _updateSchedule,
  ),
  WriteTool(
    name: 'set_target',
    description:
        'Gives a Category a Target, replacing the one it had. kind is '
        'repeating (every and interval and nextDue), byDate (date), '
        'keepAtLeast, or schedule.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'categoryId': _categoryId,
      'kind': {
        'type': 'string',
        'enum': ['repeating', 'byDate', 'keepAtLeast', 'schedule'],
      },
      'amountCents': _amount,
      'every': {'type': 'integer', 'minimum': 1},
      'interval': _interval,
      'nextDue': {'type': 'string', 'description': 'YYYY-MM-DD.'},
      'date': {'type': 'string', 'description': 'YYYY-MM-DD, for byDate.'},
    },
    required: ['budgetId', 'categoryId', 'kind'],
    build: _setTarget,
  ),
  WriteTool(
    name: 'set_average_target',
    description:
        'Gives a Category an Average-spending Target, replacing the one it '
        'had: each month it needs what the Category spent on average over the '
        'months complete months before, less what it carried over. months is '
        '3 unless given.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'categoryId': _categoryId,
      'months': {'type': 'integer', 'minimum': 1},
    },
    required: ['budgetId', 'categoryId'],
    build: _setAverageTarget,
  ),
  WriteTool(
    name: 'clear_target',
    description: 'Removes a Category’s Target.',
    arguments: {'budgetId': BudgetTools._budgetId, 'categoryId': _categoryId},
    required: ['budgetId', 'categoryId'],
    build: _clearTarget,
  ),
  WriteTool(
    name: 'create_category',
    description:
        'Adds a Category to an existing group. list_categories gives the '
        'group ids.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'groupId': {'type': 'string'},
      'name': {'type': 'string'},
    },
    required: ['budgetId', 'groupId', 'name'],
    build: _createCategory,
  ),
  WriteTool(
    name: 'rename_category',
    description:
        'Renames a Category, hidden ones included. Its group, Target and '
        'lines stay.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'categoryId': _categoryId,
      'name': {'type': 'string'},
    },
    required: ['budgetId', 'categoryId', 'name'],
    build: _renameCategory,
  ),
  WriteTool(
    name: 'rename_category_group',
    description:
        'Renames a Category group. Its Categories stay. list_categories gives '
        'the group ids.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'groupId': {'type': 'string'},
      'name': {'type': 'string'},
    },
    required: ['budgetId', 'groupId', 'name'],
    build: _renameCategoryGroup,
  ),
  WriteTool(
    name: 'rename_account',
    description:
        'Renames an account. Its type, transactions and balances stay. '
        'list_accounts gives the ids. A full account or card number is '
        'refused; a last-4 suffix is fine.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'accountId': {'type': 'string'},
      'name': {'type': 'string'},
    },
    required: ['budgetId', 'accountId', 'name'],
    build: _renameAccount,
  ),
  WriteTool(
    name: 'set_account_type',
    description:
        'Changes an account’s type: checking, savings, cash, creditCard or '
        'tracking. The name, transactions and balances stay. Changing '
        'between creditCard and other types recomputes the budget math: the '
        'account’s card spending, overspending and Card Payment Category '
        'follow the new type.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'accountId': {'type': 'string'},
      'type': _accountType,
    },
    required: ['budgetId', 'accountId', 'type'],
    build: _setAccountType,
  ),
  WriteTool(
    name: 'archive_category',
    description:
        'Archives a Category. Refused while its Available is not 0.00.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'categoryId': _categoryId,
      'month': _monthArgument,
    },
    required: ['budgetId', 'categoryId'],
    build: _archiveCategory,
  ),
  WriteTool(
    name: 'delete_transaction',
    description:
        'Deletes a transaction, a transfer’s both sides included. It is one '
        'change that revert_change brings back.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'transactionId': {'type': 'string'},
    },
    required: ['budgetId', 'transactionId'],
    destructive: true,
    build: _deleteTransaction,
  ),
  WriteTool(
    name: 'create_transfer',
    description:
        'Moves money between two accounts as a linked pair, such as paying a '
        'card from checking. Between two budget accounts it takes no '
        'Category; from a budget account to a tracking account it needs one; '
        'from a tracking account into the budget it needs a Category or '
        'readyToAssign.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'fromAccountId': _accountId,
      'toAccountId': _accountId,
      'amountCents': {
        'type': 'integer',
        'description': 'Whole cents, above 0.',
      },
      'date': {'type': 'string', 'description': 'YYYY-MM-DD.'},
      'categoryId': _categoryId,
      'memo': {'type': 'string'},
    },
    required: [
      'budgetId',
      'fromAccountId',
      'toAccountId',
      'amountCents',
      'date',
    ],
    build: _createTransfer,
  ),
  WriteTool(
    name: 'reconcile',
    description:
        'Reconciles an account against the balance the bank shows on a date: '
        'when the cleared balance matches, its cleared transactions become '
        'Reconciled. On a mismatch it is refused, unless addAdjustment is '
        'true: then an Unreviewed adjustment to Ready to Assign makes up the '
        'difference.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'accountId': _accountId,
      'date': {'type': 'string', 'description': 'YYYY-MM-DD.'},
      'bankBalanceCents': {
        'type': 'integer',
        'description':
            'The bank’s balance in whole cents; negative for '
            'money owed on a card.',
      },
      'addAdjustment': {'type': 'boolean'},
    },
    required: ['budgetId', 'accountId', 'date', 'bankBalanceCents'],
    build: _reconcile,
  ),
  WriteTool(
    name: 'add_account',
    description:
        'Adds an account with its starting balance. A credit card gets its '
        'Card Payment Category. A full account or card number in the name '
        'is refused; a last-4 suffix is fine.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'name': {'type': 'string'},
      'type': _accountType,
      'startingBalanceCents': {
        'type': 'integer',
        'description': 'Whole cents; negative for money owed on a card.',
      },
      'date': {
        'type': 'string',
        'description': 'YYYY-MM-DD the balance is as of.',
      },
    },
    required: ['budgetId', 'name', 'type', 'startingBalanceCents', 'date'],
    build: _addAccount,
  ),
  WriteTool(
    name: 'archive_account',
    description:
        'Archives (closes) an account. Refused while its balance is not 0.00.',
    arguments: {'budgetId': BudgetTools._budgetId, 'accountId': _accountId},
    required: ['budgetId', 'accountId'],
    build: _archiveAccount,
  ),
  WriteTool(
    name: 'unarchive_account',
    description: 'Reopens an archived account.',
    arguments: {'budgetId': BudgetTools._budgetId, 'accountId': _accountId},
    required: ['budgetId', 'accountId'],
    build: _unarchiveAccount,
  ),
  WriteTool(
    name: 'create_category_group',
    description: 'Adds a Category group. create_category then adds to it.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'name': {'type': 'string'},
    },
    required: ['budgetId', 'name'],
    build: _createCategoryGroup,
  ),
  WriteTool(
    name: 'set_automation_mode',
    description:
        'Sets how a Category’s Target is funded each month: off, suggest (the '
        'person accepts) or auto.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'categoryId': _categoryId,
      'mode': {
        'type': 'string',
        'enum': ['off', 'suggest', 'auto'],
      },
    },
    required: ['budgetId', 'categoryId', 'mode'],
    build: _setAutomationMode,
  ),
  WriteTool(
    name: 'set_priority',
    description:
        'Sets the order Targets are filled in by Assign all and automation. '
        'Categories left out follow, in their order on screen.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'categoryIds': {
        'type': 'array',
        'items': {'type': 'string'},
        'minItems': 1,
      },
    },
    required: ['budgetId', 'categoryIds'],
    build: _setPriority,
  ),
  WriteTool(
    name: 'assign_all_underfunded',
    description:
        'The app’s Assign all: fills every Category with a Target that is '
        'short in the month, in priority order, from Ready to Assign until it '
        'reaches 0.00.',
    arguments: {'budgetId': BudgetTools._budgetId, 'month': _monthArgument},
    required: ['budgetId'],
    build: _assignAllUnderfunded,
  ),
  WriteTool(
    name: 'reduce_overfunding',
    description:
        'The app’s Reduce overfunding: takes what each Category with a Target '
        'holds above what the Target needs in the month back to Ready to '
        'Assign. Categories without a Target are left alone.',
    arguments: {'budgetId': BudgetTools._budgetId, 'month': _monthArgument},
    required: ['budgetId'],
    build: _reduceOverfunding,
  ),
  WriteTool(
    name: 'delete_schedule',
    description:
        'Deletes a Scheduled Transaction (list_schedules gives the ids). It '
        'is one change that revert_change brings back.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'scheduleId': {'type': 'string'},
    },
    required: ['budgetId', 'scheduleId'],
    destructive: true,
    build: _deleteSchedule,
  ),
  WriteTool(
    name: 'enter_schedule',
    description:
        'Enters a Scheduled Transaction now as a real, Unreviewed transaction '
        'dated its next due date, and moves the schedule on by one interval.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'scheduleId': {'type': 'string'},
    },
    required: ['budgetId', 'scheduleId'],
    build: _enterSchedule,
  ),
  WriteTool(
    name: 'create_business_tag',
    description:
        'Adds a custom Business Tag. line is its Schedule C line '
        '(${scheduleCLines.join(', ')}). rule is full, percent (with '
        'percent), businessUse (set each year with set_business_use) or '
        'perRecipientCap (with capCents).',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'name': {'type': 'string'},
      'line': {'type': 'string', 'enum': scheduleCLines},
      'rule': {
        'type': 'string',
        'enum': ['full', 'percent', 'businessUse', 'perRecipientCap'],
      },
      'percent': {'type': 'integer', 'minimum': 1, 'maximum': 100},
      'capCents': {'type': 'integer', 'minimum': 1},
    },
    required: ['budgetId', 'name', 'line', 'rule'],
    build: _createBusinessTag,
  ),
  WriteTool(
    name: 'set_business_use',
    description:
        'Sets a Business Tag’s business-use % for one tax year, such as a '
        'phone used half for work.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'tag': {'type': 'string'},
      'year': {'type': 'integer'},
      'percent': {'type': 'integer', 'minimum': 0, 'maximum': 100},
    },
    required: ['budgetId', 'tag', 'year', 'percent'],
    build: _setBusinessUse,
  ),
  WriteTool(
    name: 'suggest_review',
    description:
        'Fills a line’s Category and business status, and the '
        'transaction’s memo. The line stays Unreviewed: only a person marks '
        'it Reviewed in the app.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'transactionId': {'type': 'string'},
      'lineId': {'type': 'string'},
      'categoryId': _categoryId,
      'business': {
        'type': 'string',
        'enum': ['personal', 'business'],
      },
      'businessTag': {'type': 'string'},
      'recipient': {'type': 'string', 'description': 'For a gift line.'},
      'memo': {
        'type': 'string',
        'description':
            'The transaction’s memo, such as the items bought or what they '
            'were for. Left out, it stays as it is.',
      },
    },
    required: ['budgetId', 'transactionId', 'lineId'],
    build: _suggestReview,
  ),
  WriteTool(
    name: 'retag_line',
    description:
        'Changes a line’s Personal or Business status and Business Tag, and a '
        'gift’s recipient, when the person asks for it. It works on a '
        'Reviewed line, which stays Reviewed; the Category stays as it is. A '
        'gift on a Reviewed line needs a recipient, or recipientNeeded when '
        'the person will name one later in the app.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'transactionId': {'type': 'string'},
      'lineId': {'type': 'string'},
      'business': {
        'type': 'string',
        'enum': ['personal', 'business'],
      },
      'businessTag': {'type': 'string'},
      'recipient': {'type': 'string', 'description': 'For a gift line.'},
      'recipientNeeded': {
        'type': 'boolean',
        'description':
            'For a gift whose recipient the person will name later in the '
            'app. It counts as \$0 on the Business report until then.',
      },
    },
    required: ['budgetId', 'transactionId', 'lineId', 'business'],
    build: _retagLine,
  ),
  WriteTool(
    name: 'set_line_category',
    description:
        'Moves one line to another Category when the person asks for it. It '
        'works on a Reviewed line, which stays Reviewed; the line’s Personal '
        'or Business status, recipient and memo stay as they are. Not for a '
        'transfer.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'transactionId': {'type': 'string'},
      'lineId': {'type': 'string'},
      'categoryId': _categoryId,
    },
    required: ['budgetId', 'transactionId', 'lineId', 'categoryId'],
    build: _setLineCategory,
  ),
  WriteTool(
    name: 'split_line',
    description:
        'Splits one line into two or more parts when the person asks for it, '
        'for example a gift for two people. Each part has its own amount, '
        'Personal or Business status and, for a gift, recipient; the parts '
        'must add up to the line’s amount. Every part keeps the line’s '
        'Category, and a Reviewed line’s parts stay Reviewed, so each gift '
        'part on one needs a recipient or recipientNeeded.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'transactionId': {'type': 'string'},
      'lineId': {'type': 'string'},
      'parts': {'type': 'array', 'items': _part, 'minItems': 2},
    },
    required: ['budgetId', 'transactionId', 'lineId', 'parts'],
    build: _splitLine,
  ),
  WriteTool(
    name: 'mark_imported_reviewed',
    description:
        'Marks Reviewed, as one change, every Unreviewed line that a one-time '
        'import (such as from Actual) brought in and that already has a '
        'Category and Personal or Business, and a recipient for a gift, plus '
        'its transfer and tracking-account lines, which need nothing. Lines '
        'that still need something stay Unreviewed, and lines from bank sync '
        'or added by hand are never touched. Revert it with revert_change.',
    arguments: {'budgetId': BudgetTools._budgetId},
    required: ['budgetId'],
    build: _markImportedReviewed,
  ),
  WriteTool(
    name: 'revert_change',
    description:
        'Reverts one change by its groupId: one a write tool returned, or any '
        'from get_change_history, the app’s own included. Nothing is erased, '
        'and a revert can be redone by reverting it.',
    arguments: {
      'budgetId': BudgetTools._budgetId,
      'groupId': {'type': 'string'},
    },
    required: ['budgetId', 'groupId'],
    build: _revertChange,
  ),
];

/// A write that found everything already as asked. A call that timed out
/// on the client may still have gone through, so it says where to look.
const _noChange =
    'Nothing changed: it already has those values. If an earlier call timed '
    'out, it probably went through; get_change_history shows it.';

const _reconciledIsAPersons =
    'Reconciled is the person\'s call: they must make that change in the app.';

Command _markImportedReviewed(ToolRequest request, CalendarMonth thisMonth) =>
    const MarkImportedReviewed();

Command _createTransaction(ToolRequest request, CalendarMonth thisMonth) =>
    CreateTransaction(
      accountId: request.requireString('accountId'),
      date: request.requireDate('date'),
      amount: Money(request.requireInt('amountCents')),
      lines: _lines(request),
      payee: request.text('payee')?.trim() ?? '',
      memo: request.text('memo') ?? '',
    );

Command _updateTransaction(ToolRequest request, CalendarMonth thisMonth) =>
    EditTransaction(
      transactionId: request.requireString('transactionId'),
      payee: request.text('payee'),
      date: request.date('date'),
      memo: request.text('memo'),
      amount: switch (request.integer('amountCents')) {
        null => null,
        final cents => Money(cents),
      },
      cleared: switch (request.string('cleared')) {
        null => null,
        'reconciled' => throw const _Refusal(_reconciledIsAPersons),
        final name =>
          ClearedStatus.values.asNameMap()[name] ??
              (throw const _Refusal('“cleared” must be uncleared or cleared.')),
      },
    );

Command _splitTransaction(ToolRequest request, CalendarMonth thisMonth) =>
    EditTransaction(
      transactionId: request.requireString('transactionId'),
      amount: Money(request.requireInt('amountCents')),
      lines: _lines(request),
    );

Command _assign(ToolRequest request, CalendarMonth thisMonth) => SetAssignment(
  categoryId: request.requireString('categoryId'),
  month: request.month('month', thisMonth),
  amount: Money(request.requireInt('amountCents')),
);

Command _moveMoney(ToolRequest request, CalendarMonth thisMonth) => MoveMoney(
  fromCategoryId: request.requireString('fromCategoryId'),
  toCategoryId: request.requireString('toCategoryId'),
  month: request.month('month', thisMonth),
  amount: Money(request.requireInt('amountCents')),
);

Command _createSchedule(ToolRequest request, CalendarMonth thisMonth) =>
    CreateSchedule(
      accountId: request.requireString('accountId'),
      payee: request.requireString('payee'),
      amount: Money(request.requireInt('amountCents')),
      category: request.requireString('categoryId'),
      every: request.requireInt('every'),
      interval: _targetInterval(request, mustGive: true)!,
      nextDue: request.requireDate('nextDue'),
      memo: request.text('memo') ?? '',
    );

Command _updateSchedule(ToolRequest request, CalendarMonth thisMonth) =>
    EditSchedule(
      scheduleId: request.requireString('scheduleId'),
      accountId: request.string('accountId'),
      payee: request.text('payee'),
      amount: switch (request.integer('amountCents')) {
        final cents? => Money(cents),
        null => null,
      },
      category: request.string('categoryId'),
      every: request.integer('every'),
      interval: _targetInterval(request),
      nextDue: request.date('nextDue'),
      memo: request.text('memo'),
    );

Command _setTarget(ToolRequest request, CalendarMonth thisMonth) {
  final amount = Money(request.integer('amountCents') ?? 0);
  final target = switch (request.requireOneOf('kind', const [
    'repeating',
    'byDate',
    'keepAtLeast',
    'schedule',
  ])) {
    'repeating' => RepeatingTarget(
      amount: amount,
      every: request.integer('every') ?? 1,
      interval: _targetInterval(request) ?? TargetInterval.months,
      nextDue: request.requireDate('nextDue'),
    ),
    'byDate' => ByDateTarget(amount: amount, date: request.requireDate('date')),
    'keepAtLeast' => KeepAtLeastTarget(amount: amount),
    _ => const DrivenByScheduleTarget(),
  };
  return SetTarget(
    categoryId: request.requireString('categoryId'),
    target: target,
  );
}

Command _setAverageTarget(ToolRequest request, CalendarMonth thisMonth) =>
    SetTarget(
      categoryId: request.requireString('categoryId'),
      target: AverageSpendingTarget(months: request.integer('months') ?? 3),
    );

Command _clearTarget(ToolRequest request, CalendarMonth thisMonth) =>
    ClearTarget(categoryId: request.requireString('categoryId'));

Command _createCategory(ToolRequest request, CalendarMonth thisMonth) =>
    CreateCategory(
      groupId: request.requireString('groupId'),
      name: request.requireString('name'),
    );

Command _renameCategory(ToolRequest request, CalendarMonth thisMonth) =>
    RenameCategory(
      categoryId: request.requireString('categoryId'),
      name: request.requireString('name'),
    );

Command _renameCategoryGroup(ToolRequest request, CalendarMonth thisMonth) =>
    RenameCategoryGroup(
      groupId: request.requireString('groupId'),
      name: request.requireString('name'),
    );

Command _renameAccount(ToolRequest request, CalendarMonth thisMonth) =>
    RenameAccount(
      accountId: request.requireString('accountId'),
      name: request.requireString('name'),
    );

Command _setAccountType(ToolRequest request, CalendarMonth thisMonth) =>
    SetAccountType(
      accountId: request.requireString('accountId'),
      type: _accountTypeOf(request),
    );

Command _setLineCategory(ToolRequest request, CalendarMonth thisMonth) =>
    SetLineCategory(
      transactionId: request.requireString('transactionId'),
      lineId: request.requireString('lineId'),
      categoryId: request.requireString('categoryId'),
    );

Command _archiveCategory(ToolRequest request, CalendarMonth thisMonth) =>
    ArchiveCategory(
      categoryId: request.requireString('categoryId'),
      month: request.month('month', thisMonth),
    );

Command _suggestReview(ToolRequest request, CalendarMonth thisMonth) =>
    SuggestReview(
      transactionId: request.requireString('transactionId'),
      lineId: request.requireString('lineId'),
      category: request.string('categoryId'),
      business: _business(request),
      recipient: request.text('recipient'),
      memo: request.text('memo'),
    );

Command _retagLine(ToolRequest request, CalendarMonth thisMonth) => RetagLine(
  transactionId: request.requireString('transactionId'),
  lineId: request.requireString('lineId'),
  business:
      _business(request) ??
      (throw const _Refusal('“business” must be personal or business.')),
  recipient: request.text('recipient'),
  recipientNeeded: _flag(request.arguments['recipientNeeded']),
);

/// An optional true or false. The words `true` and `false` count too: an AI
/// app that read the tool list before recipientNeeded existed sends the flag
/// as text.
bool _flag(Object? value) => switch (value) {
  null => false,
  final bool flag => flag,
  'true' => true,
  'false' => false,
  _ => throw const _Refusal('“recipientNeeded” must be true or false.'),
};

Command _splitLine(ToolRequest request, CalendarMonth thisMonth) {
  final parts = request.arguments['parts'];
  if (parts is! List || parts.length < 2) {
    throw const _Refusal('“parts” must be two or more parts.');
  }
  return SplitLine(
    transactionId: request.requireString('transactionId'),
    lineId: request.requireString('lineId'),
    parts: [
      for (final part in parts)
        switch (part) {
          final Map value => _linePart(value.cast<String, Object?>()),
          _ => throw const _Refusal('Each part must be an object.'),
        },
    ],
  );
}

LinePart _linePart(Map<String, Object?> part) {
  final line = _lineInput(part);
  return LinePart(
    amount: line.amount,
    business:
        line.business ??
        (throw const _Refusal(
          'Each part needs “business”: personal or business.',
        )),
    recipient: line.recipient,
    recipientNeeded: _flag(part['recipientNeeded']),
    memo: switch (part['memo']) {
      final String memo => memo,
      null => null,
      _ => throw const _Refusal('“memo” must be text.'),
    },
  );
}

Command _deleteTransaction(ToolRequest request, CalendarMonth thisMonth) =>
    DeleteTransaction(transactionId: request.requireString('transactionId'));

Command _createTransfer(ToolRequest request, CalendarMonth thisMonth) =>
    CreateTransfer(
      fromAccountId: request.requireString('fromAccountId'),
      toAccountId: request.requireString('toAccountId'),
      amount: Money(request.requireInt('amountCents')),
      date: request.requireDate('date'),
      category: request.string('categoryId'),
      memo: request.text('memo') ?? '',
    );

Command _reconcile(ToolRequest request, CalendarMonth thisMonth) => Reconcile(
  accountId: request.requireString('accountId'),
  date: request.requireDate('date'),
  bankBalance: Money(request.requireInt('bankBalanceCents')),
  addAdjustment: request.boolean('addAdjustment') ?? false,
);

Command _addAccount(ToolRequest request, CalendarMonth thisMonth) => AddAccount(
  name: request.requireString('name'),
  type: _accountTypeOf(request),
  startingBalance: Money(request.requireInt('startingBalanceCents')),
  asOf: request.requireDate('date'),
);

Command _archiveAccount(ToolRequest request, CalendarMonth thisMonth) =>
    ArchiveAccount(accountId: request.requireString('accountId'));

Command _unarchiveAccount(ToolRequest request, CalendarMonth thisMonth) =>
    UnarchiveAccount(accountId: request.requireString('accountId'));

Command _createCategoryGroup(ToolRequest request, CalendarMonth thisMonth) =>
    CreateCategoryGroup(name: request.requireString('name'));

Command _setAutomationMode(ToolRequest request, CalendarMonth thisMonth) =>
    SetAutomationMode(
      categoryId: request.requireString('categoryId'),
      mode:
          AutomationMode.values.asNameMap()[request.requireOneOf('mode', const [
            'off',
            'suggest',
            'auto',
          ])]!,
    );

Command _setPriority(ToolRequest request, CalendarMonth thisMonth) =>
    SetPriority(
      categoryIds: switch (request.arguments['categoryIds']) {
        final List ids when ids.isNotEmpty && ids.every((id) => id is String) =>
          ids.cast<String>(),
        _ => throw const _Refusal('“categoryIds” must list Category ids.'),
      },
    );

Command _assignAllUnderfunded(ToolRequest request, CalendarMonth thisMonth) =>
    AssignAllUnderfunded(month: request.month('month', thisMonth));

Command _reduceOverfunding(ToolRequest request, CalendarMonth thisMonth) =>
    ReduceOverfunding(month: request.month('month', thisMonth));

Command _deleteSchedule(ToolRequest request, CalendarMonth thisMonth) =>
    DeleteSchedule(scheduleId: request.requireString('scheduleId'));

Command _enterSchedule(ToolRequest request, CalendarMonth thisMonth) =>
    EnterSchedule(scheduleId: request.requireString('scheduleId'));

Command _createBusinessTag(ToolRequest request, CalendarMonth thisMonth) =>
    CreateBusinessTag(
      name: request.requireString('name').trim(),
      line: request.requireOneOf('line', scheduleCLines),
      rule: switch (request.requireOneOf('rule', const [
        'full',
        'percent',
        'businessUse',
        'perRecipientCap',
      ])) {
        'percent' => PercentDeduction(request.requireInt('percent')),
        'businessUse' => const BusinessUseDeduction(),
        'perRecipientCap' => PerRecipientCapDeduction(
          Money(request.requireInt('capCents')),
        ),
        _ => const FullDeduction(),
      },
    );

Command _setBusinessUse(ToolRequest request, CalendarMonth thisMonth) =>
    SetBusinessUse(
      tag: request.requireString('tag'),
      year: request.requireInt('year'),
      percent: request.requireInt('percent'),
    );

AccountType _accountTypeOf(ToolRequest request) =>
    AccountType.values.asNameMap()[request.requireOneOf(
      'type',
      AccountType.values.map((type) => type.name),
    )]!;

Command _revertChange(ToolRequest request, CalendarMonth thisMonth) =>
    RevertGroup(groupId: request.requireString('groupId'));

/// The lines of a [CreateTransaction] or [EditTransaction], each in cents.
List<LineInput> _lines(ToolRequest request) {
  final lines = request.arguments['lines'];
  if (lines is! List || lines.isEmpty) {
    throw const _Refusal('“lines” must be one or more lines.');
  }
  return [
    for (final line in lines)
      _lineInput(switch (line) {
        final Map value => value.cast<String, Object?>(),
        _ => throw const _Refusal('Each line must be an object.'),
      }),
  ];
}

LineInput _lineInput(Map<String, Object?> line) => LineInput(
  amount: Money(switch (line['amountCents']) {
    final int cents => cents,
    final double cents
        when cents.isFinite && cents == cents.truncateToDouble() =>
      cents.toInt(),
    _ => throw const _Refusal('“amountCents” must be whole cents.'),
  }),
  category: switch (line['categoryId']) {
    final String id when id.isNotEmpty => id,
    _ => null,
  },
  business: switch (line['business']) {
    'personal' => const Personal(),
    'business' => Business((line['businessTag'] as String?)?.trim() ?? ''),
    null => null,
    _ => throw const _Refusal('“business” must be personal or business.'),
  },
  memo: line['memo'] as String? ?? '',
  recipient: switch (line['recipient']) {
    final String recipient => recipient.trim(),
    _ => null,
  },
);

/// `personal` or `business` (with a tag), or null when the call leaves it out.
BusinessStatus? _business(ToolRequest request) =>
    switch (request.string('business')) {
      null => null,
      'personal' => const Personal(),
      'business' => Business(request.string('businessTag')?.trim() ?? ''),
      _ => throw const _Refusal('“business” must be personal or business.'),
    };

/// `days`, `weeks`, `months` or `years`, or null when it isn't given.
TargetInterval? _targetInterval(ToolRequest request, {bool mustGive = false}) =>
    switch (request.string('interval')) {
      final name? =>
        TargetInterval.values.asNameMap()[name] ??
            (throw const _Refusal(
              '“interval” must be days, weeks, months or years.',
            )),
      null when mustGive => throw const _Refusal('“interval” is required.'),
      null => null,
    };

/// Ticket 13's wording for a value that looks like a card or account number.
const _sensitiveNumber = 'Account or card numbers can\'t be stored.';

/// A client-facing sentence for a Command's [Rejection].
String _rejection(Rejection reason) => switch (reason) {
  Rejection.accountNumberNotAllowed => _sensitiveNumber,
  Rejection.unknownAccount => 'No account with that id.',
  Rejection.unknownCategory => 'No Category with that id.',
  Rejection.unknownCategoryGroup => 'No Category group with that id.',
  Rejection.categoryArchived => 'That Category is archived.',
  Rejection.categoryHasBalance =>
    'That Category still has money. Move it out before archiving it.',
  Rejection.unknownTransaction => 'No transaction with that id.',
  Rejection.unknownLine => 'That transaction has no such line.',
  Rejection.unknownSchedule => 'No Scheduled Transaction with that id.',
  Rejection.alreadyReviewed =>
    'That line is already Reviewed. To change its business status, use '
        'retag_line; anything else, change in the app.',
  Rejection.transferNotReviewable =>
    'A transfer line has no business status: a transfer isn’t spending.',
  Rejection.personRequired =>
    'Only a person marks a line Reviewed. Use suggest_review instead.',
  Rejection.noChange => _noChange,
  Rejection.nameRequired => 'A name is required.',
  Rejection.zeroAmount =>
    'An amount can’t be 0.00. To remove a transaction, delete it in the app.',
  Rejection.noLines => 'Give at least one line.',
  Rejection.splitNeedsTwoParts => 'Give two or more parts.',
  Rejection.splitPartSign =>
    'Each part needs an amount with the same sign as the line, and not 0.00.',
  Rejection.transferCannotSplit => 'A transfer can’t be split.',
  Rejection.businessStatusRequired =>
    'Each part on a Reviewed line needs everything a review asks for.',
  Rejection.splitDoesNotSum =>
    'The lines must add up to the amount: for split_line, the line’s '
        'amount. To change a split’s amount, use split_transaction with every '
        'line.',
  Rejection.amountMustBePositive => 'The amount must be more than zero.',
  Rejection.insufficientAvailable =>
    'That Category does not hold enough Available.',
  Rejection.incomeMustBePositive => 'Income must be more than zero.',
  Rejection.sameCategory => 'Choose two different Categories.',
  Rejection.sameAccount => 'Choose two different accounts.',
  Rejection.businessTagRequired =>
    '“business” needs a “businessTag”. Give the tag the line reports under.',
  Rejection.categoryRequired => 'A Category is required.',
  Rejection.recipientRequired => 'A gift needs a “recipient”: who received it.',
  Rejection.scheduleCategoryRequired =>
    'Income needs readyToAssign as its Category, and an outflow a Category.',
  Rejection.targetAmountMustBePositive => 'The Target must be more than zero.',
  Rejection.intervalMustBePositive => '“every” must be 1 or more.',
  Rejection.averageMonthsMustBePositive => '“months” must be 1 or more.',
  Rejection.reconciledNeedsConfirmation => _reconciledIsAPersons,
  Rejection.unknownGroup => 'No change with that group id.',
  Rejection.alreadyReverted => 'That change is already reverted.',
  Rejection.accountArchived => 'That account is archived.',
  Rejection.accountHasBalance =>
    'That account still has a balance. Move it to 0.00 before archiving it.',
  Rejection.transferCategoryRequired =>
    'Money leaving the budget for a tracking account needs a Category, and '
        'money coming in needs a Category or readyToAssign.',
  Rejection.transferHasNoCategory =>
    'A transfer between two budget accounts takes no Category.',
  Rejection.reconcileMismatch =>
    'The cleared balance doesn’t match the bank’s. Pass addAdjustment true '
        'to add an adjustment for the difference.',
  Rejection.duplicateCategory => 'A Category is listed twice.',
  Rejection.businessTagExists => 'A Business Tag already has that name.',
  Rejection.businessLineRequired => 'A Schedule C line is required.',
  Rejection.percentOutOfRange =>
    'The percent is out of range: 1 to 100 for a rule, 0 to 100 for '
        'business use.',
  Rejection.capMustBePositive => 'The cap must be more than zero.',
  Rejection.unknownBusinessTag => 'No Business Tag with that name.',
  Rejection.hasDependents =>
    'Later changes depend on that one. Revert them first, or do it in the app.',
  Rejection.cannotRevert =>
    'That change can’t be reverted from here. Do it in the app.',
  _ => 'The app refused that change (${reason.name}).',
};
