import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/api_client.dart';
import '../data/app_updater.dart';
import '../data/voice_service.dart';
import 'namuna_ai_automation.dart';
import 'namuna_ai_enterprise.dart';
import 'namuna_ai_history.dart';
import 'namuna_ai_panel.dart';
import '../data/repository_factory.dart';

/// Rejani tasdiqlash (confirm=true) yoki bekor qilish: server javobi {status, message, ...}.
typedef ResolveAiAction = Future<Map<String, dynamic>> Function(
    int actionId, bool confirm);

typedef AskNamunaAi = Future<Map<String, dynamic>> Function(
    String question, String? previous);

class _Message {
  _Message.user(this.text)
      : isUser = true,
        isError = false,
        data = const {};
  _Message.ai(this.data)
      : isUser = false,
        isError = false,
        text = data['answer'] as String? ?? '';
  _Message.error(this.text)
      : isUser = false,
        isError = true,
        data = const {};

  final String text;
  final bool isUser;
  final bool isError;
  final Map<String, dynamic> data;

  String? get section => data['section'] as String?;
  String? get sectionLabel => data['section_label'] as String?;
  List<Map<String, dynamic>> get rows =>
      ((data['rows'] as List?) ?? const []).cast<Map<String, dynamic>>();
  List<String> get suggestions =>
      ((data['suggestions'] as List?) ?? const []).cast<String>();
}

/// Namuna AI: admin savoliga dastur ma'lumotlaridan javob beradi va oynalarni ochadi.
class NamunaAiScreen extends StatefulWidget {
  const NamunaAiScreen(
      {super.key,
      required this.userId,
      required this.onOpen,
      this.ask,
      this.resolveAction});

  final int userId;

  /// Bo'limni ochadi ('debts', 'stock' ...). Bunday bo'lim bo'lmasa `false`.
  final bool Function(String section) onOpen;
  final AskNamunaAi? ask;
  final ResolveAiAction? resolveAction;

  @override
  State<NamunaAiScreen> createState() => _NamunaAiScreenState();
}

class _NamunaAiScreenState extends State<NamunaAiScreen> {
  // Boshqa oynaga o'tib qaytganda suhbat saqlanib turadi (faqat xotirada)
  static final Map<int, List<_Message>> _history = {};
  // «Javob noto'g'ri» deb belgilangan savollar (qayta bosilmasin)
  static final Set<int> _markedWrong = {};
  // Tasdiqlangan / bekor qilingan rejalar (tugmalar qayta bosilmasin)
  static final Map<int, String> _resolved = {};
  // «Yaxshi javob» deb baholanganlar
  static final Set<int> _ratedGood = {};
  // Suhbat identifikatori: server shu bo'yicha oldingi so'rovni eslaydi («endi faqat 1-sortlarini»)
  static final Map<int, String> _conversation = {};

  String get _conversationId => _conversation.putIfAbsent(
      widget.userId, () => 'c${DateTime.now().microsecondsSinceEpoch}');

  static const _starters = [
    'Umumiy hisobot',
    'Bugungi savdo qancha?',
    'Shu oydagi foyda',
    'Kim eng ko‘p qarzdor?',
    'Qaysi tovar kam qoldi?',
    'Eng ko‘p sotilgan mahsulotlar',
    'Eng yaxshi mijozlar',
    'Omborni och',
  ];

  static final Map<int, List<Map<String, dynamic>>> _savedSessions = {};

  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  bool _busy = false;
  bool _ttsEnabled = false;
  bool _historyOpen = false; // Doim yopiq tursin, faqat admin ochganda ochiladi
  Uint8List? _pendingImageBytes;
  String? _pendingImageName;

  List<_Message> get _messages => _history.putIfAbsent(widget.userId, () => []);
  List<Map<String, dynamic>> get _sessions =>
      _savedSessions.putIfAbsent(widget.userId, () => []);

  @override
  void initState() {
    super.initState();
    _scrollDown(animate: false);
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _askServer(
      String question, String? previous) async {
    final res = await appApiClient.post('/ai/ask', body: {
      'question': question,
      'previous': previous,
      'conversation_id': _conversationId
    });
    return Map<String, dynamic>.from(res as Map);
  }

  void _scrollDown({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      animate
          ? _scroll.animateTo(end,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut)
          : _scroll.jumpTo(end);
    });
  }

  /// Davr aytilgan oxirgi tushunilgan savol: «o'tgan oychi?» shunga bog'lanadi.
  String? get _previousQuestion {
    final list = _messages;
    for (var i = list.length - 1; i > 0; i--) {
      if (list[i].data['understood'] == true &&
          list[i].data['navigate'] != true &&
          list[i - 1].isUser &&
          !list[i - 1].text.trim().endsWith('chi?')) {
        return list[i - 1].text;
      }
    }
    return null;
  }

  Future<void> _send(String raw) async {
    final question = raw.trim();
    if (_pendingImageBytes != null) {
      await _sendVision(question);
      return;
    }
    if (question.isEmpty || _busy) return;
    final messages = _messages;
    final previous = _previousQuestion;
    _input.clear();
    setState(() {
      _busy = true;
      messages.add(_Message.user(question));
    });
    _scrollDown();

    _Message reply;
    if (_isUpdateCommand(question)) {
      // «Dasturni yangila»: serverga emas, shu qurilmada bajariladi
      final text = await AppUpdater.instance.checkManually(context);
      reply = _Message.ai({'answer': text, 'understood': true});
      messages.add(reply);
      if (mounted) setState(() => _busy = false);
      _scrollDown();
      return;
    }
    try {
      reply = _Message.ai(await (widget.ask ?? _askServer)(question, previous));
    } on ApiException catch (e) {
      reply = _Message.error(e.status == 404
          ? 'Server hali yangilanmagan. Birozdan keyin qayta urinib ko‘ring.'
          : e.message);
    } catch (_) {
      reply = _Message.error('Javob olib bo‘lmadi. Internetni tekshiring.');
    }
    messages.add(reply);
    if (!mounted) return;
    setState(() => _busy = false);
    _scrollDown();
    if (_ttsEnabled && !reply.isError) {
      VoiceService.speak((reply.data['voice_text'] as String?) ?? reply.text);
    }
    if (reply.data['navigate'] == true && reply.section != null) {
      _open(reply.section!);
    } else {
      _focus.requestFocus();
    }
  }

  /// Yangi suhbat: joriy suhbatni tarixga saqlab, yangi toza suhbat ochadi.
  void _newConversation() {
    if (_messages.isNotEmpty) {
      final firstUser = _messages.firstWhere((m) => m.isUser,
          orElse: () => _messages.first);
      _sessions.insert(0, {
        'id': _conversationId,
        'title': firstUser.text.replaceAll('\n', ' '),
        'time': DateTime.now(),
        'messages': List<_Message>.from(_messages),
      });
      if (_sessions.length > 30) _sessions.removeLast();
    }
    final old = _conversation.remove(widget.userId);
    setState(_messages.clear);
    if (old != null && widget.ask == null) {
      appApiClient
          .post(
              '/ai/context/reset?conversation_id=${Uri.encodeQueryComponent(old)}')
          .catchError((_) => null);
    }
    _focus.requestFocus();
  }

  void _restoreSession(Map<String, dynamic> session) {
    setState(() {
      _messages
        ..clear()
        ..addAll((session['messages'] as List).cast<_Message>());
      _conversation[widget.userId] = session['id'] as String;
      _historyOpen = false;
    });
    _scrollDown(animate: false);
  }

  Future<void> _rateGood(int logId) async {
    try {
      await appApiClient
          .post('/ai/log/$logId/feedback', body: {'wrong': false, 'rating': 1});
      if (mounted) setState(() => _ratedGood.add(logId));
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  static bool _isUpdateCommand(String q) {
    final t = q.toLowerCase().replaceAll(RegExp(r"[‘’ʻʼ'`]"), '');
    return RegExp(
            r'(dastur|ilova|programma|versiya).*(yangila|yangilan|update)|(yangila|update).*(dastur|ilova|programma)|yangi versiya|^update')
        .hasMatch(t);
  }

  Future<void> _pickImageForVision() async {
    final res = await FilePicker.pickFile(
      dialogTitle: 'Rasm yoki hujjat tanlang (Visual AI)',
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
    );
    if (res == null) return;
    final bytes = await res.xFile.readAsBytes();
    if (!mounted) return;
    setState(() {
      _pendingImageBytes = bytes;
      _pendingImageName = res.name;
    });
    _focus.requestFocus();
  }

  Future<void> _sendVision(String question) async {
    final bytes = _pendingImageBytes;
    final name = _pendingImageName ?? 'rasm.png';
    if (bytes == null || _busy) return;
    final qText = question.isEmpty ? 'Rasmni tahlil qil: $name' : question;
    _input.clear();
    setState(() {
      _busy = true;
      _pendingImageBytes = null;
      _pendingImageName = null;
      _messages.add(_Message.user('🖼 $name${question.isEmpty ? '' : '\n$question'}'));
    });
    _scrollDown();

    _Message reply;
    try {
      final res = await appApiClient.uploadFile(
        '/ai/vision',
        bytes,
        name,
        fields: {'question': qText},
      );
      reply = _Message.ai(Map<String, dynamic>.from(res as Map));
    } on ApiException catch (e) {
      reply = _Message.error(e.message);
    } catch (_) {
      reply = _Message.error('Rasm tahlilida xatolik yuz berdi.');
    }
    _messages.add(reply);
    if (!mounted) return;
    setState(() => _busy = false);
    _scrollDown();
    if (_ttsEnabled && !reply.isError) {
      VoiceService.speak(reply.text);
    }
  }

  Future<void> _openVoiceDialog() async {
    if (_busy) return;
    final ctrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ovozli yordamchi (O‘zbekcha)'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Audio fayl yuklang yoki Windows diktovka (Win+H) / matn orqali buyruq bering:',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Masalan: Bugungi tushumni ayt',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (v) {
                  Navigator.pop(ctx);
                  _sendVoice(transcript: v);
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              final picked = await FilePicker.pickFile(
                dialogTitle: 'Ovozli yozuv tanlang',
                type: FileType.custom,
                allowedExtensions: ['wav', 'mp3', 'm4a', 'ogg', 'webm'],
              );
              if (picked == null) return;
              final bytes = await picked.xFile.readAsBytes();
              if (ctx.mounted) Navigator.pop(ctx);
              await _sendVoice(audioBytes: bytes, filename: picked.name);
            },
            icon: const Icon(Icons.audio_file_rounded),
            label: const Text('Audio yuklash'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Bekor'),
          ),
          FilledButton.icon(
            onPressed: () {
              final v = ctrl.text.trim();
              Navigator.pop(ctx);
              if (v.isNotEmpty) _sendVoice(transcript: v);
            },
            icon: const Icon(Icons.mic_rounded),
            label: const Text('Yuborish'),
          ),
        ],
      ),
    );
  }

  Future<void> _sendVoice(
      {String? transcript, List<int>? audioBytes, String filename = 'voice.wav'}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _messages.add(_Message.user(
          '🎙 ${transcript?.isNotEmpty == true ? transcript : filename}'));
    });
    _scrollDown();

    _Message reply;
    try {
      Map<String, dynamic> data;
      if (audioBytes != null) {
        final res = await appApiClient.uploadFile(
          '/ai/voice',
          audioBytes,
          filename,
          fields: {'conversation_id': _conversationId},
        );
        data = Map<String, dynamic>.from(res as Map);
      } else {
        final res = await appApiClient.uploadFile(
          '/ai/voice',
          const [],
          'text.txt',
          fields: {
            'transcript': transcript ?? '',
            'conversation_id': _conversationId,
          },
        );
        data = Map<String, dynamic>.from(res as Map);
      }
      reply = _Message.ai(data);
    } on ApiException catch (e) {
      reply = _Message.error(e.message);
    } catch (_) {
      reply = _Message.error('Ovozli buyruqda xatolik yuz berdi.');
    }
    _messages.add(reply);
    if (!mounted) return;
    setState(() => _busy = false);
    _scrollDown();
    if (!reply.isError) {
      final spoken = (reply.data['voice_text'] as String?) ?? reply.text;
      VoiceService.speak(spoken);
      if (reply.data['navigate'] == true && reply.section != null) {
        _open(reply.section!);
      }
    }
  }

  Future<void> _pickDocumentForAnalysis() async {
    final res = await FilePicker.pickFile(
      dialogTitle: 'Hujjat tanlang (PDF, Excel, Word, CSV, TXT)',
      type: FileType.custom,
      allowedExtensions: ['pdf', 'xlsx', 'docx', 'csv', 'txt'],
    );
    if (res == null) return;
    final bytes = await res.xFile.readAsBytes();
    if (!mounted) return;
    setState(() {
      _busy = true;
      _messages.add(_Message.user('📄 ${res.name}'));
    });
    _scrollDown();

    _Message reply;
    try {
      final data = await appApiClient.uploadFile(
        '/ai/enterprise/documents/analyze',
        bytes,
        res.name,
        fields: {'question': 'Hujjatni tahlil qil'},
      );
      final map = Map<String, dynamic>.from(data as Map);
      reply = _Message.ai({
        'answer': map['summary'] ?? 'Hujjat tahlil qilindi.',
        'understood': true,
      });
    } on ApiException catch (e) {
      reply = _Message.error(e.message);
    } catch (_) {
      reply = _Message.error('Hujjat tahlilida xatolik yuz berdi.');
    }
    _messages.add(reply);
    if (!mounted) return;
    setState(() => _busy = false);
    _scrollDown();
  }

  void _open(String section) {
    if (widget.onOpen(section)) return;
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bu bo‘lim sizning menyuingizda yo‘q.')));
  }

  @override
  Widget build(BuildContext context) {
    final messages = _messages;
    final narrow = MediaQuery.of(context).size.width < 720;
    final mainArea = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _newConversation,
                      icon: const Icon(Icons.add_comment_outlined, size: 16),
                      label: const Text('Yangi suhbat'),
                    ),
                    Tooltip(
                      message: 'Savollar tarixi',
                      child: OutlinedButton.icon(
                        onPressed: () =>
                            setState(() => _historyOpen = !_historyOpen),
                        icon: Icon(
                          _historyOpen
                              ? Icons.close_rounded
                              : Icons.history_rounded,
                          size: 16,
                        ),
                        label: const Text('Suhbatlar tarixi'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: messages.isEmpty
                  ? _buildEmpty(context)
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      itemCount: messages.length + (_busy ? 1 : 0),
                      itemBuilder: (context, i) => i == messages.length
                          ? _buildTyping(context)
                          : _buildMessage(context, messages[i],
                              last: i == messages.length - 1),
                    ),
            ),
            _buildInput(context),
          ],
        ),
      ),
    );
    if (narrow) {
      return Stack(
        children: [
          mainArea,
          if (_historyOpen)
            Positioned.fill(
              child: GestureDetector(
                onTap: () => setState(() => _historyOpen = false),
                child: Container(
                  color: Colors.black26,
                  alignment: Alignment.centerRight,
                  child: GestureDetector(
                    onTap: () {},
                    child: _buildHistorySidebar(context),
                  ),
                ),
              ),
            ),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: mainArea),
        if (_historyOpen) _buildHistorySidebar(context),
      ],
    );
  }

  Widget _buildHistorySidebar(BuildContext context) {
    final sessions = _sessions;
    return Container(
      width: 270,
      decoration: BoxDecoration(
        color: context.cardColor,
        border: Border(left: BorderSide(color: context.borderColor)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Suhbatlar tarixi',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: context.inkColor,
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Yopish',
                  onPressed: () => setState(() => _historyOpen = false),
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: sessions.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'Saqlangan suhbatlar yo‘q.\n«Yangi suhbat» bosilganda joriy suhbat shu yerda saqlanadi.',
                        textAlign: TextAlign.center,
                        style:
                            TextStyle(fontSize: 12.5, color: context.mutedColor),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(8),
                    itemCount: sessions.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 4),
                    itemBuilder: (_, i) {
                      final s = sessions[i];
                      final dt = s['time'] as DateTime;
                      final hh = dt.hour.toString().padLeft(2, '0');
                      final mm = dt.minute.toString().padLeft(2, '0');
                      return ListTile(
                        dense: true,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                        leading: const Icon(Icons.chat_bubble_outline_rounded,
                            size: 16),
                        title: Text(
                          '${s['title']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: context.inkColor),
                        ),
                        subtitle: Text('$hh:$mm',
                            style: TextStyle(
                                fontSize: 11, color: context.mutedColor)),
                        onTap: () => _restoreSession(s),
                      );
                    },
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(10),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => NamunaAiHistoryDialog.show(context),
                icon: const Icon(Icons.storage_rounded, size: 16),
                label: const Text('Barcha savollar (Server)'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Icon(Icons.psychology_alt_rounded,
                size: 48, color: context.inkColor),
            const SizedBox(height: 12),
            Text('Nimani bilmoqchisiz?',
                style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: context.inkColor)),
            const SizedBox(height: 6),
            Text(
              'Savdo, foyda, qarz, ombor, mijoz va xodimlar haqida so‘rang. '
              'Davr aytmasangiz, dastur ishga tushganidan beri hisoblanadi.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: context.mutedColor),
            ),
            const SizedBox(height: 20),
            _buildChips(context, _starters, center: true),
          ],
        ),
      ),
    );
  }

  Widget _buildChips(BuildContext context, List<String> items,
      {bool center = false}) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: center ? WrapAlignment.center : WrapAlignment.start,
      children: [
        for (final s in items)
          ActionChip(
            label: Text(s),
            labelStyle: TextStyle(fontSize: 12.5, color: context.inkColor),
            backgroundColor: context.cardColor,
            side: BorderSide(color: context.borderColor),
            onPressed: _busy ? null : () => _send(s),
          ),
      ],
    );
  }

  Widget _buildTyping(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
                strokeWidth: 2.2, color: context.inkColor),
          ),
        ),
      );

  Widget _buildMessage(BuildContext context, _Message msg,
      {required bool last}) {
    if (msg.isUser) {
      final bg = Theme.of(context).colorScheme.primary;
      final fg = ThemeData.estimateBrightnessForColor(bg) == Brightness.dark
          ? Colors.white
          : AppColors.ink;
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(left: 48, bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration:
              BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
          child: Text(msg.text, style: TextStyle(color: fg, fontSize: 14)),
        ),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        constraints: const BoxConstraints(maxWidth: 640),
        decoration: BoxDecoration(
          color: context.cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
              color: msg.isError ? AppColors.danger : context.borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              msg.text,
              style: TextStyle(
                  fontSize: 14.5,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                  color: msg.isError ? AppColors.danger : context.inkColor),
            ),
            if (msg.rows.isNotEmpty) const SizedBox(height: 8),
            for (final r in msg.rows) _buildRow(context, r),
            if (msg.data['chart'] is Map)
              _buildChartCard(
                context,
                Map<String, dynamic>.from(msg.data['chart'] as Map),
              ),
            if (msg.section != null && msg.sectionLabel != null) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => _open(msg.section!),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: Text('${msg.sectionLabel} oynasini ochish'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: context.inkColor,
                  side: BorderSide(color: context.borderColor),
                ),
              ),
            ],
            if (msg.data['action'] is Map) _buildActionCard(context, msg),
            if (msg.data['log_id'] is int) ...[
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
                child: _markedWrong.contains(msg.data['log_id'])
                    ? Text('Noto‘g‘ri deb belgilandi, tahlil qilinadi',
                        style: TextStyle(
                            fontSize: 11.5, color: context.mutedColor))
                    : _ratedGood.contains(msg.data['log_id'])
                        ? Text('Rahmat, baholandi',
                            style: TextStyle(
                                fontSize: 11.5, color: context.mutedColor))
                        : Wrap(children: [
                            TextButton.icon(
                              onPressed: () =>
                                  _rateGood(msg.data['log_id'] as int),
                              icon: const Icon(Icons.thumb_up_alt_outlined,
                                  size: 15),
                              label: const Text('Yaxshi javob',
                                  style: TextStyle(fontSize: 12)),
                              style: TextButton.styleFrom(
                                  foregroundColor: context.mutedColor,
                                  visualDensity: VisualDensity.compact),
                            ),
                            TextButton.icon(
                              onPressed: () async {
                                final id = msg.data['log_id'] as int;
                                if (await markAiAnswerWrong(context, id) &&
                                    mounted) {
                                  setState(() => _markedWrong.add(id));
                                }
                              },
                              icon: const Icon(Icons.thumb_down_alt_outlined,
                                  size: 15),
                              label: const Text('Javob noto‘g‘ri',
                                  style: TextStyle(fontSize: 12)),
                              style: TextButton.styleFrom(
                                  foregroundColor: context.mutedColor,
                                  visualDensity: VisualDensity.compact),
                            ),
                          ]),
              ),
            ],
            if (last && msg.suggestions.isNotEmpty) ...[
              const SizedBox(height: 12),
              _buildChips(context, msg.suggestions),
            ],
          ],
        ),
      ),
    );
  }

  Future<Map<String, dynamic>> _resolveOnServer(int id, bool confirm) async {
    final res = await appApiClient
        .post('/ai/actions/$id/${confirm ? 'confirm' : 'cancel'}');
    return Map<String, dynamic>.from(res as Map);
  }

  Future<void> _resolve(int id, bool confirm) async {
    setState(() => _resolved[id] = 'busy');
    _Message reply;
    try {
      final out = await (widget.resolveAction ?? _resolveOnServer)(id, confirm);
      final status = '${out['status']}';
      _resolved[id] = status;
      final text = '${out['message'] ?? status}';
      reply = status == 'failed'
          ? _Message.error(text)
          : _Message.ai({'answer': text, 'understood': true});
    } on ApiException catch (e) {
      _resolved.remove(id);
      reply = _Message.error('Bajarilmadi: ${e.message}');
    } catch (_) {
      _resolved.remove(id);
      reply = _Message.error('Bajarilmadi: serverga ulanib bo‘lmadi.');
    }
    if (!mounted) return;
    setState(() => _messages.add(reply));
    _scrollDown();
  }

  Widget _buildChartCard(BuildContext context, Map<String, dynamic> chart) {
    final title = (chart['title'] ?? 'Grafik').toString();
    final unit = (chart['unit'] ?? '').toString();
    final rawSeries = (chart['series'] as List?) ?? const [];
    if (rawSeries.isEmpty) return const SizedBox.shrink();
    final items = rawSeries
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    double maxVal = 0;
    for (final it in items) {
      final v = (it['value'] as num?)?.toDouble().abs() ?? 0;
      if (v > maxVal) maxVal = v;
    }
    if (maxVal <= 0) maxVal = 1;

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.isDark
            ? const Color(0xFF161B22)
            : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.bar_chart_rounded,
                  size: 16, color: Color(0xFF10B981)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: context.inkColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final it in items) ...[
            Builder(builder: (_) {
              final lbl = (it['label'] ?? '').toString();
              final val = (it['value'] as num?)?.toDouble() ?? 0;
              final isForecast = it['is_forecast'] == true;
              final frac = (val.abs() / maxVal).clamp(0.0, 1.0);
              final valStr = unit == 'so‘m'
                  ? money(val)
                  : '${val.toStringAsFixed(val == val.roundToDouble() ? 0 : 1)} $unit';
              return Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            lbl,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: isForecast
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              color: context.inkColor,
                            ),
                          ),
                        ),
                        Text(
                          valStr,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: isForecast
                                ? const Color(0xFFF59E0B)
                                : const Color(0xFF10B981),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: frac,
                        minHeight: 7,
                        backgroundColor: context.borderColor,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          isForecast
                              ? const Color(0xFFF59E0B)
                              : const Color(0xFF10B981),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _buildActionCard(BuildContext context, _Message msg) {
    final a = Map<String, dynamic>.from(msg.data['action'] as Map);
    final id = a['id'] as int;
    final state = _resolved[id];
    final destructive = a['kind'] == 'destructive';
    if (state != null && state != 'busy') {
      final label = switch (state) {
        'executed' => 'Bajarildi',
        'cancelled' => 'Bekor qilindi',
        'failed' => 'Bajarilmadi',
        _ => state,
      };
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text('Holati: $label',
            style: TextStyle(fontSize: 12.5, color: context.mutedColor)),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            onPressed: state == 'busy' ? null : () => _resolve(id, true),
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: AppColors.danger,
                    foregroundColor: Colors.white)
                : null,
            icon: Icon(
                destructive ? Icons.warning_amber_rounded : Icons.check_rounded,
                size: 18),
            label: Text(destructive ? 'Ha, bekor qilinsin' : 'Tasdiqlash'),
          ),
          OutlinedButton(
            onPressed: state == 'busy' ? null : () => _resolve(id, false),
            style: OutlinedButton.styleFrom(
              foregroundColor: context.inkColor,
              side: BorderSide(color: context.borderColor),
            ),
            child: Text(destructive ? 'Yo‘q, kerak emas' : 'Bekor qilish'),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(BuildContext context, Map<String, dynamic> r) {
    final note = r['note'] as String?;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.borderColor))),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${r['label']}',
                    style: TextStyle(fontSize: 13.5, color: context.inkColor)),
                if (note != null && note.isNotEmpty)
                  Text(note,
                      style:
                          TextStyle(fontSize: 12, color: context.mutedColor)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: Text('${r['value']}',
                textAlign: TextAlign.right,
                style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: context.inkColor)),
          ),
        ],
      ),
    );
  }

  Widget _buildInput(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_pendingImageName != null)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: context.cardColor,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: context.borderColor),
              ),
              child: Row(
                children: [
                  const Icon(Icons.image_rounded,
                      size: 18, color: Color(0xFF10B981)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Tanlangan rasm: $_pendingImageName (savol yozib yuboring)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: context.inkColor),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => setState(() {
                      _pendingImageBytes = null;
                      _pendingImageName = null;
                    }),
                  ),
                ],
              ),
            ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  focusNode: _focus,
                  maxLength: 300,
                  textInputAction: TextInputAction.send,
                  onSubmitted: _send,
                  style: TextStyle(fontSize: 14, color: context.inkColor),
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: _pendingImageName != null
                        ? 'Rasm bo‘yicha savol yozing (masalan: Omborda bormi?)'
                        : 'Savol yozing, masalan: Valining qarzi qancha?',
                    filled: true,
                    fillColor: context.cardColor,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              PopupMenuButton<String>(
                tooltip: 'Qo‘shimcha ma’lumot va vositalar',
                enabled: !_busy,
                icon: Icon(Icons.add_circle_outline_rounded,
                    color: context.inkColor, size: 26),
                onSelected: (v) {
                  switch (v) {
                    case 'image':
                      _pickImageForVision();
                      break;
                    case 'doc':
                      _pickDocumentForAnalysis();
                      break;
                    case 'voice':
                      _openVoiceDialog();
                      break;
                    case 'tts':
                      setState(() => _ttsEnabled = !_ttsEnabled);
                      if (!_ttsEnabled) VoiceService.stop();
                      break;
                    case 'panel':
                      NamunaAiPanelDialog.show(context);
                      break;
                    case 'automation':
                      NamunaAiAutomationDialog.show(context);
                      break;
                    case 'enterprise':
                      NamunaAiEnterpriseDialog.show(context);
                      break;
                    case 'server_history':
                      NamunaAiHistoryDialog.show(context);
                      break;
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'image',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.image_search_rounded),
                      title: Text('Rasm yuklash (Visual AI)'),
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'doc',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.upload_file_rounded),
                      title: Text('Hujjat yuklash (PDF, Excel, Word)'),
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'voice',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.mic_rounded),
                      title: Text('Ovozli buyruq'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'tts',
                    child: ListTile(
                      dense: true,
                      leading: Icon(_ttsEnabled
                          ? Icons.volume_up_rounded
                          : Icons.volume_off_rounded),
                      title: Text(_ttsEnabled
                          ? 'Ovozli javobni o‘chirish'
                          : 'Ovozli javobni yoqish'),
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: 'panel',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.insights_rounded),
                      title: Text('AI boshqaruv paneli'),
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'automation',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.smart_toy_rounded),
                      title: Text('Avtonom agent va vazifalar'),
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'enterprise',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.hub_rounded),
                      title: Text('Enterprise AI (Multi-Agent)'),
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'server_history',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.storage_rounded),
                      title: Text('Server savollar tarixi'),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 4),
              IconButton.filled(
                tooltip: 'Yuborish',
                onPressed: _busy ? null : () => _send(_input.text),
                icon: const Icon(Icons.arrow_upward_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
