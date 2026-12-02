import 'package:budget_core/budget_core.dart';
import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets.dart';

/// Changes an account's type (canvas: AccountRegister, ticket 07). The
/// account's current type is preselected among all five, and Save runs one
/// SetAccountType, so the change is one revertable group in Change History.
/// Changing between credit card and the other types recomputes the budget
/// math, which the sheet warns about before saving.
class EditAccountTypeScreen extends StatefulWidget {
  const EditAccountTypeScreen({
    super.key,
    required this.engine,
    required this.accountId,
  });

  final BudgetEngine engine;
  final String accountId;

  @override
  State<EditAccountTypeScreen> createState() => _EditAccountTypeScreenState();
}

class _EditAccountTypeScreenState extends State<EditAccountTypeScreen> {
  late AccountType _type = widget.engine.state.account(widget.accountId)!.type;
  String? _error;

  void _save() {
    final result = widget.engine.execute(
      SetAccountType(accountId: widget.accountId, type: _type),
    );
    switch (result) {
      case Accepted():
        Navigator.of(context).pop();
      case Rejected(:final reason):
        setState(
          () => _error = switch (reason) {
            Rejection.noChange => 'It already has that type.',
            Rejection.unknownAccount =>
              'The account is gone. Close and reopen.',
            _ => 'That type could not be saved.',
          },
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.engine.state.account(widget.accountId);
    // Sync can remove or delete the account while the sheet is open, and a
    // rebuild must not crash then: show what happened instead of the form.
    if (account == null) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FormHeader(
                title: 'Account type',
                onClose: () => Navigator.of(context).pop(),
                // No Save action: there is nothing to save.
                onSave: null,
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  children: [
                    CardBox(
                      child: Hint('The account is gone. Close and reopen.'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    // Changing between credit card and other types moves spending between
    // the Card Payment Category and overspending, so it says so.
    final cardCrossing =
        (_type == AccountType.creditCard) !=
        (account.type == AccountType.creditCard);
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FormHeader(
              title: 'Account type',
              onClose: () => Navigator.of(context).pop(),
              onSave: _save,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                children: [
                  CardBox(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 10,
                      children: [
                        Hint(
                          key: const ValueKey('account-type-current'),
                          'Current type: ${accountTypeLabels[account.type]!}',
                        ),
                        const FieldLabel('Type'),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final MapEntry(key: type, value: label)
                                in accountTypeLabels.entries)
                              SelectChip(
                                label: label,
                                selected: type == _type,
                                onTap: () => setState(() {
                                  _type = type;
                                  _error = null;
                                }),
                              ),
                          ],
                        ),
                        if (_error != null)
                          Text(
                            _error!,
                            key: const ValueKey('account-type-error'),
                            style: TextStyle(
                              fontSize: 13,
                              color: context.palette.problemText,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (cardCrossing) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      decoration: BoxDecoration(
                        color: context.palette.summary,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 12,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(
                              Icons.credit_card,
                              size: 20,
                              color: context.palette.inkSoft,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              'Changing between credit card and other types '
                              'recomputes the budget math: past spending '
                              'moves between the Card Payment Category and '
                              'overspending, and unfunded card debt follows '
                              'the new type. Changing away keeps the Card '
                              'Payment Category, unused.',
                              key: const ValueKey('account-type-warning'),
                              style: TextStyle(
                                fontSize: 13,
                                color: context.palette.inkSoft,
                                height: 1.45,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
