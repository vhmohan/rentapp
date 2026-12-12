import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'dart:io';

import 'db.dart';
import 'logic.dart';

String fmtMoney(num v) => '₹${NumberFormat.decimalPattern('en_IN').format(v)}';
DateTime parseYmd(String s) => DateTime.parse(s);
String fmtDate(String s) => DateFormat('d MMM yyyy').format(parseYmd(s));
String fmtDay(String s) => DateFormat('d MMM').format(parseYmd(s));
int? parseInt(String s) => int.tryParse(s.replaceAll(',', '').trim());

const monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
  'September', 'October', 'November', 'December'
];

Future<T?> go<T>(BuildContext c, Widget w) =>
    Navigator.of(c).push<T>(MaterialPageRoute(builder: (_) => w));

void toast(BuildContext c, String m) =>
    ScaffoldMessenger.of(c)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));

Future<bool> confirm(BuildContext c, String title, String msg,
    {String yes = 'Yes'}) async {
  final r = await showDialog<bool>(
    context: c,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: Text(msg),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(yes)),
      ],
    ),
  );
  return r ?? false;
}

Future<DateTime?> pickDate(BuildContext c, DateTime initial,
    {DateTime? first, DateTime? last}) {
  return showDatePicker(
    context: c,
    initialDate: initial,
    firstDate: first ?? DateTime(2000),
    lastDate: last ?? DateTime(2100),
  );
}

class Field {
  final String key, label, initial;
  final bool multiline, required, number;
  const Field(this.key, this.label,
      {this.initial = '',
      this.multiline = false,
      this.required = false,
      this.number = false});
}

/// Simple pop-up form. Returns the entered texts, or null if cancelled.
Future<Map<String, String>?> askFields(
    BuildContext c, String title, List<Field> fields) {
  final ctrls = {for (final f in fields) f.key: TextEditingController(text: f.initial)};
  final formKey = GlobalKey<FormState>();
  return showDialog<Map<String, String>>(
    context: c,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: Form(
        key: formKey,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final f in fields)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextFormField(
                  controller: ctrls[f.key],
                  decoration: InputDecoration(labelText: f.label),
                  maxLines: f.multiline ? 3 : 1,
                  keyboardType: f.number ? TextInputType.number : null,
                  validator: (v) {
                    final t = (v ?? '').trim();
                    if (f.required && t.isEmpty) return 'Please fill this in';
                    if (f.number && t.isNotEmpty && parseInt(t) == null) {
                      return 'Numbers only';
                    }
                    return null;
                  },
                ),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (formKey.currentState!.validate()) {
              Navigator.pop(c, {
                for (final f in fields) f.key: ctrls[f.key]!.text.trim()
              });
            }
          },
          child: const Text('Save'),
        ),
      ],
    ),
  );
}

/// Takes a photo or picks one from the gallery, copies it into the app's
/// private folder and returns the relative path to store in the database.
Future<String?> pickPhoto(BuildContext c, String subfolder) async {
  final src = await showModalBottomSheet<ImageSource>(
    context: c,
    builder: (_) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.photo_camera),
          title: const Text('Take a photo'),
          onTap: () => Navigator.pop(c, ImageSource.camera),
        ),
        ListTile(
          leading: const Icon(Icons.photo_library),
          title: const Text('Choose from gallery'),
          onTap: () => Navigator.pop(c, ImageSource.gallery),
        ),
      ]),
    ),
  );
  if (src == null) return null;
  final x = await ImagePicker()
      .pickImage(source: src, imageQuality: 85, maxWidth: 2000);
  if (x == null) return null;
  final rel = 'photos/$subfolder/${DateTime.now().microsecondsSinceEpoch}.jpg';
  final dest = File(p.join(AppDb.I.docsPath, rel));
  await dest.parent.create(recursive: true);
  await File(x.path).copy(dest.path);
  return rel;
}

/// Like [pickPhoto] but the gallery lets you select SEVERAL photos at once.
/// Returns the relative paths of all saved copies (empty if cancelled).
Future<List<String>> pickPhotos(BuildContext c, String subfolder) async {
  final src = await showModalBottomSheet<ImageSource>(
    context: c,
    builder: (_) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.photo_camera),
          title: const Text('Take a photo'),
          onTap: () => Navigator.pop(c, ImageSource.camera),
        ),
        ListTile(
          leading: const Icon(Icons.photo_library),
          title: const Text('Choose from gallery (select many)'),
          onTap: () => Navigator.pop(c, ImageSource.gallery),
        ),
      ]),
    ),
  );
  if (src == null) return [];
  final picker = ImagePicker();
  final List<XFile> files;
  if (src == ImageSource.camera) {
    final x = await picker.pickImage(
        source: src, imageQuality: 85, maxWidth: 2000);
    files = x == null ? <XFile>[] : [x];
  } else {
    files = await picker.pickMultiImage(imageQuality: 85, maxWidth: 2000);
  }
  final stamp = DateTime.now().microsecondsSinceEpoch;
  final out = <String>[];
  for (var i = 0; i < files.length; i++) {
    final rel = 'photos/$subfolder/${stamp}_$i.jpg';
    final dest = File(p.join(AppDb.I.docsPath, rel));
    await dest.parent.create(recursive: true);
    await File(files[i].path).copy(dest.path);
    out.add(rel);
  }
  return out;
}

Widget photoThumb(String rel, {double size = 64}) => ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.file(AppDb.I.fileOf(rel),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(
              width: size,
              height: size,
              color: Colors.grey.shade300,
              child: const Icon(Icons.broken_image))),
    );

void viewPhoto(BuildContext c, String rel, {String? title}) {
  showDialog(
    context: c,
    builder: (_) => Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (title != null)
          Padding(
              padding: const EdgeInsets.all(12),
              child: Text(title, style: Theme.of(c).textTheme.titleMedium)),
        Flexible(
          child: InteractiveViewer(
              child: Image.file(AppDb.I.fileOf(rel), fit: BoxFit.contain)),
        ),
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close')),
      ]),
    ),
  );
}

// ---- rent status text/colours (shared by the tenant list and ledger) ----

class RentState {
  final String text;
  final Color color;
  RentState(this.text, this.color);
}

RentState rentState(Rec e) {
  final due = parseYmd(e['due_date'] as String);
  final status = e['status'] as String;
  final now = today();
  if (status == 'paid') {
    final pd = parseYmd(e['payment_date'] as String);
    final late = dayDiff(due, pd);
    return RentState(
        late > 0
            ? 'Paid on ${fmtDay(e['payment_date'] as String)} ($late day${late == 1 ? '' : 's'} late)'
            : 'Paid on ${fmtDay(e['payment_date'] as String)}',
        Colors.green.shade700);
  }
  final diff = dayDiff(due, now);
  final prefix = status == 'partial' ? 'Part paid · ' : '';
  if (diff > 0) {
    return RentState('${prefix}Overdue by $diff day${diff == 1 ? '' : 's'}',
        Colors.red.shade700);
  }
  if (diff == 0) return RentState('${prefix}Due today', Colors.orange.shade800);
  return RentState('${prefix}Due in ${-diff} day${diff == -1 ? '' : 's'}',
      status == 'partial' ? Colors.orange.shade800 : Colors.blueGrey);
}

Widget bigPad(Widget w) => Padding(padding: const EdgeInsets.all(16), child: w);

Widget emptyState(String text) => Center(
    child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(text,
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 16))));
