"""
Email Service — Numista.AI Passport Protocol & Notification Service
Handles non-blocking email dispatches with PDF attachments via SendGrid API or SMTP.
"""

import os
import logging
import base64
from typing import Dict, Any, Optional
from email.mime.multipart import MIMEMultipart
from email.mime.text import MIMEText
from email.mime.application import MIMEApplication
import smtplib

from config import (
    APP_PUBLIC_DOMAIN,
    APP_BASE_URL,
    SENDER_EMAIL,
    SENDGRID_API_KEY,
    SMTP_HOST,
    SMTP_PORT,
    SMTP_USER,
    SMTP_PASSWORD
)

logger = logging.getLogger("numista_backend.email_service")


def send_passport_transfer_email(
    recipient_email: str,
    transfer_data: Dict[str, Any],
    pdf_bytes: Optional[bytes] = None
) -> Dict[str, Any]:
    """
    Sends Passport Certificate of Lateral Transfer notification to recipient_email with PDF attached.
    """
    if not recipient_email or "@" not in recipient_email:
        return {"status": "error", "message": "Invalid recipient email address"}

    transfer_id = transfer_data.get("transfer_id", "N/A")
    claim_pin = transfer_data.get("claim_pin", "******")
    sender_id = transfer_data.get("sender_id", "Numista.AI Collector")
    expires_at = transfer_data.get("expires_at", "")[:10]
    items = transfer_data.get("items", [])
    item_count = len(items)

    claim_url = f"{APP_BASE_URL}/#/claim?transfer_id={transfer_id}&pin={claim_pin}"

    subject = "Official Passport Certificate of Lateral Transfer — Numista.AI"

    items_html = ""
    for itm in items[:10]:
        title = itm.get("title") or f"{itm.get('year', '')} {itm.get('programSeries', '')} {itm.get('denomination', '')}".strip()
        cond = itm.get("condition", "Ungraded")
        items_html += f"<li style='margin-bottom: 4px;'><b>{title}</b> ({cond})</li>"

    if item_count > 10:
        items_html += "<li><i>...and more items</i></li>"

    html_content = f"""
    <!DOCTYPE html>
    <html>
    <head><meta charset="utf-8"></head>
    <body style="font-family: Arial, sans-serif; background-color: #0F172A; color: #F8FAFC; padding: 24px;">
      <div style="max-width: 600px; margin: 0 auto; background-color: #1E293B; border-radius: 12px; padding: 32px; border: 1px solid #334155;">
        <h2 style="color: #0284C7; margin-top: 0;">NUMISTA.AI • PASSPORT PROTOCOL</h2>
        <h3 style="color: #FFFFFF; margin-bottom: 8px;">Passport Certificate of Lateral Transfer</h3>
        <p style="color: #CBD5E1; font-size: 14px;">
          You have received a lateral property transfer from <b>{sender_id}</b>.
        </p>

        <div style="background-color: #0F172A; padding: 20px; border-radius: 8px; margin: 20px 0; border: 1px solid #334155;">
          <p style="margin: 0 0 6px 0; font-size: 12px; color: #94A3B8; font-weight: bold;">TRANSFER DETAILS</p>
          <p style="margin: 4px 0; color: #FFFFFF; font-size: 13px;"><b>Transfer ID:</b> <code style="color: #38BDF8;">{transfer_id}</code></p>
          <p style="margin: 4px 0; color: #FFFFFF; font-size: 13px;"><b>6-Digit Claim PIN:</b> <span style="color: #38BDF8; font-size: 20px; font-weight: bold; letter-spacing: 2px;">{claim_pin}</span></p>
          <p style="margin: 4px 0; color: #FFFFFF; font-size: 13px;"><b>Expiration Date:</b> {expires_at} (60-Day Limit)</p>
        </div>

        <p style="color: #94A3B8; font-size: 12px; font-style: italic;">
          🔒 Security Notice: This transfer is locked exclusively to <b>{recipient_email}</b>. Only an account signed in with this email address can adopt these items into their vault.
        </p>

        <h4 style="color: #FFFFFF; margin-top: 20px; margin-bottom: 8px;">Transferred Items Preview:</h4>
        <ul style="color: #CBD5E1; font-size: 13px; padding-left: 20px;">
          {items_html}
        </ul>

        <div style="text-align: center; margin-top: 28px;">
          <a href="{claim_url}" style="background-color: #0284C7; color: #FFFFFF; text-decoration: none; padding: 14px 28px; border-radius: 8px; font-weight: bold; display: inline-block; font-size: 15px;">
            Claim &amp; Adopt Items into Vault
          </a>
        </div>

        <p style="color: #64748B; font-size: 12px; text-align: center; margin-top: 24px;">
          If you do not have a Numista.AI account yet, clicking the button above will allow you to create a free account with {recipient_email} to claim your items.
        </p>
      </div>
    </body>
    </html>
    """
    return _dispatch_html_email(
        recipient_email,
        subject,
        html_content,
        sender_name="Numista.AI Transfers",
        msg_prefix=f"transfer_{transfer_id[:8]}",
        pdf_bytes=pdf_bytes,
        pdf_filename=f"Passport_Certificate_{transfer_id[:8]}.pdf" if pdf_bytes else None,
    )


def _dispatch_html_email(
    recipient_email: str,
    subject: str,
    html_content: str,
    *,
    sender_name: str = "Numista.AI",
    msg_prefix: str = "email",
    pdf_bytes: Optional[bytes] = None,
    pdf_filename: Optional[str] = None,
) -> Dict[str, Any]:
    """Send an HTML email (with optional PDF attachment) via SendGrid API or SMTP."""
    if SENDGRID_API_KEY:
        try:
            import urllib.request
            import json

            payload: Dict[str, Any] = {
                "personalizations": [{"to": [{"email": recipient_email}]}],
                "from": {"email": SENDER_EMAIL, "name": sender_name},
                "subject": subject,
                "content": [{"type": "text/html", "value": html_content}],
            }

            if pdf_bytes and pdf_filename:
                b64_pdf = base64.b64encode(pdf_bytes).decode('utf-8')
                payload["attachments"] = [{
                    "content": b64_pdf,
                    "filename": pdf_filename,
                    "type": "application/pdf",
                    "disposition": "attachment",
                }]

            req_data = json.dumps(payload).encode('utf-8')
            req = urllib.request.Request(
                "https://api.sendgrid.com/v3/mail/send",
                data=req_data,
                headers={
                    "Authorization": f"Bearer {SENDGRID_API_KEY}",
                    "Content-Type": "application/json",
                },
                method="POST",
            )
            with urllib.request.urlopen(req) as resp:
                if resp.status in (200, 202):
                    msg_id = resp.headers.get("X-Message-Id", f"sg_{msg_prefix}")
                    logger.info(f"Successfully sent SendGrid {msg_prefix} email to {recipient_email}")
                    return {"status": "sent", "provider": "sendgrid", "message_id": msg_id}
        except Exception as sge:
            logger.warning(f"SendGrid API dispatch failed: {sge}")

    if SMTP_HOST:
        try:
            msg = MIMEMultipart()
            msg["From"] = SENDER_EMAIL
            msg["To"] = recipient_email
            msg["Subject"] = subject

            msg.attach(MIMEText(html_content, "html"))

            if pdf_bytes and pdf_filename:
                att = MIMEApplication(pdf_bytes, _subtype="pdf")
                att.add_header("Content-Disposition", "attachment", filename=pdf_filename)
                msg.attach(att)

            with smtplib.SMTP(SMTP_HOST, SMTP_PORT) as server:
                server.starttls()
                if SMTP_USER and SMTP_PASSWORD:
                    server.login(SMTP_USER, SMTP_PASSWORD)
                server.send_message(msg)

            msg_id = f"smtp_{msg_prefix}"
            logger.info(f"Successfully sent SMTP {msg_prefix} email to {recipient_email}")
            return {"status": "sent", "provider": "smtp", "message_id": msg_id}
        except Exception as smtpe:
            logger.warning(f"SMTP dispatch failed: {smtpe}")

    logger.info(f"Email credentials offline/unconfigured. Skipping automated email to {recipient_email}")
    return {
        "status": "unconfigured",
        "message": "Email delivery credentials not configured. Manual PDF download required.",
    }


def send_welcome_email(
    recipient_email: str,
    display_name: str = "Collector",
) -> Dict[str, Any]:
    """Send a calm plain-HTML onboarding welcome email to a newly registered collector."""
    import html as _html
    safe_name = _html.escape((display_name or "Collector").strip() or "Collector")
    vault_url = f"{APP_BASE_URL}/"
    subject = "Welcome to your private Numista.AI Vault"
    html_content = f"""
    <html>
    <body style="font-family: Arial, sans-serif; background-color: #0B1220; color: #E2E8F0; padding: 24px;">
      <div style="max-width: 600px; margin: 0 auto; background-color: #111827; padding: 24px; border-radius: 12px; border: 1px solid #334155;">
        <h2 style="color: #F8FAFC; margin-top: 0;">Welcome to Numista.AI, {safe_name}</h2>
        <p style="font-size: 15px; line-height: 1.5; color: #CBD5E1;">
          Your Vault is ready — a private workspace for your coin collection, valuations, and estate records.
        </p>
        <p style="font-size: 14px; line-height: 1.5; color: #94A3B8;">
          Please confirm your email address using the verification message sent by Numista.AI so account recovery works if you ever need it.
        </p>
        <div style="margin-top: 22px;">
          <a href="{vault_url}" style="background-color: #1D4F91; color: #FFFFFF; text-decoration: none; padding: 12px 22px; border-radius: 8px; font-weight: bold; display: inline-block;">
            Open My Vault
          </a>
        </div>
        <p style="color: #64748B; font-size: 12px; margin-top: 24px;">
          Independent platform &mdash; not affiliated with Numista.com.
        </p>
      </div>
    </body>
    </html>
    """
    return _dispatch_html_email(
        recipient_email,
        subject,
        html_content,
        sender_name="Numista.AI",
        msg_prefix="welcome",
    )
