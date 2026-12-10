import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'finance.dart';
import 'main.dart';
import 'store.dart';

const categoryIcons = <String, IconData>{
  'category': Icons.label_outline,
  'food': Icons.restaurant_outlined,
  'travel': Icons.directions_car_outlined,
  'home': Icons.home_outlined,
  'shopping': Icons.shopping_bag_outlined,
  'health': Icons.health_and_safety_outlined,
  'salary': Icons.badge_outlined,
  'wallet': Icons.account_balance_wallet_outlined,
};

IconData categoryIcon(String? key) => categoryIcons[key] ?? Icons.label_outline;

List<DataRowMap> userCategories(
  Workspace workspace,
  String? book,
  AccountKind type,
) => [
  for (final row in workspace.accounts)
    if (row['book_id'] == book &&
        kind(row) == type &&
        rowName(row) != 'Khác' &&
        !MoneyStore.internalCategories.contains(rowName(row)))
      row,
];

class CategoriesPage extends ConsumerStatefulWidget {
  const CategoriesPage({super.key});
  @override
  ConsumerState<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends ConsumerState<CategoriesPage> {
  AccountKind type = AccountKind.expense;
  String? selectedBook;

  Future<void> edit(String book, [DataRowMap? row]) async {
    final store = ref.read(storeProvider);
    var name = row == null ? '' : rowName(row);
    var icon = row?['icon'] as String? ?? 'category';
    if (!categoryIcons.containsKey(icon)) icon = 'category';
    var busy = false;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (_, set) => AlertDialog(
          title: Text(row == null ? 'Thêm danh mục' : 'Chỉnh sửa danh mục'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PaddedField(
                  label: 'Tên',
                  initial: name,
                  onChanged: (v) => name = v,
                ),
                Wrap(
                  spacing: 4,
                  children: [
                    for (final entry in categoryIcons.entries)
                      IconButton(
                        tooltip: entry.key,
                        isSelected: icon == entry.key,
                        onPressed: busy
                            ? null
                            : () => set(() => icon = entry.key),
                        icon: Icon(entry.value),
                      ),
                  ],
                ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(dialog),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      set(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        if (row == null) {
                          await store.addCategory(book, type, name, icon: icon);
                        } else {
                          await store.renameCategory(
                            rowId(row),
                            name,
                            icon: icon,
                          );
                        }
                        if (dialog.mounted) Navigator.pop(dialog);
                      } catch (e) {
                        if (dialog.mounted) {
                          set(() {
                            busy = false;
                            error = e is StateError
                                ? e.message
                                : e is ArgumentError
                                ? e.message.toString()
                                : 'Không thể lưu danh mục.';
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

  Future<void> perform(DataRowMap row, String action, String book) async {
    if (action == 'edit') return edit(book, row);
    final store = ref.read(storeProvider);
    if (action == 'delete') {
      final yes = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Xóa danh mục?'),
          content: Text('Xóa ${rowName(row)} nếu chưa phát sinh giao dịch.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Xóa'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    try {
      if (action == 'delete') {
        await store.deleteAccount(rowId(row));
      } else {
        await store.renameCategory(
          rowId(row),
          rowName(row),
          archived: row['archived'] != 1,
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is StateError ? e.message : 'Không thể thay đổi danh mục.',
            ),
          ),
        );
      }
    }
  }

  Widget tile(DataRowMap row, String book) => ListTile(
    dense: true,
    leading: LedgerIcon(categoryIcon(row['icon'] as String?)),
    title: Text(rowName(row)),
    trailing: PopupMenuButton<String>(
      onSelected: (action) => perform(row, action, book),
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'edit', child: Text('Chỉnh sửa')),
        PopupMenuItem(
          value: 'archive',
          child: Text(row['archived'] == 1 ? 'Hiện lại' : 'Ẩn'),
        ),
        const PopupMenuItem(value: 'delete', child: Text('Xóa')),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Quản lý danh mục')),
    body: WorkspaceView(
      builder: (context, workspace) {
        final book = workspace.books.any((b) => rowId(b) == selectedBook)
            ? selectedBook
            : workspace.books.firstOrNull?['id'] as String?;
        if (book == null) {
          return const Center(
            child: Text('Tạo nguồn tiền trước khi quản lý danh mục.'),
          );
        }
        final rows = userCategories(workspace, book, type);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (workspace.books.length > 1)
              SelectField<String>(
                label: 'Sổ tài chính',
                value: book,
                options: [
                  for (final b in workspace.books) (rowId(b), rowName(b)),
                ],
                onChanged: (v) => setState(() => selectedBook = v),
              ),
            Wrap(
              spacing: 8,
              children: [
                for (final option in [AccountKind.expense, AccountKind.income])
                  ChoiceChip(
                    label: Text(
                      option == AccountKind.expense ? 'Chi tiêu' : 'Thu nhập',
                    ),
                    selected: type == option,
                    onSelected: (_) => setState(() => type = option),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Panel(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Column(
                children: [
                  const ListTile(
                    leading: LedgerIcon(Icons.label_outline),
                    title: Text('Khác'),
                    subtitle: Text('Mặc định'),
                  ),
                  for (final row in rows.where((r) => r['archived'] == 0))
                    tile(row, book),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (rows.any((r) => r['archived'] == 1))
              ExpansionTile(
                title: const Text('Đã ẩn'),
                children: [
                  for (final row in rows.where((r) => r['archived'] == 1))
                    tile(row, book),
                ],
              ),
            FilledButton.icon(
              onPressed: () => edit(book),
              icon: const Icon(Icons.add),
              label: const Text('Thêm danh mục'),
            ),
          ],
        );
      },
    ),
  );
}
