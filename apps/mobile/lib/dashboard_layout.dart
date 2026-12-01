import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'main.dart';

const dashboardSections = {
  'net': 'Tổng tài sản ròng',
  'balances': 'Số dư tài sản và công nợ',
  'flow': 'Thu nhập và chi tiêu',
  'planning': 'Lối tắt kế hoạch',
  'accounts': 'Nguồn tiền',
  'expense': 'Cơ cấu chi tiêu',
  'budget': 'Tiến độ ngân sách',
  'due': 'Sắp đến hạn',
  'recent': 'Giao dịch gần đây',
};
final defaultDashboardLayout = [
  for (final key in dashboardSections.keys) (key, true),
];
final dashboardLayoutProvider = FutureProvider<List<(String, bool)>>((
  ref,
) async {
  ref.watch(refreshProvider);
  final text = await ref.watch(storeProvider).setting('dashboard_layout');
  if (text == null) return defaultDashboardLayout;
  final seen = <String>{};
  final layout = <(String, bool)>[];
  for (final value in text.split(',')) {
    final hidden = value.startsWith('!');
    final key = hidden ? value.substring(1) : value;
    if (dashboardSections.containsKey(key) && seen.add(key)) {
      layout.add((key, !hidden));
    }
  }
  return [
    ...layout,
    ...defaultDashboardLayout.where((item) => !seen.contains(item.$1)),
  ];
});

Future<void> configureDashboard(BuildContext context, WidgetRef ref) async {
  final store = ref.read(storeProvider);
  final initial = await ref.read(dashboardLayoutProvider.future);
  if (!context.mounted) return;
  final layout = initial.toList();
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (sheet) => StatefulBuilder(
      builder: (context, set) => FractionallySizedBox(
        heightFactor: 0.85,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionLabel('Tùy chỉnh tổng quan'),
              Expanded(
                child: ReorderableListView(
                  buildDefaultDragHandles: false,
                  onReorderItem: (from, to) =>
                      set(() => layout.insert(to, layout.removeAt(from))),
                  children: [
                    for (var i = 0; i < layout.length; i++)
                      ListTile(
                        key: ValueKey(layout[i].$1),
                        title: Text(dashboardSections[layout[i].$1]!),
                        leading: Switch(
                          value: layout[i].$2,
                          onChanged: (visible) =>
                              set(() => layout[i] = (layout[i].$1, visible)),
                        ),
                        trailing: ReorderableDragStartListener(
                          index: i,
                          child: const Padding(
                            padding: EdgeInsets.all(12),
                            child: Icon(Icons.drag_handle),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              FilledButton(
                onPressed: () async {
                  await store.setSetting(
                    'dashboard_layout',
                    layout
                        .map((item) => '${item.$2 ? '' : '!'}${item.$1}')
                        .join(','),
                  );
                  if (sheet.mounted) Navigator.pop(sheet);
                },
                child: const Text('Lưu bố cục'),
              ),
              TextButton(
                onPressed: () => set(() {
                  layout.clear();
                  layout.addAll(defaultDashboardLayout);
                }),
                child: const Text('Khôi phục mặc định'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
