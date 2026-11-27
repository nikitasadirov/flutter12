"""Backend for My AI Assistant. Keeps the Anthropic key off the mobile client."""
from __future__ import annotations

import logging
import os
import sqlite3
import time
import uuid
from contextlib import asynccontextmanager, contextmanager
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Optional

from dotenv import load_dotenv
from fastapi import FastAPI, File, Form, HTTPException, Request, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from anthropic import APIConnectionError, APIStatusError, Anthropic
from pydantic import BaseModel, Field

load_dotenv()
logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
logger = logging.getLogger("assistant")
DB_PATH = Path(os.getenv("DATABASE_PATH", "./assistant.db"))
MODEL = os.getenv("ANTHROPIC_MODEL", "claude-haiku-4-5-20251001")
MAX_RPM = int(os.getenv("MAX_REQUESTS_PER_MINUTE", "20"))
request_times: list[float] = []

@asynccontextmanager
async def lifespan(_: FastAPI):
    init_db()
    yield

app = FastAPI(title="My AI Assistant API", version="1.0.0", lifespan=lifespan)
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

@app.middleware("http")
async def log_requests(request: Request, call_next):
    started = time.monotonic()
    try:
        response = await call_next(request)
        logger.info("%s %s -> %s in %.0fms", request.method, request.url.path, response.status_code, (time.monotonic() - started) * 1000)
        return response
    except Exception:
        logger.exception("%s %s failed", request.method, request.url.path)
        raise

@contextmanager
def db():
    conn = sqlite3.connect(DB_PATH, timeout=10)
    conn.row_factory = sqlite3.Row
    try:
        yield conn
        conn.commit()
    finally:
        conn.close()

def init_db() -> None:
    DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    with db() as conn:
        conn.executescript("""
            CREATE TABLE IF NOT EXISTS conversations (
                id TEXT PRIMARY KEY, title TEXT NOT NULL, role TEXT NOT NULL,
                created_at TEXT NOT NULL, updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS messages (
                id INTEGER PRIMARY KEY AUTOINCREMENT, conversation_id TEXT NOT NULL,
                role TEXT NOT NULL, content TEXT NOT NULL, created_at TEXT NOT NULL,
                FOREIGN KEY(conversation_id) REFERENCES conversations(id)
            );
            CREATE INDEX IF NOT EXISTS idx_messages_conversation
                ON messages(conversation_id, id);
        """)

def now() -> str:
    return datetime.now(timezone.utc).isoformat()

def enforce_rate_limit() -> None:
    cutoff = time.monotonic() - 60
    request_times[:] = [t for t in request_times if t > cutoff]
    if len(request_times) >= MAX_RPM:
        raise HTTPException(status_code=429, detail="Слишком много запросов. Попробуйте через минуту.")
    request_times.append(time.monotonic())

def get_or_create_conversation(conversation_id: Optional[str], role: str, title: str) -> str:
    cid = conversation_id or f"conv_{uuid.uuid4().hex[:12]}"
    with db() as conn:
        found = conn.execute("SELECT id FROM conversations WHERE id=?", (cid,)).fetchone()
        if not found:
            conn.execute("INSERT INTO conversations(id,title,role,created_at,updated_at) VALUES(?,?,?,?,?)",
                         (cid, title[:80] or "Новый чат", role, now(), now()))
        else:
            conn.execute("UPDATE conversations SET role=?,updated_at=? WHERE id=?", (role, now(), cid))
    return cid

def save_message(cid: str, role: str, content: str) -> None:
    with db() as conn:
        conn.execute("INSERT INTO messages(conversation_id,role,content,created_at) VALUES(?,?,?,?)",
                     (cid, role, content, now()))
        conn.execute("UPDATE conversations SET updated_at=? WHERE id=?", (now(), cid))

def get_context(cid: str) -> list[dict[str, str]]:
    with db() as conn:
        rows = conn.execute("SELECT role,content FROM messages WHERE conversation_id=? ORDER BY id DESC LIMIT 20", (cid,)).fetchall()
    return [{"role": r["role"], "content": r["content"]} for r in reversed(rows)]

def system_prompt(role: str) -> str:
    descriptions = {
        "assistant": "Ты полезный, точный и доброжелательный AI-помощник. Отвечай на языке пользователя.",
        "teacher": "Ты терпеливый преподаватель. Объясняй по шагам, проверяй понимание и приводи примеры.",
        "programmer": "Ты опытный программист. Предлагай практичные решения, поясняй код и отмечай важные ошибки.",
        "translator": "Ты профессиональный переводчик. Переводи естественно и сохраняй смысл и тон оригинала.",
        "consultant": "Ты структурный консультант. Давай применимые рекомендации и кратко обозначай допущения.",
    }
    return descriptions.get(role, descriptions["assistant"])

def ask_anthropic(cid: str, role: str, image_data_url: Optional[str] = None) -> str:
    key = os.getenv("ANTHROPIC_API_KEY")
    if not key or key == "replace_with_your_key":
        raise HTTPException(status_code=503, detail="На сервере не задан ANTHROPIC_API_KEY. Настройте файл .env.")
    messages: list[dict[str, Any]] = get_context(cid)
    if image_data_url:
        last = messages[-1]
        header, encoded = image_data_url.split(",", 1)
        media_type = header.removeprefix("data:").split(";", 1)[0]
        messages[-1] = {"role": "user", "content": [
            {"type": "text", "text": last["content"]},
            {"type": "image", "source": {"type": "base64", "media_type": media_type, "data": encoded}},
        ]}
    try:
        client = Anthropic(api_key=key, timeout=45, max_retries=1)
        result = client.messages.create(model=MODEL, system=system_prompt(role), messages=messages, max_tokens=1200)
        reply = "\n".join(block.text for block in result.content if block.type == "text")
        return reply.strip() or "Не удалось сформировать ответ."
    except APIConnectionError as exc:
        logger.exception("Anthropic connection error")
        raise HTTPException(status_code=504, detail="Не удалось подключиться к AI. Проверьте интернет и повторите запрос.") from exc
    except APIStatusError as exc:
        logger.exception("Anthropic returned status %s", exc.status_code)
        raise HTTPException(status_code=502, detail="Сервис AI временно вернул ошибку. Попробуйте позже.") from exc
    except Exception as exc:
        logger.exception("Unexpected AI request failure")
        raise HTTPException(status_code=502, detail="Внутренняя ошибка при обращении к AI.") from exc

class ChatRequest(BaseModel):
    message: str = Field(min_length=1, max_length=8000)
    conversationId: Optional[str] = None
    role: str = "assistant"

class ChatResponse(BaseModel):
    success: bool
    reply: str
    conversationId: str

class Conversation(BaseModel):
    id: str
    title: str
    role: str
    createdAt: str
    updatedAt: str

class Message(BaseModel):
    role: str
    content: str
    createdAt: str

@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok"}

@app.get("/api/chats", response_model=list[Conversation])
def list_chats() -> list[dict[str, str]]:
    with db() as conn:
        rows = conn.execute("SELECT id,title,role,created_at,updated_at FROM conversations ORDER BY updated_at DESC").fetchall()
    return [dict(id=r["id"], title=r["title"], role=r["role"], createdAt=r["created_at"], updatedAt=r["updated_at"]) for r in rows]

@app.get("/api/chats/{conversation_id}/messages", response_model=list[Message])
def list_messages(conversation_id: str) -> list[dict[str, str]]:
    with db() as conn:
        exists = conn.execute("SELECT 1 FROM conversations WHERE id=?", (conversation_id,)).fetchone()
        if not exists:
            raise HTTPException(status_code=404, detail="Чат не найден.")
        rows = conn.execute("SELECT role,content,created_at FROM messages WHERE conversation_id=? ORDER BY id", (conversation_id,)).fetchall()
    return [dict(role=r["role"], content=r["content"], createdAt=r["created_at"]) for r in rows]

@app.delete("/api/chats/{conversation_id}")
def delete_chat(conversation_id: str) -> dict[str, bool]:
    with db() as conn:
        conn.execute("DELETE FROM messages WHERE conversation_id=?", (conversation_id,))
        conn.execute("DELETE FROM conversations WHERE id=?", (conversation_id,))
    return {"success": True}

def process_chat(message: str, conversation_id: Optional[str], role: str, image_data_url: Optional[str] = None) -> ChatResponse:
    enforce_rate_limit()
    text = message.strip()
    if not text and not image_data_url:
        raise HTTPException(status_code=422, detail="Напишите вопрос или прикрепите изображение.")
    cid = get_or_create_conversation(conversation_id, role, text or "Вопрос по изображению")
    persisted_text = text if not image_data_url else (text or "Опиши это изображение") + " [прикреплено изображение]"
    with db() as conn:
        last = conn.execute("SELECT role,content FROM messages WHERE conversation_id=? ORDER BY id DESC LIMIT 1", (cid,)).fetchone()
    # A retry after an upstream failure should reuse the pending user message.
    if not last or last["role"] != "user" or last["content"] != persisted_text:
        save_message(cid, "user", persisted_text)
    reply = ask_anthropic(cid, role, image_data_url)
    save_message(cid, "assistant", reply)
    return ChatResponse(success=True, reply=reply, conversationId=cid)

@app.post("/api/chat", response_model=ChatResponse)
def chat(payload: ChatRequest) -> ChatResponse:
    return process_chat(payload.message, payload.conversationId, payload.role)

@app.post("/api/chat/image", response_model=ChatResponse)
async def chat_image(message: str = Form("Опиши это изображение"), conversationId: Optional[str] = Form(None),
                     role: str = Form("assistant"), image: UploadFile = File(...)) -> ChatResponse:
    if image.content_type not in {"image/jpeg", "image/png", "image/webp", "image/gif"}:
        raise HTTPException(status_code=415, detail="Поддерживаются изображения JPEG, PNG, WEBP и GIF.")
    data = await image.read(8 * 1024 * 1024 + 1)
    if len(data) > 8 * 1024 * 1024:
        raise HTTPException(status_code=413, detail="Размер изображения не должен превышать 8 МБ.")
    import base64
    encoded = base64.b64encode(data).decode("ascii")
    url = f"data:{image.content_type};base64,{encoded}"
    return process_chat(message, conversationId, role, url)
