import 'dart:async';
import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations, GlobalCupertinoLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'design.dart';
export 'design.dart';

import 'device.dart';
import 'categories.dart';
import 'debt_page.dart';
import 'dashboard_layout.dart';
import 'finance.dart';
import 'insights.dart';
import 'planning.dart';
import 'store.dart';

final storeProvider = Provider<MoneyStore>((ref) {
  final store = MoneyStore.onDevice();
  ref.onDispose(() => unawaited(store.close()));
  return store;
});
final refreshProvider = StreamProvider<int>((ref) {
  // Each committed write must invalidate readers even when its payload is empty.
  var revision = 0;
  return ref.watch(storeProvider).changes.stream.map((_) => ++revision);
});
final activeBookProvider = NotifierProvider<SelectedBook, String?>(
  SelectedBook.new,
);
final privacyProvider = NotifierProvider<Privacy, bool>(Privacy.new);
final themeProvider = NotifierProvider<SelectedTheme, ThemeMode>(
  SelectedTheme.new,
);

class SelectedBook extends Notifier<String?> {
  @override
  String? build() => null;
  void select(String? id) => state = id;
}

class Privacy extends Notifier<bool> {
  @override
  bool build() => false;
  void toggle() => state = !state;
}

class SelectedTheme extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ThemeMode.system;
  void select(ThemeMode mode) => state = mode;
}

final workspaceProvider = FutureProvider<Workspace>((ref) async {
  final store = ref.watch(storeProvider);
  ref.watch(refreshProvider);
  final book = ref.watch(activeBookProvider);
  return Workspace(
    await store.books(),
    await store.accounts(),
    await store.totals(book: book),
    await store.transactions(book: book),
    const [],
    const [],
    await store.items('account_details', book),
  );
});

class Workspace {
  const Workspace(
    this.books,
    this.accounts,
    this.totals,
    this.transactions,
    this.budgets,
    this.recurring,
    this.details,
  );
  final List<DataRowMap> books,
      accounts,
      totals,
      transactions,
      budgets,
      recurring,
      details;
}

const green = Color(0xff126747);
const red = Color(0xffab344a);
final _currency = NumberFormat.decimalPattern('vi_VN');
String money(int value) => '${_currency.format(value)} ₫';
AccountKind kind(DataRowMap row) =>
    AccountKind.values.byName(row['kind'] as String);
String rowId(DataRowMap row) => row['id'] as String;
String rowName(DataRowMap row) => row['name'] as String;
String get today => businessDate(DateTime.now());
String monthStart(String month) => '$month-01';
String nextMonth(String month) {
  final date = DateTime.parse(monthStart(month));
  return DateTime(date.year, date.month + 1).toIso8601String().substring(0, 10);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: MoneyFlow()));
}

GoRouter newRouter() => GoRouter(
  routes: [
    ShellRoute(
      builder: (context, state, child) =>
          AppShell(path: state.uri.path, child: child),
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Dashboard()),
        GoRoute(path: '/accounts', builder: (_, _) => const AccountsPage()),
        GoRoute(path: '/debts', builder: (_, _) => const DebtsPage()),
        GoRoute(path: '/reports', builder: (_, _) => const ReportsPage()),
      ],
    ),
    GoRoute(
      path: '/entry',
      builder: (_, state) {
        final type = state.uri.queryParameters['type'];
        final operation = Operation.values
            .where((value) => value.name == type)
            .firstOrNull;
        return EntryPage(
          initialOperation: operation ?? Operation.expense,
          initialSource: state.uri.queryParameters['source'],
          initialCounterpart: state.uri.queryParameters['counterpart'],
          initialCategory: state.uri.queryParameters['category'],
          draft: state.extra as DataRowMap?,
        );
      },
    ),
    GoRoute(path: '/settings', builder: (_, _) => const SettingsPage()),
    GoRoute(path: '/categories', builder: (_, _) => const CategoriesPage()),
    GoRoute(
      path: '/planning/:area',
      redirect: (_, state) {
        return state.pathParameters['area'] == 'asset' ? null : '/';
      },
      builder: (_, _) => const PlanningPage(area: 'asset'),
    ),
    GoRoute(path: '/history', builder: (_, _) => const HistoryPage()),
  ],
);

class MoneyFlow extends ConsumerStatefulWidget {
  const MoneyFlow({super.key, this.deviceSecurity = true, this.fontFamily});
  final bool deviceSecurity;
  final String? fontFamily;
  @override
  ConsumerState<MoneyFlow> createState() => _MoneyFlowState();
}

class _MoneyFlowState extends ConsumerState<MoneyFlow> {
  late final GoRouter router = newRouter();

  @override
  void dispose() {
    router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness brightness) {
      final dark = brightness == Brightness.dark;
      final family = widget.fontFamily ?? 'NotoSans';
      final primary = dark ? const Color(0xff8ce1bb) : const Color(0xff126747);
      final background = dark
          ? const Color(0xff111e1b)
          : const Color(0xfff4f5ef);
      final surface = dark ? const Color(0xff1b2b26) : Colors.white;
      final outline = dark ? const Color(0xff354a41) : const Color(0xffd8ded3);
      final scheme =
          ColorScheme.fromSeed(
            seedColor: primary,
            brightness: brightness,
          ).copyWith(
            primary: primary,
            onPrimary: dark ? const Color(0xff07382f) : Colors.white,
            surface: surface,
            onSurface: dark ? const Color(0xffeff6ed) : const Color(0xff192e25),
            onSurfaceVariant: dark
                ? const Color(0xffb7c9bc)
                : const Color(0xff536457),
            outline: dark ? const Color(0xff819588) : const Color(0xff79877a),
            error: dark ? const Color(0xffffaeb8) : red,
            primaryContainer: dark
                ? const Color(0xff244b39)
                : const Color(0xffdaeddc),
            onPrimaryContainer: dark
                ? const Color(0xffbceecd)
                : const Color(0xff15432e),
            outlineVariant: outline,
          );
      final base = ThemeData(
        useMaterial3: true,
        fontFamily: family,
        colorScheme: scheme,
      );
      final text = base.textTheme.apply(
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      );
      final buttonShape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      );
      final fieldBorder = OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.outline),
      );
      return base.copyWith(
        scaffoldBackgroundColor: background,
        textTheme: text.copyWith(
          headlineSmall: text.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
          ),
          titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          bodyMedium: text.bodyMedium?.copyWith(height: 1.4, letterSpacing: 0),
          bodySmall: text.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
            height: 1.4,
            letterSpacing: 0,
          ),
          labelLarge: text.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: 0,
          ),
        ),
        appBarTheme: AppBarTheme(
          backgroundColor: background,
          foregroundColor: scheme.onSurface,
          centerTitle: false,
          elevation: 0,
          scrolledUnderElevation: 0,
          titleTextStyle: TextStyle(
            fontFamily: family,
            color: scheme.onSurface,
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: surface,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          indicatorColor: scheme.primaryContainer,
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => TextStyle(
              fontFamily: family,
              fontSize: 11,
              letterSpacing: 0,
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w700
                  : FontWeight.w500,
              color: states.contains(WidgetState.selected)
                  ? primary
                  : scheme.onSurfaceVariant,
            ),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 48),
            shape: buttonShape,
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 48),
            shape: buttonShape,
            side: BorderSide(color: outline),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(shape: buttonShape),
        ),
        listTileTheme: ListTileThemeData(
          titleTextStyle: text.bodyLarge?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: 0,
          ),
          subtitleTextStyle: text.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
            letterSpacing: 0,
          ),
          iconColor: scheme.onSurfaceVariant,
        ),
        expansionTileTheme: ExpansionTileThemeData(
          shape: const Border(),
          collapsedShape: const Border(),
          iconColor: scheme.primary,
          collapsedIconColor: scheme.onSurfaceVariant,
        ),
        chipTheme: base.chipTheme.copyWith(
          selectedColor: scheme.primaryContainer,
          backgroundColor: surface,
          checkmarkColor: scheme.onPrimaryContainer,
          shape: const StadiumBorder(),
        ),
        dialogTheme: DialogThemeData(backgroundColor: surface),
        bottomSheetTheme: BottomSheetThemeData(backgroundColor: surface),
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? scheme.onPrimary
                : scheme.onSurfaceVariant,
          ),
          trackColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? primary
                : scheme.surface,
          ),
          trackOutlineColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? primary
                : scheme.outline,
          ),
        ),
        dividerTheme: DividerThemeData(color: outline, thickness: 1),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: surface,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
          border: fieldBorder,
          enabledBorder: fieldBorder,
          focusedBorder: fieldBorder.copyWith(
            borderSide: BorderSide(color: primary, width: 1.5),
          ),
        ),
      );
    }

    return MaterialApp.router(
      title: 'MoneyFlow',
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      themeMode: ref.watch(themeProvider),
      builder: widget.deviceSecurity
          ? (context, child) => DeviceGate(
              onQuickEntry: (operation) =>
                  router.push('/entry?type=${operation.name}'),
              child: child!,
            )
          : null,
    );
  }
}

class AmountText extends ConsumerWidget {
  const AmountText(this.amount, {super.key, this.style});
  final int amount;
  final TextStyle? style;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Text(
    ref.watch(privacyProvider) ? '••••••' : money(amount),
    style: (style ?? const TextStyle()).copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );
}

class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.path, required this.child});
  final String path;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const destinations = [
      (
        '/',
        'Tổng quan',
        Icons.space_dashboard_outlined,
        Icons.space_dashboard_rounded,
      ),
      (
        '/accounts',
        'Nguồn tiền',
        Icons.account_balance_wallet_outlined,
        Icons.account_balance_wallet_rounded,
      ),
      ('/entry', 'Ghi chép', Icons.add_rounded, Icons.add_rounded),
      ('/debts', 'Công nợ', Icons.handshake_outlined, Icons.handshake_rounded),
      (
        '/reports',
        'Báo cáo',
        Icons.bar_chart_outlined,
        Icons.bar_chart_rounded,
      ),
    ];
    final selected = destinations.indexWhere(
      (d) => d.$1 == path || '${d.$1}/' == path,
    );
    final scheme = Theme.of(context).colorScheme;
    void navigate(int index) {
      final route = destinations[index].$1;
      if (route == '/entry') {
        context.push(route);
      } else {
        context.go(route);
      }
    }

    Widget icon(int index, {bool active = false}) {
      if (index == 2) {
        return DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
            child: Icon(Icons.add_rounded, color: scheme.onPrimary),
          ),
        );
      }
      return Icon(active ? destinations[index].$4 : destinations[index].$3);
    }

    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 720 && bounds.maxHeight >= 480;
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 16,
            title: path == '/'
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.asset(
                          'assets/moneyflow.png',
                          width: 30,
                          height: 30,
                          cacheWidth: 96,
                          excludeFromSemantics: true,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Flexible(
                        child: Text(
                          'MoneyFlow',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  )
                : Text(destinations[selected].$2),
            actions: [
              IconButton(
                tooltip: 'Ẩn hoặc hiện số tiền',
                onPressed: ref.read(privacyProvider.notifier).toggle,
                icon: Icon(
                  ref.watch(privacyProvider)
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
              ),
              IconButton(
                tooltip: 'Tài sản',
                onPressed: () => context.push('/planning/asset'),
                icon: const Icon(Icons.diamond_outlined),
              ),
              IconButton(
                tooltip: 'Cài đặt',
                onPressed: () => context.push('/settings'),
                icon: const Icon(Icons.tune_rounded),
              ),
            ],
          ),
          body: wide
              ? Row(
                  children: [
                    NavigationRail(
                      backgroundColor: scheme.surface,
                      extended: bounds.maxWidth >= 1040,
                      labelType: bounds.maxWidth >= 1040
                          ? NavigationRailLabelType.none
                          : NavigationRailLabelType.all,
                      selectedIndex: selected,
                      onDestinationSelected: navigate,
                      destinations: [
                        for (var i = 0; i < destinations.length; i++)
                          NavigationRailDestination(
                            icon: icon(i),
                            selectedIcon: icon(i, active: true),
                            label: Text(destinations[i].$2),
                          ),
                      ],
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: child),
                  ],
                )
              : child,
          bottomNavigationBar: wide
              ? null
              : Container(
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: NavigationBar(
                    height: 72,
                    selectedIndex: selected,
                    onDestinationSelected: navigate,
                    destinations: [
                      for (var i = 0; i < destinations.length; i++)
                        NavigationDestination(
                          icon: icon(i),
                          selectedIcon: icon(i, active: true),
                          tooltip: destinations[i].$2,
                          label: destinations[i].$2,
                        ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

class WorkspaceView extends ConsumerWidget {
  const WorkspaceView({super.key, required this.builder});
  final Widget Function(BuildContext, Workspace) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(workspaceProvider)
      .when(
        skipLoadingOnReload: true,
        data: (workspace) => ReadingPane(child: builder(context, workspace)),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(
          child: OutlinedButton.icon(
            onPressed: () => ref.invalidate(workspaceProvider),
            icon: const Icon(Icons.refresh),
            label: const Text('Tải lại dữ liệu'),
          ),
        ),
      );
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: double.infinity,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.label, {super.key, this.action});
  final String label;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              label,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700, fontSize: 17),
            ),
          ),
        ),
        ?action,
      ],
    ),
  );
}

class BookFilter extends ConsumerWidget {
  const BookFilter(this.books, {super.key});
  final List<DataRowMap> books;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (books.length <= 1) return const SizedBox.shrink();
    final current = ref.watch(activeBookProvider);
    return PopupMenuButton<String>(
      tooltip: 'Chọn sổ tài chính',
      onSelected: (value) => ref
          .read(activeBookProvider.notifier)
          .select(value == 'all' ? null : value),
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'all', child: Text('Tất cả sổ')),
        for (final book in books)
          PopupMenuItem(value: rowId(book), child: Text(rowName(book))),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.menu_book_outlined, size: 17),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                books
                        .where((b) => rowId(b) == current)
                        .map(rowName)
                        .firstOrNull ??
                    'Tất cả sổ',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.expand_more, size: 19),
          ],
        ),
      ),
    );
  }
}

Future<String?> textDialog(
  BuildContext context,
  String title,
  String label,
) async {
  var value = '';
  return showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: TextField(
        autofocus: true,
        decoration: InputDecoration(labelText: label),
        textCapitalization: TextCapitalization.sentences,
        maxLength: 90,
        onChanged: (text) => value = text.trim(),
        onSubmitted: (_) {
          if (value.isNotEmpty) Navigator.pop(dialog, value);
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () {
            if (value.isNotEmpty) Navigator.pop(dialog, value);
          },
          child: const Text('Lưu'),
        ),
      ],
    ),
  );
}

Future<void> createBook(BuildContext context, WidgetRef ref) async {
  final store = ref.read(storeProvider);
  if ((await store.books()).isEmpty) await store.addBook('Cá nhân');
}

class DashboardSection extends StatelessWidget {
  const DashboardSection({
    super.key,
    required this.title,
    required this.children,
    required this.icon,
    this.subtitle,
  });

  final String? subtitle;
  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Panel(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        leading: LedgerIcon(icon),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
        initiallyExpanded: false,
        title: Text(
          title,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w700, fontSize: 16),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        children: children,
      ),
    ),
  );
}

class Dashboard extends ConsumerStatefulWidget {
  const Dashboard({super.key});
  @override
  ConsumerState<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends ConsumerState<Dashboard> {
  String period = today.substring(0, 7);
  @override
  Widget build(BuildContext context) => WorkspaceView(
    builder: (context, workspace) {
      if (workspace.books.isEmpty) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 26),
          children: [
            LedgerCover(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.menu_book_rounded,
                    color: LedgerCover.mint,
                    size: 30,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Sổ tài chính đầu tiên',
                    style: Theme.of(context).textTheme.headlineSmall
                        ?.copyWith(color: Colors.white),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Tạo sổ để bắt đầu ghi chép.',
                    style: TextStyle(color: LedgerCover.mint),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: LedgerCover.mint,
                      foregroundColor: LedgerCover.ink,
                    ),
                    onPressed: () => createBook(context, ref),
                    icon: const Icon(Icons.add),
                    label: const Text('Tạo sổ tài chính'),
                  ),
                ],
              ),
            ),
          ],
        );
      }
      final book = ref.watch(activeBookProvider);
      final store = ref.watch(storeProvider);
      final summary = FinancialSummary(workspace.totals);
      final accounts = workspace.accounts
          .where(
            (a) =>
                (book == null || a['book_id'] == book) &&
                kind(a).isFunding &&
                a['archived'] == 0,
          )
          .toList();
      Widget periodPicker() => TextButton.icon(
        onPressed: () async {
          final date = await showDatePicker(
            context: context,
            initialDate: DateTime.parse(monthStart(period)),
            firstDate: DateTime(2000),
            lastDate: DateTime(2099),
            helpText: 'Chọn kỳ báo cáo',
          );
          if (date != null && mounted) {
            setState(() => period = date.toIso8601String().substring(0, 7));
          }
        },
        icon: const Icon(Icons.calendar_today_outlined, size: 15),
        label: Text('${period.substring(5)}/${period.substring(0, 4)}'),
      );
      final layout =
          ref.watch(dashboardLayoutProvider).value ?? defaultDashboardLayout;
      final recent = workspace.transactions
          .where((tx) => tx['operation'] != 'opening')
          .take(5)
          .toList();
      final blocks = <String, List<Widget>>{
        'balances': [
          Panel(
            child: Column(
              children: [
                _BalanceLine('Tổng tiền đang có', summary.money),
                _BalanceLine('Tổng tài sản khác', summary.assets),
                _BalanceLine('Tổng khoản phải thu', summary.receivable),
                _BalanceLine('Tổng khoản phải trả', summary.liabilities),
              ],
            ),
          ),
        ],
        'flow': [
          Align(alignment: Alignment.centerRight, child: periodPicker()),
          FutureBuilder(
            future: store.totals(
              book: book,
              from: monthStart(period),
              until: nextMonth(period),
            ),
            builder: (context, snap) {
              final current = FinancialSummary(snap.data ?? []);
              return Row(
                children: [
                  Expanded(
                    child: _Metric(
                      title: 'Thu nhập',
                      amount: current.income,
                      icon: Icons.south_west_rounded,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _Metric(
                      title: 'Chi tiêu',
                      amount: current.expense,
                      icon: Icons.north_east_rounded,
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              );
            },
          ),
        ],
        'accounts': [
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => context.go('/accounts'),
              child: const Text('Xem tất cả'),
            ),
          ),
          if (accounts.isEmpty)
            Panel(
              child: TextButton.icon(
                onPressed: () => context.go('/accounts'),
                icon: const Icon(Icons.add),
                label: const Text('Thêm nguồn tiền'),
              ),
            )
          else
            Panel(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Column(
                children: [
                  for (final account in accounts.take(4))
                    AccountTile(
                      account,
                      showBook: workspace.books.length > 1,
                      onTap: () =>
                          showAccount(context, ref, workspace, account),
                    ),
                ],
              ),
            ),
        ],
        'expense': [
          Align(alignment: Alignment.centerRight, child: periodPicker()),
          ExpenseChart(book: book, period: period),
        ],
        'due': [DebtObligations(workspace: workspace)],
        'recent': [
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => context.push('/history'),
              child: const Text('Xem tất cả'),
            ),
          ),
          if (recent.isEmpty)
            const Panel(child: Text('Chưa có giao dịch trong sổ.'))
          else
            Panel(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Column(
                children: [for (final tx in recent) TransactionTile(tx)],
              ),
            ),
        ],
      };
      return ListView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 26),
        children: [
          if (workspace.books.length > 1) BookFilter(workspace.books),
          for (final (id, visible) in layout)
            if (visible)
              if (id == 'net')
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Panel(
                    key: const ValueKey('dashboard-net'),
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        BalanceCover(
                          label: 'Tổng tài sản ròng',
                          amount: summary.netWorth,
                          icon: Icons.account_balance_wallet_outlined,
                        ),
                        for (final (key, title) in const [
                          ('flow', 'Thu chi trong tháng'),
                          ('accounts', 'Nguồn tiền'),
                        ])
                          ExpansionTile(
                            key: PageStorageKey('dashboard-$key'),
                            leading: Icon(
                              key == 'flow'
                                  ? Icons.swap_vert_rounded
                                  : Icons.account_balance_wallet_outlined,
                            ),
                            title: Text(title),
                            childrenPadding: const EdgeInsets.fromLTRB(
                              10,
                              0,
                              10,
                              10,
                            ),
                            children: blocks[key]!,
                          ),
                      ],
                    ),
                  ),
                )
              else if (id == 'due')
                ...?blocks[id]
              else
                DashboardSection(
                  key: ValueKey('dashboard-$id'),
                  icon: switch (id) {
                    'balances' => Icons.account_balance_outlined,
                    'recent' => Icons.receipt_long_outlined,
                    _ => Icons.donut_large_outlined,
                  },
                  subtitle: id == 'recent' && recent.isNotEmpty
                      ? '${debtDateLabel(recent.first['business_date'] as String)} · ${Operation.values.byName(recent.first['operation'] as String).label}'
                      : null,
                  title: dashboardSections[id]!,
                  children: blocks[id]!,
                ),
        ],
      );
    },
  );
}

class BalanceCover extends StatelessWidget {
  const BalanceCover({
    super.key,
    required this.label,
    required this.amount,
    required this.icon,
  });
  final String label;
  final int amount;
  final IconData icon;
  @override
  Widget build(BuildContext context) => LedgerCover(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon, size: 20, color: LedgerCover.mint),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: LedgerCover.mint,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: AmountText(
            amount,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 36,
              letterSpacing: -1,
            ),
          ),
        ),
      ],
    ),
  );
}

class _BalanceLine extends StatelessWidget {
  const _BalanceLine(this.text, this.amount);
  final String text;
  final int amount;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Expanded(child: Text(text)),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: AmountText(
              amount,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    ),
  );
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.title,
    required this.amount,
    required this.icon,
    required this.color,
  });
  final String title;
  final int amount;
  final IconData icon;
  final Color color;
  @override
  Widget build(BuildContext context) => Panel(
    padding: const EdgeInsets.all(13),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 16, color: color),
            ),
            const SizedBox(width: 6),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 12))),
          ],
        ),
        const SizedBox(height: 8),
        AmountText(
          amount,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    ),
  );
}

IconData kindIcon(AccountKind type) => switch (type) {
  AccountKind.cash => Icons.payments_outlined,
  AccountKind.bank => Icons.account_balance_outlined,
  AccountKind.card => Icons.credit_card_outlined,
  AccountKind.savings => Icons.savings_outlined,
  AccountKind.investment => Icons.show_chart_rounded,
  AccountKind.receivable => Icons.call_received_rounded,
  AccountKind.payable => Icons.call_made_rounded,
  AccountKind.asset => Icons.diamond_outlined,
  _ => Icons.account_balance_wallet_outlined,
};

String defaultAccountColor(AccountKind type) => switch (type) {
  AccountKind.bank => '#2563EB',
  AccountKind.wallet => '#7C3AED',
  AccountKind.savings => '#A16207',
  AccountKind.investment => '#2563EB',
  _ => '#16805D',
};

Widget accountMenu(
  BuildContext context,
  WidgetRef ref,
  Workspace workspace,
  DataRowMap account, {
  BuildContext? sheet,
  bool openingOnly = false,
}) {
  final accountKind = kind(account);
  final store = ref.read(storeProvider);
  return PopupMenuButton<String>(
    tooltip: 'Quản lý',
    onSelected: (action) async {
      if (action == 'edit') {
        if (sheet != null && sheet.mounted) Navigator.pop(sheet);
        if (!context.mounted) return;
        if (accountKind.isDebt) {
          openDebt(context, rowId(account));
        } else {
          await editAccountDialog(
            context,
            ref,
            workspace,
            existing: account,
            assets: accountKind == AccountKind.asset,
          );
        }
        return;
      }
      if (action == 'delete' || action == 'cancelOpening') {
        final yes = await showDialog<bool>(
          context: sheet ?? context,
          builder: (confirmation) => AlertDialog(
            title: Text(
              action == 'delete' ? 'Xóa mục này?' : 'Hủy số dư đầu kỳ?',
            ),
            content: Text(
              action == 'delete'
                  ? 'Chỉ xóa khi chưa có giao dịch hoặc liên kết. Nếu nhập nhầm số dư đầu kỳ, mở chi tiết để điều chỉnh và ẩn.'
                  : 'Ghi một bút toán điều chỉnh số dư về 0 và ẩn mục này. Lịch sử vẫn được giữ.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(confirmation, false),
                child: const Text('Hủy'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(confirmation, true),
                child: Text(action == 'delete' ? 'Xóa' : 'Xác nhận'),
              ),
            ],
          ),
        );
        if (yes != true || !context.mounted) return;
      }
      try {
        if (action == 'delete') {
          await store.deleteAccount(rowId(account));
        } else if (action == 'cancelOpening') {
          await store.cancelOpeningAndArchive(rowId(account));
        } else {
          await store.editAccount(
            rowId(account),
            rowName(account),
            archived: account['archived'] != 1,
            position: account['position'] as int,
            color: account['color'] as String,
            icon: account['icon'] as String,
            expectedRevision: account['revision'] as int,
          );
        }
        if (sheet != null && sheet.mounted) Navigator.pop(sheet);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                e is StateError ? e.message : 'Không thể thay đổi. Thử lại.',
              ),
            ),
          );
        }
      }
    },
    itemBuilder: (_) => [
      const PopupMenuItem(value: 'edit', child: Text('Chỉnh sửa')),
      if (!accountKind.isDebt)
        PopupMenuItem(
          value: 'archive',
          child: Text(account['archived'] == 1 ? 'Hiện lại' : 'Ẩn'),
        ),
      if (openingOnly &&
          (accountKind.isMoney || accountKind == AccountKind.asset))
        const PopupMenuItem(
          value: 'cancelOpening',
          child: Text('Hủy số dư đầu kỳ và ẩn'),
        ),
      if (accountKind.isMoney || accountKind == AccountKind.asset)
        const PopupMenuItem(value: 'delete', child: Text('Xóa')),
    ],
    icon: const Icon(Icons.more_vert),
  );
}

class AccountTile extends StatelessWidget {
  const AccountTile(
    this.account, {
    super.key,
    this.onTap,
    this.showBook = false,
    this.menu,
  });
  final DataRowMap account;
  final VoidCallback? onTap;
  final bool showBook;
  final Widget? menu;
  @override
  Widget build(BuildContext context) {
    final type = kind(account);
    final balance = (account['balance'] as int) * (type.isCredit ? -1 : 1);
    final tint = Color(
      int.tryParse(
            (account['color'] as String).replaceFirst('#', 'ff'),
            radix: 16,
          ) ??
          green.toARGB32(),
    );
    final subtitle = account['archived'] == 1
        ? 'Đã ẩn'
        : showBook
        ? '${type.label} · ${account['book_name']}'
        : type.label;
    Widget amount() => AmountText(
      balance,
      style: TextStyle(
        fontWeight: FontWeight.w700,
        color: balance < 0 ? Theme.of(context).colorScheme.error : null,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = menu != null && constraints.maxWidth < 360;
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 5),
          dense: true,
          onTap: onTap,
          leading: LedgerIcon(kindIcon(type), tint: tint),
          title: Text(
            rowName(account),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Text(subtitle), amount()],
                )
              : Text(subtitle),
          trailing: compact
              ? menu
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [amount(), ?menu],
                ),
        );
      },
    );
  }
}

class AccountsPage extends ConsumerWidget {
  const AccountsPage({super.key, this.debts = false});
  final bool debts;
  @override
  Widget build(BuildContext context, WidgetRef ref) => WorkspaceView(
    builder: (context, workspace) {
      final book = ref.watch(activeBookProvider);
      final accounts = workspace.accounts
          .where(
            (a) =>
                (book == null || a['book_id'] == book) &&
                (debts
                    ? [
                        AccountKind.receivable,
                        AccountKind.payable,
                        AccountKind.card,
                      ].contains(kind(a))
                    : kind(a).isFunding),
          )
          .toList();
      final groups = debts
          ? [
              (AccountKind.payable, 'Tôi đang nợ'),
              (AccountKind.receivable, 'Người khác đang nợ tôi'),
              (AccountKind.card, 'Thẻ tín dụng'),
            ]
          : <(AccountKind?, String)>[(null, 'Danh sách nguồn tiền')];
      return ListView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 25),
        children: [
          if (!debts && accounts.isNotEmpty) ...[
            BalanceCover(
              label: 'Tổng tiền đang có',
              amount: FinancialSummary(workspace.totals).money,
              icon: Icons.account_balance_wallet_outlined,
            ),
            const SizedBox(height: 12),
          ],
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            spacing: 8,
            overflowAlignment: OverflowBarAlignment.start,
            children: [
              BookFilter(workspace.books),
              FilledButton.icon(
                onPressed: () => workspace.books.isEmpty
                    ? createBook(context, ref)
                    : editAccountDialog(context, ref, workspace, debts: debts),
                icon: const Icon(Icons.add),
                label: Text(
                  workspace.books.isEmpty
                      ? 'Tạo sổ'
                      : (debts ? 'Thêm công nợ' : 'Thêm nguồn tiền'),
                ),
              ),
            ],
          ),
          for (final (type, label) in groups) ...[
            SectionLabel(label),
            Panel(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Column(
                children: [
                  for (final account in accounts.where(
                    (a) =>
                        a['archived'] == 0 && (type == null || kind(a) == type),
                  ))
                    AccountTile(
                      account,
                      showBook: workspace.books.length > 1,
                      menu: accountMenu(context, ref, workspace, account),
                      onTap: () =>
                          showAccount(context, ref, workspace, account),
                    ),
                  if (!accounts.any(
                    (a) =>
                        a['archived'] == 0 && (type == null || kind(a) == type),
                  ))
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        debts ? 'Chưa có công nợ trong nhóm này.' : 'Thêm ví tiền mặt hoặc tài khoản ngân hàng để theo dõi số dư.',
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (accounts.any((a) => a['archived'] == 1))
            ExpansionTile(
              title: const Text('Nguồn tiền đã ẩn'),
              children: [
                for (final account in accounts.where((a) => a['archived'] == 1))
                  AccountTile(
                    account,
                    menu: accountMenu(context, ref, workspace, account),
                    onTap: () => showAccount(context, ref, workspace, account),
                  ),
              ],
            ),
        ],
      );
    },
  );
}

Future<void> editAccountDialog(
  BuildContext context,
  WidgetRef ref,
  Workspace workspace, {
  bool debts = false,
  bool assets = false,
  DataRowMap? existing,
}) async {
  final store = ref.read(storeProvider);
  final requested = ref.read(activeBookProvider);
  if (workspace.books.isEmpty) return createBook(context, ref);
  final choices = AccountKind.values
      .where(
        (type) => assets
            ? type == AccountKind.asset
            : debts
            ? [
                AccountKind.payable,
                AccountKind.receivable,
                AccountKind.card,
              ].contains(type)
            : type.isMoney,
      )
      .toList();
  var book =
      existing?['book_id'] as String? ??
      requested ??
      rowId(workspace.books.first);
  var type = existing == null ? choices.first : kind(existing);
  var name = existing?['name'] as String? ?? '';
  final color = existing?['color'] as String? ?? '#16805D';
  var archived = existing?['archived'] == 1;
  final position = existing?['position'] as int? ?? 0;
  var initial = 0;
  var stateError = '';
  var saving = false;
  final prior =
      workspace.details.where((d) => d['id'] == existing?['id']).firstOrNull ??
      {};
  var due = prior['due'] as String? ?? '';
  var note = prior['note'] as String? ?? '';
  var limit = prior['limit'] as int? ?? 0;
  var cardStatement = prior['statement_day'] as int? ?? 1;
  var minimum = prior['minimum'] as int? ?? 0;
  var statementBalance = prior['statement_balance'] as int? ?? 0;
  var interest = prior['interest_bp'] as int? ?? 0;
  var installment = prior['installments'] as int? ?? 0;
  var method = prior['method'] as String? ?? 'Dư nợ giảm dần';
  var assetType = prior['asset_type'] as String? ?? 'Vàng';
  var quantity = prior['quantity'] as String? ?? '';
  await showDialog<void>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, set) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        title: Text(
          existing == null
              ? (assets
                    ? 'Thêm tài sản'
                    : debts
                    ? 'Thêm công nợ'
                    : 'Thêm nguồn tiền')
              : 'Chỉnh sửa',
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (existing == null && workspace.books.length > 1)
                SelectField<String>(
                  label: 'Sổ tài chính',
                  value: book,
                  options: [
                    for (final b in workspace.books) (rowId(b), rowName(b)),
                  ],
                  onChanged: (v) => set(() => book = v!),
                ),
              if (existing == null && choices.length > 1)
                SelectField<AccountKind>(
                  label: 'Loại',
                  value: type,
                  options: [for (final t in choices) (t, t.label)],
                  onChanged: (v) => set(() => type = v!),
                ),
              PaddedField(
                label: debts ? 'Tên người vay hoặc chủ nợ' : 'Tên',
                initial: name,
                onChanged: (v) => name = v.trim(),
              ),
              if (existing == null)
                PaddedField(
                  label: 'Số dư đầu kỳ (₫)',
                  numeric: true,
                  onChanged: (v) => initial = int.tryParse(v) ?? 0,
                ),
              if (type == AccountKind.asset) ...[
                SelectField<String>(
                  label: 'Loại tài sản',
                  value: assetType,
                  options: [
                    for (final item in [
                      'Vàng',
                      'Ngoại tệ',
                      'Xe',
                      'Bất động sản',
                      'Chứng khoán',
                      'Crypto',
                      'Khác',
                    ])
                      (item, item),
                  ],
                  onChanged: (v) => set(() => assetType = v!),
                ),
                PaddedField(
                  label: 'Số lượng (tùy chọn)',
                  initial: quantity,
                  onChanged: (v) => quantity = v.trim(),
                ),
              ],
              if (debts || type == AccountKind.card) ...[
                PaddedField(
                  label: 'Ngày đến hạn (yyyy-MM-dd)',
                  initial: due,
                  onChanged: (v) => due = v.trim(),
                ),
                PaddedField(
                  label: 'Lãi suất năm (điểm cơ bản)',
                  initial: '$interest',
                  numeric: true,
                  onChanged: (v) => interest = int.tryParse(v) ?? 0,
                ),
                SelectField<String>(
                  label: 'Phương pháp tính lãi',
                  value: method,
                  options: const [
                    ('Dư nợ giảm dần', 'Dư nợ giảm dần'),
                    ('Dư nợ ban đầu', 'Dư nợ ban đầu'),
                    ('Không tính lãi', 'Không tính lãi'),
                  ],
                  onChanged: (v) => set(() => method = v!),
                ),
                PaddedField(
                  label: 'Số kỳ trả góp',
                  initial: '$installment',
                  numeric: true,
                  onChanged: (v) => installment = int.tryParse(v) ?? 0,
                ),
                if (type == AccountKind.card) ...[
                  PaddedField(
                    label: 'Hạn mức (₫)',
                    initial: '$limit',
                    numeric: true,
                    onChanged: (v) => limit = int.tryParse(v) ?? 0,
                  ),
                  PaddedField(
                    label: 'Ngày sao kê (1–31)',
                    initial: '$cardStatement',
                    numeric: true,
                    onChanged: (v) => cardStatement = int.tryParse(v) ?? 0,
                  ),
                  PaddedField(
                    label: 'Dư nợ sao kê (₫)',
                    initial: '$statementBalance',
                    numeric: true,
                    onChanged: (v) => statementBalance = int.tryParse(v) ?? 0,
                  ),
                  PaddedField(
                    label: 'Thanh toán tối thiểu (₫)',
                    initial: '$minimum',
                    numeric: true,
                    onChanged: (v) => minimum = int.tryParse(v) ?? 0,
                  ),
                ],
              ],
              if (assets || debts || type == AccountKind.card)
                PaddedField(
                  label: 'Ghi chú (tùy chọn)',
                  initial: note,
                  onChanged: (v) => note = v.trim(),
                ),
              if (existing != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Ẩn khỏi danh sách'),
                  value: archived,
                  onChanged: (v) => set(() => archived = v),
                ),
              if (stateError.isNotEmpty)
                Text(
                  stateError,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(dialog),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: saving
                ? null
                : () async {
                    if (name.isEmpty ||
                        initial.abs() > maxPosting ||
                        interest < 0 ||
                        installment < 0 ||
                        installment > 600 ||
                        cardStatement < 1 ||
                        cardStatement > 31 ||
                        (due.isNotEmpty && !validDate(due))) {
                      set(
                        () => stateError =
                            'Kiểm tra tên, ngày và các giá trị đã nhập.',
                      );
                      return;
                    }
                    set(() => saving = true);
                    try {
                      if (type == AccountKind.asset) {
                        parseAssetUnits(quantity);
                      }
                      final details = <String, dynamic>{
                        if (assets || debts || type == AccountKind.card) ...{
                          'name': name,
                          'due': due,
                          'note': note,
                          'limit': limit,
                          'statement_day': cardStatement,
                          'minimum': minimum,
                          'statement_balance': statementBalance,
                          'interest_bp': interest,
                          'installments': installment,
                          'method': method,
                          'asset_type': assetType,
                          'quantity': quantity,
                        },
                      };
                      if (existing == null) {
                        await store.addAccount(
                          book,
                          name,
                          type,
                          initial: initial,
                          color: defaultAccountColor(type),
                          details: details,
                        );
                      } else {
                        await store.editAccount(
                          rowId(existing),
                          name,
                          archived: archived,
                          position: position,
                          color: color,
                          icon: existing['icon'] as String,
                          expectedRevision: existing['revision'] as int,
                          details: details,
                        );
                      }
                      if (dialog.mounted) Navigator.pop(dialog);
                    } catch (_) {
                      if (dialog.mounted) {
                        set(() {
                          saving = false;
                          stateError =
                              'Không thể lưu. Kiểm tra dữ liệu và thử lại.';
                        });
                      }
                    }
                  },
            child: const Text('Lưu'),
          ),
        ],
      ),
    ),
  );
}

Future<void> showAccount(
  BuildContext context,
  WidgetRef ref,
  Workspace workspace,
  DataRowMap account,
) async {
  final store = ref.read(storeProvider);
  final accountKind = kind(account);
  if (accountKind.isDebt) {
    openDebt(context, rowId(account));
    return;
  }
  final detail = workspace.details
      .where((d) => d['id'] == account['id'])
      .firstOrNull;
  final entries = await store.transactions(category: rowId(account));
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(sheet).height * 0.82,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        children: [
          Row(
            children: [
              const SizedBox(width: 48),
              Expanded(
                child: Center(
                  child: Icon(kindIcon(accountKind), size: 36, color: green),
                ),
              ),
              accountMenu(
                context,
                ref,
                workspace,
                account,
                sheet: sheet,
                openingOnly:
                    entries.length == 1 &&
                    entries.single['operation'] == 'opening',
              ),
            ],
          ),
          Center(
            child: Text(
              rowName(account),
              style: Theme.of(sheet).textTheme.titleLarge,
            ),
          ),
          Center(
            child: Text(
              accountKind == AccountKind.asset
                  ? (detail?['asset_type'] as String? ?? 'Tài sản')
                  : accountKind.label,
            ),
          ),
          const SizedBox(height: 6),
          Center(
            child: AmountText(
              (account['balance'] as int) * (accountKind.isCredit ? -1 : 1),
              style: Theme.of(sheet).textTheme.headlineSmall,
            ),
          ),
          if (account['archived'] == 1) const Center(child: Text('Đã ẩn')),
          if (detail != null) ...[
            if ((detail['due'] as String? ?? '').isNotEmpty)
              ListTile(
                title: const Text('Đến hạn'),
                trailing: Text(detail['due'] as String),
              ),
            if (accountKind == AccountKind.card) ...[
              _BalanceLine(
                'Hạn mức còn lại',
                (detail['limit'] as int) + (account['balance'] as int),
              ),
              _BalanceLine(
                'Dư nợ kỳ sao kê',
                detail['statement_balance'] as int? ?? 0,
              ),
              _BalanceLine(
                'Thanh toán tối thiểu',
                detail['minimum'] as int? ?? 0,
              ),
              ListTile(
                title: const Text('Ngày sao kê'),
                trailing: Text('${detail['statement_day']}'),
              ),
            ],
            if ((detail['installments'] as int? ?? 0) > 0)
              Text(
                'Trả góp ${detail['installments']} kỳ · ${detail['method']}',
              ),
            if ((detail['note'] as String? ?? '').isNotEmpty)
              Text(detail['note'] as String),
          ],
          Wrap(
            spacing: 6,
            children: [
              if (accountKind.isFunding && account['archived'] == 0)
                OutlinedButton(
                  onPressed: () {
                    Navigator.pop(sheet);
                    context.push(
                      '/entry?type=adjustment&source=${rowId(account)}',
                    );
                  },
                  child: const Text('Điều chỉnh số dư'),
                ),
              if (accountKind == AccountKind.asset && account['archived'] == 0)
                OutlinedButton(
                  onPressed: () {
                    Navigator.pop(sheet);
                    context.push(
                      '/entry?type=revalue&source=${rowId(account)}',
                    );
                  },
                  child: const Text('Định giá'),
                ),
              if (account['archived'] == 0)
                for (final (operation, label) in switch (accountKind) {
                  AccountKind.payable => [
                    (Operation.borrow, 'Ghi vay'),
                    (Operation.repay, 'Trả gốc'),
                    (Operation.borrowingInterest, 'Trả lãi'),
                  ],
                  AccountKind.receivable => [
                    (Operation.lend, 'Ghi cho vay'),
                    (Operation.collect, 'Thu hồi gốc'),
                    (Operation.lendingInterest, 'Nhận lãi'),
                  ],
                  AccountKind.card => [(Operation.payCard, 'Thanh toán thẻ')],
                  AccountKind.asset => [
                    (Operation.buyAsset, 'Mua'),
                    (Operation.sellAsset, 'Bán'),
                  ],
                  _ => <(Operation, String)>[],
                })
                  OutlinedButton(
                    onPressed: () {
                      Navigator.pop(sheet);
                      context.push(
                        '/entry?type=${operation.name}&counterpart=${rowId(account)}',
                      );
                    },
                    child: Text(label),
                  ),
            ],
          ),
          if (detail != null && accountKind == AccountKind.asset)
            FutureBuilder(
              future: store.assetActivity(rowId(account)),
              builder: (context, snapshot) {
                if (snapshot.data == null) return const SizedBox.shrink();
                final (delta, gain) = snapshot.data!;
                final opening = parseAssetUnits(
                  detail['quantity'] as String? ?? '',
                );
                return Column(
                  children: [
                    if (opening != 0 || delta != 0)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Số lượng hiện tại'),
                        trailing: Text(formatAssetUnits(opening + delta)),
                      ),
                    if (gain != 0) _BalanceLine('Lãi lỗ đã thực hiện', gain),
                  ],
                );
              },
            ),
          if (accountKind == AccountKind.card)
            CardInstallmentList(card: rowId(account), store: store),
          if (detail != null)
            DebtSchedule(account: account, detail: detail, store: store),
          const SectionLabel('Lịch sử giao dịch'),
          if (entries.isEmpty) const Text('Chưa có giao dịch.'),
          for (final tx in entries) TransactionTile(tx),
        ],
      ),
    ),
  );
}

class PaddedField extends StatelessWidget {
  const PaddedField({
    super.key,
    required this.label,
    required this.onChanged,
    this.initial = '',
    this.numeric = false,
    this.signed = false,
  });
  final String label, initial;
  final bool numeric, signed;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextFormField(
      initialValue: initial,
      decoration: InputDecoration(labelText: label),
      keyboardType: numeric
          ? TextInputType.numberWithOptions(signed: signed)
          : TextInputType.text,
      inputFormatters: numeric
          ? [
              FilteringTextInputFormatter.allow(
                RegExp(signed ? r'[0-9-]' : r'[0-9]'),
              ),
            ]
          : null,
      onChanged: onChanged,
    ),
  );
}

class SelectField<T> extends StatelessWidget {
  const SelectField({
    super.key,
    required this.label,
    required this.options,
    required this.onChanged,
    this.value,
  });
  final String label;
  final T? value;
  final List<(T, String)> options;
  final ValueChanged<T?> onChanged;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: DropdownButtonFormField<T>(
      key: ValueKey((label, value)),
      initialValue: options.any((entry) => entry.$1 == value) ? value : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final (key, name) in options)
          DropdownMenuItem(
            value: key,
            child: Text(name, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: onChanged,
    ),
  );
}

class EntryPage extends ConsumerStatefulWidget {
  const EntryPage({
    super.key,
    required this.initialOperation,
    this.initialSource,
    this.initialCounterpart,
    this.initialCategory,
    this.draft,
  });
  final Operation initialOperation;
  final String? initialSource, initialCounterpart, initialCategory;
  final DataRowMap? draft;
  @override
  ConsumerState<EntryPage> createState() => _EntryPageState();
}

bool sourceMatches(Operation operation, AccountKind type) =>
    switch (operation) {
      Operation.expense ||
      Operation.refund ||
      Operation.adjustment => type.isFunding,
      Operation.revalue => type == AccountKind.asset,
      _ => type.isMoney,
    };

bool counterpartMatches(Operation operation, AccountKind type) =>
    switch (operation) {
      Operation.transfer => type.isMoney,
      Operation.borrow ||
      Operation.repay ||
      Operation.borrowingInterest => type == AccountKind.payable,
      Operation.lend ||
      Operation.collect ||
      Operation.lendingInterest => type == AccountKind.receivable,
      Operation.payCard => type == AccountKind.card,
      Operation.buyAsset || Operation.sellAsset => type == AccountKind.asset,
      _ => false,
    };

bool usesCategory(Operation operation) =>
    [Operation.expense, Operation.income, Operation.refund].contains(operation);

class _EntryPageState extends ConsumerState<EntryPage> {
  final amount = TextEditingController();
  late Operation operation = widget.initialOperation;
  late String? source = widget.initialSource;
  String? counterpart, category;
  final noteInput = TextEditingController();
  String note = '', date = today, tags = '', splitInput = '', businessTime = '';
  int fee = 0;
  int? cost;
  String assetQuantity = '';
  bool saving = false, more = false, fixed = false, loaded = false;
  String? error;

  @override
  void initState() {
    super.initState();
    counterpart = widget.initialCounterpart;
    category = widget.initialCategory;
    final draft = widget.draft;
    if (draft != null) applyDraft(draft);
    final store = ref.read(storeProvider);
    () async {
      final saved = await store.setting(
        'last_entry_${widget.initialOperation.name}',
      );
      if (saved != null && mounted && !loaded) {
        final index = saved.indexOf('|');
        if (index >= 0) {
          setState(() {
            source ??= saved.substring(0, index);
            category ??= saved.substring(index + 1);
          });
        }
      }
    }().catchError((Object _) {});
  }

  @override
  void dispose() {
    amount.dispose();
    noteInput.dispose();
    super.dispose();
  }

  void applyDraft(DataRowMap draft) {
    final parameters = jsonDecode(draft['input'] as String) as DataRowMap;
    operation = Operation.values.byName(draft['operation'] as String);
    source = draft['source_id'] as String;
    counterpart = draft['counterpart_id'] as String?;
    category = draft['category'] as String;
    amount.text = _currency.format(parameters['amount'] as int);
    note = draft['note'] as String;
    noteInput.text = note;
    tags = (jsonDecode(draft['tags'] as String) as List).join(', ');
    fixed = draft['fixed'] == 1;
    fee = parameters['fee'] as int;
    final units = parameters['assetUnits'] as int? ?? 0;
    assetQuantity = units == 0 ? '' : formatAssetUnits(units);
    cost = parameters['carryingValue'] as int?;
    businessTime = parameters['businessTime'] as String? ?? '';
    splitInput = (parameters['splits'] as List)
        .map((split) => '${split['name']}:${split['amount']}')
        .join(', ');
    more =
        tags.isNotEmpty ||
        fixed ||
        fee > 0 ||
        cost != null ||
        splitInput.isNotEmpty ||
        businessTime.isNotEmpty;
    loaded = true;
  }

  Future<void> save(
    bool again,
    String? selected,
    String? destination,
    String selectedCategory,
  ) async {
    loaded = true;
    final value = int.tryParse(amount.text.replaceAll('.', ''));
    if (selected == null ||
        value == null ||
        value == 0 ||
        value.abs() > maxPosting ||
        (AccountKind.values.any(
              (type) => counterpartMatches(operation, type),
            ) &&
            destination == null)) {
      setState(() => error = 'Nhập số tiền và chọn nguồn tiền phù hợp.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    final store = ref.read(storeProvider);
    try {
      final allocations = splitInput.trim().isEmpty
          ? <({String name, int amount})>[]
          : [
              for (final item in splitInput.split(','))
                (
                  name: item.substring(0, item.lastIndexOf(':')).trim(),
                  amount: int.parse(
                    item.substring(item.lastIndexOf(':') + 1).trim(),
                  ),
                ),
            ];
      await store.record(
        operation,
        value,
        selected,
        counterpart: destination,
        category: selectedCategory,
        date: date,
        note: note,
        businessTime: businessTime,
        assetUnits: parseAssetUnits(assetQuantity),
        tags: tags
            .split(',')
            .map((t) => t.trim())
            .where((t) => t.isNotEmpty)
            .toList(),
        splits: allocations,
        fee: fee,
        carryingValue: cost,
        fixed: fixed,
      );
      unawaited(
        store
            .setSetting(
              'last_entry_${operation.name}',
              '$selected|$selectedCategory',
            )
            .catchError((Object _) {}),
      );
      final balances = await store.accounts();
      final sourceBalance = balances
          .where((row) => row['id'] == selected)
          .first;
      if (!mounted) return;
      if (kind(sourceBalance).isMoney &&
          (sourceBalance['balance'] as int) < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đã lưu giao dịch. Nguồn tiền đang có số dư âm.'),
          ),
        );
      }
      if (!again) {
        context.pop();
      } else {
        setState(() {
          amount.clear();
          saving = false;
        });
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Đã lưu giao dịch.')));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = e is ArgumentError
              ? e.message.toString()
              : 'Không thể lưu giao dịch. Kiểm tra số tiền và lựa chọn.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ghi chép')),
    body: WorkspaceView(
      builder: (context, workspace) {
        final book = ref.watch(activeBookProvider);
        final available = workspace.accounts
            .where((a) => a['archived'] == 0)
            .toList();
        final sources = available
            .where(
              (a) =>
                  (book == null || a['book_id'] == book) &&
                  sourceMatches(operation, kind(a)),
            )
            .toList();
        final selected =
            sources.where((a) => a['id'] == source).firstOrNull ??
            (widget.initialSource != null && source == widget.initialSource
                ? null
                : sources.firstOrNull);
        final target = selected == null ? null : rowId(selected);
        final others = available
            .where(
              (a) =>
                  a['id'] != target &&
                  counterpartMatches(operation, kind(a)) &&
                  (operation == Operation.transfer ||
                      a['book_id'] == selected?['book_id']),
            )
            .toList();
        final destination =
            others
                .where((a) => a['id'] == counterpart)
                .map(rowId)
                .firstOrNull ??
            (widget.initialCounterpart != null &&
                    counterpart == widget.initialCounterpart
                ? null
                : others.map(rowId).firstOrNull);
        final categoryBook = selected?['book_id'] as String?;
        final categoryType = operation == Operation.income
            ? AccountKind.income
            : AccountKind.expense;
        final choices = userCategories(
          workspace,
          categoryBook,
          categoryType,
        ).where((row) => row['archived'] == 0).toList();
        final originalRefundCategory = operation == Operation.refund
            ? widget.initialCategory
            : null;
        final selectedCategory =
            originalRefundCategory ??
            (choices.any((row) => rowName(row) == category)
                ? category!
                : 'Khác');
        Future<void> submit(bool again) =>
            save(again, target, destination, selectedCategory);
        final frequent = <String, DataRowMap>{};
        for (final tx in workspace.transactions.where(
          (tx) =>
              tx['operation'] == operation.name &&
              (operation != Operation.expense &&
                      operation != Operation.income ||
                  tx['category'] == 'Khác' ||
                  choices.any((row) => rowName(row) == tx['category'])) &&
              sources.any((source) => source['id'] == tx['source_id']),
        )) {
          final label = (tx['note'] as String).isNotEmpty
              ? tx['note'] as String
              : tx['category'] as String;
          if (label.isNotEmpty) frequent.putIfAbsent(label, () => tx);
          if (frequent.length == 3) break;
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          children: [
            TextField(
              controller: amount,
              autofocus: true,
              maxLength: 19,
              keyboardType: TextInputType.numberWithOptions(
                signed:
                    operation == Operation.adjustment ||
                    operation == Operation.revalue,
              ),
              inputFormatters: [
                _MoneyInput(
                  signed:
                      operation == Operation.adjustment ||
                      operation == Operation.revalue,
                ),
              ],
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: Theme.of(context).colorScheme.primary,
              ),
              decoration: InputDecoration(
                fillColor: Theme.of(context).colorScheme.primaryContainer,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 22,
                ),
                labelText: 'Số tiền',
                hintText: '0',
                suffixText: '₫',
                counterText: '',
                floatingLabelBehavior: FloatingLabelBehavior.always,
              ),
              onSubmitted: (_) {
                if (!saving) unawaited(submit(false));
              },
            ),
            const SizedBox(height: 12),
            if (const [
                  Operation.expense,
                  Operation.income,
                  Operation.transfer,
                ].contains(widget.initialOperation) &&
                widget.draft == null)
              Wrap(
                spacing: 6,
                children: [
                  for (final value in const [
                    Operation.expense,
                    Operation.income,
                    Operation.transfer,
                  ])
                    ChoiceChip(
                      label: Text(value.label),
                      selected: value == operation,
                      onSelected: (_) => setState(() {
                        loaded = true;
                        operation = value;
                        category = null;
                        counterpart = null;
                        fee = 0;
                        cost = null;
                        splitInput = '';
                        assetQuantity = '';
                        fixed = false;
                      }),
                    ),
                ],
              )
            else
              SectionLabel(operation.label),
            SelectField<String>(
              label: operation == Operation.revalue ? 'Tài sản' : 'Nguồn tiền',
              value: target,
              options: [
                for (final a in sources)
                  (
                    rowId(a),
                    workspace.books.length > 1
                        ? '${rowName(a)} · ${a['book_name']}'
                        : rowName(a),
                  ),
              ],
              onChanged: (v) => setState(() {
                loaded = true;
                source = v;
              }),
            ),
            if (sources.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'Chưa có nguồn phù hợp. Hãy tạo nguồn tiền, công nợ hoặc tài sản trước.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            if (AccountKind.values.any(
              (type) => counterpartMatches(operation, type),
            ))
              SelectField<String>(
                label: 'Tài khoản đối ứng',
                value: destination,
                options: [
                  for (final a in others)
                    (
                      rowId(a),
                      workspace.books.length > 1
                          ? '${rowName(a)} · ${a['book_name']}'
                          : rowName(a),
                    ),
                ],
                onChanged: (v) => setState(() => counterpart = v),
              ),
            if (operation == Operation.buyAsset ||
                operation == Operation.sellAsset)
              PaddedField(
                key: ValueKey((operation, source, counterpart)),
                label: 'Số lượng giao dịch (tùy chọn)',
                initial: assetQuantity,
                onChanged: (value) => assetQuantity = value,
              ),
            if (usesCategory(operation)) ...[
              const Text(
                'Danh mục',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 7),
              Wrap(
                spacing: 6,
                runSpacing: 2,
                children: [
                  if (originalRefundCategory != null)
                    Chip(label: Text(originalRefundCategory))
                  else ...[
                    ChoiceChip(
                      label: const Text('Khác'),
                      selected: selectedCategory == 'Khác',
                      onSelected: (_) => setState(() => category = 'Khác'),
                    ),
                    for (final row in choices)
                      ChoiceChip(
                        label: Text(rowName(row)),
                        avatar: Icon(
                          categoryIcon(row['icon'] as String?),
                          size: 17,
                        ),
                        selected: rowName(row) == selectedCategory,
                        onSelected: (_) => setState(() {
                          loaded = true;
                          category = rowName(row);
                        }),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.add, size: 16),
                      label: const Text('Danh mục'),
                      onPressed: categoryBook == null
                          ? null
                          : () async {
                              final label = await textDialog(
                                context,
                                'Thêm danh mục',
                                'Tên danh mục',
                              );
                              if (!mounted || label == null) return;
                              try {
                                await ref
                                    .read(storeProvider)
                                    .addCategory(
                                      categoryBook,
                                      categoryType,
                                      label,
                                    );
                                if (mounted) {
                                  setState(() => category = label.trim());
                                }
                              } catch (e) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        e is StateError
                                            ? e.message
                                            : 'Không thể lưu danh mục.',
                                      ),
                                    ),
                                  );
                                }
                              }
                            },
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 10),
            if (frequent.isNotEmpty)
              Wrap(
                spacing: 6,
                children: [
                  for (final preset in frequent.entries)
                    ActionChip(
                      avatar: const Icon(Icons.history, size: 16),
                      label: Text(
                        preset.key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onPressed: () => setState(() => applyDraft(preset.value)),
                    ),
                ],
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: TextField(
                controller: noteInput,
                decoration: InputDecoration(
                  labelText: operation == Operation.adjustment
                      ? 'Lý do điều chỉnh'
                      : 'Ghi chú',
                ),
                onChanged: (value) => note = value,
              ),
            ),

            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.calendar_today_outlined),
                    label: Text(date),
                    onPressed: () async {
                      final value = await showDatePicker(
                        context: context,
                        initialDate: DateTime.parse(date),
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2099),
                      );
                      if (value != null && mounted) {
                        setState(
                          () => date = value.toIso8601String().substring(0, 10),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: () => setState(() => more = !more),
                  icon: Icon(more ? Icons.expand_less : Icons.expand_more),
                  label: const Text('Chi tiết'),
                ),
              ],
            ),
            if (more) ...[
              TextButton.icon(
                onPressed: () async {
                  final value = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay.now(),
                  );
                  if (value != null && mounted) {
                    setState(
                      () => businessTime =
                          '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}',
                    );
                  }
                },
                icon: const Icon(Icons.schedule),
                label: Text(
                  businessTime.isEmpty ? 'Giờ giao dịch' : businessTime,
                ),
              ),
              PaddedField(
                key: ValueKey((source, tags)),
                initial: tags,
                label: 'Nhãn, cách nhau bằng dấu phẩy',
                onChanged: (v) => tags = v,
              ),
              if (operation == Operation.expense ||
                  operation == Operation.income)
                PaddedField(
                  label: 'Chia danh mục (Tên:Số tiền, …)',
                  initial: splitInput,
                  onChanged: (v) => splitInput = v,
                ),
              if (operation == Operation.transfer)
                PaddedField(
                  label: 'Phí chuyển khoản',
                  initial: fee == 0 ? '' : '$fee',
                  numeric: true,
                  onChanged: (v) => fee = int.tryParse(v) ?? 0,
                ),
              if (operation == Operation.sellAsset)
                PaddedField(
                  label: 'Giá vốn phần bán',
                  initial: cost == null ? '' : '$cost',
                  numeric: true,
                  onChanged: (v) => cost = int.tryParse(v),
                ),
              SwitchListTile(
                title: const Text('Khoản cố định'),
                value: fixed,
                onChanged: (v) => setState(() => fixed = v),
              ),
            ],
            if (error != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: saving ? null : () => submit(false),
              icon: const Icon(Icons.check),
              label: const Text('Lưu giao dịch'),
            ),
            TextButton(
              onPressed: saving ? null : () => submit(true),
              child: const Text('Lưu và thêm giao dịch'),
            ),
          ],
        );
      },
    ),
  );
}

class _MoneyInput extends TextInputFormatter {
  const _MoneyInput({required this.signed});
  final bool signed;
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp('[^0-9]'), '');
    final negative = signed && newValue.text.startsWith('-');
    final number = int.tryParse(digits);
    if (digits.isNotEmpty && (number == null || number > maxPosting)) {
      return oldValue;
    }
    final text =
        '${negative ? '-' : ''}${number == null ? '' : _currency.format(number)}';
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

class TransactionTile extends ConsumerWidget {
  const TransactionTile(this.tx, {super.key});
  final DataRowMap tx;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final operation = Operation.values.byName(tx['operation'] as String);
    final scheme = Theme.of(context).colorScheme;
    final (icon, color) = switch (operation) {
      Operation.expense ||
      Operation.borrowingInterest => (Icons.north_east_rounded, scheme.error),
      Operation.income ||
      Operation.refund ||
      Operation.lendingInterest => (Icons.south_west_rounded, scheme.primary),
      _ => (Icons.swap_horiz_rounded, scheme.onSurfaceVariant),
    };
    final note = tx['note'] as String;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: LedgerIcon(icon, tint: color),
      title: Text(
        note.isEmpty
            ? (tx['category'] as String).isEmpty
                  ? operation.label
                  : tx['category'] as String
            : note,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${tx['business_date']} · ${operation.label}',
        maxLines: 1,
      ),
      trailing: AmountText(
        tx['amount'] as int,
        style: TextStyle(fontWeight: FontWeight.w700, color: color),
      ),
      onTap: () => showTransaction(context, ref, tx),
    );
  }
}

Future<void> showTransaction(
  BuildContext context,
  WidgetRef ref,
  DataRowMap tx,
) async {
  final store = ref.read(storeProvider);
  final operation = Operation.values.byName(tx['operation'] as String);
  final active =
      tx['revision'] == 1 &&
      tx['reversal_of'] == null &&
      operation != Operation.opening;
  var note = tx['note'] as String;
  var date = tx['business_date'] as String;
  var amount = tx['amount'] as int;
  var source = tx['source_id'] as String;
  var error = '';
  var busy = false;
  final accounts = await store.accounts(tx['book_id'] as String);
  if (!context.mounted) return;
  final originalSource = accounts.where((a) => rowId(a) == source).firstOrNull;
  final input = jsonDecode(tx['input'] as String) as DataRowMap;
  final canChangeSource =
      active && operation == Operation.expense && input['cardPlan'] == null;
  final sources = [
    for (final a in accounts)
      if (rowId(a) == source || (kind(a).isFunding && a['archived'] == 0))
        (rowId(a), rowName(a)),
  ];
  await showDialog<void>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (sheet, set) => AlertDialog(
        title: Row(
          children: [
            Expanded(child: Text(operation.label)),
            if (active)
              PopupMenuButton<String>(
                tooltip: 'Thao tác khác',
                enabled: !busy,
                onSelected: (action) async {
                  if (action == 'refund' || action == 'copy') {
                    Navigator.pop(dialog);
                    if (!context.mounted) return;
                    if (action == 'refund') {
                      context.push(
                        Uri(
                          path: '/entry',
                          queryParameters: {
                            'type': Operation.refund.name,
                            'source': tx['source_id'] as String,
                            'category': tx['category'] as String,
                          },
                        ).toString(),
                      );
                    } else {
                      context.push('/entry?type=${operation.name}', extra: tx);
                    }
                    return;
                  }
                  final confirmed = await showDialog<bool>(
                    context: dialog,
                    builder: (confirmation) => AlertDialog(
                      title: const Text('Hủy giao dịch?'),
                      content: const Text(
                        'MoneyFlow sẽ ghi bút toán đảo và giữ lịch sử.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(confirmation, false),
                          child: const Text('Quay lại'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(confirmation, true),
                          child: const Text('Hủy giao dịch'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed != true || !dialog.mounted) return;
                  set(() => busy = true);
                  try {
                    await store.revise(rowId(tx));
                    if (dialog.mounted) Navigator.pop(dialog);
                  } catch (_) {
                    if (dialog.mounted) {
                      set(() {
                        busy = false;
                        error = 'Không thể hủy giao dịch.';
                      });
                    }
                  }
                },
                itemBuilder: (_) => [
                  if (operation == Operation.expense)
                    const PopupMenuItem(
                      value: 'refund',
                      child: Text('Hoàn tiền'),
                    ),
                  const PopupMenuItem(value: 'copy', child: Text('Sao chép')),
                  PopupMenuItem(
                    value: 'cancel',
                    child: Text(
                      'Hủy giao dịch',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (active) ...[
                PaddedField(
                  label: 'Số tiền (₫)',
                  initial: '$amount',
                  numeric: true,
                  signed: operation != Operation.expense,
                  onChanged: (v) => amount = int.tryParse(v) ?? 0,
                ),
                if (canChangeSource)
                  SelectField<String>(
                    label: 'Nguồn tiền',
                    options: sources,
                    value: source,
                    onChanged: (value) {
                      if (value != null && !busy) set(() => source = value);
                    },
                  )
                else
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Nguồn tiền'),
                    subtitle: Text(
                      originalSource == null
                          ? 'Không xác định'
                          : rowName(originalSource),
                    ),
                  ),
                if ((tx['category'] as String).isNotEmpty)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('Danh mục'),
                    subtitle: Text(tx['category'] as String),
                  ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () async {
                            final initial = DateTime.parse(date);
                            final selected = await showDatePicker(
                              context: dialog,
                              initialDate: initial,
                              firstDate: DateTime(
                                initial.year < 1900 ? initial.year : 1900,
                              ),
                              lastDate: DateTime(
                                initial.year > 2100 ? initial.year : 2100,
                                12,
                                31,
                              ),
                            );
                            if (selected != null && dialog.mounted) {
                              set(
                                () => date = selected
                                    .toIso8601String()
                                    .substring(0, 10),
                              );
                            }
                          },
                    icon: const Icon(Icons.calendar_today_outlined, size: 18),
                    label: Text(
                      'Ngày: ${DateFormat('dd/MM/yyyy').format(DateTime.parse(date))}',
                    ),
                  ),
                ),
                PaddedField(
                  label: 'Ghi chú',
                  initial: note,
                  onChanged: (v) => note = v,
                ),
              ] else ...[
                AmountText(amount),
                Text(date),
                if (originalSource != null)
                  Text('Nguồn tiền: ${rowName(originalSource)}'),
                Text(note),
                if (tx['reversal_of'] != null)
                  const Text('Bút toán đảo')
                else if (tx['revision'] == 2)
                  const Text('Đã sửa hoặc hủy'),
              ],
              if (error.isNotEmpty)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(dialog),
            child: const Text('Đóng'),
          ),
          if (active)
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      set(() => busy = true);
                      try {
                        await store.revise(
                          rowId(tx),
                          amount: amount,
                          note: note,
                          date: date,
                          source: canChangeSource ? source : null,
                        );
                        if (dialog.mounted) Navigator.pop(dialog);
                      } catch (_) {
                        if (dialog.mounted) {
                          set(() {
                            busy = false;
                            error = 'Không thể sửa. Kiểm tra số tiền, nguồn tiền và phân bổ.';
                          });
                        }
                      }
                    },
              child: const Text('Lưu'),
            ),
        ],
      ),
    ),
  );
}

class HistoryPage extends ConsumerStatefulWidget {
  const HistoryPage({
    super.key,
    this.category,
    this.from,
    this.until,
    this.report,
  });
  final String? category, from, until;
  final ReportEntries? report;
  @override
  ConsumerState<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends ConsumerState<HistoryPage> {
  String query = '';
  bool history = false;
  Operation? filter;
  @override
  Widget build(BuildContext context) {
    ref.watch(refreshProvider);
    final store = ref.watch(storeProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Giao dịch')),
      body: ReadingPane(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(15),
              child: TextField(
                decoration: const InputDecoration(
                  labelText: 'Tìm kiếm',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (text) => setState(() => query = text),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15),
              child: SelectField<Operation>(
                label: 'Loại giao dịch',
                value: filter,
                options: [
                  for (final operation in Operation.values)
                    (operation, operation.label),
                ],
                onChanged: (value) => setState(() => filter = value),
              ),
            ),
            if (widget.report == null)
              SwitchListTile(
                title: const Text('Hiện lịch sử chỉnh sửa'),
                value: history,
                onChanged: (value) => setState(() => history = value),
              ),
            Expanded(
              child: FutureBuilder(
                future: store.transactions(
                  book: ref.watch(activeBookProvider),
                  query: query,
                  history: history,
                  category: widget.category,
                  from: widget.from,
                  until: widget.until,
                  report: widget.report,
                ),
                builder: (context, snap) {
                  if (snap.hasError) {
                    return const Center(
                      child: Text('Không thể tải giao dịch.'),
                    );
                  }
                  if (!snap.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final rows = snap.data!
                      .where(
                        (tx) =>
                            filter == null || tx['operation'] == filter!.name,
                      )
                      .toList();
                  if (rows.isEmpty) {
                    return const Center(
                      child: Text('Không tìm thấy giao dịch.'),
                    );
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    itemCount: rows.length,
                    itemBuilder: (_, index) => TransactionTile(rows[index]),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const chartPalette = [
  green,
  Color(0xff2563eb),
  Color(0xffd97706),
  Color(0xff8b5cf6),
  Color(0xff0891b2),
  red,
];

class ExpenseChart extends ConsumerWidget {
  const ExpenseChart({
    super.key,
    required this.book,
    required this.period,
    this.income = false,
  });
  final String? book;
  final String period;
  final bool income;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(refreshProvider);
    if (ref.watch(privacyProvider)) {
      return const Panel(child: Text('Số tiền đang được ẩn.'));
    }
    return FutureBuilder(
      future: ref
          .watch(storeProvider)
          .totals(
            book: book,
            from: monthStart(period),
            until: nextMonth(period),
          ),
      builder: (context, snap) {
        final type = income ? ReportEntries.income : ReportEntries.expense;
        final rows = [
          for (final row in snap.data ?? <DataRowMap>[])
            if (row['kind'] == type.name && row['amount'] != 0)
              (row: row, amount: (income ? -1 : 1) * (row['amount'] as int)),
        ]..sort((a, b) => b.amount.compareTo(a.amount));
        if (rows.isEmpty) {
          return Panel(
            child: Text(
              snap.hasError
                  ? 'Không thể tải báo cáo.'
                  : income
                  ? 'Chưa có thu nhập trong kỳ.'
                  : 'Chưa có chi tiêu trong kỳ.',
            ),
          );
        }
        final positives = rows.where((row) => row.amount > 0).toList();
        void drillDown(DataRowMap row) {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => HistoryPage(
                category: rowId(row),
                report: type,
                from: monthStart(period),
                until: nextMonth(period),
              ),
            ),
          );
        }

        return Panel(
          child: Column(
            children: [
              if (positives.isNotEmpty)
                SizedBox(
                  height: 154,
                  child: PieChart(
                    PieChartData(
                      centerSpaceRadius: 46,
                      sectionsSpace: 3,
                      pieTouchData: PieTouchData(
                        touchCallback: (event, result) {
                          final i =
                              result?.touchedSection?.touchedSectionIndex ?? -1;
                          if (event is FlTapUpEvent &&
                              i >= 0 &&
                              i < positives.length) {
                            drillDown(positives[i].row);
                          }
                        },
                      ),
                      sections: [
                        for (var i = 0; i < positives.length; i++)
                          PieChartSectionData(
                            color: chartPalette[i % chartPalette.length],
                            value: positives[i].amount.toDouble(),
                            radius: 22,
                            showTitle: false,
                          ),
                      ],
                    ),
                  ),
                ),
              for (var i = 0; i < rows.length; i++)
                InkWell(
                  onTap: () => drillDown(rows[i].row),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 40),
                      child: Row(
                        children: [
                          Icon(
                            Icons.circle,
                            color: i < positives.length
                                ? chartPalette[i % chartPalette.length]
                                : Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                            size: 10,
                          ),
                          const SizedBox(width: 8),
                          Expanded(child: Text(rowName(rows[i].row))),
                          Flexible(child: AmountText(rows[i].amount)),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class ReportsPage extends ConsumerStatefulWidget {
  const ReportsPage({super.key});
  @override
  ConsumerState<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends ConsumerState<ReportsPage> {
  String period = today.substring(0, 7);

  @override
  Widget build(BuildContext context) => WorkspaceView(
    builder: (context, workspace) {
      final book = ref.watch(activeBookProvider);
      final store = ref.watch(storeProvider);
      final summary = FinancialSummary(workspace.totals);
      final hidden = ref.watch(privacyProvider);
      return ListView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: BookFilter(workspace.books),
                ),
              ),
              TextButton.icon(
                icon: const Icon(Icons.calendar_today_outlined, size: 17),
                label: Text('${period.substring(5)}/${period.substring(0, 4)}'),
                onPressed: () async {
                  final value = await showDatePicker(
                    context: context,
                    initialDate: DateTime.parse(monthStart(period)),
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2099),
                  );
                  if (value != null && mounted) {
                    setState(
                      () => period = value.toIso8601String().substring(0, 7),
                    );
                  }
                },
              ),
            ],
          ),
          const SectionLabel('Tài sản và nợ phải trả'),
          Panel(
            child: Column(
              children: [
                _BalanceLine(
                  'Tài sản',
                  summary.money + summary.assets + summary.receivable,
                ),
                _BalanceLine('Nợ phải trả', summary.liabilities),
                _BalanceLine('Tài sản ròng', summary.netWorth),
              ],
            ),
          ),
          const SectionLabel('Thu chi theo tháng'),
          FutureBuilder(
            future: store.totals(
              book: book,
              until: nextMonth(period),
              byMonth: true,
            ),
            builder: (context, snap) {
              if (hidden) {
                return const Panel(child: Text('Số tiền đang được ẩn.'));
              }
              final groups = <String, List<DataRowMap>>{};
              for (final row in snap.data ?? <DataRowMap>[]) {
                groups.putIfAbsent(row['period'] as String, () => []).add(row);
              }
              final months = groups.keys
                  .toList()
                  .reversed
                  .take(6)
                  .toList()
                  .reversed
                  .toList();
              if (months.isEmpty) {
                return const Panel(
                  child: Text('Chưa có dữ liệu để lập báo cáo.'),
                );
              }
              final sums = [
                for (final month in months) FinancialSummary(groups[month]!),
              ];
              final minimum = sums.fold<int>(0, (lowest, summary) {
                final monthMinimum = summary.income < summary.expense
                    ? summary.income
                    : summary.expense;
                return monthMinimum < lowest ? monthMinimum : lowest;
              });
              void showMonth(int index, ReportEntries entries) {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => HistoryPage(
                      from: monthStart(months[index]),
                      until: nextMonth(months[index]),
                      report: entries,
                    ),
                  ),
                );
              }

              return Panel(
                child: Column(
                  children: [
                    if (months.length > 1)
                      SizedBox(
                        height: 160,
                        child: BarChart(
                          BarChartData(
                            minY: minimum.toDouble(),
                            borderData: FlBorderData(show: false),
                            gridData: const FlGridData(drawVerticalLine: false),
                            titlesData: FlTitlesData(
                              leftTitles: const AxisTitles(),
                              rightTitles: const AxisTitles(),
                              topTitles: const AxisTitles(),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: 24,
                                  interval: 1,
                                  getTitlesWidget: (value, meta) {
                                    final index = value.toInt();
                                    if (index < 0 || index >= months.length) {
                                      return const SizedBox.shrink();
                                    }
                                    return Text(
                                      months[index].substring(5),
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    );
                                  },
                                ),
                              ),
                            ),
                            barTouchData: BarTouchData(
                              touchCallback: (event, response) {
                                final spot = response?.spot;
                                final index = spot?.touchedBarGroupIndex;
                                if (event is FlTapUpEvent &&
                                    spot != null &&
                                    index != null &&
                                    index >= 0 &&
                                    index < months.length) {
                                  showMonth(
                                    index,
                                    spot.touchedRodDataIndex == 0
                                        ? ReportEntries.income
                                        : ReportEntries.expense,
                                  );
                                }
                              },
                            ),
                            barGroups: [
                              for (var i = 0; i < sums.length; i++)
                                BarChartGroupData(
                                  x: i,
                                  barRods: [
                                    BarChartRodData(
                                      toY: sums[i].income.toDouble(),
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary,
                                      width: 12,
                                    ),
                                    BarChartRodData(
                                      toY: sums[i].expense.toDouble(),
                                      color: Theme.of(context)
                                          .colorScheme
                                          .error,
                                      width: 12,
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ),

                    for (var i = 0; i < months.length; i++) ...[
                      if (months.length > 1) const Divider(height: 16),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Tháng ${months[i].substring(5)}/${months[i].substring(0, 4)}',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
                      for (final (label, entries, value, color, icon) in [
                        (
                          'Thu nhập',
                          ReportEntries.income,
                          sums[i].income,
                          Theme.of(context).colorScheme.primary,
                          Icons.south_west_rounded,
                        ),
                        (
                          'Chi tiêu',
                          ReportEntries.expense,
                          sums[i].expense,
                          Theme.of(context).colorScheme.error,
                          Icons.north_east_rounded,
                        ),
                      ])
                        InkWell(
                          onTap: () => showMonth(i, entries),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Row(
                              children: [
                                Icon(icon, size: 16, color: color),
                                const SizedBox(width: 6),
                                Expanded(child: Text(label)),
                                Expanded(
                                  flex: 2,
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: AmountText(
                                      value,
                                      style: TextStyle(
                                        color: color,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                                const Icon(Icons.chevron_right, size: 16),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              );
            },
          ),
          const SectionLabel('Cơ cấu chi tiêu trong kỳ'),
          ExpenseChart(book: book, period: period),
          const SectionLabel('Cơ cấu thu nhập trong kỳ'),
          ExpenseChart(book: book, period: period, income: true),
          LedgerInsights(workspace: workspace, book: book, period: period),
          FundingFlow(book: book, period: period),
          const SectionLabel('Số dư theo nguồn'),
          if (workspace.accounts
              .where(
                (row) =>
                    kind(row).isFunding &&
                    (book == null || row['book_id'] == book),
              )
              .isEmpty)
            const Panel(child: Text('Chưa có nguồn tiền.'))
          else
            Panel(
              child: Column(
                children: [
                  for (final row in workspace.accounts.where(
                    (row) =>
                        kind(row).isFunding &&
                        (book == null || row['book_id'] == book),
                  ))
                    AccountTile(
                      row,
                      onTap: () => showAccount(context, ref, workspace, row),
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );
}
