import 'package:flutter/material.dart';

import 'dues_tab.dart';
import 'money_strings.dart';
import 'takings_tab.dart';

/// The clinic's money on one page: what came in on a day or in a month, by
/// payment method, and who still owes.
class MoneyPage extends StatelessWidget {
  /// Creates the page.
  const MoneyPage({super.key});

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: const Text(MoneyStrings.title),
        bottom: const TabBar(
          tabs: [
            Tab(key: ValueKey('money-tab-takings'), text: MoneyStrings.takings),
            Tab(key: ValueKey('money-tab-dues'), text: MoneyStrings.dues),
          ],
        ),
      ),
      body: const TabBarView(children: [TakingsTab(), DuesTab()]),
    ),
  );
}
