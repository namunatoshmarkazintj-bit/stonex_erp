import 'package:flutter/material.dart';

/// Bekor qilish sababini so'raydigan oyna. Sabab yozilmasa (kamida 3 belgi) tasdiqlab bo'lmaydi.
/// Tasdiqlansa sabab matnini, aks holda null qaytaradi.
Future<String?> askCancelReason(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Ha, bekor qilish',
}) {
  final ctrl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final ok = ctrl.text.trim().length >= 3;
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              const Icon(Icons.cancel_outlined, color: Color(0xFFEF4444), size: 22),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17))),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(message, style: const TextStyle(height: 1.4)),
                const SizedBox(height: 14),
                TextField(
                  controller: ctrl,
                  autofocus: true,
                  maxLength: 200,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Bekor qilish sababi (majburiy)',
                    hintText: 'Masalan: mijoz voz kechdi, xato kiritilgan...',
                    prefixIcon: Icon(Icons.edit_note_rounded),
                  ),
                  onChanged: (_) => setS(() {}),
                ),
                if (!ok)
                  const Text(
                    'Sabab yozilmasa bekor qilib bo‘lmaydi',
                    style: TextStyle(color: Color(0xFFEF4444), fontSize: 12, fontWeight: FontWeight.w600),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Yo‘q')),
            FilledButton(
              onPressed: ok ? () => Navigator.pop(ctx, ctrl.text.trim()) : null,
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFEF4444), foregroundColor: Colors.white),
              child: Text(confirmLabel, style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        );
      },
    ),
  );
}
