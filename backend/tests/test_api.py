from fastapi.testclient import TestClient

import main


def test_chat_creates_and_persists_conversation(tmp_path, monkeypatch):
    monkeypatch.setattr(main, "DB_PATH", tmp_path / "test.db")
    monkeypatch.setattr(main, "ask_anthropic", lambda cid, role, image_data_url=None: "Flutter — UI-фреймворк.")
    with TestClient(main.app) as client:
        response = client.post("/api/chat", json={"message": "Что такое Flutter?", "role": "teacher"})
        assert response.status_code == 200
        payload = response.json()
        assert payload["success"] is True
        assert payload["reply"] == "Flutter — UI-фреймворк."
        chat_id = payload["conversationId"]
        assert client.get("/api/chats").json()[0]["role"] == "teacher"
        messages = client.get(f"/api/chats/{chat_id}/messages").json()
        assert [item["role"] for item in messages] == ["user", "assistant"]


def test_invalid_empty_message_is_rejected(tmp_path, monkeypatch):
    monkeypatch.setattr(main, "DB_PATH", tmp_path / "test.db")
    with TestClient(main.app) as client:
        response = client.post("/api/chat", json={"message": "   "})
        assert response.status_code == 422


def test_delete_removes_conversation(tmp_path, monkeypatch):
    monkeypatch.setattr(main, "DB_PATH", tmp_path / "test.db")
    monkeypatch.setattr(main, "ask_anthropic", lambda cid, role, image_data_url=None: "Ответ")
    with TestClient(main.app) as client:
        chat_id = client.post("/api/chat", json={"message": "Привет"}).json()["conversationId"]
        assert client.delete(f"/api/chats/{chat_id}").json() == {"success": True}
        assert client.get("/api/chats").json() == []
        assert client.get(f"/api/chats/{chat_id}/messages").status_code == 404


def test_image_request_validates_and_forwards_image(tmp_path, monkeypatch):
    monkeypatch.setattr(main, "DB_PATH", tmp_path / "test.db")
    seen = {}

    def fake_ai(cid, role, image_data_url=None):
        seen["image"] = image_data_url
        return "На изображении кот."

    monkeypatch.setattr(main, "ask_anthropic", fake_ai)
    with TestClient(main.app) as client:
        response = client.post(
            "/api/chat/image",
            data={"message": "Что на фото?", "role": "assistant"},
            files={"image": ("cat.png", b"fake-png-data", "image/png")},
        )
        assert response.status_code == 200
        assert response.json()["reply"] == "На изображении кот."
        assert seen["image"].startswith("data:image/png;base64,")


def test_image_request_rejects_non_image(tmp_path, monkeypatch):
    monkeypatch.setattr(main, "DB_PATH", tmp_path / "test.db")
    with TestClient(main.app) as client:
        response = client.post(
            "/api/chat/image",
            data={"message": "Что это?"},
            files={"image": ("note.txt", b"plain text", "text/plain")},
        )
        assert response.status_code == 415


def test_retry_reuses_pending_user_message(tmp_path, monkeypatch):
    monkeypatch.setattr(main, "DB_PATH", tmp_path / "test.db")

    def first_attempt(cid, role, image_data_url=None):
        raise main.HTTPException(status_code=502, detail="temporary upstream failure")

    monkeypatch.setattr(main, "ask_anthropic", first_attempt)
    with TestClient(main.app) as client:
        body = {"message": "Повтори запрос", "conversationId": "retry_case"}
        assert client.post("/api/chat", json=body).status_code == 502
        monkeypatch.setattr(main, "ask_anthropic", lambda cid, role, image_data_url=None: "Готово")
        assert client.post("/api/chat", json=body).status_code == 200
        messages = client.get("/api/chats/retry_case/messages").json()
        assert [item["role"] for item in messages] == ["user", "assistant"]
