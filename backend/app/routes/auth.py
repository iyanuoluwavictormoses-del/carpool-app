import os
import secrets
from datetime import datetime, timedelta, timezone

import jwt
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy.orm import Session

from app.database import SessionLocal
from app.models import User, OTPCode

router = APIRouter(prefix="/auth", tags=["auth"])

SECRET_KEY = os.getenv("SECRET_KEY")
if not SECRET_KEY:
    raise RuntimeError("SECRET_KEY is missing from .env")


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


class PhoneIn(BaseModel):
    phone: str


class VerifyIn(BaseModel):
    phone: str
    code: str
    full_name: str | None = None
    role: str = "passenger"


@router.post("/request-otp")
def request_otp(data: PhoneIn, db: Session = Depends(get_db)):
    code = f"{secrets.randbelow(1_000_000):06d}"
    db.add(
        OTPCode(
            phone=data.phone,
            code=code,
            expires_at=datetime.now(timezone.utc) + timedelta(minutes=5),
        )
    )
    db.commit()
    print(f"OTP for {data.phone}: {code}")  # dev only, replaced by SMS later
    return {"message": "OTP sent"}


@router.post("/verify-otp")
def verify_otp(data: VerifyIn, db: Session = Depends(get_db)):
    otp = (
        db.query(OTPCode)
        .filter_by(phone=data.phone, code=data.code, used=False)
        .order_by(OTPCode.id.desc())
        .first()
    )
    if otp is None or otp.expires_at < datetime.now(timezone.utc):
        raise HTTPException(status_code=400, detail="Invalid or expired code")

    user = db.query(User).filter_by(phone=data.phone).first()
    if user is None:
        if not data.full_name:
            raise HTTPException(
                status_code=400, detail="full_name is required for new users"
            )
        role = data.role.strip().lower()
        if role not in ("driver", "passenger"):
            role = "passenger"
        user = User(phone=data.phone, full_name=data.full_name, role=role)
        db.add(user)

    otp.used = True
    db.commit()
    db.refresh(user)

    token = jwt.encode(
        {"sub": str(user.id), "exp": datetime.now(timezone.utc) + timedelta(days=7)},
        SECRET_KEY,
        algorithm="HS256",
    )
    return {
        "access_token": token,
        "user": {
            "id": user.id,
            "phone": user.phone,
            "full_name": user.full_name,
            "role": user.role,
        },
    }