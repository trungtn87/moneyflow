import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'debt.dart';
import 'finance.dart';

typedef DataRowMap = Map<String, dynamic>;
const ids = Uuid();
const secureStorage = FlutterSecureStorage();

class MoneyStore extends GeneratedDatabase {
  MoneyStore(super.executor);

  factory MoneyStore.memory() => MoneyStore(NativeDatabase.memory());

  static MoneyStore onDevice({String? databasePath}) => MoneyStore(
    LazyDatabase(() async {
      final database = File(
        databasePath ??
            p.join(
              (await getApplicationSupportDirectory()).path,
              'moneyflow.db',
            ),
      );
      var key = await secureStorage.read(key: 'database_key');
      if (key == null) {
        if (await database.exists()) {
          throw StateError('Không tìm thấy khóa dữ liệu trên thiết bị.');
        }
        final random = Random.secure();
        key = List.generate(
          32,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        await secureStorage.write(key: 'database_key', value: key);
      }
      final encryptionKey = key;
      return NativeDatabase.createInBackground(
        database,
        setup: (db) {
          if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(encryptionKey)) {
            throw StateError('Khóa cơ sở dữ liệu không hợp lệ.');
          }
          final config = db.select('PRAGMA cipher_version');
          if (config.isEmpty) {
            throw StateError('Thiết bị thiếu bộ lưu trữ SQLite mã hóa.');
          }
          db.execute('PRAGMA key = "x\'$encryptionKey\'"');
          db.select('SELECT count(*) FROM sqlite_master');
          final version =
              db.select('PRAGMA user_version').single['user_version'] as int;
          if (version > 0 && version < _schemaVersion) {
            final backup = File('${database.path}.pre-v$_schemaVersion');
            final staging = File('${backup.path}.tmp');
            if (staging.existsSync()) staging.deleteSync();
            db.execute(
              "ATTACH DATABASE ? AS upgrade_backup KEY \"x'$encryptionKey'\"",
              [staging.path],
            );
            try {
              db.select("SELECT sqlcipher_export('upgrade_backup')");
              db.execute('PRAGMA upgrade_backup.user_version = $version');
              if (db
                      .select('PRAGMA upgrade_backup.quick_check')
                      .single
                      .values
                      .single !=
                  'ok') {
                throw StateError(
                  'Không thể kiểm tra bản sao lưu trước nâng cấp.',
                );
              }
            } finally {
              db.execute('DETACH DATABASE upgrade_backup');
            }
            staging.renameSync(backup.path);
          }
        },
      );
    }),
  );

  final changes = StreamController<void>.broadcast();

  @override
  int get schemaVersion => _schemaVersion;
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      for (final statement in [..._schema, ..._debtIndexes]) {
        await customStatement(statement);
      }
    },
    onUpgrade: (_, from, _) async {
      if (from < 2) {
        await transaction(() async {
          for (final statement in _debtIndexes) {
            await customStatement(statement);
          }
        });
      }
    },
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
  );

  Future<List<DataRowMap>> rows(
    String sql, [
    List<Object> args = const [],
  ]) async {
    return (await customSelect(
      sql,
      variables: [for (final arg in args) Variable<Object>(arg)],
    ).get()).map((row) => row.data).toList();
  }

  Future<void> write(String sql, List<Object?> args) =>
      customStatement(sql, args);

  Future<T> change<T>(Future<T> Function() action) async {
    final value = await transaction(action);
    changes.add(null);
    return value;
  }

  Future<T> _debtChange<T>(String account, Future<T> Function() action) =>
      change(() async {
        final before =
            (await rows('SELECT COALESCE(MAX(sequence),0) AS last FROM outbox'))
                    .single['last']
                as int;
        final value = await action();
        final children = await rows(
          'SELECT * FROM outbox WHERE sequence>? ORDER BY sequence',
          [before],
        );
        if (children.length > 30) {
          throw StateError(
            'Quá nhiều kỳ trong một lần ghi. Hãy thanh toán từng nhóm kỳ trước khi tất toán.',
          );
        }
        if (children.isNotEmpty) {
          await write('DELETE FROM outbox WHERE sequence>?', [before]);
          await enqueue('debt_batch', account, 0, {
            'id': account,
            'mutations': children.map(envelope).toList(),
          });
        }
        return value;
      });

  Future<DataRowMap?> debtOpening(String account) async => (await rows(
    "SELECT * FROM transactions WHERE source_id=? AND operation='opening' AND revision=1 AND reversal_of IS NULL",
    [account],
  )).singleOrNull;

  Future<int> debtOpeningAmount(String account) async {
    final opening = await debtOpening(account);
    if (opening == null) return 0;
    final delta =
        (await rows(
              'SELECT SUM(debit-credit) AS balance FROM entries WHERE transaction_id=? AND account_id=?',
              [opening['id'] as String, account],
            )).single['balance']
            as int;
    return (await _account(account)).kind.isCredit ? -delta : delta;
  }

  Future<void> _setDebtOpening(
    String id,
    int initial,
    String? initialDate,
  ) async {
    final account = await _account(id);
    if (!account.kind.isDebt || initial < 0 || initial > maxPosting) {
      throw ArgumentError('Số tiền đầu kỳ công nợ không hợp lệ.');
    }
    final old = await debtOpening(id);
    final previous = await debtOpeningAmount(id);
    if (initial == previous) return;
    if ((await debtBalance(id)) - previous + initial < 0) {
      throw StateError(
        'Số tiền đầu kỳ này khiến dư nợ âm sau các giao dịch đã ghi. Kiểm tra lại số tiền hoặc sửa giao dịch nhập nhầm.',
      );
    }
    if (old != null) {
      await _revise(
        old['id'] as String,
        amount: initial == 0 ? null : initial,
        debtOpening: true,
      );
    } else if (initial > 0) {
      final equity = await _system(
        account.bookId,
        'Số dư đầu kỳ',
        AccountKind.equity,
      );
      final previousDates = await rows(
        "SELECT business_date FROM transactions WHERE source_id=? AND operation='opening' AND reversal_of IS NULL ORDER BY created_at,id LIMIT 1",
        [id],
      );
      await _record(
        Operation.opening,
        initial,
        account.kind.isCredit ? equity : id,
        account.kind.isCredit ? id : equity,
        previousDates.firstOrNull?['business_date'] as String? ??
            initialDate ??
            businessDate(DateTime.now()),
        'Số dư đầu kỳ',
        source: id,
      );
    }
  }

  Future<List<DataRowMap>> books() =>
      rows('SELECT * FROM books ORDER BY created_at,id');

  Future<void> addBook(String name) => change(() async {
    final book = ids.v4();
    final now = DateTime.now().toUtc().toIso8601String();
    await write('INSERT INTO books VALUES (?,?,?)', [book, name, now]);
    await enqueue('book', book, 0, {
      'id': book,
      'name': name,
      'created_at': now,
    });
  });

  Future<List<DataRowMap>> accounts([String? book]) => rows(
    '''
    SELECT a.*, b.name AS book_name, COALESCE(l.balance,0) AS balance
    FROM accounts a JOIN books b ON b.id = a.book_id
    LEFT JOIN (SELECT account_id,SUM(debit-credit) AS balance FROM entries GROUP BY account_id) l
      ON l.account_id=a.id
    WHERE a.icon<>'__deleted__' ${book == null ? '' : 'AND a.book_id=?'}
    ORDER BY a.archived,a.position,a.name,a.id
  ''',
    [?book],
  );

  Future<String> addAccount(
    String book,
    String name,
    AccountKind kind, {
    int initial = 0,
    String color = '#16805D',
    String icon = 'wallet',
    String? initialDate,
    Map<String, dynamic> details = const {},
  }) {
    final id = ids.v4();
    Future<String> create() => _addAccount(
      id,
      book,
      name,
      kind,
      initial,
      color,
      icon,
      initialDate,
      details,
    );
    return kind.isDebt ? _debtChange(id, create) : change(create);
  }

  Future<String> _addAccount(
    String id,
    String book,
    String name,
    AccountKind kind,
    int initial,
    String color,
    String icon,
    String? initialDate,
    DataRowMap details,
  ) async {
    if (kind.isDebt && (initial < 0 || initial > maxPosting)) {
      throw ArgumentError('Số tiền đầu kỳ công nợ không hợp lệ.');
    }
    await _insertAccount(id, book, name, kind, color, icon);
    if (details.isNotEmpty) {
      await _saveItem('account_details', book, details, id: id);
    }
    if (initial != 0) {
      final equity = await _system(book, 'Số dư đầu kỳ', AccountKind.equity);
      final credit = kind.isCredit ? initial > 0 : initial < 0;
      await _record(
        Operation.opening,
        initial.abs(),
        credit ? equity : id,
        credit ? id : equity,
        initialDate ?? businessDate(DateTime.now()),
        'Số dư đầu kỳ',
      );
    }
    return id;
  }

  Future<void> _insertAccount(
    String id,
    String book,
    String name,
    AccountKind kind,
    String color,
    String icon,
  ) async {
    await write('INSERT INTO accounts VALUES (?,?,?,?,?,?,0,0,1)', [
      id,
      book,
      name,
      kind.name,
      color,
      icon,
    ]);
    await enqueue('account', id, 0, {
      'id': id,
      'book_id': book,
      'name': name,
      'kind': kind.name,
      'color': color,
      'icon': icon,
      'position': 0,
      'archived': 0,
      'revision': 1,
    });
  }

  Future<void> editAccount(
    String id,
    String name, {
    required bool archived,
    required int position,
    required String color,
    required String icon,
    DataRowMap details = const {},
    int? initial,
    String? initialDate,
    bool debtEdit = false,
    int? expectedRevision,
  }) {
    Future<void> update() async {
      final current = (await rows('SELECT * FROM accounts WHERE id=?', [
        id,
      ])).single;
      if (current['icon'] == '__deleted__' || icon == '__deleted__') {
        throw StateError('Mục đã xóa hoặc không hợp lệ.');
      }
      final revision = current['revision'] as int;
      if (expectedRevision != null && revision != expectedRevision) {
        throw StateError('Khoản nợ đã thay đổi. Mở lại màn hình chỉnh sửa.');
      }
      if (initial != null) await _setDebtOpening(id, initial, initialDate);
      final flag = archived ? 1 : 0;
      await write(
        'UPDATE accounts SET name=?,archived=?,position=?,color=?,icon=?,revision=? WHERE id=?',
        [name, flag, position, color, icon, revision + 1, id],
      );
      if (details.isNotEmpty) {
        await _saveItem(
          'account_details',
          current['book_id'] as String,
          details,
          id: id,
        );
      }
      await enqueue('account', id, revision, {
        ...current,
        'name': name,
        'archived': flag,
        'position': position,
        'color': color,
        'icon': icon,
        'revision': revision + 1,
      });
    }

    return debtEdit || initial != null
        ? _debtChange(id, update)
        : change(update);
  }

  static const _deletedIcon = '__deleted__';
  static const internalCategories = {
    'Lãi vay',
    'Lãi cho vay',
    'Phí chuyển tiền',
    'Lãi lỗ bán tài sản',
  };

  Future<void> _assertDeletable(String id) async {
    final account = (await rows('SELECT * FROM accounts WHERE id=?', [
      id,
    ])).single;
    final type = AccountKind.values.byName(account['kind'] as String);
    if ((!type.isMoney &&
            type != AccountKind.asset &&
            type != AccountKind.income &&
            type != AccountKind.expense) ||
        (type == AccountKind.income || type == AccountKind.expense) &&
            (account['name'] == 'Khác' ||
                internalCategories.contains(account['name']))) {
      throw StateError('Không thể xóa mục hệ thống.');
    }
    if ((await rows('SELECT 1 FROM entries WHERE account_id=? LIMIT 1', [
          id,
        ])).isNotEmpty ||
        (await rows(
          'SELECT 1 FROM transactions WHERE source_id=? OR counterpart_id=? LIMIT 1',
          [id, id],
        )).isNotEmpty ||
        (await rows(
          'SELECT 1 FROM items WHERE id<>? AND instr(data,?)>0 LIMIT 1',
          [id, jsonEncode(id)],
        )).isNotEmpty) {
      throw StateError('Đã có giao dịch hoặc liên kết. Hãy ẩn thay vì xóa.');
    }
  }

  Future<void> deleteAccount(String id) => change(() async {
    final current = (await rows('SELECT * FROM accounts WHERE id=?', [
      id,
    ])).single;
    if (current['icon'] == _deletedIcon) return;
    await _assertDeletable(id);
    final revision = current['revision'] as int;
    await write('UPDATE accounts SET archived=1,icon=?,revision=? WHERE id=?', [
      _deletedIcon,
      revision + 1,
      id,
    ]);
    await enqueue('account', id, revision, {
      ...current,
      'archived': 1,
      'icon': _deletedIcon,
      'revision': revision + 1,
    });
  });

  // Correct a mistaken opening without rewriting any historical ledger entry.
  // It remains available as an archived account with a zero balance.
  Future<void> cancelOpeningAndArchive(String id) => change(() async {
    final current = (await rows('SELECT * FROM accounts WHERE id=?', [
      id,
    ])).single;
    final type = AccountKind.values.byName(current['kind'] as String);
    if ((!type.isMoney && type != AccountKind.asset) ||
        current['icon'] == _deletedIcon) {
      throw StateError('Không thể điều chỉnh mục này.');
    }
    final history = await rows(
      'SELECT DISTINCT t.* FROM transactions t JOIN entries e ON e.transaction_id=t.id WHERE e.account_id=?',
      [id],
    );
    if (history.length != 1 ||
        history.single['operation'] != 'opening' ||
        history.single['revision'] != 1 ||
        history.single['reversal_of'] != null ||
        history.single['source_id'] != id ||
        (await rows(
          'SELECT 1 FROM items WHERE id<>? AND instr(data,?)>0 LIMIT 1',
          [id, jsonEncode(id)],
        )).isNotEmpty) {
      throw StateError(
        'Chỉ áp dụng khi có duy nhất số dư đầu kỳ và không có liên kết.',
      );
    }
    final balance =
        (await rows(
              'SELECT COALESCE(SUM(debit-credit),0) AS balance FROM entries WHERE account_id=?',
              [id],
            )).single['balance']
            as int;
    if (balance == 0) throw StateError('Số dư đã bằng 0.');
    await _recordInput(
      type == AccountKind.asset ? Operation.revalue : Operation.adjustment,
      -balance,
      id,
      note: 'Điều chỉnh số dư đầu kỳ nhập nhầm',
      date: history.single['business_date'] as String,
    );
    final revision = current['revision'] as int;
    await write('UPDATE accounts SET archived=1,revision=? WHERE id=?', [
      revision + 1,
      id,
    ]);
    await enqueue('account', id, revision, {
      ...current,
      'archived': 1,
      'revision': revision + 1,
    });
  });

  Future<String> addCategory(
    String book,
    AccountKind type,
    String name, {
    String icon = 'category',
  }) => change(() async {
    name = name.trim();
    if ((type != AccountKind.income && type != AccountKind.expense) ||
        name.isEmpty ||
        name.length > 120 ||
        internalCategories.contains(name) ||
        name == 'Khác' ||
        icon == _deletedIcon ||
        icon.length > 64) {
      throw ArgumentError('Tên danh mục không hợp lệ.');
    }
    if ((await rows(
      'SELECT id FROM accounts WHERE book_id=? AND kind=? AND lower(name)=lower(?) AND icon<>?',
      [book, type.name, name, _deletedIcon],
    )).isNotEmpty) {
      throw StateError('Danh mục đã tồn tại.');
    }
    final canonical = ids.v5(book, '${type.name}:$name');
    final prior = (await rows('SELECT * FROM accounts WHERE id=?', [
      canonical,
    ])).firstOrNull;
    if (prior != null && prior['icon'] != _deletedIcon) {
      throw StateError('Tên này thuộc một danh mục đã đổi tên.');
    }
    final id = prior == null ? canonical : ids.v4();
    await _insertAccount(id, book, name, type, '#16805D', icon);
    return id;
  });

  Future<void> renameCategory(
    String id,
    String name, {
    String? icon,
    bool? archived,
  }) => change(() async {
    final current = (await rows('SELECT * FROM accounts WHERE id=?', [
      id,
    ])).single;
    final type = AccountKind.values.byName(current['kind'] as String);
    name = name.trim();
    if ((type != AccountKind.income && type != AccountKind.expense) ||
        current['icon'] == _deletedIcon ||
        current['name'] == 'Khác' ||
        internalCategories.contains(current['name']) ||
        internalCategories.contains(name) ||
        name == 'Khác' ||
        name.isEmpty ||
        name.length > 120) {
      throw ArgumentError('Danh mục không hợp lệ hoặc là danh mục mặc định.');
    }
    if (name != current['name'] &&
        (await rows('SELECT 1 FROM entries WHERE account_id=? LIMIT 1', [
          id,
        ])).isNotEmpty) {
      throw StateError(
        'Danh mục đã có giao dịch. Bạn có thể ẩn hoặc đổi biểu tượng.',
      );
    }
    final book = current['book_id'] as String;
    if ((await rows(
      'SELECT id FROM accounts WHERE book_id=? AND kind=? AND lower(name)=lower(?) AND id<>? AND icon<>?',
      [book, type.name, name, id, _deletedIcon],
    )).isNotEmpty) {
      throw StateError('Danh mục đã tồn tại.');
    }
    final canonical = ids.v5(book, '${type.name}:$name');
    if (canonical != id &&
        (await rows('SELECT id FROM accounts WHERE id=? AND icon<>?', [
          canonical,
          _deletedIcon,
        ])).isNotEmpty) {
      throw StateError('Tên này thuộc một danh mục đã đổi tên.');
    }
    final nextIcon = icon ?? current['icon'] as String;
    if (nextIcon == _deletedIcon || nextIcon.length > 64) {
      throw ArgumentError('Biểu tượng không hợp lệ.');
    }
    final flag = archived == null
        ? current['archived'] as int
        : (archived ? 1 : 0);
    final revision = current['revision'] as int;
    await write(
      'UPDATE accounts SET name=?,icon=?,archived=?,revision=? WHERE id=?',
      [name, nextIcon, flag, revision + 1, id],
    );
    await enqueue('account', id, revision, {
      ...current,
      'name': name,
      'icon': nextIcon,
      'archived': flag,
      'revision': revision + 1,
    });
  });

  Future<String> _system(String book, String name, AccountKind kind) async {
    if (kind == AccountKind.income || kind == AccountKind.expense) {
      final named = (await rows(
        'SELECT id FROM accounts WHERE book_id=? AND kind=? AND lower(name)=lower(?) AND icon<>? ORDER BY id',
        [book, kind.name, name, _deletedIcon],
      )).firstOrNull;
      if (named != null) return named['id'] as String;
    }
    final id = ids.v5(book, '${kind.name}:$name');
    final prior = (await rows('SELECT * FROM accounts WHERE id=?', [
      id,
    ])).firstOrNull;
    if (prior == null) {
      await _insertAccount(id, book, name, kind, '#16805D', 'category');
    } else if (prior['icon'] == _deletedIcon) {
      throw StateError('Danh mục đã xóa. Hãy chọn hoặc tạo danh mục khác.');
    }
    return id;
  }

  Future<LedgerAccount> _account(String id) async {
    final result = (await rows('SELECT * FROM accounts WHERE id=?', [
      id,
    ])).single;
    if (result['icon'] == _deletedIcon) {
      throw StateError('Nguồn tiền hoặc danh mục đã xóa.');
    }
    return (
      id: id,
      bookId: result['book_id'] as String,
      kind: AccountKind.values.byName(result['kind'] as String),
    );
  }

  Future<String> record(
    Operation type,
    int amount,
    String source, {
    String? counterpart,
    String category = 'Khác',
    String note = '',
    String? date,
    String businessTime = '',
    int assetUnits = 0,
    CardInstallment? cardPlan,
    String? id,
    String? occurrence,
    List<({String name, int amount})> splits = const [],
    int fee = 0,
    int? carryingValue,
    List<String> tags = const [],
    bool fixed = false,
  }) => change(
    () => _recordInput(
      type,
      amount,
      source,
      counterpart: counterpart,
      category: category,
      note: note,
      date: date,
      businessTime: businessTime,
      assetUnits: assetUnits,
      cardPlan: cardPlan,
      id: id,
      occurrence: occurrence,
      splits: splits,
      fee: fee,
      carryingValue: carryingValue,
      tags: tags,
      fixed: fixed,
    ),
  );

  Future<bool> recordOccurrence(
    Operation type,
    int amount,
    String source, {
    required String date,
    required String occurrence,
    String? counterpart,
    required String note,
    required String category,
  }) async {
    var created = false;
    await transaction(() async {
      if ((await rows('SELECT id FROM transactions WHERE occurrence=?', [
        occurrence,
      ])).isNotEmpty) {
        return;
      }
      await _recordInput(
        type,
        amount,
        source,
        counterpart: counterpart,
        date: date,
        id: occurrence,
        occurrence: occurrence,
        note: note,
        category: category,
        fixed: true,
      );
      created = true;
    });
    if (created) changes.add(null);
    return created;
  }

  Future<String> _recordInput(
    Operation type,
    int amount,
    String source, {
    String? counterpart,
    String category = 'Khác',
    String note = '',
    String? date,
    String businessTime = '',
    int assetUnits = 0,
    CardInstallment? cardPlan,
    String? id,
    String? occurrence,
    List<({String name, int amount})> splits = const [],
    int fee = 0,
    int? carryingValue,
    List<String> tags = const [],
    bool fixed = false,
    String? debtDue,
  }) async {
    if ((amount <= 0 &&
            type != Operation.adjustment &&
            type != Operation.revalue) ||
        amount == 0 ||
        amount < -maxPosting ||
        amount > maxPosting ||
        fee < 0 ||
        (splits.isNotEmpty &&
            type != Operation.expense &&
            type != Operation.income)) {
      throw ArgumentError('Số tiền hoặc phân bổ không hợp lệ.');
    }
    if (note.length > 2000 ||
        category.length > 120 ||
        tags.length > 40 ||
        tags.any((tag) => tag.length > 120) ||
        splits.length > 90 ||
        splits.any(
          (split) => split.name.trim().isEmpty || split.name.length > 120,
        ) ||
        (businessTime.isNotEmpty &&
            !RegExp(r'^(?:[01][0-9]|2[0-3]):[0-5][0-9]$')
                .hasMatch(businessTime))) {
      throw ArgumentError(
        'Ghi chú, danh mục, nhãn hoặc giờ giao dịch không hợp lệ.',
      );
    }
    if (assetUnits < 0 ||
        assetUnits > maxPosting ||
        (assetUnits != 0 &&
            type != Operation.buyAsset &&
            type != Operation.sellAsset)) {
      throw ArgumentError('Số lượng chỉ áp dụng cho mua hoặc bán tài sản.');
    }
    final src = await _account(source);
    if (cardPlan != null &&
        (type != Operation.expense ||
            src.kind != AccountKind.card ||
            cardPlan.periods < 2 ||
            cardPlan.periods > 600 ||
            cardPlan.annualBasisPoints < 0 ||
            cardPlan.annualBasisPoints > 100000 ||
            !validBusinessDate(cardPlan.firstDue) ||
            cardPlan.firstDue.compareTo(date ?? businessDate(DateTime.now())) <
                0)) {
      throw ArgumentError(
        'Kiểm tra số kỳ, lãi suất và ngày bắt đầu của khoản trả góp thẻ.',
      );
    }
    final book = src.bookId;
    final categoryKind = switch (type) {
      Operation.expense ||
      Operation.borrowingInterest ||
      Operation.refund => AccountKind.expense,
      Operation.income || Operation.lendingInterest => AccountKind.income,
      Operation.adjustment || Operation.revalue => AccountKind.equity,
      _ => null,
    };
    final other = categoryKind == null
        ? counterpart
        : await _system(book, switch (type) {
            Operation.borrowingInterest => 'Lãi vay',
            Operation.lendingInterest => 'Lãi cho vay',
            Operation.adjustment => 'Điều chỉnh số dư',
            Operation.revalue => 'Chênh lệch định giá',
            _ => category,
          }, categoryKind);
    if (other == null) throw ArgumentError('Chọn tài khoản đối ứng.');
    if (type == Operation.adjustment && note.trim().isEmpty) {
      throw ArgumentError('Nhập lý do điều chỉnh số dư.');
    }
    final sourceDebited = switch (type) {
      Operation.income ||
      Operation.borrow ||
      Operation.collect ||
      Operation.lendingInterest ||
      Operation.refund ||
      Operation.sellAsset => true,
      Operation.adjustment || Operation.revalue => amount > 0,
      _ => false,
    };
    final allocations = <Allocation>[
      for (final split in splits)
        (
          account: await _account(
            await _system(book, split.name, categoryKind!),
          ),
          amount: split.amount,
        ),
    ];
    final feeAccount = fee > 0
        ? await _account(
            await _system(book, 'Phí chuyển tiền', AccountKind.expense),
          )
        : null;
    final gainLoss = carryingValue != null && carryingValue != amount
        ? await _account(
            await _system(
              book,
              'Lãi lỗ bán tài sản',
              amount > carryingValue ? AccountKind.income : AccountKind.expense,
            ),
          )
        : null;
    return _record(
      type,
      amount.abs(),
      sourceDebited ? source : other,
      sourceDebited ? other : source,
      date ?? businessDate(DateTime.now()),
      note,
      id: id,
      source: source,
      counterpart: counterpart,
      category: category,
      splits: allocations,
      fee: feeAccount == null ? null : (account: feeAccount, amount: fee),
      carryingValue: carryingValue,
      gainLoss: gainLoss,
      tags: tags,
      fixed: fixed,
      occurrence: occurrence,
      inputAmount: amount,
      debtDue: debtDue,
      businessTime: businessTime,
      assetUnits: assetUnits,
      cardPlan: cardPlan,
      inputSplits: [
        for (final s in splits) {'name': s.name, 'amount': s.amount},
      ],
    );
  }

  Future<String> _record(
    Operation type,
    int amount,
    String debitId,
    String creditId,
    String date,
    String note, {
    String? id,
    String? source,
    String? counterpart,
    String? occurrence,
    String category = '',
    List<Allocation> splits = const [],
    Allocation? fee,
    int? carryingValue,
    LedgerAccount? gainLoss,
    List<String> tags = const [],
    bool fixed = false,
    int? inputAmount,
    int assetUnits = 0,
    CardInstallment? cardPlan,
    String businessTime = '',
    List<DataRowMap> inputSplits = const [],
    String? debtDue,
  }) async {
    final first = await _account(debitId);
    final second = await _account(creditId);
    final entries = makePostings(
      operation: type,
      amount: amount,
      first: first,
      second: second,
      splits: splits,
      fee: fee,
      feeSource: second,
      carryingValue: carryingValue,
      gainLoss: gainLoss,
    );
    final sourceId =
        source ?? (first.kind == AccountKind.equity ? second.id : first.id);
    final sourceAccount = await _account(sourceId);
    final txId = id ?? ids.v4();
    final row = {
      'id': txId,
      'book_id': sourceAccount.bookId,
      'operation': type.name,
      'business_date': date,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'note': note,
      'amount': amount,
      'source_id': sourceId,
      'counterpart_id': counterpart,
      'category': category,
      'tags': jsonEncode(tags),
      'fixed': fixed ? 1 : 0,
      'reversal_of': null,
      'replaced_by': null,
      'revision': 1,
      'occurrence': occurrence,
      'input': jsonEncode({
        'amount': inputAmount ?? amount,
        'splits': inputSplits,
        'fee': fee?.amount ?? 0,
        'carryingValue': carryingValue,
        if (assetUnits != 0) 'assetUnits': assetUnits,
        if (cardPlan != null)
          'cardPlan': {
            'periods': cardPlan.periods,
            'firstDue': cardPlan.firstDue,
            'annualBasisPoints': cardPlan.annualBasisPoints,
          },
        if (businessTime.isNotEmpty) 'businessTime': businessTime,
        'debtDue': ?debtDue,
      }),
    };
    await _insertTransaction(row, entries);
    await enqueue('transaction', txId, 0, {
      ...row,
      'entries': _encodedEntries(entries),
    });
    return txId;
  }

  List<DataRowMap> _encodedEntries(List<Posting> entries) => [
    for (final e in entries)
      {'account_id': e.accountId, 'debit': e.debit, 'credit': e.credit},
  ];

  Future<void> _insertTransaction(DataRowMap row, List<Posting> entries) async {
    final date = row['business_date'] as String;
    if (!validBusinessDate(date)) {
      throw ArgumentError('Ngày ghi sổ không hợp lệ.');
    }
    await write(
      'INSERT INTO transactions VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
      [for (final key in _txFields) row[key]],
    );
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      await write('INSERT INTO entries VALUES (?,?,?,?,?)', [
        row['id'],
        i,
        entry.accountId,
        entry.debit,
        entry.credit,
      ]);
    }
  }

  Future<void> revise(
    String original, {
    int? amount,
    String? note,
    String? date,
    String? source,
  }) => change(
    () => _revise(
      original,
      amount: amount,
      note: note,
      date: date,
      source: source,
    ),
  );

  Future<void> _validateExpenseSourceChange(
    DataRowMap original,
    String source,
  ) async {
    if (source == original['source_id']) return;
    final input = jsonDecode(original['input'] as String) as DataRowMap;
    final target = await _account(source);
    final account = (await rows('SELECT archived FROM accounts WHERE id=?', [
      source,
    ])).single;
    if (original['operation'] != 'expense' ||
        input['cardPlan'] != null ||
        target.bookId != original['book_id'] ||
        !target.kind.isFunding ||
        account['archived'] != 0) {
      throw ArgumentError('Nguồn tiền thay thế không hợp lệ.');
    }
  }

  Future<void> _revise(
    String original, {
    int? amount,
    String? note,
    String? date,
    String? source,
    bool debtOpening = false,
  }) async {
    final old = (await rows('SELECT * FROM transactions WHERE id=?', [
      original,
    ])).single;
    if (old['revision'] != 1 ||
        old['reversal_of'] != null ||
        (old['operation'] == 'opening' && !debtOpening)) {
      throw StateError('Giao dịch này đã thay đổi hoặc không thể sửa.');
    }
    final nextSource = source ?? old['source_id'] as String;
    if (source != null) {
      if (amount == null) throw ArgumentError('Thiếu số tiền thay thế.');
      await _validateExpenseSourceChange(old, nextSource);
    }
    final oldEntries = await rows(
      'SELECT account_id,debit,credit FROM entries WHERE transaction_id=? ORDER BY line',
      [original],
    );
    final reversal = ids.v4();
    final reversalRow = <String, dynamic>{
      ...old,
      'id': reversal,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'reversal_of': original,
      'occurrence': null,
    };
    final reversed = [
      for (final e in oldEntries)
        (
          accountId: e['account_id'] as String,
          debit: e['credit'] as int,
          credit: e['debit'] as int,
        ),
    ];
    await _insertTransaction(reversalRow, reversed);
    final replacement = amount == null ? null : ids.v4();
    await write('UPDATE transactions SET replaced_by=?,revision=2 WHERE id=?', [
      replacement,
      original,
    ]);
    DataRowMap? replacementRow;
    if (replacement != null) {
      final input = jsonDecode(old['input'] as String) as DataRowMap;
      if (debtOpening) {
        final source = await _account(old['source_id'] as String);
        final equity =
            oldEntries.singleWhere(
                  (line) => line['account_id'] != source.id,
                )['account_id']
                as String;
        await _record(
          Operation.opening,
          amount!,
          source.kind.isCredit ? equity : source.id,
          source.kind.isCredit ? source.id : equity,
          old['business_date'] as String,
          old['note'] as String,
          source: source.id,
          id: replacement,
        );
      } else {
        await _recordInput(
          Operation.values.byName(old['operation'] as String),
          amount!,
          nextSource,
          counterpart: old['counterpart_id'] as String?,
          category: old['category'] as String,
          note: note ?? old['note'] as String,
          date: date ?? old['business_date'] as String,
          id: replacement,
          tags: (jsonDecode(old['tags'] as String) as List).cast<String>(),
          fixed: old['fixed'] == 1,
          splits: [
            for (final item in input['splits'] as List)
              (name: item['name'] as String, amount: item['amount'] as int),
          ],
          fee: input['fee'] as int,
          carryingValue: input['carryingValue'] as int?,
          businessTime: input['businessTime'] as String? ?? '',
          assetUnits: input['assetUnits'] as int? ?? 0,
          cardPlan: cardInstallmentFromJson(input['cardPlan']),
          debtDue: input['debtDue'] as String?,
        );
      }
      final queued = (await rows(
        'SELECT payload FROM outbox WHERE entity=? AND entity_id=?',
        ['transaction', replacement],
      )).single;
      replacementRow = jsonDecode(queued['payload'] as String) as DataRowMap;
      await write('DELETE FROM outbox WHERE entity=? AND entity_id=?', [
        'transaction',
        replacement,
      ]);
    }
    await enqueue('revision', original, 1, {
      'id': original,
      'book_id': old['book_id'],
      'replacement_id': replacement,
      'reversal': {...reversalRow, 'entries': _encodedEntries(reversed)},
      'replacement': replacementRow,
    });
  }

  Future<List<DataRowMap>> transactions({
    String? book,
    String? query,
    String? from,
    String? until,
    String? category,
    bool history = false,
    ReportEntries? report,
  }) {
    final reportPredicate = switch (report) {
      ReportEntries.income || ReportEntries.expense =>
        "AND EXISTS (SELECT 1 FROM entries e JOIN accounts ea ON ea.id=e.account_id "
            "WHERE e.transaction_id=t.id AND ea.kind=? ${book == null ? '' : 'AND ea.book_id=?'})",
      ReportEntries.netWorth =>
        "AND (SELECT SUM(e.debit-e.credit) FROM entries e JOIN accounts ea ON ea.id=e.account_id "
            "WHERE e.transaction_id=t.id AND ea.kind NOT IN ('income','expense','equity') "
            "${book == null ? '' : 'AND ea.book_id=?'})<>0",
      ReportEntries.fundingFlow =>
        "AND t.operation NOT IN ('opening','adjustment')",
      null => '',
    };
    return rows(
      '''
    SELECT t.*,a.name AS source_name FROM transactions t
    JOIN accounts a ON a.id=t.source_id WHERE 1=1
    ${history && report == null ? '' : 'AND t.revision=1 AND t.reversal_of IS NULL'}
    ${book == null ? '' : 'AND (t.book_id=? OR EXISTS (SELECT 1 FROM entries e JOIN accounts ea ON ea.id=e.account_id WHERE e.transaction_id=t.id AND ea.book_id=?))'}
    ${query == null ? '' : 'AND instr(lower(t.note || \' \' || a.name || \' \' || t.category || \' \' || t.tags),lower(?))>0'}
    ${from == null ? '' : 'AND t.business_date>=?'}
    ${until == null ? '' : 'AND t.business_date<?'}
    ${category == null ? '' : 'AND (t.counterpart_id=? OR EXISTS (SELECT 1 FROM entries e WHERE e.transaction_id=t.id AND e.account_id=?))'}
    $reportPredicate
    ORDER BY t.business_date DESC,t.created_at DESC,t.id
  ''',
      [
        if (book != null) ...[book, book],
        ?query,
        ?from,
        ?until,
        if (category != null) ...[category, category],
        if (report == ReportEntries.income || report == ReportEntries.expense)
          report!.name,
        if (report == ReportEntries.income ||
            report == ReportEntries.expense ||
            report == ReportEntries.netWorth)
          ?book,
      ],
    );
  }

  Future<List<DataRowMap>> totals({
    String? book,
    String? from,
    String? until,
    bool byMonth = false,
  }) => rows(
    '''
    SELECT a.id,a.kind,a.name,${byMonth ? 'substr(t.business_date,1,7)' : "''"} AS period,
      SUM(e.debit-e.credit) AS amount
    FROM entries e JOIN accounts a ON a.id=e.account_id
    JOIN transactions t ON t.id=e.transaction_id
    WHERE 1=1
      ${book == null ? '' : 'AND a.book_id=?'}
      ${from == null ? '' : 'AND t.business_date>=?'}
      ${until == null ? '' : 'AND t.business_date<?'}
    GROUP BY a.id,a.kind,a.name,period ORDER BY period,a.name
  ''',
    [?book, ?from, ?until],
  );

  Future<List<DataRowMap>> fundingFlows({
    String? book,
    required String from,
    required String until,
  }) => rows(
    """
      SELECT a.id,a.name,
        SUM(CASE WHEN t.reversal_of IS NULL THEN e.debit ELSE -e.credit END) AS incoming,
        SUM(CASE WHEN t.reversal_of IS NULL THEN e.credit ELSE -e.debit END) AS outgoing
      FROM entries e JOIN transactions t ON t.id=e.transaction_id JOIN accounts a ON a.id=e.account_id
      WHERE a.kind IN ('cash','bank','wallet','savings','investment','custom')
        AND t.operation NOT IN ('opening','adjustment') AND t.business_date>=? AND t.business_date<?
        ${book == null ? '' : 'AND a.book_id=?'}
      GROUP BY a.id,a.name ORDER BY a.name
    """,
    [from, until, ?book],
  );

  Future<(int, int)> expensesByFrequency({
    String? book,
    required String from,
    required String until,
  }) async {
    final result = await rows(
      """
      SELECT COALESCE(SUM(CASE WHEN t.fixed=1 THEN e.debit-e.credit ELSE 0 END),0) AS fixed,
        COALESCE(SUM(CASE WHEN t.fixed=0 THEN e.debit-e.credit ELSE 0 END),0) AS variable
      FROM entries e JOIN transactions t ON t.id=e.transaction_id JOIN accounts a ON a.id=e.account_id
      WHERE a.kind='expense' AND t.business_date>=? AND t.business_date<?
      ${book == null ? '' : 'AND a.book_id=?'}
    """,
      [from, until, ?book],
    );
    return (result.single['fixed'] as int, result.single['variable'] as int);
  }

  Future<(int, int)> assetActivity(String id) async {
    final changes = await rows(
      r"""
      SELECT COALESCE(SUM(CASE WHEN operation='buyAsset' THEN COALESCE(json_extract(input,'$.assetUnits'),0)
        ELSE -COALESCE(json_extract(input,'$.assetUnits'),0) END),0) AS units
      FROM transactions WHERE counterpart_id=? AND operation IN ('buyAsset','sellAsset')
        AND revision=1 AND reversal_of IS NULL
    """,
      [id],
    );
    final realized = await rows(
      """
      SELECT COALESCE(SUM(e.credit-e.debit),0) AS gain
      FROM entries e JOIN accounts a ON a.id=e.account_id JOIN transactions t ON t.id=e.transaction_id
      WHERE t.counterpart_id=? AND t.operation='sellAsset' AND a.kind IN ('income','expense')
    """,
      [id],
    );
    return (changes.single['units'] as int, realized.single['gain'] as int);
  }

  Future<List<DataRowMap>> cardPurchasesOnInstallment(String card) => rows(
    r"""SELECT id,note,business_date,amount,input FROM transactions
        WHERE source_id=? AND operation='expense' AND revision=1 AND reversal_of IS NULL
          AND json_type(input,'$.cardPlan')='object'
        ORDER BY business_date DESC,created_at DESC""",
    [card],
  );

  Future<(int, int)> debtActivity(String account, AccountKind type) async {
    final receives = type == AccountKind.receivable;
    final result = await rows(
      """
      SELECT COALESCE(SUM(CASE WHEN t.operation IN ('opening',?) THEN e.debit-e.credit ELSE 0 END),0) AS principal,
        COALESCE(SUM(CASE WHEN t.operation=? THEN e.debit-e.credit ELSE 0 END),0) AS paid
      FROM entries e JOIN transactions t ON t.id=e.transaction_id WHERE e.account_id=?
    """,
      [receives ? 'lend' : 'borrow', receives ? 'collect' : 'repay', account],
    );
    final polarity = receives ? 1 : -1;
    return (
      (result.single['principal'] as int) * polarity,
      (result.single['paid'] as int) * -polarity,
    );
  }

  Future<int> debtBalance(String id) async {
    final account = await _account(id);
    final delta =
        (await rows(
              'SELECT COALESCE(SUM(debit-credit),0) AS balance FROM entries WHERE account_id=?',
              [id],
            )).single['balance']
            as int;
    return account.kind.isCredit ? -delta : delta;
  }

  Future<List<DataRowMap>> debtHistory(String id, {bool audit = false}) => rows(
    '''
    SELECT t.*,a.name AS source_name FROM transactions t
    JOIN accounts a ON a.id=t.source_id
    WHERE (t.counterpart_id=? OR EXISTS (
      SELECT 1 FROM entries e WHERE e.transaction_id=t.id AND e.account_id=?
    )) ${audit ? '' : 'AND t.revision=1 AND t.reversal_of IS NULL'}
    ORDER BY t.business_date DESC,t.created_at DESC,t.id
    ''',
    [id, id],
  );

  Future<DataRowMap> debtDetails(String id) async {
    final row = (await rows(
      "SELECT data FROM items WHERE id=? AND type='account_details'",
      [id],
    )).singleOrNull;
    return row == null ? {} : jsonDecode(row['data'] as String) as DataRowMap;
  }

  Future<List<LoanPeriod>> debtPeriods(
    String id,
    String today, {
    DataRowMap? details,
  }) => transaction(() async {
    final detail = details ?? await debtDetails(id);
    final loan = detail['loan'];
    final terms = loan is DataRowMap ? LoanTerms.fromJson(loan) : null;
    final account = await _account(id);
    final polarity = account.kind.isCredit ? -1 : 1;
    final payments = <String, LoanPayment>{};
    final principalPaidByDue = <String, int>{};
    for (final entry in await debtHistory(id)) {
      final input = jsonDecode(entry['input'] as String) as DataRowMap;
      final due = input['debtDue'] as String?;
      if (due == null) continue;
      final paid = payments[due] ?? (principal: 0, interest: 0);
      final interest = [
        'borrowingInterest',
        'lendingInterest',
      ].contains(entry['operation']);
      final amount = entry['amount'] as int;
      if (!interest && (entry['business_date'] as String).compareTo(due) <= 0) {
        principalPaidByDue.update(
          due,
          (total) => total + amount,
          ifAbsent: () => amount,
        );
      }
      payments[due] = (
        principal: paid.principal + (interest ? 0 : amount),
        interest: paid.interest + (interest ? amount : 0),
      );
    }
    if (terms == null) {
      final due = detail['due'] as String? ?? '';
      if (!validBusinessDate(due)) return [];
      final paid = payments[due] ?? (principal: 0, interest: 0);
      final outstanding = (await debtBalance(id)).clamp(0, maxPosting);
      final amount = account.kind == AccountKind.card
          ? (detail['statement_balance'] as int? ?? 0).clamp(
              0,
              outstanding + paid.principal,
            )
          : outstanding + paid.principal;
      return [
        if (amount > 0 || paid.interest > 0)
          LoanPeriod(due, amount, paid.interest, paid),
      ];
    }
    final movements = await rows(
      '''
          SELECT t.business_date AS date,SUM(e.debit-e.credit) AS delta
          FROM entries e JOIN transactions t ON t.id=e.transaction_id
          WHERE e.account_id=? AND t.revision=1 AND t.reversal_of IS NULL
          GROUP BY t.business_date ORDER BY t.business_date
        ''',
      [id],
    );
    final overrides = (detail['actual_interest'] as DataRowMap? ?? {})
        .cast<String, int>();
    final past = [
      for (final item
          in (detail['past_periods'] as List? ?? []).cast<DataRowMap>())
        LoanPeriod(
          item['due'] as String,
          item['principal'] as int,
          overrides[item['due']] ?? item['interest'] as int,
          payments[item['due']] ?? (principal: 0, interest: 0),
        ),
    ];
    final locked = (detail['locked_periods'] as DataRowMap? ?? {}).map(
      (due, item) => MapEntry(due, (
        principal: item['principal'] as int,
        interest: item['interest'] as int,
      )),
    );
    final original = await debtOpeningAmount(id);
    final startPrincipal = movements
        .where((row) => (row['date'] as String).compareTo(terms.start) <= 0)
        .fold<int>(0, (sum, row) => sum + polarity * (row['delta'] as int));
    final closed = detail['closed_date'] as String?;
    final hideFuture = closed != null && await debtBalance(id) == 0;
    return [
      ...past,
      ...loanSchedule(
        terms,
        original:
            (detail['replaces_debt'] != null ||
                past.isNotEmpty ||
                original == 0)
            ? startPrincipal.clamp(0, maxPosting)
            : original,
        lockedPeriods: locked,
        principalPaidByDue: principalPaidByDue,
        carriedArrears: past.fold(
          0,
          (sum, period) => sum + period.principalLeft,
        ),
        movements: [
          for (final row in movements)
            (
              date: row['date'] as String,
              principal: polarity * (row['delta'] as int),
            ),
        ],
        today: today,
        payments: payments,
        interestOverrides: overrides,
      ).where(
        (period) =>
            !hideFuture ||
            period.due.compareTo(closed) <= 0 ||
            overrides.containsKey(period.due) ||
            payments.containsKey(period.due),
      ),
    ];
  });

  Future<void> recordDebtPayment({
    required String debt,
    required String funding,
    required int principal,
    required int interest,
    required String date,
    String? due,
    bool settle = false,
    int? actualInterest,
  }) => _debtChange(debt, () async {
    await _payDebt(
      debt,
      funding,
      principal,
      interest,
      date,
      due,
      settle: settle,
      actualInterest: actualInterest,
    );
  });

  Future<void> _payDebt(
    String debt,
    String funding,
    int principal,
    int interest,
    String date,
    String? due, {
    bool settle = false,
    int? actualInterest,
  }) async {
    final account = await _account(debt);
    final money = await _account(funding);
    final balance = await debtBalance(debt);
    if (!account.kind.isDebt ||
        !money.kind.isMoney ||
        account.bookId != money.bookId ||
        !validBusinessDate(date) ||
        principal < 0 ||
        principal > maxPosting ||
        interest < 0 ||
        interest > maxPosting ||
        (account.kind == AccountKind.card && interest != 0) ||
        (principal > 0 && principal > balance) ||
        (settle && principal != balance) ||
        (actualInterest == null && principal == 0 && interest == 0)) {
      throw ArgumentError(
        'Kiểm tra nguồn tiền, số gốc còn lại và tiền lãi thực trả.',
      );
    }
    final detail = due == null ? <String, dynamic>{} : await debtDetails(debt);
    final periods = due == null
        ? <LoanPeriod>[]
        : await debtPeriods(debt, date, details: detail);
    if (due != null && !periods.any((period) => period.due == due)) {
      throw StateError('Kỳ thanh toán đã thay đổi. Hãy mở lại lịch.');
    }
    if (actualInterest != null &&
        (due == null || actualInterest < 0 || actualInterest > maxPosting)) {
      throw ArgumentError('Kiểm tra lãi thực tế của kỳ.');
    }
    final interestAllocations = <String?, int>{due: interest};
    if (due != null && detail['loan'] != null) {
      final overrides = <String, dynamic>{
        ...?detail['actual_interest'] as DataRowMap?,
      };
      if (actualInterest != null) overrides[due] = actualInterest;
      if (settle) {
        var unallocated = interest;
        for (final period in periods.where(
          (period) =>
              period.due != due &&
              period.due.compareTo(date) <= 0 &&
              period.interestLeft > 0,
        )) {
          final actual = period.interestLeft.clamp(0, unallocated);
          unallocated -= actual;
          interestAllocations[period.due] = actual;
          overrides[period.due] = period.paid.interest + actual;
        }
        interestAllocations[due] = unallocated;
        overrides[due] =
            periods.singleWhere((period) => period.due == due).paid.interest +
            unallocated;
      }
      await _saveItem('account_details', account.bookId, {
        ...detail,
        'actual_interest': overrides,
        if (settle) 'closed_date': date,
      }, id: debt);
    }
    if (principal > 0) {
      final operation = switch (account.kind) {
        AccountKind.receivable => Operation.collect,
        AccountKind.card => Operation.payCard,
        _ => Operation.repay,
      };
      await _recordInput(
        operation,
        principal,
        funding,
        counterpart: debt,
        date: date,
        debtDue: due,
      );
    }
    for (final allocation in interestAllocations.entries.where(
      (entry) => entry.value > 0,
    )) {
      await _recordInput(
        account.kind == AccountKind.receivable
            ? Operation.lendingInterest
            : Operation.borrowingInterest,
        allocation.value,
        funding,
        counterpart: debt,
        date: date,
        debtDue: allocation.key,
      );
    }
  }

  Future<void> extendDebt(String debt, LoanTerms next) => _debtChange(
    debt,
    () async {
      final account = await _account(debt);
      final detail = await debtDetails(debt);
      final old = LoanTerms.fromJson(detail['loan'] as DataRowMap);
      next.dueDates();
      if (next.start != old.maturity || await debtBalance(debt) <= 0) {
        throw StateError('Chỉ gia hạn từ ngày đáo hạn của khoản vay còn gốc.');
      }
      final periods = await debtPeriods(
        debt,
        businessDate(DateTime.now()),
        details: detail,
      );
      await _saveItem('account_details', account.bookId, {
        ...detail,
        'due': next.maturity,
        'loan': next.toJson(),
        'past_periods': [
          for (final period in periods)
            {
              'due': period.due,
              'principal': period.due == old.maturity
                  ? period.paid.principal
                  : period.principal,
              'interest': period.interest,
            },
        ],
      }, id: debt);
    },
  );

  Future<void> refinanceDebt({
    required String debt,
    required String funding,
    required int principal,
    required int interest,
    required int newPrincipal,
    required String date,
    required String name,
    required DataRowMap details,
    String? due,
  }) => _debtChange(debt, () async {
    final account = await _account(debt);
    if (principal <= 0 ||
        newPrincipal <= 0 ||
        name.trim().isEmpty ||
        ![AccountKind.payable, AccountKind.receivable].contains(account.kind)) {
      throw ArgumentError('Nhập khoản vay mới và số tiền hợp lệ.');
    }
    await _payDebt(debt, funding, principal, interest, date, due, settle: true);
    final newId = ids.v4();
    await _addAccount(
      newId,
      account.bookId,
      name,
      account.kind,
      0,
      '#16805D',
      'wallet',
      null,
      {...details, 'replaces_debt': debt},
    );
    await _recordInput(
      account.kind == AccountKind.receivable
          ? Operation.lend
          : Operation.borrow,
      newPrincipal,
      funding,
      counterpart: newId,
      date: date,
    );
  });

  Future<void> enqueue(String entity, String id, int base, DataRowMap data) =>
      write(
        'INSERT INTO outbox(mutation_id,entity,entity_id,base,payload) VALUES (?,?,?,?,?)',
        [ids.v4(), entity, id, base, jsonEncode(data)],
      );

  Future<List<DataRowMap>> items(String type, [String? book]) async {
    final result = await rows(
      'SELECT * FROM items WHERE type=? ${book == null ? '' : 'AND book_id=?'} ORDER BY id',
      [type, ?book],
    );
    return [
      for (final item in result)
        {...jsonDecode(item['data'] as String), ...item},
    ];
  }

  Future<String> saveItem(
    String type,
    String book,
    DataRowMap data, {
    String? id,
  }) => change(() => _saveItem(type, book, data, id: id));

  Future<String> _saveItem(
    String type,
    String book,
    DataRowMap data, {
    String? id,
  }) async {
    if (type == 'account_details' && data['loan'] is DataRowMap) {
      LoanTerms.fromJson(data['loan'] as DataRowMap).dueDates();
    }
    final itemId = id ?? ids.v4();
    final prior = await rows(
      'SELECT revision,type,book_id FROM items WHERE id=?',
      [itemId],
    );
    if (prior.isNotEmpty &&
        (prior.single['type'] != type || prior.single['book_id'] != book)) {
      throw ArgumentError('Không thể chuyển mục sang sổ khác.');
    }
    final base = prior.isEmpty ? 0 : prior.single['revision'] as int;
    final row = {
      'id': itemId,
      'type': type,
      'book_id': book,
      'data': jsonEncode(data),
      'revision': base + 1,
    };
    await write(
      '''INSERT INTO items VALUES (?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET data=excluded.data,revision=excluded.revision
      WHERE items.type=excluded.type AND items.book_id=excluded.book_id''',
      row.values.toList(),
    );
    await enqueue('item', itemId, base, row);
    return itemId;
  }

  Future<String?> setting(String key) async {
    final matches = await rows('SELECT value FROM settings WHERE key=?', [key]);
    return matches.firstOrNull?['value'] as String?;
  }

  Future<void> setSetting(String key, String value) =>
      change(() => writeSetting(key, value));

  Future<void> bindCloud(String user, String origin) => change(() async {
    final boundUser = await setting('cloud_user');
    final boundOrigin = await setting('cloud_origin');
    if ((boundUser != null && boundUser != user) ||
        (boundOrigin != null && boundOrigin != origin)) {
      throw StateError(
        'Dữ liệu trên thiết bị đang liên kết với tài khoản khác.',
      );
    }
    await writeSetting('cloud_user', user);
    await writeSetting('cloud_origin', origin);
  });

  Future<void> writeSetting(String key, String value) => write(
    'INSERT INTO settings VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
    [key, value],
  );

  Future<int> pendingCount() async =>
      (await rows('''SELECT count(*) AS total FROM (
      SELECT mutation_id FROM outbox
      UNION SELECT mutation_id FROM conflicts WHERE resolution IS NULL
    )''')).single['total']
          as int;

  DataRowMap envelope(DataRowMap queued) => {
    'id': queued['mutation_id'],
    'entity': queued['entity'],
    'entityId': queued['entity_id'],
    'base': queued['base'],
    'data': jsonDecode(queued['payload'] as String),
  };

  Future<List<DataRowMap>> pending() async {
    final pending = <DataRowMap>[];
    var bytes = 32;
    for (final row in await rows(
      'SELECT * FROM outbox WHERE accepted_cursor IS NULL ORDER BY sequence LIMIT 30',
    )) {
      final event = envelope(row);
      bytes += utf8.encode(jsonEncode(event)).length + 1;
      if (pending.isNotEmpty && bytes > 500000) break;
      pending.add(event);
    }
    return pending;
  }

  Future<void> receiveAcks(
    List<DataRowMap> submitted,
    List<DataRowMap> results,
  ) => change(() async {
    for (var i = 0; i < results.length; i++) {
      final result = results[i];
      if (result['id'] != submitted[i]['id']) {
        throw const FormatException('Phản hồi đồng bộ sai thứ tự.');
      }
      if (result['status'] == 'accepted') {
        await write('UPDATE outbox SET accepted_cursor=? WHERE mutation_id=?', [
          result['cursor'],
          result['id'],
        ]);
      } else {
        await write(
          'INSERT INTO conflicts VALUES (?,?,?,NULL) ON CONFLICT(mutation_id) DO NOTHING',
          [result['id'], jsonEncode(submitted[i]), jsonEncode(result)],
        );
      }
    }
  });

  Future<void> receiveEvents(
    List<DataRowMap> events,
    String cursor, {
    required bool finalPage,
  }) async {
    final rebuilt = await transaction(() async {
      for (final event in events) {
        final mutation = event['mutation'] as DataRowMap;
        await write(
          'INSERT INTO remote_events VALUES (?,?,?) ON CONFLICT(cursor) DO NOTHING',
          [event['cursor'], mutation['id'], jsonEncode(mutation)],
        );
      }
      await write(
        'INSERT INTO settings VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
        ['sync_cursor', cursor],
      );
      if (!finalPage) return false;
      if ((await rows(
        'SELECT mutation_id FROM conflicts WHERE resolution IS NULL LIMIT 1',
      )).isNotEmpty) {
        return false;
      }
      final eligible = await rows(
        '''SELECT mutation_id FROM outbox
      WHERE accepted_cursor IS NOT NULL AND CAST(accepted_cursor AS INTEGER)<=CAST(? AS INTEGER)''',
        [cursor],
      );
      if (eligible.isEmpty &&
          events.isEmpty &&
          (await setting('materialized_cursor') ?? '0') == cursor) {
        return false;
      }
      await write(
        '''DELETE FROM outbox
      WHERE accepted_cursor IS NOT NULL AND CAST(accepted_cursor AS INTEGER)<=CAST(? AS INTEGER)''',
        [cursor],
      );
      await _rebuild();
      await write(
        'INSERT INTO settings VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
        ['materialized_cursor', cursor],
      );
      return true;
    });
    if (rebuilt) changes.add(null);
  }

  Future<void> resolveRemote(String mutationId) =>
      change(() => _resolveRemote(mutationId));

  Future<void> _resolveRemote(String mutationId) async {
    await write(
      "UPDATE conflicts SET resolution='remote' WHERE mutation_id=?",
      [mutationId],
    );
    await write('DELETE FROM outbox WHERE mutation_id=?', [mutationId]);
    final cursor = await setting('sync_cursor') ?? '0';
    await write(
      '''DELETE FROM outbox
      WHERE accepted_cursor IS NOT NULL AND CAST(accepted_cursor AS INTEGER)<=CAST(? AS INTEGER)''',
      [cursor],
    );
    await _rebuild();
    await write(
      'INSERT INTO settings VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
      ['materialized_cursor', cursor],
    );
  }

  Future<void> reapplyRevision(DataRowMap event) => change(() async {
    final payload = event['data'] as DataRowMap;
    final desired = payload['replacement'] as DataRowMap;
    await _resolveRemote(event['id'] as String);
    var original = (await rows('SELECT * FROM transactions WHERE id=?', [
      event['entityId'] as String,
    ])).single;
    while (original['revision'] == 2 && original['replaced_by'] != null) {
      original = (await rows('SELECT * FROM transactions WHERE id=?', [
        original['replaced_by'] as String,
      ])).single;
    }
    if (original['revision'] != 1) {
      throw StateError('Giao dịch cloud đã bị hủy.');
    }
    final input = jsonDecode(desired['input'] as String) as DataRowMap;
    await _revise(
      original['id'] as String,
      amount: input['amount'] as int,
      note: desired['note'] as String,
      date: desired['business_date'] as String,
      source: original['operation'] == 'expense'
          ? desired['source_id'] as String
          : null,
    );
    await write(
      "UPDATE conflicts SET resolution='reapplied' WHERE mutation_id=?",
      [event['id']],
    );
  });

  Future<void> _rebuild() async {
    for (final table in [
      'entries',
      'transactions',
      'items',
      'accounts',
      'books',
    ]) {
      await customStatement('DELETE FROM $table');
    }
    for (final row in await rows(
      'SELECT payload FROM remote_events ORDER BY CAST(cursor AS INTEGER)',
    )) {
      await _apply(jsonDecode(row['payload'] as String) as DataRowMap);
    }
    for (final row in await rows('SELECT * FROM outbox ORDER BY sequence')) {
      final mutation = envelope(row);
      try {
        await transaction(() => _apply(mutation));
      } catch (_) {
        await write(
          'INSERT INTO conflicts VALUES (?,?,?,NULL) ON CONFLICT(mutation_id) DO NOTHING',
          [
            row['mutation_id'],
            jsonEncode(mutation),
            jsonEncode({'status': 'dependency'}),
          ],
        );
        // Keep the rejected event in the conflict journal, away from the next send batch.
        await write('DELETE FROM outbox WHERE mutation_id=?', [
          row['mutation_id'],
        ]);
      }
    }
  }

  Future<int> importRecords(List<DataRowMap> records) => change(() async {
    var count = 0;
    for (final row in records) {
      final existing = await rows(
        """SELECT id FROM transactions WHERE
        business_date=? AND operation=? AND amount=? AND source_id=? AND category=? AND note=?""",
        [
          for (final key in [
            'date',
            'operation',
            'amount',
            'source',
            'category',
            'note',
          ])
            row[key] as Object,
        ],
      );
      if (existing.isNotEmpty) continue;
      await _recordInput(
        Operation.values.byName(row['operation'] as String),
        row['amount'] as int,
        row['source'] as String,
        date: row['date'] as String,
        category: row['category'] as String,
        note: row['note'] as String,
      );
      count++;
    }
    return count;
  });

  Future<List<DataRowMap>> backupEvents() => transaction(() async {
    final cursor = await setting('materialized_cursor') ?? '0';
    final server = [
      for (final row in await rows(
        'SELECT payload FROM remote_events WHERE CAST(cursor AS INTEGER)<=CAST(? AS INTEGER) ORDER BY CAST(cursor AS INTEGER)',
        [cursor],
      ))
        jsonDecode(row['payload'] as String) as DataRowMap,
    ];
    final sent = server.map((row) => row['id']).toSet();
    final queued = [
      for (final row in await rows('SELECT * FROM outbox ORDER BY sequence'))
        if (!sent.contains(row['mutation_id'])) envelope(row),
    ];
    return [...server, ...queued];
  });

  Future<int> restoreEvents(List<DataRowMap> events) => change(() async {
    var restored = 0;
    for (final event in events) {
      final id = event['id'] as String;
      final remote = (await rows(
        'SELECT payload FROM remote_events WHERE mutation_id=?',
        [id],
      )).firstOrNull;
      final queued = remote == null
          ? (await rows('SELECT * FROM outbox WHERE mutation_id=?', [
              id,
            ])).firstOrNull
          : null;
      final existing = remote != null
          ? jsonDecode(remote['payload'] as String) as DataRowMap
          : queued == null
          ? null
          : envelope(queued);
      if (existing != null) {
        if (!_sameJson(existing, event)) {
          throw StateError('Một thay đổi trong file khác với lịch sử đã lưu.');
        }
        continue;
      }
      await _apply(event);
      await write(
        'INSERT INTO outbox(mutation_id,entity,entity_id,base,payload) VALUES (?,?,?,?,?)',
        [
          id,
          event['entity'],
          event['entityId'],
          event['base'],
          jsonEncode(event['data']),
        ],
      );
      restored++;
    }
    return restored;
  });

  Future<void> _apply(DataRowMap event, {bool inDebtBatch = false}) async {
    final eventId = event['id'] as String;
    final id = event['entityId'] as String;
    final base = event['base'] as int;
    final payload = event['data'] as DataRowMap;
    if (!Uuid.isValidUUID(fromString: eventId) ||
        !Uuid.isValidUUID(fromString: id) ||
        id != payload['id']) {
      throw const FormatException('Mã dữ liệu không hợp lệ.');
    }
    if (base < 0) throw const FormatException('Phiên bản sai.');
    switch (event['entity']) {
      case 'debt_batch':
        final children = (payload['mutations'] as List).cast<DataRowMap>();
        if (inDebtBatch ||
            base != 0 ||
            children.isEmpty ||
            children.length > 30) {
          throw const FormatException('Nhóm công nợ không hợp lệ.');
        }
        final existing = (await rows('SELECT id FROM accounts WHERE id=?', [
          id,
        ])).isNotEmpty;
        final previous = existing ? await debtBalance(id) : 0;
        for (final child in children) {
          await _apply(child, inDebtBatch: true);
        }
        if (!(await _account(id)).kind.isDebt) {
          throw const FormatException('Tài khoản công nợ không hợp lệ.');
        }
        final balance = await debtBalance(id);
        final openings = await rows(
          "SELECT id FROM transactions WHERE source_id=? AND operation='opening' AND revision=1 AND reversal_of IS NULL",
          [id],
        );
        if ((balance < 0 && balance != previous) || openings.length > 1) {
          throw const FormatException('Dư nợ hoặc số dư đầu kỳ không hợp lệ.');
        }

      case 'book':
        if (base != 0 || (payload['name'] as String).trim().isEmpty) {
          throw const FormatException('Sổ không hợp lệ.');
        }
        DateTime.parse(payload['created_at'] as String);
        final current = await rows('SELECT * FROM books WHERE id=?', [id]);
        if (current.isNotEmpty) {
          if (current.single['name'] == payload['name'] &&
              current.single['created_at'] == payload['created_at']) {
            return;
          }
          throw const FormatException('Sổ trùng mã.');
        }
        await write('INSERT INTO books VALUES (?,?,?)', [
          id,
          payload['name'],
          payload['created_at'],
        ]);
      case 'account':
        final fields = [
          'name',
          'color',
          'icon',
          'position',
          'archived',
          'revision',
        ];
        final current = await rows('SELECT * FROM accounts WHERE id=?', [id]);
        if (payload['revision'] != base + 1 ||
            (payload['name'] as String).trim().isEmpty) {
          throw const FormatException('Nguồn tiền không hợp lệ.');
        }
        AccountKind.values.byName(payload['kind'] as String);
        final deleted = payload['icon'] == _deletedIcon;
        if (current.isNotEmpty && current.single['icon'] == _deletedIcon) {
          if (deleted &&
              fields.every((key) => current.single[key] == payload[key])) {
            return;
          }
          throw StateError('Không thể khôi phục mục đã xóa.');
        }
        if (deleted) {
          if (current.isEmpty || payload['archived'] != 1) {
            throw const FormatException('Dữ liệu xóa không hợp lệ.');
          }
          await _assertDeletable(id);
        }
        if (current.isEmpty && base == 0) {
          await write('INSERT INTO accounts VALUES (?,?,?,?,?,?,?,?,?)', [
            id,
            payload['book_id'],
            payload['name'],
            payload['kind'],
            payload['color'],
            payload['icon'],
            payload['position'],
            payload['archived'],
            payload['revision'],
          ]);
        } else if (current.isNotEmpty &&
            current.single['kind'] == payload['kind'] &&
            current.single['book_id'] == payload['book_id']) {
          if (base == 0 &&
              fields.every((key) => current.single[key] == payload[key])) {
            return;
          }
          if (current.single['revision'] != base) {
            throw StateError('Phiên bản nguồn tiền đã đổi.');
          }
          await write(
            'UPDATE accounts SET name=?,color=?,icon=?,position=?,archived=?,revision=? WHERE id=?',
            [for (final key in fields) payload[key], id],
          );
        } else {
          throw StateError('Nguồn tiền không khớp.');
        }
      case 'transaction':
        if (base != 0 || payload['reversal_of'] != null) {
          throw const FormatException('Giao dịch sai.');
        }
        final current = await rows('SELECT * FROM transactions WHERE id=?', [
          id,
        ]);
        if (current.isNotEmpty) {
          if (payload['occurrence'] == id &&
              current.single['occurrence'] == id &&
              _txFields
                  .where((key) => key != 'created_at')
                  .every((key) => current.single[key] == payload[key])) {
            return;
          }
          throw StateError('Giao dịch trùng mã.');
        }
        await _replayTransaction(payload);
      case 'revision':
        final original = (await rows('SELECT * FROM transactions WHERE id=?', [
          id,
        ])).single;
        final reversal = payload['reversal'] as DataRowMap;
        final replacement = payload['replacement'] as DataRowMap?;
        if (original['book_id'] != payload['book_id'] ||
            base != 1 ||
            original['revision'] != base ||
            original['reversal_of'] != null ||
            (original['operation'] == 'opening' &&
                (!inDebtBatch ||
                    !(await _account(original['source_id'] as String))
                        .kind
                        .isDebt)) ||
            reversal['reversal_of'] != id ||
            replacement?['id'] != payload['replacement_id']) {
          throw const FormatException('Bản sửa không hợp lệ.');
        }
        final originalLines = await rows(
          'SELECT account_id,credit AS debit,debit AS credit FROM entries WHERE transaction_id=? ORDER BY line',
          [id],
        );
        final reversalLines = (reversal['entries'] as List).cast<DataRowMap>();
        if (reversalLines.length != originalLines.length ||
            !_txFields
                .where(
                  (key) => ![
                    'id',
                    'created_at',
                    'occurrence',
                    'reversal_of',
                  ].contains(key),
                )
                .every((key) => original[key] == reversal[key]) ||
            !List.generate(originalLines.length, (i) => i).every(
              (i) => originalLines[i].entries.every(
                (e) => reversalLines[i][e.key] == e.value,
              ),
            )) {
          throw const FormatException('Bút toán đảo không khớp.');
        }
        await _replayTransaction(reversal);
        if (replacement != null) {
          if (replacement['book_id'] != original['book_id'] ||
              replacement['operation'] != original['operation'] ||
              (original['operation'] == 'opening' &&
                  replacement['business_date'] != original['business_date']) ||
              replacement['reversal_of'] != null) {
            throw const FormatException('Giao dịch thay thế không hợp lệ.');
          }
          await _validateExpenseSourceChange(
            original,
            replacement['source_id'] as String,
          );
          await _replayTransaction(replacement);
        }
        await write(
          'UPDATE transactions SET replaced_by=?,revision=2 WHERE id=?',
          [replacement?['id'], id],
        );
      case 'item':
        final type = payload['type'];
        final book = payload['book_id'];
        final json = jsonDecode(payload['data'] as String);
        if (payload['revision'] != base + 1 ||
            json is! DataRowMap ||
            ![
              'account_details',
              'budget',
              'saving',
              'recurring',
            ].contains(type)) {
          throw const FormatException('Kế hoạch không hợp lệ.');
        }
        if (type == 'account_details' && json['loan'] is DataRowMap) {
          LoanTerms.fromJson(json['loan'] as DataRowMap).dueDates();
        }
        final current = await rows('SELECT * FROM items WHERE id=?', [id]);
        if (current.isEmpty && base == 0) {
          await write('INSERT INTO items VALUES (?,?,?,?,?)', [
            id,
            type,
            book,
            payload['data'],
            base + 1,
          ]);
        } else if (current.isNotEmpty &&
            current.single['type'] == type &&
            current.single['book_id'] == book &&
            current.single['revision'] == base) {
          await write('UPDATE items SET data=?,revision=? WHERE id=?', [
            payload['data'],
            base + 1,
            id,
          ]);
        } else {
          throw StateError('Phiên bản kế hoạch không khớp.');
        }
      default:
        throw const FormatException('Loại dữ liệu chưa được hỗ trợ.');
    }
  }

  Future<void> _replayTransaction(DataRowMap payload) async {
    final source = await _account(payload['source_id'] as String);
    final type = Operation.values.byName(payload['operation'] as String);
    final counterpart = payload['counterpart_id'] as String?;
    DateTime.parse(payload['created_at'] as String);
    if (source.bookId != payload['book_id'] ||
        payload['revision'] != 1 ||
        payload['replaced_by'] != null ||
        (payload['amount'] as int) > maxPosting) {
      throw const FormatException('Giao dịch không hợp lệ.');
    }
    final entries = <Posting>[];
    for (final line in (payload['entries'] as List).cast<DataRowMap>()) {
      final account = await _account(line['account_id'] as String);
      final debit = line['debit'] as int;
      final credit = line['credit'] as int;
      if ((account.bookId != source.bookId &&
              (type != Operation.transfer || account.id != counterpart)) ||
          debit < 0 ||
          credit < 0 ||
          debit > maxPosting ||
          credit > maxPosting ||
          (debit > 0) == (credit > 0)) {
        throw const FormatException('Bút toán không hợp lệ.');
      }
      entries.add((accountId: account.id, debit: debit, credit: credit));
    }
    if (entries.length < 2 ||
        entries.length > 100 ||
        !entries.any((e) => e.accountId == source.id) ||
        entries.fold<int>(0, (sum, p) => sum + p.debit - p.credit) != 0) {
      throw const FormatException('Bút toán mất cân bằng.');
    }
    await _insertTransaction(payload, entries);
  }

  @override
  Future<void> close() async {
    await changes.close();
    await super.close();
  }
}

bool _sameJson(Object? left, Object? right) {
  if (left is Map<String, dynamic> && right is Map<String, dynamic>) {
    return left.length == right.length &&
        left.entries.every(
          (entry) =>
              right.containsKey(entry.key) &&
              _sameJson(entry.value, right[entry.key]),
        );
  }
  if (left is List && right is List) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (!_sameJson(left[i], right[i])) return false;
    }
    return true;
  }
  return left == right;
}

const _txFields = [
  'id',
  'book_id',
  'operation',
  'business_date',
  'created_at',
  'note',
  'amount',
  'source_id',
  'counterpart_id',
  'category',
  'tags',
  'fixed',
  'reversal_of',
  'replaced_by',
  'revision',
  'occurrence',
  'input',
];

const _schemaVersion = 3;

const _debtIndexes = [
  'CREATE INDEX transactions_counterpart ON transactions(counterpart_id)',
  "CREATE INDEX transactions_effective_opening ON transactions(source_id) WHERE operation='opening' AND revision=1 AND reversal_of IS NULL",
];

const _schema = [
  'CREATE TABLE books(id TEXT PRIMARY KEY,name TEXT NOT NULL,created_at TEXT NOT NULL)',
  '''CREATE TABLE accounts(id TEXT PRIMARY KEY, book_id TEXT NOT NULL REFERENCES books(id),
    name TEXT NOT NULL,kind TEXT NOT NULL,color TEXT NOT NULL,icon TEXT NOT NULL,
    position INTEGER NOT NULL,archived INTEGER NOT NULL CHECK(archived IN (0,1)),
    revision INTEGER NOT NULL CHECK(revision>0))''',
  '''CREATE TABLE transactions(id TEXT PRIMARY KEY,book_id TEXT NOT NULL REFERENCES books(id),
    operation TEXT NOT NULL,business_date TEXT NOT NULL,created_at TEXT NOT NULL,note TEXT NOT NULL,
    amount INTEGER NOT NULL CHECK(amount>0),source_id TEXT NOT NULL REFERENCES accounts(id),
    counterpart_id TEXT REFERENCES accounts(id),category TEXT NOT NULL,tags TEXT NOT NULL,
    fixed INTEGER NOT NULL CHECK(fixed IN (0,1)),reversal_of TEXT UNIQUE REFERENCES transactions(id),
    replaced_by TEXT,revision INTEGER NOT NULL CHECK(revision IN (1,2)),occurrence TEXT UNIQUE,
    input TEXT NOT NULL)''',
  '''CREATE TABLE entries(transaction_id TEXT NOT NULL REFERENCES transactions(id),line INTEGER NOT NULL,
    account_id TEXT NOT NULL REFERENCES accounts(id),debit INTEGER NOT NULL,credit INTEGER NOT NULL,
    CHECK ((debit>0 AND credit=0) OR (debit=0 AND credit>0)),
    PRIMARY KEY(transaction_id,line))''',
  'CREATE INDEX entries_account ON entries(account_id)',
  'CREATE INDEX transactions_book_date ON transactions(book_id,business_date)',
  '''CREATE TABLE outbox(sequence INTEGER PRIMARY KEY AUTOINCREMENT,mutation_id TEXT UNIQUE NOT NULL,
    entity TEXT NOT NULL,entity_id TEXT NOT NULL,base INTEGER NOT NULL,payload TEXT NOT NULL, accepted_cursor TEXT)''',
  '''CREATE TABLE items(id TEXT PRIMARY KEY,type TEXT NOT NULL,book_id TEXT NOT NULL REFERENCES books(id),
    data TEXT NOT NULL,revision INTEGER NOT NULL CHECK(revision>0))''',
  'CREATE INDEX items_type_book ON items(type,book_id)',
  'CREATE TABLE settings(key TEXT PRIMARY KEY,value TEXT NOT NULL)',
  '''CREATE TABLE conflicts(mutation_id TEXT PRIMARY KEY,local TEXT NOT NULL,remote TEXT NOT NULL, resolution TEXT)''',
  'CREATE TABLE remote_events(cursor TEXT PRIMARY KEY,mutation_id TEXT UNIQUE NOT NULL,payload TEXT NOT NULL)',
];
