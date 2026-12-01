import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:csv/csv.dart';
import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'device.dart';
import 'finance.dart';
import 'main.dart';
import 'planning.dart';
import 'store.dart';

const backupVersion = 1;
const maximumBackupBytes = 15 * 1024 * 1024;
const _backupHeader = 'MoneyFlow/v1/AES-256-GCM/PBKDF2-SHA256/600000';

class BackupCodec {
  const BackupCodec();

  Future<Uint8List> encode(
    List<DataRowMap> events, {
    String? passphrase,
  }) async {
    final data = utf8.encode(
      jsonEncode({'version': backupVersion, 'events': events}),
    );
    final checksum = (await Sha256().hash(data)).bytes;
    final payload = utf8.encode(
      jsonEncode({
        'data': base64Encode(data),
        'sha256': base64Encode(checksum),
      }),
    );
    if (passphrase == null) return Uint8List.fromList(payload);
    final salt = secureBytes(16);
    final algorithm = AesGcm.with256bits();
    final box = await algorithm.encrypt(
      payload,
      secretKey: await deriveKey(passphrase, salt),
      aad: utf8.encode(_backupHeader),
    );
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'format': _backupHeader,
          'salt': base64Encode(salt),
          'nonce': base64Encode(box.nonce),
          'ciphertext': base64Encode(box.cipherText),
          'mac': base64Encode(box.mac.bytes),
        }),
      ),
    );
  }

  bool encrypted(List<int> bytes) =>
      (jsonDecode(utf8.decode(bytes)) as DataRowMap).containsKey('ciphertext');

  Future<List<DataRowMap>> decode(List<int> bytes, {String? passphrase}) async {
    if (bytes.length > maximumBackupBytes) {
      throw const FormatException('File sao lưu quá lớn.');
    }
    var wrapper = jsonDecode(utf8.decode(bytes)) as DataRowMap;
    if (wrapper.containsKey('ciphertext')) {
      if (wrapper['format'] != _backupHeader || passphrase == null) {
        throw const FormatException('Cần mật khẩu sao lưu.');
      }
      final salt = base64Decode(wrapper['salt'] as String);
      final nonce = base64Decode(wrapper['nonce'] as String);
      final mac = base64Decode(wrapper['mac'] as String);
      if (salt.length != 16 || nonce.length != 12 || mac.length != 16) {
        throw const FormatException('File mã hóa không hợp lệ.');
      }
      final plain = await AesGcm.with256bits().decrypt(
        SecretBox(
          base64Decode(wrapper['ciphertext'] as String),
          nonce: nonce,
          mac: Mac(mac),
        ),
        secretKey: await deriveKey(passphrase, salt),
        aad: utf8.encode(_backupHeader),
      );
      wrapper = jsonDecode(utf8.decode(plain)) as DataRowMap;
    }
    final data = base64Decode(wrapper['data'] as String);
    if (base64Encode((await Sha256().hash(data)).bytes) != wrapper['sha256']) {
      throw const FormatException('Checksum không khớp.');
    }
    final content = jsonDecode(utf8.decode(data)) as DataRowMap;
    if (content['version'] != backupVersion) {
      throw const FormatException('Phiên bản sao lưu chưa được hỗ trợ.');
    }
    return (content['events'] as List).cast<DataRowMap>();
  }
}

const headers = [
  'date',
  'operation',
  'amount',
  'account_id',
  'category',
  'note',
  'id',
];

List<List<Object?>> exportRecords(List<DataRowMap> rows) => [
  headers,
  for (final r in rows)
    [
      r['business_date'],
      r['operation'],
      r['amount'],
      r['source_id'],
      r['category'],
      r['note'],
      r['id'],
    ],
];

String spreadsheetSafe(Object? value) {
  final text = value?.toString() ?? '';
  return RegExp(r'^[\s]*[=+@-]|^[\t\r\n]').hasMatch(text) ? "'$text" : text;
}

class ImportResult {
  const ImportResult(this.valid, this.duplicates, this.invalid);
  final List<DataRowMap> valid;
  final int duplicates, invalid;
}

ImportResult previewCsv(
  String text,
  List<DataRowMap> accounts,
  List<DataRowMap> previous,
) {
  final rows = csv.decode(text.replaceFirst('\ufeff', ''));
  if (rows.isEmpty ||
      rows.first.map((v) => v.toString()).join(',') != headers.join(',')) {
    throw const FormatException(
      'CSV cần cột date,operation,amount,account_id,category,note,id.',
    );
  }
  final knownIds = previous.map((r) => r['id']).toSet();
  final known = previous
      .map(
        (r) => jsonEncode([
          r['business_date'],
          r['operation'],
          r['amount'],
          r['source_id'],
          r['category'],
          r['note'],
        ]),
      )
      .toSet();
  final sources = {
    for (final row in accounts.where((r) => r['archived'] == 0))
      rowId(row): kind(row),
  };
  final valid = <DataRowMap>[];
  var duplicates = 0, invalid = 0;
  for (final row in rows.skip(1)) {
    if (row.length != headers.length) {
      invalid++;
      continue;
    }
    final date = row[0].toString(),
        operation = row[1].toString(),
        account = row[3].toString();
    final amount = int.tryParse(row[2].toString());
    final category = row[4].toString(),
        note = row[5].toString(),
        id = row[6].toString();
    final dedupe = jsonEncode([
      date,
      operation,
      amount,
      account,
      category,
      note,
    ]);
    if (knownIds.contains(id) || known.contains(dedupe)) {
      duplicates++;
      continue;
    }
    if (amount == null ||
        amount <= 0 ||
        amount > maxPosting ||
        !validDate(date) ||
        !['income', 'expense'].contains(operation) ||
        sources[account] == null ||
        !sourceMatches(Operation.values.byName(operation), sources[account]!)) {
      invalid++;
      continue;
    }
    valid.add({
      'date': date,
      'operation': operation,
      'amount': amount,
      'source': account,
      'category': category,
      'note': note,
      'dedupe': dedupe,
    });
    known.add(dedupe);
    if (id.isNotEmpty) knownIds.add(id);
  }
  return ImportResult(valid, duplicates, invalid);
}

class BackupPanel extends ConsumerStatefulWidget {
  const BackupPanel({super.key});
  @override
  ConsumerState<BackupPanel> createState() => _BackupPanelState();
}

class _BackupPanelState extends ConsumerState<BackupPanel> {
  final codec = const BackupCodec();
  bool busy = false;
  String? result;

  Future<void> perform(Future<String?> Function() run) async {
    setState(() {
      busy = true;
      result = null;
    });
    try {
      final status = await run();
      if (mounted) setState(() => result = status);
    } catch (e) {
      if (mounted) {
        setState(
          () => result = switch (e) {
            FormatException() => e.message,
            StateError() => e.message,
            SecretBoxAuthenticationError() =>
              'Mật khẩu không đúng hoặc file đã bị sửa.',
            _ => 'Không thể xử lý file đã chọn.',
          },
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<String?> exportData(String format) async {
    final store = ref.read(storeProvider);
    final passphrase = format == 'mfbackup'
        ? await askPassphrase(context, 'Mật khẩu sao lưu', creating: true)
        : null;
    if (format == 'mfbackup' && passphrase == null) return null;
    final Uint8List bytes;
    if (format == 'json' || format == 'mfbackup') {
      bytes = await codec.encode(
        await store.backupEvents(),
        passphrase: passphrase,
      );
    } else {
      final records = exportRecords(await store.transactions());
      if (format == 'csv') {
        final cells = records
            .map(
              (line) => line
                  .map((value) => value is int ? value : spreadsheetSafe(value))
                  .toList(),
            )
            .toList();
        bytes = Uint8List.fromList(utf8.encode('\ufeff${csv.encode(cells)}'));
      } else {
        final workbook = Excel.createExcel();
        final sheet = workbook[workbook.getDefaultSheet()!];
        for (final line in records) {
          sheet.appendRow([
            for (final value in line)
              value is int
                  ? IntCellValue(value)
                  : TextCellValue(value?.toString() ?? ''),
          ]);
        }
        bytes = Uint8List.fromList(workbook.encode()!);
      }
    }
    final file = await FilePicker.saveFile(
      fileName: 'moneyflow-$today.$format',
      bytes: bytes,
      mimeType: switch (format) {
        'csv' => 'text/csv',
        'json' => 'application/json',
        'xlsx' =>
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        _ => 'application/octet-stream',
      },
    );
    return file == null ? null : 'Đã lưu file.';
  }

  Future<Uint8List?> chooseFile() async {
    final selected = (await FilePicker.pickFiles()).firstOrNull;
    if (selected == null) return null;
    final target = BytesBuilder(copy: false);
    await for (final chunk in selected.readAsByteStream()) {
      if (target.length + chunk.length > maximumBackupBytes) {
        throw const FormatException('File đã vượt quá 15 MB.');
      }
      target.add(chunk);
    }
    return target.takeBytes();
  }

  Future<String?> restore() async {
    final store = ref.read(storeProvider);
    final bytes = await chooseFile();
    if (bytes == null || !mounted) return null;
    final encrypted = codec.encrypted(bytes);
    final passphrase = encrypted
        ? await askPassphrase(context, 'Mật khẩu sao lưu')
        : null;
    if (encrypted && passphrase == null) return null;
    final events = await codec.decode(bytes, passphrase: passphrase);
    if (!mounted) return null;
    final yes = await confirm(
      context,
      'Khôi phục dữ liệu',
      'File chứa ${events.length} thay đổi. MoneyFlow giữ dữ liệu hiện có và chỉ bổ sung các thay đổi tương thích.',
    );
    if (!yes) return null;
    final restored = await store.restoreEvents(events);
    return 'Đã khôi phục $restored thay đổi mới.';
  }

  Future<String?> import() async {
    final store = ref.read(storeProvider);
    final file = await chooseFile();
    if (file == null || !mounted) return null;
    final preview = previewCsv(
      utf8.decode(file),
      await store.accounts(),
      await store.transactions(history: true),
    );
    if (!mounted) return null;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Xem trước giao dịch CSV'),
        content: SizedBox(
          width: 350,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${preview.valid.length} hợp lệ · ${preview.duplicates} trùng · ${preview.invalid} lỗi',
                ),
                for (final row in preview.valid.take(15))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${row['date']} · ${row['category']}'),
                    trailing: AmountText(row['amount'] as int),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: preview.valid.isEmpty
                ? null
                : () => Navigator.pop(dialog, true),
            child: const Text('Nhập giao dịch'),
          ),
        ],
      ),
    );
    if (approved != true) return null;
    final written = await store.importRecords(preview.valid);
    return 'Đã nhập $written giao dịch.';
  }

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 7,
          children: [
            for (final (label, format) in [
              ('CSV', 'csv'),
              ('Excel', 'xlsx'),
              ('JSON', 'json'),
              ('Sao lưu mã hóa', 'mfbackup'),
            ])
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => perform(() => exportData(format)),
                child: Text(label),
              ),
          ],
        ),
        Wrap(
          spacing: 7,
          children: [
            TextButton(
              onPressed: busy ? null : () => perform(restore),
              child: const Text('Khôi phục từ file'),
            ),
            TextButton(
              onPressed: busy ? null : () => perform(import),
              child: const Text('Nhập CSV'),
            ),
          ],
        ),
        if (busy) const LinearProgressIndicator(),
        if (result != null) Text(result!),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, String body) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Tiếp tục'),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> askPassphrase(
  BuildContext context,
  String title, {
  bool creating = false,
}) async {
  var pass = '', repeat = '';
  return showDialog<String>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, set) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              obscureText: true,
              onChanged: (value) => set(() => pass = value),
              decoration: InputDecoration(
                labelText: creating
                    ? 'Mật khẩu (ít nhất 12 ký tự)'
                    : 'Mật khẩu',
              ),
            ),
            if (creating)
              TextField(
                obscureText: true,
                onChanged: (value) => set(() => repeat = value),
                decoration: const InputDecoration(
                  labelText: 'Nhập lại mật khẩu',
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed:
                pass.isEmpty ||
                    (creating && (pass.length < 12 || pass != repeat))
                ? null
                : () => Navigator.pop(dialog, pass),
            child: const Text('Tiếp tục'),
          ),
        ],
      ),
    ),
  );
}
