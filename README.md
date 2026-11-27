# «Мой AI-помощник»

Учебная реализация задания SRSP-12: Flutter-клиент, отдельный FastAPI-сервер, вызовы Claude через Anthropic API, история диалогов в SQLite, роли помощника, голосовой ввод и вопросы по изображениям.

## Архитектура

```text
Flutter (Dart) ──HTTP──> FastAPI ──Anthropic API
                            │
                            └── SQLite (чаты и текст сообщений)
```

Ключ Anthropic находится только в `backend/.env` и не попадает в приложение. Сервер сохраняет сообщения в SQLite и передаёт последние 20 сообщений выбранной беседы модели. Изображение передаётся только для текущего запроса и не сохраняется в базе. Встроенное ограничение частоты защищает учебный сервер от случайного шквала запросов.

## Запуск backend

Нужен Python 3.9 или новее. В терминале:

```bash
cd assistant/backend
python -m venv .venv
source .venv/bin/activate        # Windows: .venv\Scripts\activate
pip install -r requirements.txt
cp .env.example .env
```

В `backend/.env` укажите свой ключ Anthropic в `ANTHROPIC_API_KEY`. При необходимости поменяйте `ANTHROPIC_MODEL` (по умолчанию `claude-haiku-4-5-20251001`). Затем запустите:

```bash
uvicorn main:app --reload --host 0.0.0.0 --port 8000
```

Проверка сервера: `http://localhost:8000/health`. Автоматическая документация API: `http://localhost:8000/docs`. База `assistant.db` появится автоматически в каталоге backend.

## Запуск Flutter

Нужны Flutter SDK и Android Studio/Xcode для выбранного устройства. Платформенные шаблоны Android, iOS, macOS, Windows, Linux и Web уже включены. В терминале:

```bash
cd assistant/mobile
flutter pub get
```

Запустите эмулятор Android и выполните:

```bash
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000/api
```

Для iOS Simulator используйте `http://127.0.0.1:8000/api`. На физическом телефоне укажите LAN-IP компьютера, например `http://192.168.1.20:8000/api`; телефон и компьютер должны быть в одной сети. Не используйте `localhost` на телефоне: он указывает на сам телефон.

`speech_to_text` запрашивает доступ к микрофону и распознаванию речи средствами ОС. Если сгенерированные платформенные шаблоны не добавили описания разрешений, для iOS добавьте в `ios/Runner/Info.plist` ключи `NSSpeechRecognitionUsageDescription` и `NSMicrophoneUsageDescription`, а для Android — `android.permission.RECORD_AUDIO` в `AndroidManifest.xml`. Для локального HTTP тестирования на Android разрешите cleartext-трафик в debug-конфигурации. В production используйте HTTPS.

## Что реализовано из задания

- Экран приветствия, новый чат, экран беседы и экран истории.
- Сообщения с временными отметками, индикатор ожидания, прокрутка, блокировка повторной отправки во время запроса.
- Серверный POST `/api/chat`, проверка данных, ответы и понятные ошибки, логирование и ограничение запросов.
- Сохранение истории бесед и удаление чата в SQLite; загрузка старой беседы.
- System Prompt и контекст беседы; Anthropic API вызывается только backend.
- Состояния пустого экрана, загрузки, успешного ответа, ошибки сети и тайм-аута; можно повторить неудачную отправку.
- Дополнительные функции Advanced Level: диктовка, анализ изображений, выбор роли AI (помощник, преподаватель, программист, переводчик, консультант).

## API

- `GET /health` — проверка сервера.
- `POST /api/chat` JSON: `{"message":"Что такое Flutter?","conversationId":null,"role":"teacher"}`.
- `POST /api/chat/image` multipart: `message`, `conversationId`, `role`, `image`.
- `GET /api/chats` — список диалогов; `GET /api/chats/{id}/messages` — их сообщения.
- `DELETE /api/chats/{id}` — удалить диалог и сообщения.

## Проверки

```bash
cd assistant/mobile
flutter analyze
flutter test
cd ../backend
.venv/bin/pytest -q      # Windows: .venv\Scripts\pytest -q
```

API-тесты подменяют ответ Claude, чтобы проверять хранение чатов, удаление, повтор запроса и приём изображений без ключа и сетевых вызовов к Anthropic.

## Учебные/production ограничения

Этот вариант — запускаемый учебный прототип. Rate limit хранится в памяти процесса, а не в общем хранилище; SQLite и список запросов не разделяются несколькими инстансами. Нет пользовательской аутентификации, поэтому его следует запускать в доверенной учебной среде и не публиковать сервер в интернет без авторизации и HTTPS. Передача изображения ограничена 8 МБ. Ответы вызываются без streaming; приложение показывает индикатор до получения полного ответа.
