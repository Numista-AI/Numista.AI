"""
Numismatic AI RAG, Deep Dive Essays, Morgan Chat Session Persistence,
Episodic Collector Memory, and Vector Domain Knowledge Routes
"""

import asyncio
import os
import json
import logging
from typing import Optional, List, Dict, Any
from datetime import datetime, timezone
from fastapi import APIRouter, HTTPException, Depends, Request
from pydantic import BaseModel, Field

from config import DEFAULT_CHAT_MODEL, gemini4_thinking_config, generate_with_fallback
from services.gemini_spend_guard import GeminiSpendCapExceeded
from routes.deps import genai_client, genai_types, db, get_current_user
from services.collector_profile_service import collector_profile_service
from services.morgan_persona import build_morgan_system_prompt

logger = logging.getLogger("numista_backend.ai_routes")

router = APIRouter(prefix="/api/ai", tags=["Numismatic AI Chat & Deep Dives"])

# ── Schemas ───────────────────────────────────────────────────────────────────

class ChatTurnRequest(BaseModel):
    session_id: Optional[str] = None
    message_id: Optional[str] = None
    query: str
    context_override: Optional[str] = None

class EssayRequest(BaseModel):
    topic: str
    denomination: Optional[str] = None
    year: Optional[int] = None

class CollectorProfileUpdateRequest(BaseModel):
    preferred_series: Optional[List[str]] = None
    target_grade_min: Optional[str] = None
    target_grade_max: Optional[str] = None
    preferred_services: Optional[List[str]] = None
    investment_goal: Optional[str] = None
    budget_tier: Optional[str] = None
    opt_in_chat_extraction: Optional[bool] = None

# ── Helper for Vision/Text Model Invocation with Resilient Fallback ───────────

def call_chat_model_with_fallback(system_prompt: str, user_query: str) -> str:
    """Invokes DEFAULT_CHAT_MODEL (Neon) then Hydrogen then Lite."""
    if not genai_client:
        return "I am currently unable to connect to Vertex AI services. Please try again shortly."

    try:
        logger.info(f"Invoking chat model chain from {DEFAULT_CHAT_MODEL}")
        resp = generate_with_fallback(
            genai_client,
            [DEFAULT_CHAT_MODEL],
            contents=[
                genai_types.Part.from_text(text=f"{system_prompt}\n\nUser Question: {user_query}")
            ],
            config=genai_types.GenerateContentConfig(
                thinking_config=gemini4_thinking_config(DEFAULT_CHAT_MODEL, "low"),
            ),
            feature="chat",
            surface="chat",
            timeout_seconds=20.0,
            chain_deadline_seconds=35.0,
            db_client=db,
        )
        return resp.text.strip()
    except GeminiSpendCapExceeded as exc:
        raise HTTPException(status_code=429, detail=exc.detail) from exc
    except Exception as e:
        logger.warning(f"Chat model chain failed: {e}")
        raise HTTPException(status_code=500, detail=f"Morgan AI completion failed: {e}")


def _get_user_email(user: Dict[str, Any]) -> str:
    is_prod = os.environ.get("K_SERVICE") or os.environ.get("ENVIRONMENT") == "production"
    email = (user.get("email") or "").strip().lower()
    if not email:
        if not is_prod and os.environ.get("ALLOW_UNAUTHENTICATED") == "1":
            return "dev_guest@numista.ai"
        raise HTTPException(status_code=401, detail="Authentication token missing user email")
    return email


# ── Routes ───────────────────────────────────────────────────────────────────

@router.post("/chat")
async def api_ai_chat(req: ChatTurnRequest, user: Dict[str, Any] = Depends(get_current_user)):
    """
    Morgan AI Chat completion endpoint with portfolio memory context,
    episodic collector preferences, vector RAG knowledge, & Firestore session persistence.
    """
    user_email = _get_user_email(user)
    user_name = user.get("name") or user_email or "Collector"
    session_id = req.session_id or f"session_{int(datetime.now(timezone.utc).timestamp())}"
    msg_id = req.message_id or f"msg_{int(datetime.now(timezone.utc).timestamp())}"

    # 1. Base Smooth-Chill-Owl concierge persona (Plan dffcf19a §3.1 + NMM (P))
    system_prompt = build_morgan_system_prompt(collector_name=user_name) + "\n"

    # 2. Inject Episodic Collector Memory
    try:
        profile_context = collector_profile_service.build_profile_prompt_context(user_email)
        if profile_context:
            system_prompt += profile_context + "\n"
    except Exception as pe:
        logger.warning(f"Failed to load collector profile context: {pe}")

    # 3. Inject Knowledge Base, Vector RAG, & Dynamic Feature Registry context
    try:
        from services.morgan_knowledge import get_morgan_system_knowledge_context
        system_prompt += get_morgan_system_knowledge_context(req.query) + "\n"
    except Exception as ke:
        logger.warning(f"Failed to load Morgan system knowledge context: {ke}")

    # 4. Inject Portfolio Summary Stats (<15ms latency)
    try:
        val_keywords = ["worth", "value", "cost", "price", "how much"]
        has_val_keyword = any(kw in (req.query or "").lower() for kw in val_keywords)
        # TODO REQ-026: also check user privacy_mode setting when built — the keyword gate
        # is the ONLY financial gate here until REQ-026 ships. Ensure strip_financial_fields()
        # is called on all coin tool results regardless of this gate.
        stats_doc = db.collection("users").document(user_email).collection("summary").document("stats").get()
        if stats_doc.exists:
            stats = stats_doc.to_dict() or {}
            system_prompt += (
                f"Portfolio Summary:\n"
                f"- Total Coins: {stats.get('total_coins', 0)}\n"
            )
            if has_val_keyword:
                system_prompt += (
                    f"- Portfolio Market Value: ${stats.get('portfolio_value', 0.0):,.2f}\n"
                    f"- Unrealized P/L: ${stats.get('profit', 0.0):,.2f}\n"
                )
            system_prompt += f"- Certified Slabs: {stats.get('grade_count', 0)}\n"
    except Exception as e:
        logger.warning(f"Failed to fetch portfolio summary stats for context: {e}")

    if req.context_override:
        system_prompt += f"\nAdditional Context: {req.context_override}"

    # 5. Invoke Gemini AI completion with fallback off the event loop
    assistant_reply = await asyncio.to_thread(call_chat_model_with_fallback, system_prompt, req.query)

    # 6. Persist messages to Firestore: users/{userId}/ai_chat_sessions/{sessionId}/messages/{messageId}
    try:
        session_ref = db.collection("users").document(user_email).collection("ai_chat_sessions").document(session_id)
        
        # Ensure session parent doc exists
        session_ref.set({
            "session_id": session_id,
            "title": req.query[:40] if req.query else "New Conversation",
            "last_updated": datetime.now(timezone.utc).isoformat(),
            "is_deleted": False
        }, merge=True)

        messages_ref = session_ref.collection("messages")
        
        # Save user message
        messages_ref.document(f"{msg_id}_user").set({
            "message_id": f"{msg_id}_user",
            "role": "user",
            "content": req.query,
            "timestamp": datetime.now(timezone.utc).isoformat()
        })

        # Save assistant message
        messages_ref.document(f"{msg_id}_assistant").set({
            "message_id": f"{msg_id}_assistant",
            "role": "assistant",
            "content": assistant_reply,
            "timestamp": datetime.now(timezone.utc).isoformat()
        })
    except Exception as se:
        logger.warning(f"Firestore session persistence error: {se}")

    return {
        "session_id": session_id,
        "message_id": f"{msg_id}_assistant",
        "reply": assistant_reply,
        "status": "success"
    }


# ── Collector Profile Endpoints ───────────────────────────────────────────────

@router.get("/profile")
async def api_get_collector_profile(user: Dict[str, Any] = Depends(get_current_user)):
    """Retrieve episodic collector preferences for current authenticated user."""
    user_email = _get_user_email(user)
    profile = collector_profile_service.get_collector_profile(user_email)
    return {"status": "success", "profile": profile}


@router.post("/profile")
@router.put("/profile")
async def api_update_collector_profile(
    req: CollectorProfileUpdateRequest,
    user: Dict[str, Any] = Depends(get_current_user)
):
    """Update collector preferences with strict snake_case validation."""
    user_email = _get_user_email(user)
    updates = req.model_dump(exclude_unset=True)
    res = collector_profile_service.update_collector_profile(user_email, updates)
    if res.get("status") == "error":
        raise HTTPException(status_code=400, detail=res.get("message", "Profile update failed"))
    return res


# ── Session & Research Endpoints ──────────────────────────────────────────────

@router.get("/sessions")
async def api_list_sessions(user: Dict[str, Any] = Depends(get_current_user)):
    """List active Morgan AI chat sessions for current user."""
    user_email = _get_user_email(user)
    sessions = []
    try:
        query = db.collection("users").document(user_email).collection("ai_chat_sessions").where("is_deleted", "!=", True).get()
        for doc in query:
            sessions.append(doc.to_dict())
    except Exception as e:
        logger.warning(f"Failed to query AI chat sessions: {e}")

    return {"sessions": sessions}


@router.get("/sessions/{session_id}")
async def api_get_session_messages(session_id: str, user: Dict[str, Any] = Depends(get_current_user)):
    """Get full message history for a specific chat session (capped at last 50 turns)."""
    user_email = _get_user_email(user)
    messages = []
    try:
        msgs = db.collection("users").document(user_email).collection("ai_chat_sessions").document(session_id).collection("messages").order_by("timestamp").limit(50).get()
        for doc in msgs:
            messages.append(doc.to_dict())
    except Exception as e:
        logger.warning(f"Failed to query messages for session {session_id}: {e}")

    return {"session_id": session_id, "messages": messages}


@router.delete("/sessions/{session_id}")
async def api_delete_session(session_id: str, user: Dict[str, Any] = Depends(get_current_user)):
    """Soft-delete a Morgan AI chat session."""
    user_email = _get_user_email(user)
    try:
        db.collection("users").document(user_email).collection("ai_chat_sessions").document(session_id).set({
            "is_deleted": True,
            "deleted_at": datetime.now(timezone.utc).isoformat()
        }, merge=True)
        return {"status": "success", "session_id": session_id, "message": "Session soft-deleted"}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Failed to delete session: {e}")


@router.post("/essay")
async def api_generate_essay(req: EssayRequest, user: Dict[str, Any] = Depends(get_current_user)):
    """Generate in-depth numismatic research essay or heritage summary."""
    prompt = f"Write a detailed, high-level numismatic research essay on: {req.topic}."
    if req.denomination or req.year:
        prompt += f" Focus on {req.year or ''} {req.denomination or ''} series history, mintage figures, and key varieties."

    essay_text = await asyncio.to_thread(
        call_chat_model_with_fallback,
        build_morgan_system_prompt(
            extra_instructions=(
                "Write a thorough, collector-friendly American numismatic research essay. "
                "For coins without a stamped mint mark, format as 'NMM (P)' for confirmed Philadelphia "
                "issues (or 'NMM (W)', 'NMM (S)', etc. only when confirmed by trusted sources, and 'NMM' "
                "alone if unknown — never guess)."
            )
        ),
        prompt,
    )
    return {"topic": req.topic, "essay": essay_text}
