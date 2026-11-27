import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

const apiBase = String.fromEnvironment('API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000/api');
const roles = {
  'assistant': 'Помощник',
  'teacher': 'Преподаватель',
  'programmer': 'Программист',
  'translator': 'Переводчик',
  'consultant': 'Консультант'
};
final api = AssistantApi();

void main() => runApp(const MyAssistantApp());

class MyAssistantApp extends StatelessWidget {
  const MyAssistantApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Мой AI-помощник',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
                seedColor: const Color(0xFF5B5CE2),
                brightness: Brightness.light),
            useMaterial3: true),
        home: const WelcomeScreen(),
      );
}

class AssistantApi {
  final Dio dio = Dio(BaseOptions(
      baseUrl: apiBase,
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 55)));
  String error(Object e) {
    if (e is DioException) {
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.connectionError) {
        return 'Нет связи с сервером. Проверьте интернет и адрес API.';
      }
      if (e.type == DioExceptionType.receiveTimeout) {
        return 'Превышено время ожидания ответа. Запрос сохранён; попробуйте ещё раз.';
      }
      final detail =
          e.response?.data is Map ? e.response?.data['detail'] : null;
      if (detail is String) return detail;
    }
    return 'Не удалось выполнить запрос. Попробуйте ещё раз.';
  }

  Future<List<dynamic>> chats() async =>
      (await dio.get('/chats')).data as List<dynamic>;
  Future<List<dynamic>> messages(String id) async =>
      (await dio.get('/chats/$id/messages')).data as List<dynamic>;
  Future<void> delete(String id) async {
    await dio.delete('/chats/$id');
  }

  Future<Map<String, dynamic>> send(String text, String? id, String role,
      {XFile? image}) async {
    if (image == null) {
      return (await dio.post('/chat',
              data: {'message': text, 'conversationId': id, 'role': role}))
          .data as Map<String, dynamic>;
    }
    final data = FormData.fromMap({
      'message': text.isEmpty ? 'Опиши это изображение' : text,
      'conversationId': id ?? '',
      'role': role,
      'image': await MultipartFile.fromFile(image.path, filename: image.name)
    });
    return (await dio.post('/chat/image', data: data)).data
        as Map<String, dynamic>;
  }
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(28),
            decoration: const BoxDecoration(
                gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFFF5F4FF), Color(0xFFE9EEFF)])),
            child: SafeArea(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  const Spacer(),
                  Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                          color: const Color(0xFF5B5CE2),
                          borderRadius: BorderRadius.circular(22)),
                      child: const Icon(Icons.auto_awesome,
                          color: Colors.white, size: 36)),
                  const SizedBox(height: 28),
                  const Text('Мой AI-помощник',
                      style:
                          TextStyle(fontSize: 34, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 14),
                  const Text(
                      'Задавайте вопросы, изучайте новое, разбирайте изображения и сохраняйте важные диалоги.',
                      style: TextStyle(
                          fontSize: 17, height: 1.5, color: Colors.black87)),
                  const SizedBox(height: 24),
                  const _Feature(
                      icon: Icons.bolt,
                      text: 'Ответы от Claude через защищённый сервер'),
                  const _Feature(
                      icon: Icons.history, text: 'История чатов сохраняется'),
                  const _Feature(
                      icon: Icons.tune,
                      text: 'Выбор роли и анализ изображений'),
                  const Spacer(),
                  SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                          onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const ChatScreen())),
                          icon: const Icon(Icons.chat_bubble_outline),
                          label: const Text('Начать общение'),
                          style: ButtonStyle(
                              padding: WidgetStatePropertyAll(
                                  EdgeInsets.symmetric(vertical: 17))))),
                ]))),
      );
}

class _Feature extends StatelessWidget {
  const _Feature({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(children: [
        Icon(icon, color: const Color(0xFF5B5CE2)),
        const SizedBox(width: 12),
        Expanded(child: Text(text))
      ]));
}

class ChatScreen extends StatefulWidget {
  const ChatScreen(
      {super.key, this.conversationId, this.initialRole = 'assistant'});
  final String? conversationId;
  final String initialRole;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final controller = TextEditingController();
  final scroll = ScrollController();
  final picker = ImagePicker();
  final List<Map<String, dynamic>> items = [];
  String? conversationId;
  String role = 'assistant';
  XFile? pendingImage;
  bool loading = false;
  String? error;
  @override
  void initState() {
    super.initState();
    conversationId = widget.conversationId;
    role = widget.initialRole;
    if (conversationId != null) _load();
  }

  @override
  void dispose() {
    controller.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await api.messages(conversationId!);
      if (mounted) {
        setState(() {
          items.addAll(rows.map((x) => Map<String, dynamic>.from(x)));
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = api.error(e));
    }
  }

  Future<void> _send({bool retry = false}) async {
    final text = controller.text.trim();
    final image = pendingImage;
    if ((text.isEmpty && image == null) || loading) return;
    conversationId ??= 'conv_${DateTime.now().microsecondsSinceEpoch}';
    controller.clear();
    setState(() {
      error = null;
      loading = true;
      if (!retry) {
        items.add({
          'role': 'user',
          'content': text.isEmpty ? 'Опиши это изображение' : text,
          'createdAt': DateTime.now().toIso8601String(),
          'imagePath': image?.path
        });
      }
      pendingImage = null;
    });
    _toBottom();
    try {
      final result = await api.send(text, conversationId, role, image: image);
      if (!mounted) return;
      setState(() {
        conversationId = result['conversationId'] as String;
        items.add({
          'role': 'assistant',
          'content': result['reply'],
          'createdAt': DateTime.now().toIso8601String()
        });
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          error = api.error(e);
          controller.text = text;
          pendingImage = image;
        });
      }
    } finally {
      if (mounted) {
        setState(() => loading = false);
        _toBottom();
      }
    }
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) {
        scroll.animateTo(scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _pickImage() async {
    final x = await picker.pickImage(
        source: ImageSource.gallery, imageQuality: 85, maxWidth: 1600);
    if (x != null && mounted) setState(() => pendingImage = x);
  }

  Future<void> _history() async {
    await Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (_) => HistoryScreen(onOpen: (id, selectedRole) {
                  Navigator.pop(context);
                  Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => ChatScreen(
                              conversationId: id, initialRole: selectedRole)));
                })));
  }

  void _newChat() {
    Navigator.pushReplacement(
        context, MaterialPageRoute(builder: (_) => const ChatScreen()));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: const Text('Мой AI-помощник'),
            leading: IconButton(
                tooltip: 'История',
                icon: const Icon(Icons.menu),
                onPressed: _history),
            actions: [
              PopupMenuButton<String>(
                  tooltip: 'Роль помощника',
                  initialValue: role,
                  onSelected: (v) => setState(() => role = v),
                  itemBuilder: (_) => roles.entries
                      .map((e) =>
                          PopupMenuItem(value: e.key, child: Text(e.value)))
                      .toList(),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Chip(
                          avatar: const Icon(Icons.tune, size: 18),
                          label: Text(roles[role]!)))),
              IconButton(
                  tooltip: 'Новый чат',
                  onPressed: _newChat,
                  icon: const Icon(Icons.add_comment_outlined))
            ]),
        body: Column(children: [
          Expanded(
              child: items.isEmpty
                  ? _empty()
                  : ListView.builder(
                      controller: scroll,
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                      itemCount: items.length + (loading ? 1 : 0),
                      itemBuilder: (context, i) {
                        if (i >= items.length) return const _Typing();
                        return _Bubble(item: items[i]);
                      })),
          if (error != null)
            Material(
                color: Colors.red.shade50,
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(children: [
                      const Icon(Icons.error_outline, color: Colors.red),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(error!,
                              style: const TextStyle(color: Colors.red))),
                      TextButton(
                          onPressed: () => _send(retry: true),
                          child: const Text('Повторить'))
                    ]))),
          if (pendingImage != null)
            Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
                child: Row(children: [
                  Image.file(File(pendingImage!.path),
                      width: 62, height: 62, fit: BoxFit.cover),
                  IconButton(
                      onPressed: () => setState(() => pendingImage = null),
                      icon: const Icon(Icons.close))
                ])),
          _composer()
        ]),
      );
  Widget _empty() => Center(
      child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.auto_awesome, size: 42, color: Color(0xFF5B5CE2)),
            const SizedBox(height: 14),
            Text('Чем могу помочь?',
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            const Text('Напишите вопрос или прикрепите изображение.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black54))
          ])));
  Widget _composer() => SafeArea(
      top: false,
      child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            IconButton(
                tooltip: 'Прикрепить изображение',
                onPressed: _pickImage,
                icon: const Icon(Icons.image_outlined)),
            Expanded(
                child: TextField(
                    controller: controller,
                    minLines: 1,
                    maxLines: 5,
                    textInputAction: TextInputAction.newline,
                    onSubmitted: (_) => _send(),
                    decoration: InputDecoration(
                        hintText: 'Сообщение',
                        filled: true,
                        fillColor: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12)))),
            const SizedBox(width: 8),
            IconButton.filled(
                tooltip: 'Отправить',
                onPressed: loading ? null : _send,
                icon: const Icon(Icons.arrow_upward))
          ])));
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.item});
  final Map<String, dynamic> item;
  @override
  Widget build(BuildContext context) {
    final user = item['role'] == 'user';
    final img = item['imagePath'] as String?;
    final time = DateTime.tryParse(item['createdAt']?.toString() ?? '');
    return Align(
        alignment: user ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * .82),
            child: Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                    color: user
                        ? const Color(0xFF5B5CE2)
                        : Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(18)),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (img != null)
                        ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.file(File(img),
                                height: 160, fit: BoxFit.cover)),
                      SelectableText(item['content']?.toString() ?? '',
                          style: TextStyle(
                              color: user ? Colors.white : null, height: 1.4)),
                      const SizedBox(height: 5),
                      Text(
                          time == null
                              ? ''
                              : DateFormat('HH:mm').format(time.toLocal()),
                          style: TextStyle(
                              color: user ? Colors.white70 : Colors.black45,
                              fontSize: 11))
                    ]))));
  }
}

class _Typing extends StatelessWidget {
  const _Typing();
  @override
  Widget build(BuildContext context) => const Align(
      alignment: Alignment.centerLeft,
      child: Padding(
          padding: EdgeInsets.all(12),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 10),
            Text('AI печатает…')
          ])));
}

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, required this.onOpen});
  final void Function(String, String) onOpen;
  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<dynamic> chats = [];
  bool busy = true;
  String? error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final c = await api.chats();
      if (mounted) setState(() => chats = c);
    } catch (e) {
      if (mounted) setState(() => error = api.error(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _delete(String id) async {
    try {
      await api.delete(id);
      await _load();
    } catch (e) {
      setState(() => error = api.error(e));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('История диалогов'), actions: [
        IconButton(
            tooltip: 'Новый чат',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.add))
      ]),
      body: busy
          ? const Center(child: CircularProgressIndicator())
          : error != null
              ? Center(child: Text(error!))
              : chats.isEmpty
                  ? const Center(child: Text('Сохранённых диалогов пока нет'))
                  : ListView.builder(
                      itemCount: chats.length,
                      itemBuilder: (context, i) {
                        final c = chats[i] as Map<String, dynamic>;
                        final date =
                            DateTime.tryParse(c['updatedAt'] as String);
                        return ListTile(
                            leading: const CircleAvatar(
                                child: Icon(Icons.chat_bubble_outline)),
                            title: Text(c['title'] as String,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(
                                '${roles[c['role']] ?? 'Помощник'} · ${date == null ? '' : DateFormat('dd.MM, HH:mm').format(date.toLocal())}'),
                            onTap: () => widget.onOpen(
                                c['id'] as String, c['role'] as String),
                            trailing: IconButton(
                                tooltip: 'Удалить диалог',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => showDialog(
                                    context: context,
                                    builder: (ctx) => AlertDialog(
                                            title:
                                                const Text('Удалить диалог?'),
                                            content: const Text(
                                                'История этого чата будет удалена.'),
                                            actions: [
                                              TextButton(
                                                  onPressed: () =>
                                                      Navigator.pop(ctx),
                                                  child: const Text('Отмена')),
                                              FilledButton(
                                                  onPressed: () {
                                                    Navigator.pop(ctx);
                                                    _delete(c['id'] as String);
                                                  },
                                                  child: const Text('Удалить'))
                                            ]))));
                      }));
}
