import hashlib
import hmac
import json
import os
import secrets
from datetime import datetime, timezone

import httpx
from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.deps import get_current_user, get_db
from app.models import Booking, Listing, Payment, User
from app.services.bookings import release_expired_holds

router = APIRouter(prefix="/payments", tags=["payments"])

PAYSTACK_SECRET = os.getenv("PAYSTACK_SECRET_KEY")
PAYSTACK_URL = "https://api.paystack.co"


def paystack_headers() -> dict:
    if not PAYSTACK_SECRET:
        raise HTTPException(status_code=500, detail="Payments are not configured")
    return {"Authorization": f"Bearer {PAYSTACK_SECRET}"}


class InitIn(BaseModel):
    booking_id: int


def confirm_payment(db: Session, reference: str, paid_kobo: int) -> Payment | None:
    """Marks a payment successful and confirms the booking. Safe to call twice."""
    payment = db.execute(
        select(Payment).where(Payment.reference == reference).with_for_update()
    ).scalar_one_or_none()
    if payment is None:
        return None
    if payment.status in ("success", "needs_refund"):
        return payment
    if paid_kobo != payment.amount_ngn * 100:
        payment.status = "amount_mismatch"
        db.commit()
        return payment

    booking = db.get(Booking, payment.booking_id)
    listing = db.execute(
        select(Listing).where(Listing.id == booking.listing_id).with_for_update()
    ).scalar_one()

    if booking.status == "pending_payment":
        booking.status = "confirmed"
        payment.status = "success"
    elif (
        booking.status == "expired"
        and listing.status == "open"
        and listing.seats_available > 0
    ):
        # Paid after the hold ran out, but a seat is still free: take it back
        listing.seats_available -= 1
        booking.status = "confirmed"
        payment.status = "success"
    else:
        payment.status = "needs_refund"  # paid but no seat left
    db.commit()
    return payment


@router.post("/initialize")
def initialize_payment(
    data: InitIn,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    release_expired_holds(db)
    booking = db.get(Booking, data.booking_id)
    if booking is None or booking.passenger_id != user.id:
        raise HTTPException(status_code=404, detail="Booking not found")
    if booking.status != "pending_payment":
        raise HTTPException(status_code=400, detail="This booking can't be paid")

    reference = f"CP-{booking.id}-{secrets.token_hex(6)}"
    payload = {
        # Paystack needs an email; users only have a phone number for now
        "email": f"user{user.id}@example.com",
        "amount": booking.amount_ngn * 100,  # Paystack uses kobo
        "currency": "NGN",
        "reference": reference,
    }
    try:
        resp = httpx.post(
            f"{PAYSTACK_URL}/transaction/initialize",
            json=payload,
            headers=paystack_headers(),
            timeout=20,
        )
        body = resp.json()
    except (httpx.HTTPError, ValueError):
        raise HTTPException(status_code=502, detail="Could not reach Paystack")
    if not body.get("status"):
        raise HTTPException(status_code=502, detail=body.get("message", "Paystack error"))

    db.add(
        Payment(
            booking_id=booking.id, reference=reference, amount_ngn=booking.amount_ngn
        )
    )
    db.commit()
    return {
        "reference": reference,
        "authorization_url": body["data"]["authorization_url"],
    }


@router.get("/verify/{reference}")
def verify_payment(
    reference: str,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    payment = db.query(Payment).filter_by(reference=reference).first()
    if payment is None:
        raise HTTPException(status_code=404, detail="Payment not found")
    booking = db.get(Booking, payment.booking_id)
    if booking.passenger_id != user.id:
        raise HTTPException(status_code=404, detail="Payment not found")

    try:
        resp = httpx.get(
            f"{PAYSTACK_URL}/transaction/verify/{reference}",
            headers=paystack_headers(),
            timeout=20,
        )
        body = resp.json()
    except (httpx.HTTPError, ValueError):
        raise HTTPException(status_code=502, detail="Could not reach Paystack")

    data = body.get("data") or {}
    if body.get("status") and data.get("status") == "success":
        payment = confirm_payment(db, reference, data.get("amount", 0))

    db.refresh(booking)
    return {"payment_status": payment.status, "booking_status": booking.status}


@router.post("/webhook")
async def paystack_webhook(request: Request, db: Session = Depends(get_db)):
    raw = await request.body()
    signature = request.headers.get("x-paystack-signature", "")
    if not PAYSTACK_SECRET:
        raise HTTPException(status_code=500, detail="Payments are not configured")
    expected = hmac.new(PAYSTACK_SECRET.encode(), raw, hashlib.sha512).hexdigest()
    if not hmac.compare_digest(signature, expected):
        raise HTTPException(status_code=400, detail="Invalid signature")

    event = json.loads(raw)
    if event.get("event") == "charge.success":
        data = event.get("data", {})
        confirm_payment(db, data.get("reference", ""), data.get("amount", 0))
    return {"status": "ok"}